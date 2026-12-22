import AppKit
import Carbon.HIToolbox
import DesignSystem
import SwiftUI

struct MojiMojiView: View {
  let contentWidth: CGFloat
  let searchStore: EmojiSearchStore
  let usageStore: EmojiUsageStore
  let onSubmit: (EmojiSelection) -> Void
  let onSelectEmoji: (EmojiSelection) -> Void
  let onCreateGenmoji: ((String) -> Void)?
  let defaultSkinTone: DefaultSkinTone
  let allowsRichContent: Bool
  let onClose: () -> Void
  let onCopySelection: ((EmojiSelection) -> Void)?
  let onOpenSearchSettings: ((EmojiSearchProvider?) -> Void)?
  let onClearQuery: (() -> Void)?
  let prefilled: Bool
  let multilingualModel: EmojiMultilingualModelStore?
  @State private var multilingualRefresh: Task<Void, Never>?

  @State private var query = ""
  @FocusState private var isGridFocused: Bool
  @Environment(\.layoutDirection) private var layoutDirection
  @Environment(\.mojiMojiPresentation) private var presentation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale
  let enabledSearchProviders: Set<EmojiSearchProvider>
  let configuredCloudProviders: Set<EmojiSearchProvider>
  let groupSearchResultsByProvider: Bool
  @State private var searchModels: [EmojiSearchProviderModel]
  @State private var route: EmojiSearchRoute
  @State private var jumpToProvider: EmojiSearchProvider?
  @State private var showingSelectionPrivacy = false
  private var availableProviders: Set<EmojiSearchProvider> {
    enabledSearchProviders.subtracting(
      searchModels.compactMap {
        $0.model.invalidated ? $0.provider : nil
      })
  }
  private var eligibleProviders: Set<EmojiSearchProvider> {
    route.providers.intersection(availableProviders)
  }
  @State private var searchRevision = 0
  @State private var gridNavigationActive = false
  @State private var categoryPage = 0
  @State private var variantRequestID: String?
  @State private var navigation = MojiMojiNavigationState()
  @State private var contentCache = MojiMojiContent.Cache()

  init(
    contentWidth: CGFloat,
    searchStore: EmojiSearchStore,
    usageStore: EmojiUsageStore,
    onSubmit: @escaping (EmojiSelection) -> Void,
    onSelectEmoji: @escaping (EmojiSelection) -> Void,
    onCreateGenmoji: ((String) -> Void)?,
    onClose: @escaping () -> Void,
    initialQuery: String = "",
    allowsRichContent: Bool = true,
    defaultSkinTone: DefaultSkinTone = .yellow,
    onCopySelection: ((EmojiSelection) -> Void)? = nil,
    enabledSearchProviders: Set<EmojiSearchProvider> = [.lexical],
    configuredCloudProviders: Set<EmojiSearchProvider> = [],
    groupSearchResultsByProvider: Bool = false,
    searchModels: [EmojiSearchProviderModel] = [],
    multilingualModel: EmojiMultilingualModelStore? = nil,
    onClearQuery: (() -> Void)? = nil,
    onOpenSearchSettings: ((EmojiSearchProvider?) -> Void)? = nil
  ) {
    let initialQuery = EmojiSearchQuery.limited(initialQuery)
    self.defaultSkinTone = defaultSkinTone
    self.allowsRichContent = allowsRichContent
    self.contentWidth = contentWidth
    self.searchStore = searchStore
    self.usageStore = usageStore
    self.onSubmit = onSubmit
    self.onSelectEmoji = onSelectEmoji
    self.onCreateGenmoji = onCreateGenmoji
    self.onClose = onClose
    self.onCopySelection = onCopySelection
    self._query = State(initialValue: initialQuery)
    self.prefilled = !initialQuery.isEmpty
    self.onClearQuery = onClearQuery
    self.enabledSearchProviders = enabledSearchProviders
    self.configuredCloudProviders = configuredCloudProviders
    self.groupSearchResultsByProvider = groupSearchResultsByProvider
    self._searchModels = State(initialValue: searchModels)
    self.onOpenSearchSettings = onOpenSearchSettings
    self.multilingualModel = multilingualModel
    self._route = State(
      initialValue: EmojiSearchRoute(
        enabled: enabledSearchProviders, query: initialQuery))
  }

  var body: some View {
    let results = providerResults
    let content = content(for: results)

    ZStack(alignment: .top) {
      BrowserView(
        contentWidth: contentWidth,
        horizontalContentInset: EmojiPickerMetrics.gridHorizontalInset,
        searchStore: searchStore,
        usageStore: usageStore,
        searchQuery: query,
        selectedItemID: selectedItemID(in: content),
        expandedProviders: navigation.expandedProviders,
        onToggleExpansion: { provider in
          let previous = navigation.selectedItemID
          let layout = currentLayout
          navigation.toggleExpansion(for: provider, in: layout)
          if navigation.selectedItemID != previous {
            gridNavigationActive = true
            announceSelection(in: layout)
          }
        },
        followsSelection: gridNavigationActive,
        onSelectItemID: { itemID in
          if !query.isEmpty { updateQuery("") }
          gridNavigationActive = !itemID.isEmpty
          navigation.selectItemID(itemID)
        },
        onSelectEmoji: onSelectEmoji,
        onCopySelection: onCopySelection,
        content: content,
        onOpenSearchSettings: onOpenSearchSettings,
        multilingualModel: multilingualModel,
        onRetry: retry,
        jumpToProvider: $jumpToProvider,
        categoryPage: $categoryPage,
        variantRequestID: $variantRequestID
      )
      .focusable()
      .focusEffectDisabled()
      .focused($isGridFocused)
      .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
        guard isGridFocused else { return .ignored }
        return handleGridArrow(press)
      }
      .onKeyPress(keys: [.space]) { press in
        guard Self.handlesArrowModifiers(press.modifiers), isGridFocused, !isComposing else {
          return .ignored
        }
        return requestVariants()
      }
      .onKeyPress(keys: [.return]) { press in
        guard Self.handlesArrowModifiers(press.modifiers), isGridFocused else { return .ignored }
        submit()
        return .handled
      }
      .onKeyPress(.escape) { escape() }
      .padding(.top, EmojiPickerMetrics.topBarHeight)
      .frame(height: EmojiPickerMetrics.expandedHeight)

      topBar(results)
    }
    .frame(
      width: contentWidth,
      height: EmojiPickerMetrics.expandedHeight,
      alignment: .top
    )
    .alert(
      "Library Needs Attention",
      isPresented: Binding(
        get: { usageStore.libraryWarning != nil },
        set: { if !$0 { usageStore.libraryWarning = nil } })
    ) {
      Button("OK") { usageStore.libraryWarning = nil }
    } message: {
      Text(usageStore.libraryWarning ?? "")
    }
    .onChange(of: isGridFocused) { _, focused in
      guard focused else { return }
      if !query.isEmpty, let presentation, let event = NSApp.currentEvent,
        event.type == .leftMouseDown || event.type == .leftMouseUp
      {
        presentation.restoreSearchFocus()
      } else {
        gridNavigationActive = true
      }
    }
    .onChange(of: showingSelectionPrivacy) { _, presented in
      if !presented { presentation?.restoreSearchFocus() }
    }
    .onChange(of: ObjectIdentifier(content), initial: true) { _, _ in
      navigation.update(for: content, newQuery: false, navigating: gridNavigationActive)
      PickerPerformance.mark("ResultsPublished")
    }
    .task(
      id: SearchInput(
        query: query, localeIdentifier: locale.identifier, providers: enabledSearchProviders,
        searchRevision: searchRevision)
    ) {
      let query = query
      let localeIdentifier = locale.identifier
      guard !Task.isCancelled, !query.isEmpty else { return }
      let route = route
      let eligible = eligibleProviders
      let hasLocalResults = content.navigationLayout.firstLocalItem != nil
      await withTaskGroup(of: Void.self) { group in
        for source in searchModels {
          let model = source.model
          let missing =
            source.provider == .multilingual
            && (multilingualModel?.confirmedAbsent ?? true)
          if eligible.contains(source.provider) && !missing {
            group.addTask { @MainActor in
              guard !Task.isCancelled, self.query == query, locale.identifier == localeIdentifier
              else { return }
              await model.request(
                query: query, localeIdentifier: localeIdentifier, route: route,
                hasLocalResults: hasLocalResults)
            }
          } else {
            model.cancel()
          }
        }
      }
    }
    .onChange(of: multilingualModel?.state) { previous, current in
      refreshMultilingualModel(previous: previous, current: current)
    }
    .onChange(of: locale.identifier) { _, _ in
      multilingualRefresh?.cancel()
      multilingualRefresh = nil
    }
    .onDisappear {
      cancelSearches(clear: true)
      contentCache.clear()
    }
  }

  private var showsHeaderClose: Bool {
    presentation?.showsHeaderClose == true
  }

  private func selectedItemID(in content: MojiMojiContent) -> String? {
    guard gridNavigationActive || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    return navigation.returnTargetID(in: content.navigationLayout)
  }

  private func topBar(_ results: [EmojiSearchProviderResult]) -> some View {
    let privacy = EmojiSearchPrivacy(
      prefilled: prefilled, configured: configuredCloudProviders,
      allowed: availableProviders.intersection(EmojiSearchProvider.online))
    return HStack(spacing: EmojiPickerMetrics.headerControlSpacing) {
      NativeEmojiSearchField(
        text: Binding(get: { query }, set: updateQuery),
        cloudDisclosure: privacy.allowed.isEmpty ? nil : privacy.summary,
        onFocusSearch: { gridNavigationActive = false }, onKeyDown: handleSearchKey
      )
      .controlSize(.large)
      .frame(maxWidth: .infinity)
      .frame(height: EmojiPickerMetrics.searchHeight)
      .glassEffect(.regular.tint(.black.opacity(0.075)), in: Capsule())
      if prefilled && !configuredCloudProviders.isEmpty {
        EmojiSearchPrivacyButton(
          isPresented: $showingSelectionPrivacy, search: privacy, results: results,
          onShowResults: { provider in
            navigation.selectProvider(provider, in: currentContent)
            gridNavigationActive = true
            jumpToProvider = provider
          }, onOpenSettings: onOpenSearchSettings)
      }
      if query.count >= 224 {
        Text("\(query.count)/\(EmojiSearchQuery.maximumCharacters)")
          .font(.ds.caption)
          .monospacedDigit()
          .foregroundStyle(Color.ds.textSecondary)
          .fixedSize()
          .accessibilityLabel(
            "\(query.count) of \(EmojiSearchQuery.maximumCharacters) characters")
      }
      if allowsRichContent, let onCreateGenmoji {
        Button {
          onCreateGenmoji(query.trimmingCharacters(in: .whitespacesAndNewlines))
        } label: {
          GenmojiButtonArtwork().offset(y: -1)
            .frame(width: EmojiPickerMetrics.actionSize, height: EmojiPickerMetrics.actionSize)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: .pickerGenmojiButtonLabel))
        .help(String(localized: .pickerGenmojiButtonLabel))
        .background(Color.primary.opacity(0.15), in: Circle())
      }
    }
    .padding(.leading, showsHeaderClose ? EmojiPickerMetrics.headerCloseInset : 0)
    .overlay(alignment: .leading) {
      MojiMojiNativeCloseButton(presentation: presentation)
        .frame(
          width: EmojiPickerMetrics.headerCloseSize,
          height: EmojiPickerMetrics.headerCloseSize
        )
    }
    .animation(
      reduceMotion ? nil : .easeInOut(duration: .ds.motion.quick),
      value: showsHeaderClose
    )
    .padding(.horizontal, EmojiPickerMetrics.searchHorizontalInset)
    .padding(.top, EmojiPickerMetrics.searchTopInset)
    .frame(width: contentWidth, height: EmojiPickerMetrics.topBarHeight, alignment: .topLeading)
    .background(Color.primary.opacity(0.015))
    .overlay(alignment: .top) {
      Color.clear
        .frame(height: EmojiPickerMetrics.searchTopInset)
        .contentShape(Rectangle())
        .gesture(WindowDragGesture().onChanged { _ in presentation?.beginDrag() })
        .accessibilityHidden(true)
    }
    .overlay(alignment: .bottom) {
      Rectangle().fill(Color.primary.opacity(0.08)).frame(height: .ds.stroke.hairline)
    }
  }

  private func retry(_ provider: EmojiSearchProvider) {
    guard eligibleProviders.contains(provider),
      let source = searchModels.first(where: { $0.provider == provider })
    else { return }
    let input = query
    let language = locale.identifier
    let route = route
    Task {
      guard query == input, locale.identifier == language else { return }
      await source.model.retry(query: input, localeIdentifier: language, route: route)
    }
  }

  private func updateQuery(_ value: String) {
    let value = EmojiSearchQuery.limited(value)
    guard query != value else { return }
    showingSelectionPrivacy = false
    PickerPerformance.mark("Edit")
    // A rapid edit and Undo can coalesce into the same visible string. A new
    // task must replace the requests cancelled by the intervening edit.
    searchRevision &+= 1
    let clearing = value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    cancelSearches(clear: clearing)
    if clearing {
      searchStore.clearQuery()
      onClearQuery?()
    }
    route = EmojiSearchRoute(enabled: enabledSearchProviders, query: value)
    query = value
    jumpToProvider = nil
    gridNavigationActive = false
    navigation.update(for: currentContent, newQuery: true, navigating: false)
    PickerPerformance.mark("LocalResults")
  }

  private func handleSearchKey(_ event: NSEvent, editor: NSTextView) -> Bool {
    guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
      !editor.hasMarkedText()
    else {
      gridNavigationActive = false
      return false
    }
    switch Int(event.keyCode) {
    case kVK_DownArrow:
      if gridNavigationActive { return moveSelection(.down) }
      guard editor.selectedRange().length == 0,
        editor.selectedRange().location == editor.string.utf16.count,
        !currentLayout.items.isEmpty
      else { return false }
      gridNavigationActive = true
      navigation.resetSelection(in: currentLayout)
      announceSelection(in: currentLayout)
      return true
    case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow:
      guard gridNavigationActive else { return false }
      let direction: MojiMojiNavigationDirection
      switch Int(event.keyCode) {
      case kVK_UpArrow: direction = .up
      case kVK_LeftArrow: direction = layoutDirection == .rightToLeft ? .right : .left
      default: direction = layoutDirection == .rightToLeft ? .left : .right
      }
      return moveSelection(direction)
    case kVK_Space where gridNavigationActive:
      _ = requestVariants()
      return true
    case kVK_Return, kVK_ANSI_KeypadEnter:
      submit()
      return true
    case kVK_Escape:
      _ = escape()
      return true
    default:
      return false
    }
  }

  private func submit() {
    guard !isComposing else { return }
    guard let selection = navigation.resolvedSelection(in: currentLayout) else { return }

    PickerPerformance.mark("Submit")
    onSubmit(selection)
  }

  private var currentContent: MojiMojiContent { content(for: providerResults) }

  private func content(for providerResults: [EmojiSearchProviderResult]) -> MojiMojiContent {
    let catalog = EmojiBrowserCatalog.shared
    let key = MojiMojiContent.Cache.Key(
      query: query, page: categoryPage,
      indexRevision: searchStore.revision, preparing: searchStore.isPreparing,
      catalogRevision: catalog.revision, libraryRevision: usageStore.revision,
      localeIdentifier: locale.identifier, providers: eligibleProviders, responses: providerResults,
      canDownload: EmojiMultilingualModelFeedback.canDownload(multilingualModel?.state),
      canCancel: canCancelMultilingualModel,
      grouped: groupSearchResultsByProvider)
    return contentCache.snapshot(for: key) {
      MojiMojiContent(
        query: query, searchStore: searchStore, usageStore: usageStore, catalog: catalog,
        page: categoryPage, allowsRichContent: allowsRichContent, defaultSkinTone: defaultSkinTone,
        enabledSearchProviders: eligibleProviders,
        protectsSelectedText: prefilled && !configuredCloudProviders.isEmpty,
        groupSearchResultsByProvider: groupSearchResultsByProvider,
        providerResults: key.responses,
        canDownloadMultilingualModel: key.canDownload, canCancelMultilingualModel: key.canCancel)
    }
  }

  private var canCancelMultilingualModel: Bool {
    switch multilingualModel?.state {
    case .downloading?, .installing?: true
    default: false
    }
  }

  private var providerResults: [EmojiSearchProviderResult] {
    guard !query.isEmpty else { return [] }
    let active = eligibleProviders
    return searchModels.compactMap { source in
      guard active.contains(source.provider) else { return nil }
      let result = source.model.result(
        for: query, localeIdentifier: locale.identifier, provider: source.provider)
      guard source.provider == .multilingual else { return result }
      return EmojiMultilingualModelFeedback.result(result, state: multilingualModel?.state)
    }
  }

  private func refreshMultilingualModel(
    previous: EmojiMultilingualModelStore.State?, current: EmojiMultilingualModelStore.State?
  ) {
    guard eligibleProviders.contains(.multilingual),
      EmojiSearchQuery.normalized(query)?.isEmpty == false,
      let source = searchModels.first(where: { $0.provider == .multilingual })
    else { return }
    let query = query
    let localeIdentifier = locale.identifier
    let result = source.model.result(
      for: query, localeIdentifier: localeIdentifier, provider: .multilingual)
    guard
      EmojiMultilingualModelFeedback.shouldRefresh(
        previous: previous, current: current, result: result)
    else { return }
    multilingualRefresh?.cancel()
    multilingualRefresh = Task { @MainActor in
      guard !Task.isCancelled, self.query == query, locale.identifier == localeIdentifier,
        eligibleProviders.contains(.multilingual), multilingualModel?.state == .ready
      else { return }
      await source.model.request(query: query, localeIdentifier: localeIdentifier, route: route)
    }
  }

  private func cancelSearches(clear: Bool = false) {
    multilingualRefresh?.cancel()
    multilingualRefresh = nil
    for source in searchModels {
      if clear { source.model.clear() } else { source.model.cancel() }
    }
  }

  private struct SearchInput: Hashable {
    let query: String
    let localeIdentifier: String
    let providers: Set<EmojiSearchProvider>
    let searchRevision: Int
  }

  private var currentLayout: MojiMojiNavigationLayout {
    currentContent.navigationLayout
  }

  private var isComposing: Bool {
    (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
  }

  private func escape() -> KeyPress.Result {
    guard !isComposing else { return .ignored }
    if showingSelectionPrivacy {
      showingSelectionPrivacy = false
    } else if query.isEmpty {
      onClose()
    } else {
      updateQuery("")
      isGridFocused = false
      gridNavigationActive = false
      presentation?.restoreSearchFocus()
    }
    return .handled
  }

  private func requestVariants() -> KeyPress.Result {
    guard let item = currentLayout.items.first(where: { $0.id == navigation.selectedItemID }),
      EmojiBrowserCatalog.shared.hasVariants(for: item.selection)
    else { return .handled }
    variantRequestID = item.id
    return .handled
  }

  private func handleGridArrow(_ press: KeyPress) -> KeyPress.Result {
    guard Self.handlesArrowModifiers(press.modifiers), !isComposing else { return .ignored }
    let direction: MojiMojiNavigationDirection
    switch press.key {
    case .leftArrow: direction = layoutDirection == .rightToLeft ? .right : .left
    case .rightArrow: direction = layoutDirection == .rightToLeft ? .left : .right
    case .upArrow: direction = .up
    case .downArrow: direction = .down
    default: return .ignored
    }
    return moveSelection(direction) ? .handled : .ignored
  }

  nonisolated static func handlesArrowModifiers(_ modifiers: SwiftUI.EventModifiers) -> Bool {
    modifiers.isDisjoint(with: [.shift, .control, .option, .command])
  }

  private func moveSelection(_ direction: MojiMojiNavigationDirection) -> Bool {
    let layout = currentLayout

    guard !layout.items.isEmpty else {
      return false
    }

    if navigation.move(direction, in: layout) {
      announceSelection(in: layout)
    }
    return true
  }

  private func announceSelection(in layout: MojiMojiNavigationLayout) {
    guard
      let selectedItemID = navigation.selectedItemID,
      let item = layout.items.first(where: { $0.id == selectedItemID })
    else {
      return
    }

    NSAccessibility.post(
      element: NSApplication.shared,
      notification: .announcementRequested,
      userInfo: [
        .announcement: item.accessibilityLabel,
        .priority: NSAccessibilityPriorityLevel.medium.rawValue
      ]
    )
  }
}

#Preview {
  VStack {
    Spacer()
      .frame(height: .ds.spacing.xs)
    MojiMojiView(
      contentWidth: EmojiPickerMetrics.contentWidth,
      searchStore: EmojiSearchStore(),
      usageStore: EmojiUsageStore(),
      onSubmit: { _ in },
      onSelectEmoji: { _ in },
      onCreateGenmoji: { _ in },
      onClose: {}
    )
    .frame(width: EmojiPickerMetrics.contentWidth, height: EmojiPickerMetrics.expandedHeight)
  }
}
