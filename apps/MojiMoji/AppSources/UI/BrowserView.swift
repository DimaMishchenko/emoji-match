import AppKit
import DesignSystem
import ObjectiveC
import SwiftUI

struct BrowserView: View {
  static let preferredHeight = EmojiPickerMetrics.browserHeight
  private static let cloudHeadingHeight: CGFloat = 16

  let contentWidth: CGFloat
  let horizontalContentInset: CGFloat
  let searchStore: EmojiSearchStore
  let usageStore: EmojiUsageStore
  let searchQuery: String
  let selectedItemID: String?
  let expandedProviders: Set<EmojiSearchProvider>
  let onToggleExpansion: (EmojiSearchProvider) -> Void
  let followsSelection: Bool
  let onSelectItemID: (String) -> Void
  let onSelectEmoji: (EmojiSelection) -> Void
  let onCopySelection: ((EmojiSelection) -> Void)?
  let content: MojiMojiContent
  let onOpenSearchSettings: ((EmojiSearchProvider?) -> Void)?
  let multilingualModel: EmojiMultilingualModelStore?
  let onRetry: (EmojiSearchProvider) -> Void
  @Binding var jumpToProvider: EmojiSearchProvider?
  @Binding var categoryPage: Int
  @Binding var variantRequestID: String?

  private let catalog = EmojiBrowserCatalog.shared
  @Environment(\.mojiMojiPresentation) private var presentation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var visibleSectionIDs: [String] = []
  @State private var activeCategoryID: String?
  @State private var scrollPosition = ScrollPosition()
  @State private var scrolledAwayFromTop = false
  @State private var manuallyScrolled = false

  init(
    contentWidth: CGFloat = EmojiPickerMetrics.contentWidth,
    horizontalContentInset: CGFloat = .ds.spacing.xs,
    searchStore: EmojiSearchStore,
    usageStore: EmojiUsageStore,
    searchQuery: String,
    selectedItemID: String? = nil,
    expandedProviders: Set<EmojiSearchProvider>,
    onToggleExpansion: @escaping (EmojiSearchProvider) -> Void,
    followsSelection: Bool,
    onSelectItemID: @escaping (String) -> Void,
    onSelectEmoji: @escaping (EmojiSelection) -> Void,
    onCopySelection: ((EmojiSelection) -> Void)? = nil,
    content: MojiMojiContent,
    onOpenSearchSettings: ((EmojiSearchProvider?) -> Void)?,
    multilingualModel: EmojiMultilingualModelStore?,
    onRetry: @escaping (EmojiSearchProvider) -> Void,
    jumpToProvider: Binding<EmojiSearchProvider?>,
    categoryPage: Binding<Int> = .constant(0),
    variantRequestID: Binding<String?> = .constant(nil)
  ) {
    self.contentWidth = contentWidth
    self.horizontalContentInset = horizontalContentInset
    self.searchStore = searchStore
    self.usageStore = usageStore
    self.searchQuery = searchQuery
    self.selectedItemID = selectedItemID
    self.expandedProviders = expandedProviders
    self.onToggleExpansion = onToggleExpansion
    self.followsSelection = followsSelection
    self.onSelectItemID = onSelectItemID
    self.onSelectEmoji = onSelectEmoji
    self.onCopySelection = onCopySelection
    self.onRetry = onRetry
    self._jumpToProvider = jumpToProvider
    self._categoryPage = categoryPage
    self._variantRequestID = variantRequestID
    self.content = content
    self.onOpenSearchSettings = onOpenSearchSettings
    self.multilingualModel = multilingualModel
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView(.vertical, showsIndicators: false) {
        LazyVStack(alignment: .leading, spacing: EmojiPickerMetrics.sectionSpacing) {
          if let error = catalog.loadError ?? (isSearching ? searchStore.loadError : nil) {
            HStack(spacing: .ds.spacing.xs) {
              Text(String(localized: "Emoji unavailable"))
                .help(error)
                .accessibilityHint(error)
              Button(String(localized: "Retry")) {
                if catalog.loadError != nil { catalog.reload() }
                if searchStore.loadError != nil { searchStore.reload() }
              }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, .ds.spacing.sm)
          }
          ForEach(content.sections) { section in
            sectionView(section).id(section.id)
          }
          if isSearching && content.navigationLayout.items.isEmpty && searchStore.loadError == nil
            && catalog.loadError == nil
            && !content.sections.contains(where: { $0.status != nil || $0.isLoading })
          {
            Text(String(localized: .pickerNoResults))
              .font(.ds.caption.weight(.semibold))
              .foregroundStyle(Color.ds.textSecondary)
              .frame(
                maxWidth: .infinity, minHeight: EmojiPickerMetrics.scrollHeight - .ds.spacing.lg)
          }
        }
        .scrollTargetLayout()
        .padding(.horizontal, horizontalContentInset)
        .padding(.bottom, .ds.spacing.xs)
      }
      .contentMargins(
        .top,
        isSearching ? EmojiPickerMetrics.searchResultsTopInset : EmojiPickerMetrics.browseTopInset,
        for: .scrollContent
      )
      .scrollPosition($scrollPosition)
      .onScrollGeometryChange(for: Bool.self) { geometry in
        geometry.contentOffset.y + geometry.contentInsets.top > 0.5
      } action: { _, scrolled in
        scrolledAwayFromTop = scrolled
      }
      .onScrollPhaseChange { _, phase in
        if phase == .interacting {
          activeCategoryID = nil
          manuallyScrolled = true
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        categoryBar(proxy: proxy)
          .padding(.horizontal, categoryPage == 1 ? 12 : 8)
          .frame(width: contentWidth, height: EmojiPickerMetrics.categoryBarHeight)
          .background(.ultraThinMaterial)
      }
      .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.01) {
        visibleSectionIDs = $0
      }
      .onChange(of: categoryPage) { oldPage, newPage in
        let section = newPage > oldPage ? content.categories.first : content.categories.last
        selectCategory(section, proxy: proxy)
      }
      .onChange(of: searchQuery) { _, newQuery in
        manuallyScrolled = false
        guard scrolledAwayFromTop, !newQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        scrollPosition.scrollTo(edge: .top)
      }
      .onChange(of: jumpToProvider) { _, provider in
        guard let provider else { return }
        jumpToProvider = nil
        manuallyScrolled = false
        guard let section = content.sections.first(where: { $0.provider == provider }) else {
          return
        }
        withAnimation(reduceMotion ? nil : .snappy(duration: .ds.motion.quick)) {
          proxy.scrollTo(section.id, anchor: .top)
        }
      }
      .onChange(of: scrollTarget) { previous, target in
        guard let target else { return }
        if previous?.item == target.item {
          if !manuallyScrolled { reveal(target.row, using: proxy) }
          return
        }
        manuallyScrolled = false
        withAnimation(reduceMotion ? nil : .snappy(duration: .ds.motion.quick)) {
          reveal(target.row, using: proxy)
        }
      }
    }
    .frame(width: contentWidth, height: Self.preferredHeight)
  }

  private func reveal(_ row: MojiMojiNavigationLayout.RowID, using proxy: ScrollViewProxy) {
    if content.sections.first(where: { $0.id == row.section })?.provider?.isOnline == true {
      proxy.scrollTo(row.section)
    } else {
      proxy.scrollTo(row)
    }
  }

  private struct ScrollTarget: Equatable {
    let item: String
    let row: MojiMojiNavigationLayout.RowID
    let rowsAboveSection: Int
  }

  private var scrollTarget: ScrollTarget? {
    guard followsSelection, let selectedItemID,
      let row = MojiMojiNavigationLayout.rowID(containing: selectedItemID, in: content.sections)
    else { return nil }
    let preceding = content.sections.prefix { $0.id != row.section }
    let rowsAbove = preceding.reduce(0) { $0 + $1.visibleRowCount(expanding: expandedProviders) }
    return ScrollTarget(item: selectedItemID, row: row, rowsAboveSection: rowsAbove)
  }

  private var isSearching: Bool {
    !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func sectionView(_ section: MojiMojiContent.Section) -> some View {
    VStack(alignment: .leading, spacing: .ds.spacing.xs) {
      let items = section.items
      let cloud = section.provider.flatMap { $0.isOnline ? $0 : nil }
      let setup = onOpenSearchSettings == nil ? nil : section.issue?.setupAction
      if !section.title.isEmpty {
        HStack(spacing: .ds.spacing.xxs) {
          if let source = section.provider {
            let help = source.isOnline ? source.disclosure : source.title
            Text(source.sourceName)
              .accessibilityHint(help)
              .help(help)
              .accessibilityAddTraits(.isHeader)
          } else {
            Text(section.title).accessibilityAddTraits(.isHeader)
          }
          Spacer()
          if section.showsNoResults {
            Text(String(localized: .pickerNoResults)).fontWeight(.regular)
          } else if let cloud, items.count > EmojiPickerMetrics.columnCount {
            disclosureButton(for: cloud)
          } else if let cloud, let setup, let onOpenSearchSettings {
            Button(setup) { onOpenSearchSettings(cloud) }
              .controlSize(.small)
              .foregroundStyle(Color.ds.textPrimary)
              .accessibilityLabel(cloud.sourceName + " " + setup)
              .help(section.status ?? cloud.disclosure)
          } else if section.downloadsModel, let multilingualModel {
            MultilingualDownloadButton(model: multilingualModel)
              .controlSize(.small)
              .foregroundStyle(Color.ds.textPrimary)
          }
        }
        .font(.ds.caption.weight(.semibold))
        .foregroundStyle(Color.ds.textSecondary)
        .frame(height: cloud == nil ? nil : Self.cloudHeadingHeight)
        .padding(
          .vertical,
          cloud != nil && (setup != nil || section.showsNoResults)
            ? (EmojiPickerMetrics.emojiCellSize + CGFloat.ds.spacing.xs) / 2 : 0
        )
        .padding(.horizontal, .ds.spacing.xs)
      }
      if section.isLoading {
        SearchSkeleton(pending: section.isPending)
          .accessibilityLabel(section.title.isEmpty ? "Searching" : "Searching " + section.title)
      } else if let status = section.message {
        if let cloud {
          if setup == nil {
            cloudFeedback(status, for: cloud, issue: section.issue)
          }
        } else if !section.downloadsModel || multilingualModel?.state != .notInstalled {
          feedback(status, for: section)
        }
      }
      if !items.isEmpty {
        let columns = EmojiPickerMetrics.columnCount
        let extraHeight = EmojiPickerMetrics.selectionSize.height - EmojiPickerMetrics.emojiCellSize
        LazyVStack(spacing: EmojiPickerMetrics.rowSpacing - extraHeight) {
          ForEach(0..<section.visibleRowCount(expanding: expandedProviders), id: \.self) { row in
            let first = row * columns
            let end = min(first + columns, items.endIndex)
            MojiMojiRow(
              items: items[first..<end], horizontalInset: horizontalContentInset,
              selectedItemID: selectedItemID, usageStore: usageStore, onSelect: onSelectEmoji,
              onCopy: onCopySelection, variantRequestID: $variantRequestID
            )
            .frame(width: contentWidth, height: EmojiPickerMetrics.selectionSize.height)
            .id(MojiMojiNavigationLayout.RowID(section: section.id, index: row))
          }
        }
        .padding(.horizontal, -horizontalContentInset)
        .padding(.vertical, -extraHeight / 2)
      }
    }
  }

  private func disclosureButton(for provider: EmojiSearchProvider) -> some View {
    let expanded = expandedProviders.contains(provider)
    let label =
      expanded
      ? "Show fewer \(provider.sourceName) results" : "Show more \(provider.sourceName) results"
    return Button {
      onToggleExpansion(provider)
      presentation?.restoreSearchFocus()
    } label: {
      Image(systemName: expanded ? "chevron.up" : "chevron.down")
        .font(.ds.body.weight(.semibold))
        .frame(width: EmojiPickerMetrics.emojiCellSize, height: EmojiPickerMetrics.actionSize)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
    .help(label)
  }

  private func cloudFeedback(
    _ message: String, for provider: EmojiSearchProvider, issue: EmojiSearchIssue?
  ) -> some View {
    HStack(spacing: .ds.spacing.sm) {
      Text(issue?.pickerSummary ?? message)
        .foregroundStyle(issue == nil ? Color.ds.textSecondary : Color.ds.textPrimary)
        .accessibilityLabel(message)
        .help(message)
      Spacer(minLength: 0)
      if let issue {
        switch issue.recovery {
        case .settings:
          if issue.kind == .planLimit, let usage = ChatGPTAuthorization.usageURL {
            Link("Manage usage", destination: usage)
          }
          if let onOpenSearchSettings {
            Button(issue.kind == .rejectedCredential ? "Manage Key…" : "Settings…") {
              onOpenSearchSettings(provider)
            }
            .accessibilityLabel(provider.sourceName + " settings")
          }
        case .retry, .wait:
          retryButton(for: provider, after: issue.retryAt)
        case .none:
          EmptyView()
        }
      }
    }
    .font(.ds.caption)
    .buttonStyle(.link)
    .controlSize(.small)
    .padding(.horizontal, .ds.spacing.xs)
    .frame(height: EmojiPickerMetrics.emojiCellSize)
  }

  private func feedback(_ message: String, for section: MojiMojiContent.Section) -> some View {
    HStack(spacing: .ds.spacing.xs) {
      Text(message).font(.ds.caption)
        .foregroundStyle(section.issue == nil ? Color.ds.textSecondary : Color.ds.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      if section.cancelsModel, let multilingualModel {
        Button("Cancel") {
          Task { await multilingualModel.cancel() }
          presentation?.restoreSearchFocus()
        }
        .accessibilityLabel("Cancel multilingual download")
      }
      if section.opensSettings, let onOpenSearchSettings {
        Button("Search Settings…") { onOpenSearchSettings(nil) }
      }
      if let provider = section.provider, let issue = section.issue,
        issue.recovery == .retry || issue.recovery == .wait
      {
        retryButton(for: provider, after: issue.retryAt)
      }
    }
    .buttonStyle(.bordered)
    .controlSize(.small)
    .padding(.horizontal, .ds.spacing.xs)
    .frame(maxWidth: .infinity, minHeight: EmojiPickerMetrics.emojiCellSize, alignment: .leading)
  }

  @ViewBuilder private func retryButton(
    for provider: EmojiSearchProvider, after deadline: Date?
  ) -> some View {
    let button = Button("Retry") { onRetry(provider) }
      .accessibilityLabel("Retry \(provider.title)")
    if let deadline {
      TimelineView(.periodic(from: .now, by: 1)) { context in
        HStack {
          if deadline > context.date {
            Text(deadline, style: .relative).font(.ds.caption).monospacedDigit()
          }
          button.disabled(deadline > context.date)
        }
      }
    } else {
      button
    }
  }

  @ViewBuilder private func categoryArtwork(_ symbol: String) -> some View {
    if let image = NativeCategoryArtwork.images[symbol] {
      Image(nsImage: image).renderingMode(.template)
    } else {
      Image(systemName: symbol).font(.system(size: EmojiPickerMetrics.categorySymbolSize))
    }
  }

  private func selectCategory(_ section: MojiMojiContent.Category?, proxy: ScrollViewProxy) {
    guard let section else { return }
    activeCategoryID = section.id
    onSelectItemID(section.firstItemID ?? "")
    Task { @MainActor in
      await Task.yield()
      withAnimation(reduceMotion ? nil : .snappy(duration: .ds.motion.quick)) {
        if section.firstItemID == nil {
          scrollPosition.scrollTo(edge: .top)
        } else {
          proxy.scrollTo(section.id, anchor: .top)
        }
      }
    }
  }

  private func categoryBar(proxy: ScrollViewProxy) -> some View {
    HStack(spacing: .zero) {
      if categoryPage == 1 {
        pageButton(forward: false)
      }
      ForEach(content.categories) { section in
        Button {
          selectCategory(section, proxy: proxy)
        } label: {
          Group {
            if let image = catalog.categoryImages[section.id] {
              Image(nsImage: image).renderingMode(.template)
            } else {
              categoryArtwork(section.symbolName)
            }
          }
          .foregroundStyle(Color.ds.textPrimary)
          .frame(
            width: EmojiPickerMetrics.categoryButtonSize,
            height: EmojiPickerMetrics.categoryButtonSize
          )
          .background {
            Circle()
              .fill(
                (activeCategoryID ?? visibleSectionIDs.first) == section.id
                  ? Color.ds.textPrimary.opacity(0.12) : .clear)
          }
          .frame(width: categoryPage == 1 ? 26 : nil)
          .frame(maxWidth: categoryPage == 0 ? .infinity : nil)
          .frame(height: EmojiPickerMetrics.categoryBarHeight)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .help(section.title)
      }
      if categoryPage == 0 && !catalog.symbolSections.isEmpty {
        pageButton(forward: true)
      }
      if categoryPage == 1 { Spacer(minLength: 0) }
    }
  }

  private func pageButton(forward: Bool) -> some View {
    Button {
      categoryPage = forward ? 1 : 0
    } label: {
      categoryArtwork(forward ? "chevron.right" : "chevron.left")
        .foregroundStyle(Color.ds.textPrimary)
        .frame(
          width: forward ? EmojiPickerMetrics.categoryChevronWidth : 22.5,
          height: EmojiPickerMetrics.categoryBarHeight
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(String(localized: forward ? "Forward" : "Back"))
    .help(String(localized: forward ? "Symbols" : "Emoji"))
  }
}

private extension MojiMojiContent.Section {
  func visibleRowCount(expanding providers: Set<EmojiSearchProvider>) -> Int {
    if let provider, provider.isOnline, !providers.contains(provider) { return 1 }
    guard !items.isEmpty else { return 1 }
    return 1 + (items.count - 1) / EmojiPickerMetrics.columnCount
  }
}

private extension EmojiSearchIssue {
  var setupAction: String? {
    switch kind {
    case .missingCredential: "Add Key…"
    case .signIn: "Sign In…"
    default: nil
    }
  }

  var pickerSummary: String {
    switch kind {
    case .missingCredential: "Add an API key"
    case .unreadableCredential: "Can’t read the saved API key"
    case .rejectedCredential: "API key rejected"
    case .signIn: "Sign in to ChatGPT"
    case .planPermission: "Allow ChatGPT plan usage"
    case .planLimit: "Usage limit reached"
    case .planRestricted: "Plan unavailable for this account"
    case .planConfiguration: "Check the ChatGPT model"
    case .connectionStorage: "Can’t access Keychain"
    case .rateLimited: "Rate limit reached"
    case .offline: "You’re offline"
    case .timedOut: "Search timed out"
    case .inputTooLong: "Shorten your search to try again."
    case .modelNotInstalled, .modelUnavailable: "Model unavailable"
    case .malformedResponse: "Invalid response"
    case .refusal: "Couldn’t answer. Try different words."
    case .unavailable: "Temporarily unavailable"
    }
  }
}

private struct SearchSkeleton: View {
  let pending: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Group {
      if pending || reduceMotion {
        cells
      } else {
        cells.phaseAnimator([false, true]) { row, faded in
          row.opacity(faded ? 0.58 : 1)
        } animation: { _ in
          .easeInOut(duration: 0.85)
        }
      }
    }
    .accessibilityElement(children: .ignore)
    .allowsHitTesting(false)
  }

  private var cells: some View {
    HStack(spacing: 0) {
      ForEach(0..<EmojiPickerMetrics.columnCount, id: \.self) { _ in
        Circle()
          .fill(.primary.opacity(0.16))
          .frame(width: EmojiPickerMetrics.emojiFontSize, height: EmojiPickerMetrics.emojiFontSize)
          .frame(maxWidth: .infinity)
      }
    }
    .frame(height: EmojiPickerMetrics.emojiCellSize)
  }
}

private enum NativeCategoryArtwork {
  static let images: [String: NSImage] = {
    guard NativePickerSupport.enabled else { return [:] }
    let symbols = [
      ("clock", "clock", "Recents"),
      ("face.smiling", "emoji.face.grinning", "People"),
      ("dog", "emoji.dog.face", "Nature"),
      ("fork.knife", "emoji.apple", "FoodAndDrink"),
      ("soccerball", "emoji.soccer.ball", "Activity"),
      ("car", "emoji.automobile", "TravelAndPlaces"),
      ("lightbulb", "lightbulb", "Objects"),
      ("heart", "emoji.heart", "Symbols"),
      ("flag", "flag", "Flags"),
      ("face.smiling.inverse", "sticker", "Custom")
    ]
    let selector = NSSelectorFromString("imageWithPrivateSystemSymbolName:")
    let method = class_getClassMethod(NSImage.self, selector)
    let supported =
      method.flatMap(method_getTypeEncoding).map { String(cString: $0) }
      == "@24@0:8@16"
    return Dictionary(
      uniqueKeysWithValues: symbols.compactMap { key, symbol, asset in
        if supported,
          let image = NSImage.perform(selector, with: symbol)?.takeUnretainedValue() as? NSImage
        {
          return (key, image)
        }
        return NSImage(named: "NativeCategory" + asset).map { (key, $0) }
      })
  }()
}
