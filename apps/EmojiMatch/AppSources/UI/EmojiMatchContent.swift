import Foundation

final class EmojiMatchContent {
  struct Section: Identifiable {
    let id: String
    let title: String
    let symbolName: String
    let items: [EmojiMatchItem]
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
      var detectingLanguage: Bool = false
      var grouped: Bool = false

      // While waiting for supplementary matches the mixed grid stays identical
      // for a strong local hit. Header progress is observed independently.
      private var hasNoSupplement: Bool {
        !grouped && providers.contains(.lexical)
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
    groupSearchResultsByProvider: Bool = false,
    configuredSearchProviders: Set<EmojiSearchProvider>? = nil,
    providerResults: [EmojiSearchProviderResult] = [],
    canDownloadMultilingualModel: Bool = false,
    canCancelMultilingualModel: Bool = false, detectingLanguage: Bool = false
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
      if lexicalEnabled && searchStore.isPreparing && keywords.literal == nil {
        sections = [
          Section(
            id: "search", title: "", symbolName: "magnifyingglass", items: [],
            status: "Preparing search…")
        ]
        return
      }
      if enabledSearchProviders.isEmpty && detectingLanguage {
        sections = [
          Section(
            id: "search", title: "", symbolName: "magnifyingglass", items: [],
            status: "Searching…")
        ]
        return
      }
      if enabledSearchProviders.isEmpty {
        let configured = configuredSearchProviders ?? enabledSearchProviders
        sections = [
          Section(
            id: "search", title: "", symbolName: "magnifyingglass", items: [],
            status: configured.isEmpty
              ? "Search sources are turned off."
              : "Turn on the language model for this query in Search settings.",
            opensSettings: true)
        ]
        return
      }
      let imported: [EmojiMatchItem]
      if lexicalEnabled && allowsRichContent {
        let term = EmojiSearchNormalization.normalize(query)
        imported = usageStore.matchingImports(term)
          .map { selection in
            EmojiMatchItem(
              id: "search:\(selection.id)", selection: selection,
              accessibilityLabel: selection.value)
          }
      } else {
        imported = []
      }
      let activeProviders = keywords.literal == nil ? enabledSearchProviders : [.lexical]
      let providers = providerResults.filter {
        $0.provider != .lexical && activeProviders.contains($0.provider)
      }
      hasStrongKeywords = !keywords.strong.isEmpty
      hasLeadingMatch =
        hasStrongKeywords || !imported.isEmpty
        || providers.contains { !$0.matches.isEmpty }
      func cancelsModel(_ result: EmojiSearchProviderResult?) -> Bool {
        canCancelMultilingualModel && result?.provider == .multilingual
          && result?.progressMessage != nil
      }
      func downloadsModel(_ result: EmojiSearchProviderResult?) -> Bool {
        canDownloadMultilingualModel && result?.provider == .multilingual
          && result?.issue?.kind == .modelNotInstalled
      }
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
        lexicalEnabled && keywords.literal == nil ? catalog.symbols(matching: query) : []
      func localItems(_ ranked: [EmojiSearchResult], grouped: Bool) -> [EmojiMatchItem] {
        var local = items(for: ranked, deduplicateFamilies: grouped)
        if !imported.isEmpty {
          // A title containing an emoji or shortcode cannot displace that direct hit.
          local.insert(contentsOf: imported, at: min(keywords.exact.count, local.count))
        }
        local.append(contentsOf: symbols)
        return local
      }
      if groupSearchResultsByProvider {
        sections = EmojiSearchProvider.allCases.filter { activeProviders.contains($0) }
          .map { provider in
            let result = providers.first { $0.provider == provider }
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
            let status: String?
            if let progress = result?.progressMessage {
              status = progress
            } else if provider != .lexical
              && (result == nil || result?.isPending == true || result?.isLoading == true)
            {
              status = "Searching…"
            } else if let failure = result?.failure {
              status = failure
            } else if namespacedItems.isEmpty {
              status = "No results"
            } else {
              status = nil
            }
            return Section(
              id: "provider:\(provider.rawValue)", title: provider.title,
              symbolName: "magnifyingglass", items: namespacedItems, status: status,
              opensSettings: result?.issue?.recovery == .settings && !downloadsModel(result),
              downloadsModel: downloadsModel(result), cancelsModel: cancelsModel(result))
          }
      } else {
        let mixedItems: [EmojiMatchItem]
        if providers.contains(where: { !$0.matches.isEmpty }) {
          let fused = EmojiSearchFusion.rankedIDs(
            exactIDs: keywords.leadingIDs, lexicalIDs: keywords.strong.map(\.id),
            providers: providers)
          let seen = Set(fused)
          var ranked = fused.compactMap { searchStore.result(id: $0) }
          ranked.append(contentsOf: keywords.all.filter { !seen.contains($0.id) })
          mixedItems = localItems(ranked, grouped: false)
        } else {
          mixedItems = localItems(keywords.all, grouped: false)
        }
        let progress = providers.first { $0.progressMessage != nil }
        let waiting =
          detectingLanguage
          || providers.contains {
            $0.isPending || $0.isLoading || $0.progressMessage != nil
          }
        let failed = providers.first { $0.failure != nil }
        let status: String?
        if mixedItems.isEmpty && waiting {
          status = progress?.progressMessage ?? "Searching…"
        } else if mixedItems.isEmpty, let failed, let failure = failed.failure {
          status = "\(failed.provider.title): \(failure)"
        } else {
          status = nil
        }
        let suggestions =
          !hasStrongKeywords && imported.isEmpty && !mixedItems.isEmpty
          && providers.contains { !$0.matches.isEmpty }
        var mixedSections = [
          Section(
            id: "search", title: suggestions ? String(localized: "Suggestions") : "",
            symbolName: "magnifyingglass", items: mixedItems,
            status: status,
            opensSettings: mixedItems.isEmpty && !waiting
              && failed?.issue?.recovery == .settings && !downloadsModel(failed),
            downloadsModel: mixedItems.isEmpty && !waiting && downloadsModel(failed),
            cancelsModel: mixedItems.isEmpty && cancelsModel(progress))
        ]
        let displayedProvider =
          mixedItems.isEmpty ? (waiting ? progress?.provider : failed?.provider) : nil
        if let multilingual = providers.first(where: { $0.provider == .multilingual }),
          displayedProvider != .multilingual,
          multilingual.issue?.kind != .modelNotInstalled || keywords.strong.isEmpty,
          let message = multilingual.progressMessage ?? multilingual.failure
        {
          mixedSections.append(
            Section(
              id: "provider:multilingual", title: EmojiSearchProvider.multilingual.title,
              symbolName: "magnifyingglass", items: [], status: message,
              downloadsModel: downloadsModel(multilingual), cancelsModel: cancelsModel(multilingual)
            ))
        }
        sections = mixedSections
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
