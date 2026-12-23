import AppKit
import DesignSystem
import ObjectiveC
import SwiftUI

struct BrowserView: View {
  static let preferredHeight = EmojiPickerMetrics.browserHeight
  private static let cloudHeadingHeight: CGFloat = 16

  let contentWidth: CGFloat
  let horizontalContentInset: CGFloat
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
  let footer: PickerFooter
  @Binding var categoryPage: Int
  @Binding var variantRequestID: String?

  private let catalog = EmojiBrowserCatalog.shared
  @Environment(\.mojiMojiPresentation) private var presentation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @State private var visibleSectionIDs: [String] = []
  @State private var activeCategoryID: String?
  @State private var scrollPosition = ScrollPosition()
  @State private var scrolledAwayFromTop = false
  @State private var manuallyScrolled = false

  init(
    contentWidth: CGFloat = EmojiPickerMetrics.contentWidth,
    horizontalContentInset: CGFloat = .ds.spacing.xs,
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
    footer: PickerFooter,
    categoryPage: Binding<Int> = .constant(0),
    variantRequestID: Binding<String?> = .constant(nil)
  ) {
    self.contentWidth = contentWidth
    self.horizontalContentInset = horizontalContentInset
    self.usageStore = usageStore
    self.searchQuery = searchQuery
    self.selectedItemID = selectedItemID
    self.expandedProviders = expandedProviders
    self.onToggleExpansion = onToggleExpansion
    self.followsSelection = followsSelection
    self.onSelectItemID = onSelectItemID
    self.onSelectEmoji = onSelectEmoji
    self.onCopySelection = onCopySelection
    self.footer = footer
    self._categoryPage = categoryPage
    self._variantRequestID = variantRequestID
    self.content = content
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView(.vertical, showsIndicators: false) {
        LazyVStack(alignment: .leading, spacing: EmojiPickerMetrics.sectionSpacing) {
          ForEach(content.sections) { section in
            sectionView(section).id(section.id)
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
        VStack(spacing: 0) {
          footer
          categoryBar(proxy: proxy)
            .padding(.horizontal, categoryPage == 1 ? 12 : 8)
            .frame(width: contentWidth, height: EmojiPickerMetrics.categoryBarHeight)
        }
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
    if content.sections.first(where: { $0.id == row.section })?.cloudProvider != nil {
      proxy.scrollTo(row.section)
    } else {
      proxy.scrollTo(row)
    }
  }

  private struct ScrollTarget: Equatable {
    let item: String
    let row: MojiMojiNavigationLayout.RowID
    let rowsAboveSection: Int
    let hints: [PickerHint]
  }

  private var scrollTarget: ScrollTarget? {
    guard followsSelection, let selectedItemID,
      let row = MojiMojiNavigationLayout.rowID(containing: selectedItemID, in: content.sections)
    else { return nil }
    let preceding = content.sections.prefix { $0.id != row.section }
    let rowsAbove = preceding.reduce(0) { $0 + $1.visibleRowCount(expanding: expandedProviders) }
    return ScrollTarget(
      item: selectedItemID, row: row, rowsAboveSection: rowsAbove, hints: footer.hints)
  }

  private var isSearching: Bool {
    !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private var animatedPlaceholder: String? {
    guard !reduceMotion else { return nil }
    return content.sections.first { $0.isLoading && !$0.isPending }?.id
  }

  private func sectionView(_ section: MojiMojiContent.Section) -> some View {
    VStack(alignment: .leading, spacing: .ds.spacing.xs) {
      let items = section.items
      let cloud = section.cloudProvider
      if !section.title.isEmpty {
        HStack(spacing: .ds.spacing.xxs) {
          if let cloud {
            Text(cloud.sourceName)
              .accessibilityHint(cloud.disclosure)
              .help(cloud.disclosure)
              .accessibilityAddTraits(.isHeader)
          } else {
            Text(section.title).accessibilityAddTraits(.isHeader)
          }
          Spacer()
          if let cloud, items.count > EmojiPickerMetrics.columnCount {
            disclosureButton(for: cloud)
          }
        }
        .font(.ds.caption.weight(.semibold))
        .foregroundStyle(colorScheme == .light ? Color.ds.raw.black : Color.ds.textPrimary)
        .frame(height: cloud == nil ? nil : Self.cloudHeadingHeight)
        .padding(.horizontal, .ds.spacing.xs)
      }
      if section.isLoading {
        SearchSkeleton(animating: section.id == animatedPlaceholder)
          .accessibilityRepresentation {
            ProgressView()
              .accessibilityLabel("Searching " + section.title)
          }
          .accessibilityHidden(section.isPending)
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
    if let cloudProvider, !providers.contains(cloudProvider) { return 1 }
    guard !items.isEmpty else { return 1 }
    return 1 + (items.count - 1) / EmojiPickerMetrics.columnCount
  }
}

private struct SearchSkeleton: View {
  let animating: Bool
  @Environment(\.colorSchemeContrast) private var contrast
  private static let symbols = [
    "face.smiling.inverse", "heart.fill", "sparkle", "cloud.fill", "leaf.fill", "star.fill"
  ]
  private let reach = 2.0

  var body: some View {
    Group {
      if animating {
        let end = Double(Self.symbols.count - 1) + reach
        KeyframeAnimator(initialValue: -reach, repeating: true) { position in
          row(highlight: position)
        } keyframes: { _ in
          MoveKeyframe(-reach)
          LinearKeyframe(end, duration: (end + reach) * Double.ds.motion.standard)
        }
      } else {
        row(highlight: -reach)
      }
    }
    .frame(height: EmojiPickerMetrics.emojiCellSize)
    .allowsHitTesting(false)
  }

  private func row(highlight: Double) -> some View {
    let size = EmojiPickerMetrics.emojiFontSize * 0.78
    let opacity = contrast == .increased ? 0.26 : 0.14
    return HStack(spacing: 0) {
      ForEach(Self.symbols.indices, id: \.self) { index in
        let distance = min(abs(highlight - Double(index)) / reach, 1)
        let emphasis = (1 + cos(.pi * distance)) / 2
        Image(systemName: Self.symbols[index])
          .resizable()
          .scaledToFit()
          .foregroundStyle(Color.primary.opacity(opacity + emphasis * 0.13).gradient)
          .frame(width: size, height: size)
          .frame(maxWidth: .infinity)
      }
    }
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
