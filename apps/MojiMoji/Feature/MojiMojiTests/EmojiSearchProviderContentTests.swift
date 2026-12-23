import AppKit
import Emojis
import Foundation
import Testing

@testable import MojiMoji

@Suite struct EmojiSearchProviderContentTests {
  @Test(arguments: EmojiSearchProvider.online)
  func eachCloudKeepsItsOwnRankAboveOneMergedLocalList(online: EmojiSearchProvider) throws {
    try withStore { usage in
      let store = EmojiSearchStore()
      let catalog = catalog()
      func snapshot(_ results: [EmojiSearchProviderResult]) -> MojiMojiContent {
        MojiMojiContent(
          query: "coffee", searchStore: store, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [online, .lexical, .miniLM, .multilingual],
          providerResults: results)
      }
      let models = [
        result(.multilingual, ["1FA81", "1F375"]),
        result(.miniLM, ["1F375", "2615", "1F375"])
      ]
      let content = snapshot([result(online, ["1F375", "2615"])] + models)
      #expect(content.sections.map(\.id) == ["provider:\(online.rawValue)", "search"])
      #expect(content.sections.map(\.title) == [online.title, "Local"])
      #expect(content.sections.map(\.cloudProvider) == [online, nil])
      #expect(content.sections.first?.items.map(\.selection.id) == ["1F375", "2615"])
      let local = try #require(content.sections.last)
      let ids = local.items.map(\.selection.id)
      #expect(ids.first == "2615")
      #expect(ids.contains("1F375"))
      #expect(Set(ids).count == ids.count)
      #expect(content.navigationLayout.items == content.sections.flatMap(\.items))
      #expect(
        Set(content.navigationLayout.items.map(\.id)).count == content.navigationLayout.items.count)

      let miss = snapshot(models.reversed() + [result(online, [])])
      #expect(miss.sections.map(\.title) == [""])
      #expect(miss.sections.first?.items == local.items)
    }
  }

  @Test func mixedContentCountsIndependentLocalProvidersAndFiltersDisabledEvidence() throws {
    try withStore { usage in
      let content = MojiMojiContent(
        query: "unmatched phrase", searchStore: EmojiSearchStore(), usageStore: usage,
        catalog: catalog(), enabledSearchProviders: [.miniLM, .multilingual, .openAI],
        providerResults: [
          result(.miniLM, ["1F375", "2615"]), result(.multilingual, ["2615"]),
          result(.openAI, ["1FA81"]), result(.anthropic, ["1F44D"])
        ])
      let ids = content.navigationLayout.items.map(\.selection.id)
      #expect(ids.first == "1FA81")
      #expect(content.sections.last?.items.first?.selection.id == "2615")
      #expect(Set(ids) == ["1F375", "2615", "1FA81"])
      #expect(ids.count == 3)
      #expect(content.sections.map(\.id) == ["provider:luna", "search"])
      #expect(content.sections.last?.title == "Local")
    }
  }

  @Test func standaloneLocalMatchesOmitTheHeadingRegardlessOfTheirSource() throws {
    try withStore { usage in
      let store = EmojiSearchStore()
      func search(_ query: String) -> MojiMojiContent {
        MojiMojiContent(
          query: query, searchStore: store, usageStore: usage, catalog: catalog(),
          enabledSearchProviders: [.lexical, .multilingual],
          providerResults: [result(.multilingual, ["1F375", "2615"])])
      }
      let direct = search("coffee")
      #expect(direct.sections.first?.title == "")
      #expect(direct.navigationLayout.items.first?.selection.id == "2615")
      let suggestion = search("no matching entry in this fixture")
      #expect(suggestion.sections.first?.title == "")
      #expect(suggestion.navigationLayout.items.first?.selection.id == "1F375")
    }
  }

  @Test(arguments: [
    "green t", "green te", "green tea", "green-tea", "tea green", ":green_tea:", "tea gr"
  ])
  func matchingPhrasesStayFocusedWhenBothModelsAgreeOnOtherItems(query: String) throws {
    try withStore { usage in
      let store = EmojiSearchStore()
      let catalog = catalog()
      let guesses = ["1F957", "1F9CB", "1F34F"]
      func search(predictions: [EmojiSearchProviderResult]) -> MojiMojiContent {
        MojiMojiContent(
          query: query, searchStore: store, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.lexical, .miniLM, .multilingual],
          providerResults: predictions)
      }
      let predictions = [result(.miniLM, guesses), result(.multilingual, guesses)]
      let before = search(predictions: [])
      let after = search(predictions: predictions)
      #expect(before.navigationLayout.items.map(\.selection.value) == ["🍵"])
      #expect(after.navigationLayout == before.navigationLayout)
    }
  }

  @Test func duplicateSelectionsRemainSeparatelyNavigableAcrossProviders() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      func content(_ results: [EmojiSearchProviderResult]) -> MojiMojiContent {
        MojiMojiContent(
          query: "unmatched phrase", searchStore: search, usageStore: usage, catalog: catalog(),
          enabledSearchProviders: [.miniLM, .openAI],
          providerResults: results)
      }
      let initial = content([result(.miniLM, ["2615", "2615"]), result(.openAI, ["2615"])])
      let items = initial.navigationLayout.items
      #expect(items.count == 2)
      #expect(items[0].selection == items[1].selection)
      #expect(items[0].id != items[1].id)
      var navigation = MojiMojiNavigationState()
      navigation.resetSelection(in: initial.navigationLayout)
      let moved = navigation.move(.down, in: initial.navigationLayout)
      #expect(moved)
      #expect(navigation.selectedItemID == items[1].id)
      #expect(navigation.resolvedSelection(in: initial.navigationLayout) == items[1].selection)
      let updated = content([result(.miniLM, ["1F375", "2615"]), result(.openAI, ["2615", "1FA81"])]
      )
      navigation.clampSelection(in: updated.navigationLayout)
      #expect(navigation.selectedItemID == items[1].id)
      #expect(navigation.resolvedSelection(in: updated.navigationLayout) == items[1].selection)
    }
  }

  @Test func tonePreferencePreservesFamilyAndCloudIdentity() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      let catalog = catalog()
      let base = try #require(search.result(id: "1F44D"))
      let variant = try #require(catalog.variants(for: base.selection).first { $0.value == "👍🏿" })
      func content() -> MojiMojiContent {
        MojiMojiContent(
          query: "zzzzxxyy", searchStore: search, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.miniLM, .openAI],
          providerResults: [result(.miniLM, [base.id, base.id]), result(.openAI, [base.id])])
      }
      let originalIDs = content().navigationLayout.items.map(\.id)
      let defaultTone = MojiMojiContent(
        query: "zzzzxxyy", searchStore: search, usageStore: usage, catalog: catalog,
        defaultSkinTone: .dark, enabledSearchProviders: [.miniLM, .openAI],
        providerResults: [result(.miniLM, [base.id]), result(.openAI, [base.id])])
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
        var navigation = MojiMojiNavigationState()
        navigation.selectItemID(item.id)
        #expect(navigation.resolvedSelection(in: preferred.navigationLayout) == variant)
      }
      let withExtraMatches = MojiMojiContent(
        query: "zzzzxxyy", searchStore: search, usageStore: usage, catalog: catalog,
        enabledSearchProviders: [.openAI],
        providerResults: [
          result(.openAI, ["1F375", "2615", "1FA81", "1F34E", "1F34F", "1F352", base.id, base.id])
        ])
      var navigation = MojiMojiNavigationState()
      let layout = withExtraMatches.navigationLayout
      navigation.resetSelection(in: layout)
      navigation.toggleExpansion(for: .openAI, in: layout)
      #expect(layout.rows.count == 2)
      #expect(layout.rows.last?.count == 1)
      #expect(layout.rows.last?.first?.familyBase == base.selection)
      let moved = navigation.move(.down, in: layout)
      #expect(moved)
      #expect(navigation.resolvedSelection(in: layout) == variant)
    }
  }

  @Test func keywordSearchRemainsCompleteWithoutOptionalProviders() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      let catalog = catalog()
      let imported = try importImage(into: usage, title: "coffee")
      func results(_ query: String) -> [String] {
        MojiMojiContent(
          query: query, searchStore: search, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [],
          providerResults: [result(.miniLM, ["1FA81"]), result(.openAI, ["1FA81"])]
        )
        .navigationLayout.items.map(\.selection.id)
      }
      let items = results("coffee")
      #expect(items.contains(imported.id))
      #expect(items.contains("2615"))
      #expect(items.contains("symbol:coffee"))
      #expect(!items.contains("1FA81"))
      #expect(results("cofee").first == "2615")
      #expect(results("☕") == ["2615"])
    }
  }

  @Test func localSearchIncludesImportedCatalogAndSymbolMatches() throws {
    try withStore { usage in
      let imported = try importImage(into: usage, title: "coffee sticker")
      let content = MojiMojiContent(
        query: "coffee", searchStore: EmojiSearchStore(), usageStore: usage, catalog: catalog(),
        enabledSearchProviders: [.lexical])
      let section = try #require(content.sections.first)
      #expect(content.sections.count == 1)
      #expect(section.title.isEmpty)
      #expect(section.cloudProvider == nil)
      #expect(section.items.first?.selection == imported)
      #expect(section.items.contains { $0.selection.id == "2615" })
      #expect(section.items.last?.selection.id == "symbol:coffee")
    }
  }

  @Test func embeddedTitleFragmentsCannotDisplaceWholeKeywordHits() throws {
    try withStore { usage in
      let imported = try importImage(into: usage, title: "Orchidstar")
      let store = EmojiSearchStore()
      let catalog = catalog()
      func snapshot(_ query: String) -> MojiMojiContent {
        MojiMojiContent(
          query: query, searchStore: store, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.lexical, .miniLM],
          providerResults: [result(.miniLM, ["2615"])])
      }
      let greeting = snapshot("hi")
      #expect(greeting.navigationLayout.items.first?.selection.value == "👋")
      #expect(!greeting.navigationLayout.items.contains { $0.selection.id == imported.id })
      let exact = snapshot("orchidstar")
      #expect(exact.navigationLayout.items.first?.selection == imported)
      #expect(exact.sections.first?.items.map(\.selection) == [imported])
    }
  }

  @Test func unfinishedKeywordsMatchWordStartsInSavedTitlesAndSymbols() throws {
    try withStore { usage in
      let sticker = try importImage(into: usage, title: "Green tea sticker")
      let store = EmojiSearchStore()
      let catalog = catalog()
      func ids(_ query: String) -> Set<String> {
        let content = MojiMojiContent(
          query: query, searchStore: store, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.lexical])
        return Set(content.navigationLayout.items.map(\.selection.id))
      }
      for query in ["gree", "green", "green t", "green tea"] {
        #expect(ids(query).isSuperset(of: [sticker.id, "1F375"]), "\(query)")
      }
      let compound = try usage.renameImported(sticker, to: "Greenhouse")
      #expect(ids("gree").contains(compound.id))
      #expect(!ids("green").contains(compound.id))
      let fragment = try usage.renameImported(compound, to: "Evergreen")
      #expect(!ids("gree").contains(fragment.id))
      #expect(!ids("green").contains(fragment.id))
      #expect(ids("coff").contains("symbol:coffee"))
    }
  }

  @Test func pendingAndFailedLocalSourcesLeaveOnlyCloudMatches() throws {
    try withStore { usage in
      let content = MojiMojiContent(
        query: "zzzzzzzz", searchStore: EmojiSearchStore(), usageStore: usage, catalog: catalog(),
        enabledSearchProviders: [.lexical, .miniLM, .multilingual, .openAI],
        providerResults: [
          .init(provider: .miniLM, matches: [], isLoading: true),
          .init(provider: .multilingual, matches: [], issue: .init(.modelUnavailable)),
          result(.openAI, ["2615"])
        ])
      #expect(content.sections.map(\.cloudProvider) == [.openAI])
      #expect(content.navigationLayout.items.map(\.selection.id) == ["2615"])
    }
  }

  @Test func emptyQueryIgnoresProvidersAndTheirResults() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      let catalog = catalog()
      for page in [0, 1] {
        let baseline = MojiMojiContent(
          query: "", searchStore: search, usageStore: usage, catalog: catalog, page: page)
        let content = MojiMojiContent(
          query: " \n", searchStore: search, usageStore: usage, catalog: catalog, page: page,
          enabledSearchProviders: [],
          providerResults: [.init(provider: .miniLM, matches: [], isLoading: true)])
        #expect(content.sections.map(\.id) == baseline.sections.map(\.id))
        #expect(content.navigationLayout == baseline.navigationLayout)
        #expect(content.categories.map(\.id) == baseline.categories.map(\.id))
        #expect(content.sections.allSatisfy { !$0.isLoading })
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
      for sequence in ["☕", "👍🏽", "👍", "👩🏿‍💻", "🫱🏼‍🫲🏿"] {
        let content = MojiMojiContent(
          query: sequence, searchStore: search, usageStore: usage, catalog: catalog,
          defaultSkinTone: .dark, enabledSearchProviders: Set(EmojiSearchProvider.allCases),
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

  @Test func reliableLeadAndNavigatedTargetsSurviveProviderUpdates() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      let catalog = catalog()
      func snapshot(_ query: String, _ matches: [String] = []) -> MojiMojiContent {
        MojiMojiContent(
          query: query, searchStore: search, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.lexical, .miniLM],
          providerResults: [result(.miniLM, matches)])
      }
      var navigation = MojiMojiNavigationState()
      let early = snapshot("cofee")
      navigation.update(for: early, newQuery: true, navigating: false)
      let late = snapshot("cofee", ["1F375", "1FA81"])
      navigation.update(for: late, newQuery: false, navigating: false)
      #expect(navigation.resolvedSelection(in: late.navigationLayout)?.value == "☕")
      #expect(late.navigationLayout.items.map(\.selection.value) == ["☕"])
      let tea = snapshot("tea", ["1F375", "2615"])
      navigation.update(for: tea, newQuery: true, navigating: false)
      let moved = navigation.move(.right, in: tea.navigationLayout)
      #expect(moved)
      let chosen = navigation.selectedItemID
      let last = snapshot("tea", ["2615", "1F375"])
      navigation.update(for: last, newQuery: false, navigating: true)
      #expect(navigation.selectedItemID == chosen)
      let heart = snapshot("heart", ["2665-FE0F", "1F375"])
      #expect(heart.navigationLayout.items.first?.selection.value == "❤️")
      let other = snapshot("kite")
      navigation.update(for: other, newQuery: true, navigating: false)
      #expect(navigation.selectedItemID == other.navigationLayout.items.first?.id)
    }
  }

  @Test func hiddenModelStatesReuseTheSameSnapshotUntilMatchesOrRevisionsChange() throws {
    try withStore { usage in
      let cache = MojiMojiContent.Cache()
      let search = EmojiSearchStore()
      let catalog = catalog()
      func snapshot(
        _ result: EmojiSearchProviderResult? = nil,
        revision: UInt = 0, query: String = "coffee"
      ) -> MojiMojiContent {
        let providers: Set<EmojiSearchProvider> =
          result == nil ? [.lexical] : [.lexical, .multilingual]
        let key = MojiMojiContent.Cache.Key(
          query: query, page: 0, indexRevision: 1,
          preparing: false, catalogRevision: 1, libraryRevision: revision, localeIdentifier: "en",
          providers: providers, responses: result.map { [$0] } ?? [])
        return cache.snapshot(for: key) {
          MojiMojiContent(
            query: query, searchStore: search, usageStore: usage, catalog: catalog,
            enabledSearchProviders: providers,
            providerResults: key.responses)
        }
      }
      let pending = EmojiSearchProviderResult(provider: .multilingual, matches: [], isPending: true)
      let missing = EmojiSearchProviderResult(
        provider: .multilingual, matches: [], issue: .init(.modelNotInstalled))
      let initial = snapshot()
      #expect(snapshot(pending) === initial)
      #expect(snapshot(.init(provider: .multilingual, matches: [], isLoading: true)) === initial)
      #expect(snapshot(missing) === initial)
      #expect(snapshot(missing, revision: 1) !== initial)
      let next = snapshot(pending)
      #expect(snapshot(result(.multilingual, ["1F375"])) !== next)
      let noMatches = snapshot(missing)
      #expect(snapshot(pending) === noMatches)
      #expect(noMatches.navigationLayout == initial.navigationLayout)
      let noAnswer = snapshot(query: "zzzzxxyy")
      #expect(snapshot(missing, query: "zzzzxxyy") === noAnswer)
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
        let content = MojiMojiContent(
          query: query, searchStore: store, usageStore: usage, catalog: catalog(),
          enabledSearchProviders: [.lexical, .miniLM],
          providerResults: [result(.miniLM, ["1F375", "2615", "1FA81"])])
        let values = content.navigationLayout.items.map(\.selection.value)
        #expect(Set(values.prefix(2)) == expected)
        #expect(!values.contains("🍵"))
      }
      #expect(EmojiSearchStore.literal(for: "😀😀")?.value == "😀")
      #expect(EmojiSearchStore.literal(for: "😀😍") == nil)
      #expect(EmojiSearchStore.literal(for: "👍👍🏻") == nil)
    }
  }

  @Test func missingModelsNeverAddASection() throws {
    try withStore { usage in
      let search = EmojiSearchStore()
      let catalog = catalog()
      func snapshot(_ query: String) -> MojiMojiContent {
        MojiMojiContent(
          query: query, searchStore: search, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.lexical, .miniLM, .multilingual],
          providerResults: [
            .init(provider: .multilingual, matches: [], issue: .init(.modelNotInstalled)),
            .init(provider: .miniLM, matches: [], isPending: true)
          ])
      }
      let answered = snapshot("avocado")
      #expect(answered.sections.count == 1)
      #expect(answered.navigationLayout.items.first?.selection.value == "🥑")
      #expect(snapshot("zzzzxxyy").sections.isEmpty)
    }
  }

  @Test func lateCloudAnswersNeverRerankLocalFamiliesOrOtherCloudSections() throws {
    try withStore { usage in
      let store = EmojiSearchStore()
      let catalog = catalog()
      func snapshot(_ results: [EmojiSearchProviderResult]) -> MojiMojiContent {
        MojiMojiContent(
          query: "coffee", searchStore: store, usageStore: usage, catalog: catalog,
          enabledSearchProviders: Set(EmojiSearchProvider.allCases),
          providerResults: [
            result(.miniLM, ["2615", "1FA81"]), result(.multilingual, ["1F375", "2615"])
          ] + results)
      }
      let pending = EmojiSearchProvider.online.map {
        EmojiSearchProviderResult(provider: $0, matches: [], isLoading: true)
      }
      let start = snapshot(pending)
      let localIDs = start.navigationLayout.items.map(\.id)
      #expect(start.sections.prefix(3).map(\.cloudProvider) == [.chatGPT, .openAI, .anthropic])
      #expect(start.sections.prefix(3).allSatisfy { $0.isLoading })
      let first = snapshot([result(.anthropic, ["2615", "1F375"]), pending[1], pending[0]])
      var navigation = MojiMojiNavigationState()
      let picked = try #require(first.sections.first { $0.cloudProvider == .anthropic }?.items.last)
      navigation.selectItemID(picked.id)
      let complete = snapshot([
        result(.openAI, ["1F375", "1F375", "2615"]), result(.anthropic, ["2615", "1F375"]),
        result(.chatGPT, ["1FA81", "2615"])
      ])
      #expect(start.sections.map(\.id) == complete.sections.map(\.id))
      #expect(complete.sections.dropFirst(3).flatMap(\.items).map(\.id) == localIDs)
      #expect(
        complete.sections.prefix(3).map { $0.items.map(\.selection.id) }
          == [["1FA81", "2615"], ["1F375", "2615"], ["2615", "1F375"]])
      navigation.update(for: complete, newQuery: false, navigating: true)
      #expect(navigation.selectedItemID == picked.id)
      #expect(navigation.resolvedSelection(in: complete.navigationLayout) == picked.selection)
      #expect(
        Set(complete.navigationLayout.items.map(\.id)).count
          == complete.navigationLayout.items.count)
    }
  }

  @Test func expansionKeepsReturnAndSurvivesLateRepliesUntilTheNextQuery() throws {
    try withStore { usage in
      let store = EmojiSearchStore()
      let catalog = catalog()
      let ids = ["1F375", "2615", "1FA81", "1F44D", "1F34E", "1F34F", "1F352", "1F349"]
      func snapshot(_ results: [EmojiSearchProviderResult]) -> MojiMojiContent {
        MojiMojiContent(
          query: "coffee", searchStore: store, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.lexical, .chatGPT, .openAI], providerResults: results)
      }
      let waiting = snapshot([])
      let first = snapshot([result(.openAI, ids)])
      let complete = snapshot([result(.openAI, ids), result(.chatGPT, ids)])
      let items = first.sections[1].items
      try #require(items.count == 8)
      var navigation = MojiMojiNavigationState()
      navigation.update(for: waiting, newQuery: true, navigating: false)
      let local = try #require(navigation.selectedItemID)
      navigation.update(for: first, newQuery: false, navigating: false)
      navigation.toggleExpansion(for: .openAI, in: first.navigationLayout)
      #expect(navigation.selectedItemID == local)
      #expect(navigation.resolvedSelection(in: first.navigationLayout)?.value == "☕")
      navigation.resetSelection(in: first.navigationLayout)
      #expect(navigation.selectedItemID == items[0].id)
      let moved = navigation.move(.down, in: first.navigationLayout)
      #expect(moved)
      #expect(navigation.selectedItemID == items[6].id)
      let onlyOpenAI = snapshot([result(.chatGPT, []), result(.openAI, ids)])
      navigation.update(for: onlyOpenAI, newQuery: false, navigating: true)
      #expect(navigation.selectedItemID == items[6].id)
      #expect(navigation.resolvedSelection(in: onlyOpenAI.navigationLayout)?.value == "🍒")
      navigation.update(for: complete, newQuery: false, navigating: true)
      #expect(navigation.selectedItemID == items[6].id)
      #expect(navigation.resolvedSelection(in: complete.navigationLayout)?.value == "🍒")
      #expect(navigation.expandedProviders == [.openAI])
      navigation.toggleExpansion(for: .chatGPT, in: complete.navigationLayout)
      navigation.selectItemID(local)
      let onlyPlan = snapshot([result(.chatGPT, ids), result(.openAI, [])])
      navigation.update(for: onlyPlan, newQuery: false, navigating: true)
      #expect(navigation.expandedProviders == [.chatGPT])
      #expect(navigation.selectedItemID == local)
      navigation.update(for: complete, newQuery: true, navigating: false)
      #expect(navigation.expandedProviders.isEmpty)
      #expect(navigation.selectedItemID == local)
    }
  }

  @Test func firstAvailableAnswerKeepsReturnUntilExplicitNavigation() throws {
    try withStore { usage in
      let store = EmojiSearchStore()
      let catalog = catalog()
      func snapshot(_ results: [EmojiSearchProviderResult]) -> MojiMojiContent {
        MojiMojiContent(
          query: "zzzzxxyy", searchStore: store, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.miniLM, .chatGPT, .openAI, .anthropic], providerResults: results
        )
      }
      var navigation = MojiMojiNavigationState()
      let start = snapshot([])
      navigation.update(for: start, newQuery: true, navigating: false)
      #expect(navigation.resolvedSelection(in: start.navigationLayout) == nil)
      let answers = [
        result(.anthropic, ["1F375"]), result(.chatGPT, ["1FA81"]),
        result(.miniLM, ["2615"]), result(.openAI, ["1F44D"])
      ]
      for count in 1...answers.count {
        let next = snapshot(Array(answers.prefix(count)))
        navigation.update(for: next, newQuery: false, navigating: false)
        #expect(navigation.resolvedSelection(in: next.navigationLayout)?.value == "🍵")
      }
      let layout = snapshot(answers).navigationLayout
      navigation.resetSelection(in: layout)
      #expect(navigation.resolvedSelection(in: layout)?.value == "🪁")
    }
  }

  @Test func fastCloudAnswersDoNotPinAWeakLocalLead() throws {
    try withStore { usage in
      let store = EmojiSearchStore()
      let catalog = catalog()
      func snapshot(_ results: [EmojiSearchProviderResult]) -> MojiMojiContent {
        MojiMojiContent(
          query: "quiet moment", searchStore: store, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.lexical, .miniLM, .multilingual, .openAI],
          providerResults: results)
      }
      let weak = snapshot([])
      let original = try #require(weak.navigationLayout.items.first)
      let cloud = result(.openAI, ["1F375"])
      let partial = snapshot([cloud])
      let complete = snapshot([
        cloud, result(.miniLM, ["1F62F"]), result(.multilingual, ["1F92B"])
      ])
      #expect(!weak.hasLeadingMatch)
      #expect(!partial.hasLeadingMatch)
      #expect(complete.hasLeadingMatch)
      #expect(complete.sections.last?.items.first?.selection.value == "🤫")
      for navigating in [false, true] {
        var navigation = MojiMojiNavigationState()
        navigation.update(for: weak, newQuery: true, navigating: false)
        navigation.update(for: partial, newQuery: false, navigating: navigating)
        #expect(navigation.selectedItemID == original.id)
        navigation.update(for: complete, newQuery: false, navigating: navigating)
        let expected = navigating ? original.selection.value : "🤫"
        #expect(navigation.resolvedSelection(in: complete.navigationLayout)?.value == expected)
      }
    }
  }

  @Test func cloudPlaceholdersDisappearWithoutChangingTheLocalReturnTarget() throws {
    try withStore { usage in
      let store = EmojiSearchStore()
      let catalog = catalog()
      func snapshot(_ cloud: [EmojiSearchProviderResult]) -> MojiMojiContent {
        MojiMojiContent(
          query: "coffee", searchStore: store, usageStore: usage, catalog: catalog,
          enabledSearchProviders: [.lexical, .chatGPT, .anthropic],
          providerResults: cloud)
      }
      let typing = snapshot([])
      let searching = snapshot([
        .init(provider: .chatGPT, matches: [], isLoading: true),
        .init(provider: .anthropic, matches: [], isPending: true)
      ])
      let empty = result(.chatGPT, [])
      let partial = snapshot([empty, .init(provider: .anthropic, matches: [], isLoading: true)])
      let failed = snapshot([
        empty, .init(provider: .anthropic, matches: [], issue: .init(.rejectedCredential))
      ])
      let success = snapshot([empty, result(.anthropic, ["2615", "1F375"])])
      #expect(typing.sections.prefix(2).map(\.cloudProvider) == [.chatGPT, .anthropic])
      #expect(typing.sections.prefix(2).allSatisfy { $0.isLoading && $0.isPending })
      #expect(searching.sections.prefix(2).map(\.isPending) == [false, true])
      #expect(searching.sections.prefix(2).allSatisfy { $0.isLoading })
      #expect(typing.navigationLayout == failed.navigationLayout)
      #expect(partial.sections.first?.cloudProvider == .anthropic)
      #expect(partial.sections.count == 2)
      #expect(partial.sections.map(\.id) == success.sections.map(\.id))
      #expect(failed.sections.count == 1)
      let local = try #require(failed.sections.first)
      #expect(local.title.isEmpty)
      #expect(partial.sections.last?.title == "Local")
      for navigating in [false, true] {
        var navigation = MojiMojiNavigationState()
        navigation.update(for: typing, newQuery: true, navigating: false)
        if navigating { navigation.selectItemID(local.items.last?.id) }
        let target = try #require(navigation.selectedItemID)
        for update in [searching, partial, failed, success] {
          navigation.update(for: update, newQuery: false, navigating: navigating)
          #expect(navigation.returnTargetID(in: update.navigationLayout) == target)
          #expect(navigation.resolvedSelection(in: update.navigationLayout) != nil)
        }
      }
    }
  }

  @Test func aMissHasNoSectionOrReturnTarget() throws {
    try withStore { usage in
      let content = MojiMojiContent(
        query: "zzzzzzzz", searchStore: EmojiSearchStore(), usageStore: usage, catalog: catalog(),
        enabledSearchProviders: Set(EmojiSearchProvider.allCases),
        providerResults: [
          result(.chatGPT, []), result(.openAI, ["unknown"]),
          .init(provider: .anthropic, matches: [], issue: .init(.offline)),
          .init(provider: .miniLM, matches: [], isLoading: true),
          .init(provider: .multilingual, matches: [], issue: .init(.modelNotInstalled))
        ])
      #expect(content.sections.isEmpty)
      #expect(content.navigationLayout.rows.isEmpty)
      #expect(MojiMojiNavigationState().returnTargetID(in: content.navigationLayout) == nil)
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
