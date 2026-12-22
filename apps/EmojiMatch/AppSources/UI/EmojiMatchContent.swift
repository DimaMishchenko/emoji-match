import Foundation

final class EmojiMatchContent {
  struct Section: Identifiable {
    let id: String
    let title: String
    let symbolName: String
    let items: [EmojiMatchItem]
    var provider: EmojiSearchProvider?
    var isLoading = false
    var isPending = false
    var issue: EmojiSearchIssue?
    var status: String? = nil
    var opensSettings = false
    var downloadsModel = false
    var cancelsModel = false
  }

  struct Category: Identifiable {
    let id: String
    let title: String
    let symbolName: String
    let firstItemID: String?
  }

  let sections: [Section]
  let categories: [Category]
  private(set) var hasLeadingMatch = false
  private var hasStrongKeywords = false

  private(set) lazy var navigationLayout = EmojiMatchNavigationLayout(
    sections: sections, columnCount: EmojiPickerMetrics.columnCount)

  /// Each picker owns one snapshot. Arrow keys, submission and drawing consume the
  /// same items until the query, source results, page or underlying data changes.
  final class Cache {
    struct Key: Equatable {
      let query: String
      let page: Int
      let indexRevision: UInt
      let preparing: Bool
      let catalogRevision: UInt
      let libraryRevision: UInt
      let localeIdentifier: String
      let providers: Set<EmojiSearchProvider>
      let responses: [EmojiSearchProviderResult]
      let canDownload: Bool
      let canCancel: Bool
      var grouped: Bool = false

      private var hasNoSupplement: Bool {
        !grouped && providers.contains(.lexical)
          && providers.isDisjoint(with: EmojiSearchProvider.online)
          && responses.allSatisfy {
            $0.matches.isEmpty && $0.progressMessage == nil
              && ($0.failure == nil || $0.issue?.kind == .modelNotInstalled)
          }
      }

      fileprivate func sharesLocalResults(with previous: Self) -> Bool {
        query == previous.query && page == previous.page && indexRevision == previous.indexRevision
          && preparing == previous.preparing && catalogRevision == previous.catalogRevision
          && libraryRevision == previous.libraryRevision
          && localeIdentifier == previous.localeIdentifier
          && hasNoSupplement && previous.hasNoSupplement
      }
    }

    private var last: (key: Key, content: EmojiMatchContent)?

    func snapshot(for key: Key, make: () -> EmojiMatchContent) -> EmojiMatchContent {
      if let last,
        last.key == key
          || (last.content.hasStrongKeywords && key.sharesLocalResults(with: last.key))
      {
        return last.content
      }
      let content = make()
      last = (key, content)
      return content
    }

    func clear() { last = nil }
  }

  init(
    query: String, searchStore: EmojiSearchStore, usageStore: EmojiUsageStore,
    catalog: EmojiBrowserCatalog = .shared, page: Int = 0, allowsRichContent: Bool = true,
    defaultSkinTone: DefaultSkinTone = .yellow,
    enabledSearchProviders: Set<EmojiSearchProvider> = [.lexical],
    protectsSelectedText: Bool = false,
    groupSearchResultsByProvider: Bool = false,
    providerResults: [EmojiSearchProviderResult] = [],
    canDownloadMultilingualModel: Bool = false,
    canCancelMultilingualModel: Bool = false
  ) {
    categories = Self.categories(
      catalog: catalog, usageStore: usageStore, page: page, allowsRichContent: allowsRichContent)
    guard let query = EmojiSearchQuery.normalized(query) else {
      sections = [
        Section(
          id: "search", title: "", symbolName: "magnifyingglass", items: [],
          status: "Search is too long. Shorten it to 256 characters or fewer.")
      ]
      return
    }
    if !query.isEmpty {
      let lexicalEnabled = enabledSearchProviders.contains(.lexical)
      let keywords = lexicalEnabled ? searchStore.lookup(query) : .init()
      if enabledSearchProviders.isEmpty {
        let status =
          protectsSelectedText
          ? "Selected text stays on this Mac. Enable a local search source or reopen the picker without a selection."
          : "Search sources are turned off."
        sections = [
          Section(
            id: "search", title: "", symbolName: "magnifyingglass", items: [],
            status: status, opensSettings: true)
        ]
        return
      }
      let imported: [EmojiMatchItem]
      var hasExactTitle = false
      if lexicalEnabled && allowsRichContent {
        let term = EmojiSearchNormalization.normalize(query)
        let matchWholeWords =
          !keywords.strong.isEmpty && term.utf8.allSatisfy { (97...122).contains($0) || $0 == 32 }
        imported = usageStore.matchingImports(term)
          .compactMap { selection in
            let title = EmojiSearchNormalization.normalize(selection.value)
            if title == term {
              hasExactTitle = true
            } else if matchWholeWords {
              let words = EmojiSearchNormalization.tokens(inNormalized: title)
                .joined(separator: " ")
              guard " \(words) ".contains(" \(term) ") else { return nil }
            }
            return EmojiMatchItem(
              id: "search:\(selection.id)", selection: selection,
              accessibilityLabel: selection.value)
          }
      } else {
        imported = []
      }
      let activeProviders = keywords.literal == nil ? enabledSearchProviders : [.lexical]
      let local = EmojiSearchProvider.local.filter(activeProviders.contains)
      let cloud = EmojiSearchProvider.online.filter(activeProviders.contains)
      let localResults = providerResults.filter {
        $0.provider != .lexical && local.contains($0.provider)
      }
      let preparing = searchStore.isPreparing && keywords.literal == nil
      hasStrongKeywords = !keywords.strong.isEmpty
      hasLeadingMatch = hasStrongKeywords || !imported.isEmpty

      func items(
        for results: [EmojiSearchResult], deduplicateFamilies: Bool = false
      ) -> [EmojiMatchItem] {
        var seen = Set<String>()
        return results.compactMap { result in
          var item = EmojiMatchItem.searchResult(result)
          item.familyBase = catalog.base(for: item.selection)
          if deduplicateFamilies, !seen.insert(item.familyBase?.id ?? result.id).inserted {
            return nil
          }
          if result.id == keywords.literal?.id {
            if item.familyBase != nil {
              item = EmojiMatchItem(
                id: item.id, selection: item.selection,
                accessibilityLabel: catalog.label(for: item.selection),
                familyBase: item.familyBase)
            }
            return item
          }
          return catalog.preferredItem(
            item, usageStore: usageStore, defaultSkinTone: defaultSkinTone)
        }
      }
      let symbols =
        lexicalEnabled && keywords.literal == nil
        ? catalog.symbols(matching: query, hasStrongKeywords: !keywords.strong.isEmpty) : []
      func localItems(_ ranked: [EmojiSearchResult], grouped: Bool) -> [EmojiMatchItem] {
        var local = items(for: ranked, deduplicateFamilies: grouped)
        if !imported.isEmpty {
          // A title containing an emoji or shortcode cannot displace that direct hit.
          local.insert(contentsOf: imported, at: min(keywords.exact.count, local.count))
        }
        local.append(contentsOf: symbols)
        return local
      }
      func providerSection(_ provider: EmojiSearchProvider) -> Section {
        let result = providerResults.first { $0.provider == provider }
        let sourceItems =
          provider == .lexical
          ? localItems(keywords.all, grouped: true)
          : items(
            for: result?.matches.compactMap { searchStore.result(id: $0.id) } ?? [],
            deduplicateFamilies: true)
        var seen = Set<String>()
        let namespacedItems = sourceItems.filter { seen.insert($0.selection.id).inserted }
          .map { item in
            EmojiMatchItem(
              id: "provider:\(provider.rawValue):\(item.id)", selection: item.selection,
              accessibilityLabel: item.accessibilityLabel, familyBase: item.familyBase)
          }
        let waiting =
          provider == .lexical
          ? preparing
          : result == nil || result?.isPending == true || result?.isLoading == true
            || (preparing && result?.matches.isEmpty == false)
        let message = result?.progressMessage ?? result?.failure
        let loading = waiting && message == nil && namespacedItems.isEmpty
        let download =
          provider == .multilingual && canDownloadMultilingualModel
          && result?.issue?.kind == .modelNotInstalled
        return Section(
          id: "provider:\(provider.rawValue)", title: provider.title,
          symbolName: provider.isOnline ? "cloud" : "magnifyingglass",
          items: namespacedItems, provider: provider, isLoading: loading,
          isPending: provider.isOnline && loading && (result?.isPending ?? true),
          issue: result?.issue,
          status: message ?? (namespacedItems.isEmpty && !loading ? "No results" : nil),
          opensSettings: result?.issue?.recovery == .settings && !download,
          downloadsModel: download,
          cancelsModel: provider == .multilingual && canCancelMultilingualModel
            && result?.progressMessage != nil)
      }

      var searchSections: [Section] = []
      if groupSearchResultsByProvider {
        searchSections = local.map(providerSection)
      } else if !local.isEmpty {
        let hasPredictions = localResults.contains { !$0.matches.isEmpty }
        let mixedItems: [EmojiMatchItem]
        if hasPredictions && !hasExactTitle {
          let lexicalIDs: [String]
          if keywords.strong.isEmpty {
            let candidates = Set(localResults.flatMap { $0.matches.map(\.id) })
            lexicalIDs = keywords.all.compactMap { candidates.contains($0.id) ? $0.id : nil }
          } else {
            lexicalIDs = keywords.strong.map(\.id)
          }
          let fused = EmojiSearchFusion.rankedIDs(
            exactIDs: keywords.leadingIDs, lexicalIDs: lexicalIDs,
            providers: localResults)
          let seen = Set(fused)
          var ranked = fused.compactMap { searchStore.result(id: $0) }
          ranked.append(contentsOf: keywords.all.filter { !seen.contains($0.id) })
          mixedItems = localItems(ranked, grouped: false)
          if !ranked.isEmpty { hasLeadingMatch = true }
        } else {
          mixedItems = localItems(keywords.all, grouped: false)
        }
        let pending =
          preparing
          || localResults.contains {
            $0.isPending || ($0.isLoading && $0.progressMessage == nil)
          }
        let issues = localResults.filter {
          ($0.failure != nil || $0.progressMessage != nil)
            && ($0.issue?.kind != .modelNotInstalled || keywords.strong.isEmpty)
        }
        let suggestions =
          !hasStrongKeywords && imported.isEmpty && !mixedItems.isEmpty && hasPredictions
        if !mixedItems.isEmpty || pending || issues.isEmpty {
          let title =
            suggestions ? String(localized: "Suggestions") : (cloud.isEmpty ? "" : "On This Mac")
          searchSections.append(
            Section(
              id: "search", title: title, symbolName: "magnifyingglass", items: mixedItems,
              isLoading: mixedItems.isEmpty && pending,
              status: !cloud.isEmpty && mixedItems.isEmpty && !pending ? "No results" : nil))
        }
        searchSections += issues.map { providerSection($0.provider) }
      }
      sections = cloud.map(providerSection) + searchSections
      if let provider = searchSections.first(where: { !$0.items.isEmpty })?.provider,
        provider != .lexical
      {
        hasLeadingMatch = true
      }
      return
    }
    let catalogSections = (page == 1 ? catalog.symbolSections : catalog.sections)
      .map { section in
        Section(
          id: section.id, title: String(localized: section.title), symbolName: section.symbolName,
          items: section.items.map {
            catalog.preferredItem($0, usageStore: usageStore, defaultSkinTone: defaultSkinTone)
          })
      }
    if page == 1 {
      sections = catalogSections
      return
    }
    var sections: [Section] = []
    func append(_ id: String, _ title: String, _ symbol: String, _ selections: [EmojiSelection]) {
      let selections = selections.filter { allowsRichContent || $0.asset == nil }
      guard !selections.isEmpty else { return }
      sections.append(
        Section(
          id: id, title: title, symbolName: symbol,
          items: selections.map {
            EmojiMatchItem(id: "\(id):\($0.id)", selection: $0, accessibilityLabel: $0.value)
          }))
    }
    append("favorites", String(localized: "Favorites"), "star", usageStore.favorites)
    append(
      "recent", String(localized: .emRecentSectionTitle), "clock",
      usageStore.suggestions().map(\.selection))
    let imports = allowsRichContent ? usageStore.availableImports : []
    append(
      "imported", String(localized: "Stickers"), "face.smiling.inverse",
      imports.filter { !usageStore.isGenmoji($0) }
    )
    append(
      "genmoji", String(localized: "Genmoji"), "apple.intelligence",
      imports.filter(usageStore.isGenmoji))
    sections += catalogSections
    self.sections = sections
  }

  private static func categories(
    catalog: EmojiBrowserCatalog, usageStore: EmojiUsageStore, page: Int, allowsRichContent: Bool
  ) -> [Category] {
    let catalogCategories = (page == 1 ? catalog.symbolSections : catalog.sections)
      .map {
        Category(
          id: $0.id, title: String(localized: $0.title), symbolName: $0.symbolName,
          firstItemID: $0.items.first?.id)
      }
    guard page == 0 else { return catalogCategories }
    let imported = allowsRichContent ? usageStore.availableImports : []
    let stickers = imported.first { !usageStore.isGenmoji($0) }
    let genmoji = imported.first(where: usageStore.isGenmoji)
    let recent = usageStore.suggestions().first { allowsRichContent || $0.selection.asset == nil }?
      .selection
    var categories: [Category] = []
    if allowsRichContent {
      categories.append(
        Category(
          id: "imported", title: String(localized: "Stickers"),
          symbolName: "face.smiling.inverse", firstItemID: stickers.map { "imported:\($0.id)" }))
      categories.append(
        Category(
          id: "genmoji", title: String(localized: "Genmoji"),
          symbolName: "apple.intelligence", firstItemID: genmoji.map { "genmoji:\($0.id)" }))
    }
    categories.append(
      Category(
        id: "recent", title: String(localized: .emRecentSectionTitle),
        symbolName: "clock", firstItemID: recent.map { "recent:\($0.id)" }))
    return categories + catalogCategories
  }
}
