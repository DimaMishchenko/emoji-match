import AppKit
import Emojis
import Foundation
import Testing

@testable import EmojiMatch

@Suite struct EmojiSearchProviderContentTests {
  @Test func groupedSectionsKeepProviderOrderAndIndependentRanks() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      let content = EmojiMatchContent(
        query: "coffee", searchStore: search, usageStore: usage, catalog: catalog(),
        enabledSearchProviders: Set(EmojiSearchProvider.allCases),
        groupSearchResultsByProvider: true,
        providerResults: [
          result(.luna, ["2615", "1F375"]),
          result(.multilingual, ["1FA81", "1F375"]),
          result(.miniLM, ["1F375", "2615", "1F375"])
        ])
      #expect(content.sections.map(\.title) == EmojiSearchProvider.allCases.map(\.title))
      #expect(
        content.sections.map(\.id) == EmojiSearchProvider.allCases.map { "provider:\($0.rawValue)" }
      )
      #expect(content.sections[1].items.map(\.selection.id) == ["1F375", "2615"])
      #expect(content.sections[2].items.map(\.selection.id) == ["1FA81", "1F375"])
      #expect(content.sections[3].items.map(\.selection.id) == ["2615", "1F375"])
      #expect(content.sections[0].items.first?.selection.id == "2615")
      #expect(content.navigationLayout.items == content.sections.flatMap(\.items))
      #expect(
        Set(content.navigationLayout.items.map(\.id)).count == content.navigationLayout.items.count)
    }
  }

  @Test func mixedContentCountsIndependentLocalProvidersAndFiltersDisabledEvidence() throws {
    try withStore { usage in
      let content = EmojiMatchContent(
        query: "unmatched phrase", searchStore: EmojiSearchStore(), usageStore: usage,
        catalog: catalog(), enabledSearchProviders: [.miniLM, .multilingual, .luna],
        providerResults: [
          result(.miniLM, ["1F375", "2615"]), result(.multilingual, ["2615"]),
          result(.luna, ["1FA81"]),
          .init(
            provider: .lexical, matches: result(.lexical, ["1FA81"]).matches,
            failure: "Disabled failure")
        ])
      let ids = content.navigationLayout.items.map(\.selection.id)
      #expect(ids.first == "2615")
      #expect(Set(ids) == ["1F375", "2615", "1FA81"])
      #expect(ids.count == 3)
      #expect(content.sections.count == 1)
      #expect(content.sections.first?.id == "search")
      #expect(content.sections.allSatisfy { $0.status != "Disabled failure" })
      #expect(content.sections.first?.title == "Suggestions")
    }
  }

  @Test func modelOnlyMatchesAreSuggestionsWithoutChangingTheOrderOfDirectHits() throws {
    try withStore { usage in
      let store = EmojiSearchStore()
      func search(_ query: String) -> EmojiMatchContent {
        EmojiMatchContent(
          query: query, searchStore: store, usageStore: usage, catalog: catalog(),
          enabledSearchProviders: [.lexical, .multilingual],
          providerResults: [result(.multilingual, ["1F375", "2615"])])
      }
      let direct = search("coffee")
      #expect(direct.sections.first?.title == "")
      #expect(direct.navigationLayout.items.first?.selection.id == "2615")
      let suggestion = search("no matching entry in this fixture")
      #expect(suggestion.sections.first?.title == "Suggestions")
      #expect(suggestion.navigationLayout.items.first?.selection.id == "1F375")
    }
  }

  @Test func duplicateSelectionsRemainSeparatelyNavigableAcrossProviders() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      func content(_ results: [EmojiSearchProviderResult]) -> EmojiMatchContent {
        EmojiMatchContent(
          query: "unmatched phrase", searchStore: search, usageStore: usage, catalog: catalog(),
          enabledSearchProviders: [.miniLM, .luna], groupSearchResultsByProvider: true,
          providerResults: results)
      }
      let initial = content([result(.miniLM, ["2615", "2615"]), result(.luna, ["2615"])])
      let items = initial.navigationLayout.items
      #expect(items.count == 2)
      #expect(items[0].selection == items[1].selection)
      #expect(items[0].id != items[1].id)
      var navigation = EmojiMatchNavigationState()
      navigation.resetSelection(in: initial.navigationLayout)
      let moved = navigation.move(.down, in: initial.navigationLayout)
      #expect(moved)
      #expect(navigation.selectedItemID == items[1].id)
      #expect(navigation.resolvedSelection(in: initial.navigationLayout) == items[1].selection)
      let updated = content([result(.miniLM, ["1F375", "2615"]), result(.luna, ["2615", "1FA81"])])
      navigation.clampSelection(in: updated.navigationLayout)
      #expect(navigation.selectedItemID == items[1].id)
      #expect(navigation.resolvedSelection(in: updated.navigationLayout) == items[1].selection)
    }
  }

  @Test func groupedTonePreferencePreservesFamilyAndProviderIdentity() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      let catalog = catalog()
      let base = try #require(search.result(id: "1F44D"))
      let variant = try #require(catalog.variants(for: base.selection).first { $0.value == "👍🏿" })
      func content() -> EmojiMatchContent {
        EmojiMatchContent(
          query: "thumb", searchStore: search, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.miniLM, .luna], groupSearchResultsByProvider: true,
          providerResults: [result(.miniLM, [base.id, base.id]), result(.luna, [base.id])])
      }
      let originalIDs = content().navigationLayout.items.map(\.id)
      let defaultTone = EmojiMatchContent(
        query: "thumb", searchStore: search, usageStore: usage, catalog: catalog,
        defaultSkinTone: .dark, enabledSearchProviders: [.miniLM, .luna],
        groupSearchResultsByProvider: true,
        providerResults: [result(.miniLM, [base.id]), result(.luna, [base.id])])
      #expect(defaultTone.navigationLayout.items.map(\.id) == originalIDs)
      #expect(defaultTone.navigationLayout.items.allSatisfy { $0.selection == variant })
      usage.setPreferredSelection(variant, for: base.selection)
      let preferred = content()
      #expect(preferred.navigationLayout.items.map(\.id) == originalIDs)
      #expect(preferred.navigationLayout.items.count == 2)
      #expect(preferred.navigationLayout.items.allSatisfy { $0.selection == variant })
      #expect(preferred.navigationLayout.items.allSatisfy { $0.familyBase == base.selection })
      #expect(
        preferred.navigationLayout.items.allSatisfy { catalog.hasVariants(for: $0.selection) })
      for item in preferred.navigationLayout.items {
        var navigation = EmojiMatchNavigationState()
        navigation.selectItemID(item.id)
        #expect(navigation.resolvedSelection(in: preferred.navigationLayout) == variant)
      }
    }
  }

  @Test func disablingLexicalRemovesImportedSymbolsFuzzyAndExactBoost() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      let catalog = catalog()
      let imported = try importImage(into: usage, title: "coffee")
      for grouped in [false, true] {
        let content = EmojiMatchContent(
          query: "coffee", searchStore: search, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.miniLM], groupSearchResultsByProvider: grouped,
          providerResults: [result(.miniLM, ["1F375"]), result(.luna, ["2615"])])
        #expect(content.navigationLayout.items.map(\.selection.id) == ["1F375"])
        #expect(!content.navigationLayout.items.contains { $0.selection.id == imported.id })
        let noSources = EmojiMatchContent(
          query: "cofee", searchStore: search, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [], groupSearchResultsByProvider: grouped,
          providerResults: [result(.miniLM, ["2615"])])
        #expect(noSources.navigationLayout.items.isEmpty)
        let exact = EmojiMatchContent(
          query: "☕", searchStore: search, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.miniLM], groupSearchResultsByProvider: grouped,
          providerResults: [result(.miniLM, ["1F375", "2615"])])
        #expect(exact.navigationLayout.items.map(\.selection.id) == ["1F375", "2615"])
      }
    }
  }

  @Test func lexicalGroupIncludesImportedCatalogAndSymbolMatches() throws {
    try withStore { usage in
      let imported = try importImage(into: usage, title: "coffee sticker")
      let content = EmojiMatchContent(
        query: "coffee", searchStore: EmojiSearchStore(), usageStore: usage, catalog: catalog(),
        enabledSearchProviders: [.lexical], groupSearchResultsByProvider: true)
      let section = try #require(content.sections.first)
      #expect(content.sections.count == 1)
      #expect(section.title == EmojiSearchProvider.lexical.title)
      #expect(section.items.first?.selection == imported)
      #expect(section.items.contains { $0.selection.id == "2615" })
      #expect(section.items.last?.selection.id == "symbol:coffee")
      #expect(section.items.allSatisfy { $0.id.hasPrefix("provider:lexical:") })
    }
  }

  @Test func groupedStatusesBelongToEnabledProvidersAndPreserveOtherResults() throws {
    try withStore { usage in
      let content = EmojiMatchContent(
        query: "zzzzzzzz", searchStore: EmojiSearchStore(), usageStore: usage, catalog: catalog(),
        enabledSearchProviders: [.lexical, .miniLM, .multilingual, .luna],
        groupSearchResultsByProvider: true,
        providerResults: [
          .init(provider: .miniLM, matches: [], isLoading: true),
          .init(provider: .multilingual, matches: [], failure: "Unavailable"),
          result(.luna, ["2615"])
        ])
      #expect(content.sections.count == 4)
      #expect(content.sections[0].status == "No results")
      #expect(content.sections[1].status == "Searching…")
      #expect(content.sections[2].status == "Unavailable")
      #expect(content.sections[3].status == nil)
      #expect(content.navigationLayout.items.map(\.selection.id) == ["2615"])
      let completed = EmojiMatchContent(
        query: "zzzzzzzz", searchStore: EmojiSearchStore(), usageStore: usage, catalog: catalog(),
        enabledSearchProviders: [.luna], groupSearchResultsByProvider: true,
        providerResults: [result(.luna, [])])
      #expect(completed.sections.first?.status == "No results")
    }
  }

  @Test func emptyQueryIgnoresProviderFlagsGroupingResultsAndStatuses() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      let catalog = catalog()
      for page in [0, 1] {
        let baseline = EmojiMatchContent(
          query: "", searchStore: search, usageStore: usage, catalog: catalog, page: page)
        let content = EmojiMatchContent(
          query: " \n", searchStore: search, usageStore: usage, catalog: catalog, page: page,
          enabledSearchProviders: [], groupSearchResultsByProvider: true,
          providerResults: [.init(provider: .miniLM, matches: [], isLoading: true)])
        #expect(content.sections.map(\.id) == baseline.sections.map(\.id))
        #expect(content.navigationLayout == baseline.navigationLayout)
        #expect(content.categories.map(\.id) == baseline.categories.map(\.id))
        #expect(content.sections.allSatisfy { $0.status == nil })
      }
    }
  }

  @Test func literalKeepsItsOwnToneAheadOfTitlesPreferencesAndLateModels() throws {
    try withStore { usage in
      let catalog = catalog()
      let search = EmojiSearchStore()
      let title = try importImage(into: usage, title: "coffee shop ☕ decal")
      let preferred = try #require(EmojiSearchStore.literal(for: "👍🏻")?.selection)
      let base = try #require(catalog.base(for: preferred))
      #expect(usage.setPreferredSelection(preferred, for: base))
      for grouped in [false, true] {
        for sequence in ["☕", "👍🏽", "👍", "👩🏿‍💻", "🫱🏼‍🫲🏿"] {
          let content = EmojiMatchContent(
            query: sequence, searchStore: search, usageStore: usage, catalog: catalog,
            defaultSkinTone: .dark, enabledSearchProviders: Set(EmojiSearchProvider.allCases),
            groupSearchResultsByProvider: grouped,
            providerResults: [result(.miniLM, ["1F375", "2615"])])
          let first = try #require(content.navigationLayout.items.first)
          #expect(first.selection.value == sequence)
          #expect(first.familyBase != nil)
          #expect(content.sections.count == 1)
          if sequence == "☕" {
            #expect(content.navigationLayout.items.last?.selection.id == title.id)
          }
        }
      }
    }
  }

  @Test func reliableLeadAndNavigatedTargetsSurviveProviderUpdates() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      let catalog = catalog()
      func snapshot(_ query: String, _ matches: [String] = []) -> EmojiMatchContent {
        EmojiMatchContent(
          query: query, searchStore: search, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.lexical, .miniLM],
          providerResults: [result(.miniLM, matches)])
      }
      var navigation = EmojiMatchNavigationState()
      let early = snapshot("cofee")
      navigation.update(for: early, newQuery: true, navigating: false)
      let late = snapshot("cofee", ["1F375", "1FA81"])
      navigation.update(for: late, newQuery: false, navigating: false)
      #expect(navigation.resolvedSelection(in: late.navigationLayout)?.value == "☕")
      #expect(late.navigationLayout.items.first?.selection.value == "☕")
      let moved = navigation.move(.right, in: late.navigationLayout)
      #expect(moved)
      let chosen = navigation.selectedItemID
      let last = snapshot("cofee", ["1FA81", "1F375"])
      navigation.update(for: last, newQuery: false, navigating: true)
      #expect(navigation.selectedItemID == chosen)
      let heart = snapshot("heart", ["2665-FE0F", "1F375"])
      #expect(heart.navigationLayout.items.first?.selection.value == "❤️")
      let other = snapshot("tea")
      navigation.update(for: other, newQuery: true, navigating: false)
      #expect(navigation.selectedItemID == other.navigationLayout.items.first?.id)
    }
  }

  @Test func cacheSharesStrongLexicalResultsOnlyUntilEvidenceOrRevisionsChange() throws {
    try withStore { usage in
      let cache = EmojiMatchContent.Cache()
      let search = EmojiSearchStore()
      let catalog = catalog()
      func snapshot(
        _ result: EmojiSearchProviderResult? = nil,
        grouped: Bool = false, revision: UInt = 0, query: String = "coffee"
      ) -> EmojiMatchContent {
        let providers: Set<EmojiSearchProvider> =
          result == nil ? [.lexical] : [.lexical, .multilingual]
        let key = EmojiMatchContent.Cache.Key(
          query: query, page: 0, indexRevision: 1,
          preparing: false, catalogRevision: 1, libraryRevision: revision, localeIdentifier: "en",
          providers: providers, responses: result.map { [$0] } ?? [],
          canDownload: true, canCancel: false, detectingLanguage: result == nil, grouped: grouped)
        return cache.snapshot(for: key) {
          EmojiMatchContent(
            query: query, searchStore: search, usageStore: usage, catalog: catalog,
            enabledSearchProviders: providers, groupSearchResultsByProvider: grouped,
            providerResults: key.responses, canDownloadMultilingualModel: true,
            detectingLanguage: result == nil)
        }
      }
      let pending = EmojiSearchProviderResult(provider: .multilingual, matches: [], isPending: true)
      let missing = EmojiMultilingualModelFeedback.result(pending, state: .notInstalled)
      let initial = snapshot()
      #expect(snapshot(pending) === initial)
      #expect(snapshot(.init(provider: .multilingual, matches: [], isLoading: true)) === initial)
      #expect(snapshot(missing) === initial)
      #expect(snapshot(missing, revision: 1) !== initial)
      let next = snapshot(pending)
      #expect(snapshot(result(.multilingual, ["1F375"])) !== next)
      let checking = snapshot(EmojiMultilingualModelFeedback.result(pending, state: .checking))
      #expect(snapshot(missing) !== checking)
      let group = snapshot(pending, grouped: true)
      #expect(snapshot(missing, grouped: true) !== group)
      let noAnswer = snapshot(query: "zzzzxxyy")
      #expect(snapshot(missing, query: "zzzzxxyy") !== noAnswer)
      let beforeClear = snapshot()
      cache.clear()
      #expect(snapshot() !== beforeClear)
    }
  }

  @Test func localAlternativesForTheSameSubjectStayTogetherInMixedResults() throws {
    try withStore { usage in
      let store = EmojiSearchStore()
      for (query, expected) in [
        ("emoji for an Architecture section header", Set(["🏛️", "🏗️"])),
        ("사과", Set(["🍏", "🍎"]))
      ] {
        let content = EmojiMatchContent(
          query: query, searchStore: store, usageStore: usage, catalog: catalog(),
          enabledSearchProviders: [.lexical, .miniLM],
          providerResults: [result(.miniLM, ["1F375", "2615", "1FA81"])])
        let values = content.navigationLayout.items.map(\.selection.value)
        #expect(Set(values.prefix(2)) == expected)
        #expect(values.contains("🍵"))
      }
      #expect(EmojiSearchStore.literal(for: "😀😀")?.value == "😀")
      #expect(EmojiSearchStore.literal(for: "😀😍") == nil)
      #expect(EmojiSearchStore.literal(for: "👍👍🏻") == nil)
    }
  }

  @Test func usefulLexicalHitsNeedNoDownloadPromptButEmptySearchStillOffersOne() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      let catalog = catalog()
      let missing = EmojiMultilingualModelFeedback.result(
        .init(provider: .multilingual, matches: []), state: .notInstalled)
      func showsDownload(_ query: String, grouped: Bool) -> Bool {
        EmojiMatchContent(
          query: query, searchStore: search, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.lexical, .multilingual],
          groupSearchResultsByProvider: grouped, providerResults: [missing],
          canDownloadMultilingualModel: true
        )
        .sections.contains(where: \.downloadsModel)
      }
      #expect(!showsDownload("avocado", grouped: false))
      #expect(showsDownload("avocado", grouped: true))
      #expect(showsDownload("zzzzxxyy", grouped: false))
    }
  }

  private func result(_ provider: EmojiSearchProvider, _ ids: [String]) -> EmojiSearchProviderResult
  {
    .init(
      provider: provider,
      matches: ids.enumerated()
        .map { index, id in
          EmojiSearchMatch(id: id, value: "", score: 1 / Double(index + 1), sourceURLs: [])
        })
  }

  private func catalog() -> EmojiBrowserCatalog {
    EmojiBrowserCatalog(
      loadEmojis: { try Emojis.fetch(filter: .apple) }, loadNativeCategories: { [] },
      loadSymbols: {
        [
          NativeSymbolCategory(
            id: "fixture", title: "Symbols", image: nil,
            entries: [.init(id: "symbol:coffee", value: "♨")],
            descriptionsByID: ["symbol:coffee": "coffee symbol"])
        ]
      })
  }

  private func importImage(into usage: EmojiUsageStore, title: String) throws -> EmojiSelection {
    let bitmap = try #require(
      NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let data = try #require(bitmap.representation(using: .png, properties: [:]))
    return try usage.importImage(data: data, typeIdentifier: "public.png", description: title)
  }

  private func withStore(_ operation: (EmojiUsageStore) throws -> Void) throws {
    let suite = "EmojiSearchProviderContentTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    try operation(EmojiUsageStore(defaults: defaults, libraryDirectory: directory))
  }
}
