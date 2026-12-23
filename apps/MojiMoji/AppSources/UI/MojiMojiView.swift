import AppKit
import Carbon.HIToolbox
import DesignSystem
import SwiftUI

struct MojiMojiView: View {
  let contentWidth: CGFloat
  let settings: AppSettings
  let searchStore: EmojiSearchStore
  let usageStore: EmojiUsageStore
  let onSubmit: (EmojiSelection) -> Void
  let onSelectEmoji: (EmojiSelection) -> Void
  let onCreateGenmoji: (String) -> Void
  let creation: NativeGenmoji.Availability
  let defaultSkinTone: DefaultSkinTone
  let allowsRichContent: Bool
  let onClose: () -> Void
  let onCopySelection: ((EmojiSelection) -> Void)?
  let onOpenSettings: (MojiMojiSettingsView.Page, EmojiSearchSettingsDestination?) -> Void
  let onClearQuery: (() -> Void)?
  let prefilled: Bool

  @State private var query = ""
  @FocusState private var isGridFocused: Bool
  @Environment(\.layoutDirection) private var layoutDirection
  @Environment(\.mojiMojiPresentation) private var presentation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale
  let enabledSearchProviders: Set<EmojiSearchProvider>
  @State private var searchModels: [EmojiSearchProviderModel]
  @State private var route: EmojiSearchRoute
  @State private var showsIntelligenceSetup = false
  @State private var recommendation: PickerRecommendation?
  @State private var retriedResources = false
  private var eligibleProviders: Set<EmojiSearchProvider> {
    var providers = route.providers
    for source in searchModels where source.model.invalidated { providers.remove(source.provider) }
    if !settings.multilingualSearchEnabled && !settings.awaitsMultilingualValidation {
      providers.remove(.multilingual)
    }
    return providers
  }
  @State private var searchRevision = 0
  @State private var gridNavigationActive = false
  @State private var categoryPage = 0
  @State private var variantRequestID: String?
  @State private var navigation = MojiMojiNavigationState()
  @State private var contentCache = MojiMojiContent.Cache()

  init(
    contentWidth: CGFloat,
    settings: AppSettings,
    searchStore: EmojiSearchStore,
    usageStore: EmojiUsageStore,
    onSubmit: @escaping (EmojiSelection) -> Void,
    onSelectEmoji: @escaping (EmojiSelection) -> Void,
    onCreateGenmoji: @escaping (String) -> Void,
    onClose: @escaping () -> Void,
    initialQuery: String = "",
    allowsRichContent: Bool = true,
    defaultSkinTone: DefaultSkinTone = .yellow,
    onCopySelection: ((EmojiSelection) -> Void)? = nil,
    searchModels: [EmojiSearchProviderModel] = [],
    onClearQuery: (() -> Void)? = nil,
    onOpenSettings: @escaping (MojiMojiSettingsView.Page, EmojiSearchSettingsDestination?) -> Void
  ) {
    let initialQuery = EmojiSearchQuery.limited(initialQuery)
    self.settings = settings
    self.creation = allowsRichContent ? NativeGenmoji.availability : .unavailable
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
    self.enabledSearchProviders = settings.searchProviders(prefilled: prefilled)
    self._searchModels = State(initialValue: searchModels)
    self.onOpenSettings = onOpenSettings
    self._route = State(
      initialValue: EmojiSearchRoute(
        enabled: enabledSearchProviders, query: initialQuery))
  }

  var body: some View {
    let results = providerResults
    let content = content(for: results)
    let hasMatches = content.sections.contains { !$0.items.isEmpty }
    let feedback = PickerSearchFeedback(
      results: results, hasMatches: hasMatches, preparing: searchStore.isPreparing,
      prefilled: prefilled)
    let canOffer =
      feedback.canRecommend && !needsReload && !showsIntelligenceSetup
      && usageStore.failedDeletion == nil && !query.isEmpty

    ZStack(alignment: .top) {
      BrowserView(
        contentWidth: contentWidth,
        horizontalContentInset: EmojiPickerMetrics.gridHorizontalInset,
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
        footer: PickerFooter(
          hints: hints(for: feedback, hasMatches: hasMatches),
          onAction: perform, onDismiss: dismiss
        ),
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

      topBar
    }
    .frame(
      width: contentWidth,
      height: EmojiPickerMetrics.expandedHeight,
      alignment: .top
    )
    .onChange(of: needsReload, initial: true) { _, failed in
      guard failed, !retriedResources else { return }
      retriedResources = true
      reloadResources()
    }
    .task(id: canOffer ? searchRevision : nil) {
      recommendation = nil
      if canOffer { await offerRecommendation() }
    }
    .onChange(of: results) { _, answers in
      for answer in answers
      where answer.provider.isOnline && !answer.isPending && !answer.isLoading
        && answer.issue == nil
      {
        settings.pickerHints.clearRepairs(for: answer.provider)
      }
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
          if eligible.contains(source.provider) {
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
    .onDisappear {
      cancelSearches(clear: true)
      contentCache.clear()
      usageStore.failedDeletion = nil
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

  private var topBar: some View {
    HStack(spacing: EmojiPickerMetrics.headerControlSpacing) {
      NativeEmojiSearchField(
        text: Binding(get: { query }, set: updateQuery),
        onFocusSearch: { gridNavigationActive = false }, onKeyDown: handleSearchKey
      )
      .controlSize(.large)
      .frame(maxWidth: .infinity)
      .frame(height: EmojiPickerMetrics.searchHeight)
      .glassEffect(.regular.tint(.black.opacity(0.075)), in: Capsule())
      if creation != .unavailable {
        Button {
          if creation == .needsAppleIntelligence {
            showsIntelligenceSetup = true
            presentation?.restoreSearchFocus()
          } else {
            onCreateGenmoji(query.trimmingCharacters(in: .whitespacesAndNewlines))
          }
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

  private var needsReload: Bool {
    EmojiBrowserCatalog.shared.loadError != nil
      || (!query.isEmpty && searchStore.loadError != nil)
  }

  private func reloadResources() {
    let catalog = EmojiBrowserCatalog.shared
    if catalog.loadError != nil { catalog.reload() }
    if searchStore.loadError != nil { searchStore.reload() }
  }

  private func hints(for feedback: PickerSearchFeedback, hasMatches: Bool) -> [PickerHint] {
    if usageStore.failedDeletion != nil { return [.retryDeletion] }
    if showsIntelligenceSetup { return [.genmoji] }
    if needsReload && retriedResources && !hasMatches && !searchStore.isPreparing {
      return [.reload]
    }
    let repairs = feedback.repairs.filter { settings.pickerHints.isVisible($0) }
    if !repairs.isEmpty { return PickerHint.connectionHints(repairs) }
    if feedback.canRecommend, let recommendation { return [.recommendation(recommendation)] }
    return []
  }

  private func offerRecommendation() async {
    guard !query.isEmpty, !isComposing,
      query.lazy.filter(\.isLetter).prefix(3).count == 3,
      let tip = settings.pickerHints.recommendation(
        cloud: settings.canRecommendCloud,
        multilingual: settings.canRecommendMultilingual)
    else { return }
    do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
    if tip == .multilingual {
      guard await PickerRecommendation.isMultilingualQuery(query) else { return }
    }
    guard !Task.isCancelled, !isComposing else { return }
    recommendation = tip
    settings.pickerHints.didPresentRecommendation()
  }

  private func dismiss(_ hint: PickerHint) {
    switch hint {
    case .recommendation(let tip):
      settings.pickerHints.snoozeRecommendation(tip)
      recommendation = nil
    case .reviewConnections(let repairs):
      settings.pickerHints.snooze(repairs)
    case .repair(let repair):
      settings.pickerHints.snooze([repair])
    case .genmoji:
      showsIntelligenceSetup = false
    case .retryDeletion:
      usageStore.failedDeletion = nil
    case .reload: break
    }
    presentation?.restoreSearchFocus()
  }

  private func perform(_ hint: PickerHint) {
    switch hint {
    case .recommendation(let tip):
      settings.pickerHints.snoozeRecommendation(tip)
      onOpenSettings(.search, tip == .cloud ? .cloud : .multilingual)
    case .reviewConnections(let repairs):
      onOpenSettings(.search, .repairs(repairs))
    case .repair(let repair):
      if repair.action == .retry {
        retry(repair.provider)
        presentation?.restoreSearchFocus()
      } else {
        onOpenSettings(.search, .repairs([repair]))
      }
    case .genmoji:
      onClose()
      NativeGenmoji.openIntelligenceSettings()
    case .retryDeletion:
      usageStore.retryDeletion()
      presentation?.restoreSearchFocus()
    case .reload:
      reloadResources()
      presentation?.restoreSearchFocus()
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
    showsIntelligenceSetup = false
    recommendation = nil
    usageStore.failedDeletion = nil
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
      localeIdentifier: locale.identifier, providers: eligibleProviders, responses: providerResults)
    return contentCache.snapshot(for: key) {
      MojiMojiContent(
        query: query, searchStore: searchStore, usageStore: usageStore, catalog: catalog,
        page: categoryPage, allowsRichContent: allowsRichContent, defaultSkinTone: defaultSkinTone,
        enabledSearchProviders: eligibleProviders,
        providerResults: key.responses)
    }
  }

  private var providerResults: [EmojiSearchProviderResult] {
    guard !query.isEmpty else { return [] }
    let active = eligibleProviders
    return searchModels.compactMap { source in
      guard active.contains(source.provider) else { return nil }
      return source.model.result(
        for: query, localeIdentifier: locale.identifier, provider: source.provider)
    }
  }

  private func cancelSearches(clear: Bool = false) {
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
    if query.isEmpty {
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
      settings: AppSettings(),
      searchStore: EmojiSearchStore(),
      usageStore: EmojiUsageStore(),
      onSubmit: { _ in },
      onSelectEmoji: { _ in },
      onCreateGenmoji: { _ in },
      onClose: {},
      onOpenSettings: { _, _ in }
    )
    .frame(width: EmojiPickerMetrics.contentWidth, height: EmojiPickerMetrics.expandedHeight)
  }
}
