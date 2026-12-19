import AppKit
import Carbon.HIToolbox
import DesignSystem
import SwiftUI

struct EmojiMatchView: View {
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
  let onOpenSearchSettings: (() -> Void)?
  let onClearQuery: (() -> Void)?
  let prefilled: Bool
  let multilingualModel: EmojiMultilingualModelStore?
  @State private var multilingualRefresh: Task<Void, Never>?

  @State private var query = ""
  @FocusState private var isGridFocused: Bool
  @Environment(\.layoutDirection) private var layoutDirection
  @Environment(\.emojiMatchPresentation) private var presentation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale
  let enabledSearchProviders: Set<EmojiSearchProvider>
  let groupSearchResultsByProvider: Bool
  @State private var searchModels: [EmojiSearchProviderModel]
  @State private var route: EmojiSemanticLanguageRouter.Route
  private var eligibleProviders: Set<EmojiSearchProvider> { route.providers }
  @State private var showsSearchDetails = false
  @State private var searchRevision = 0
  @State private var gridNavigationActive = false
  @State private var categoryPage = 0
  @State private var variantRequestID: String?
  @State private var navigation = EmojiMatchNavigationState()
  @State private var contentCache = EmojiMatchContent.Cache()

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
    groupSearchResultsByProvider: Bool = false,
    searchModels: [EmojiSearchProviderModel] = [],
    multilingualModel: EmojiMultilingualModelStore? = nil,
    onClearQuery: (() -> Void)? = nil,
    onOpenSearchSettings: (() -> Void)? = nil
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
    self.groupSearchResultsByProvider = groupSearchResultsByProvider
    self._searchModels = State(initialValue: searchModels)
    self.onOpenSearchSettings = onOpenSearchSettings
    self.multilingualModel = multilingualModel
    self._route = State(
      initialValue: EmojiSemanticLanguageRouter.Route(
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
        selectedItemID: gridNavigationActive
          || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          ? navigation.selectedItemID ?? content.navigationLayout.items.first?.id : nil,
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
        onDownloadMultilingualModel: multilingualModel.map { model in { model.startDownload() } },
        onCancelMultilingualModel: multilingualModel.map { model in
          { Task { await model.cancel() } }
        },
        multilingualDownloadDescription: multilingualModel?.downloadSummary,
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
      if focused { gridNavigationActive = true }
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
      let initial = route
      let resolved: EmojiSemanticLanguageRouter.Route
      if initial.needsDetection {
        resolved = await initial.resolved()
        guard !Task.isCancelled, self.query == query, locale.identifier == localeIdentifier
        else { return }
        route = resolved
      } else {
        resolved = initial
      }
      let hasLocalResults = content.sections.contains { !$0.items.isEmpty }
      await withTaskGroup(of: Void.self) { group in
        for source in searchModels {
          let model = source.model
          let missing =
            source.provider == .multilingual
            && (multilingualModel?.confirmedAbsent ?? true)
          if resolved.providers.contains(source.provider) && source.provider != .lexical && !missing
          {
            group.addTask { @MainActor in
              guard !Task.isCancelled, self.query == query, locale.identifier == localeIdentifier
              else { return }
              await model.request(
                query: query, localeIdentifier: localeIdentifier, route: resolved,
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

  private func topBar(_ providerResults: [EmojiSearchProviderResult]) -> some View {
    let searchFailures = providerResults.filter { $0.issue?.kind != .modelNotInstalled }
      .compactMap { result in
        result.failure.map { "\(result.provider.title): \($0)" }
      }
    return HStack(spacing: EmojiPickerMetrics.headerControlSpacing) {
      NativeEmojiSearchField(
        text: Binding(get: { query }, set: updateQuery),
        onFocusSearch: { gridNavigationActive = false }, onKeyDown: handleSearchKey
      )
      .controlSize(.large)
      .frame(maxWidth: .infinity)
      .frame(height: EmojiPickerMetrics.searchHeight)
      .glassEffect(.regular.tint(.black.opacity(0.075)), in: Capsule())
      if prefilled {
        let shared = enabledSearchProviders.contains(.luna)
        let message =
          shared
          ? "Prefilled search. Luna can send selected text and edits to OpenAI."
          : "Prefilled search. Selected text and edits stay on this Mac for this picker."
        Image(systemName: shared ? "cloud" : "lock.shield")
          .foregroundStyle(Color.ds.textSecondary)
          .accessibilityLabel(message)
          .help(message)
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
      if providerResults.contains(where: \.isLoading) {
        ProgressView().controlSize(.mini).accessibilityLabel("Searching for emoji")
      }
      if !searchFailures.isEmpty {
        let failure = searchFailures.joined(separator: "\n")
        Button {
          showsSearchDetails.toggle()
        } label: {
          Image(systemName: "exclamationmark.circle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Search details")
        .accessibilityLabel("Search details: " + failure)
        .popover(isPresented: $showsSearchDetails) {
          VStack(alignment: .leading, spacing: .ds.spacing.sm) {
            Text(failure).font(.ds.caption)
            if providerResults.contains(where: {
              $0.issue?.recovery == .retry || $0.issue?.recovery == .wait
            }) {
              TimelineView(.periodic(from: .now, by: 1)) { context in
                let deadline = providerResults.compactMap { $0.issue?.retryAt }.max()
                VStack(alignment: .leading, spacing: .ds.spacing.xs) {
                  if let deadline, deadline > context.date {
                    Text(deadline, style: .relative).font(.ds.caption).foregroundStyle(.secondary)
                  }
                  Button("Try Again") {
                    showsSearchDetails = false
                    searchRevision &+= 1
                  }
                  .disabled(deadline.map { $0 > context.date } ?? false)
                }
              }
            }
            if let onOpenSearchSettings {
              Button("Search Settings…") {
                showsSearchDetails = false
                onOpenSearchSettings()
              }
            }
          }
          .padding(.ds.spacing.md)
          .frame(maxWidth: 300)
        }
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
        .accessibilityLabel(String(localized: .emGenmojiButtonLabel))
        .help(String(localized: .emGenmojiButtonLabel))
        .background(Color.primary.opacity(0.15), in: Circle())
      }
    }
    .padding(.leading, showsHeaderClose ? EmojiPickerMetrics.headerCloseInset : 0)
    .overlay(alignment: .leading) {
      EmojiMatchNativeCloseButton(presentation: presentation)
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

  private func updateQuery(_ value: String) {
    let value = EmojiSearchQuery.limited(value)
    guard query != value else { return }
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
    route = EmojiSemanticLanguageRouter.Route(enabled: enabledSearchProviders, query: value)
    query = value
    showsSearchDetails = false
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
      navigation.clampSelection(in: currentLayout)
      return true
    case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow:
      guard gridNavigationActive else { return false }
      let direction: EmojiMatchNavigationDirection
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
    cancelSearches()
    onSubmit(selection)
  }

  private var currentContent: EmojiMatchContent { content(for: providerResults) }

  private func content(for providerResults: [EmojiSearchProviderResult]) -> EmojiMatchContent {
    let catalog = EmojiBrowserCatalog.shared
    let key = EmojiMatchContent.Cache.Key(
      query: query, page: categoryPage,
      indexRevision: searchStore.revision, preparing: searchStore.isPreparing,
      catalogRevision: catalog.revision, libraryRevision: usageStore.revision,
      localeIdentifier: locale.identifier, providers: eligibleProviders, responses: providerResults,
      canDownload: EmojiMultilingualModelFeedback.canDownload(multilingualModel?.state),
      canCancel: canCancelMultilingualModel, detectingLanguage: route.needsDetection,
      grouped: groupSearchResultsByProvider)
    return contentCache.snapshot(for: key) {
      EmojiMatchContent(
        query: query, searchStore: searchStore, usageStore: usageStore, catalog: catalog,
        page: categoryPage, allowsRichContent: allowsRichContent, defaultSkinTone: defaultSkinTone,
        enabledSearchProviders: eligibleProviders,
        groupSearchResultsByProvider: groupSearchResultsByProvider,
        configuredSearchProviders: enabledSearchProviders,
        providerResults: key.responses,
        canDownloadMultilingualModel: key.canDownload, canCancelMultilingualModel: key.canCancel,
        detectingLanguage: key.detectingLanguage)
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

  private var currentLayout: EmojiMatchNavigationLayout {
    currentContent.navigationLayout
  }

  private var isComposing: Bool {
    (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
  }

  private func escape() -> KeyPress.Result {
    guard !isComposing else { return .ignored }
    if query.isEmpty {
      cancelSearches()
      onClose()
    } else {
      updateQuery("")
      isGridFocused = false
      gridNavigationActive = false
      NativeEmojiSearchField.focus(in: NSApp.keyWindow)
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
    let direction: EmojiMatchNavigationDirection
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

  private func moveSelection(_ direction: EmojiMatchNavigationDirection) -> Bool {
    let layout = currentLayout

    guard !layout.items.isEmpty else {
      return false
    }

    if navigation.selectedItemID == nil
      || !layout.items.contains(where: { $0.id == navigation.selectedItemID })
    {
      navigation.resetSelection(in: layout)
    }

    if navigation.move(direction, in: layout) {
      announceSelection(in: layout)
    }
    return true
  }

  private func announceSelection(in layout: EmojiMatchNavigationLayout) {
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
    EmojiMatchView(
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
