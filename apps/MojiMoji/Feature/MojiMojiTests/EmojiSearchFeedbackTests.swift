import Foundation
import Testing

@testable import MojiMoji

struct EmojiSearchFeedbackTests {
  @Test func localModelsDoNotDelayKeywordsOrReserveRows() throws {
    try withStore { store in
      let search = EmojiSearchStore()
      let pending = EmojiSearchProviderResult(provider: .miniLM, matches: [], isPending: true)
      let immediate = MojiMojiContent(
        query: "coffee", searchStore: search, usageStore: store,
        enabledSearchProviders: [.lexical, .miniLM],
        providerResults: [pending])
      #expect(immediate.navigationLayout.items.first?.selection.value == "☕")
      #expect(immediate.sections.count == 1)
    }
  }

  @Test func onlyPendingCloudWorkReservesSpace() throws {
    try withStore { store in
      for result in [
        EmojiSearchProviderResult(provider: .openAI, matches: [], isPending: true),
        EmojiSearchProviderResult(provider: .openAI, matches: [], isLoading: true)
      ] {
        let pending = content(store: store, results: [result])
        #expect(pending.sections.count == 1)
        #expect(pending.sections.first?.isLoading == true)
        #expect(pending.sections.first?.isPending == result.isPending)
        #expect(pending.navigationLayout.items.isEmpty)
      }
      let empty = content(
        store: store, results: [.init(provider: .openAI, matches: [])])
      #expect(empty.sections.isEmpty)
    }
  }

  @Test func pendingOrProtectedSearchNeverSuggestsSetup() {
    let pending = EmojiSearchProviderResult(provider: .anthropic, matches: [], isPending: true)
    let loading = EmojiSearchProviderResult(provider: .miniLM, matches: [], isLoading: true)
    #expect(!feedback([pending]).canRecommend)
    #expect(!feedback([loading]).canRecommend)
    #expect(!feedback([], preparing: true).canRecommend)
    #expect(!feedback([], hasMatches: true).canRecommend)
    #expect(!feedback([], prefilled: true).canRecommend)
    #expect(feedback([]).canRecommend)
  }

  @Test func silentFailuresDoNotBecomeRecommendations() {
    for kind in [
      EmojiSearchIssue.Kind.offline, .rateLimited, .malformedResponse, .unavailable,
      .refusal, .modelUnavailable, .inputTooLong, .planRestricted, .planConfiguration,
      .connectionStorage
    ] {
      let result = feedback([failure(.chatGPT, kind)])
      #expect(result.repairs.isEmpty)
      #expect(!result.canRecommend)
    }
    for provider in [EmojiSearchProvider.openAI, .anthropic] {
      let result = feedback([failure(provider, .unreadableCredential)])
      #expect(result.repairs.isEmpty)
      #expect(!result.canRecommend)
    }
    for kind in [EmojiSearchIssue.Kind.modelNotInstalled, .modelUnavailable] {
      let result = feedback([failure(.multilingual, kind)])
      #expect(result.repairs.isEmpty)
      #expect(!result.canRecommend)
    }
  }

  @Test func connectionRepairsStayActionableWithoutHidingOtherSources() throws {
    let answers = [failure(.chatGPT, .signIn), failure(.openAI, .rejectedCredential)]
    let repairs = feedback(answers, hasMatches: true).repairs
    #expect(repairs.map(\.action) == [.signIn, .updateKey])
    #expect(repairs.map(\.provider) == [.chatGPT, .openAI])
    #expect(PickerHint.connectionHints(repairs) == repairs.map(PickerHint.repair))
    let three = feedback(answers + [failure(.anthropic, .quotaExceeded)]).repairs
    #expect(PickerHint.connectionHints(three) == [.reviewConnections(three)])
    try withStore { store in
      let valid = EmojiSearchMatch(id: "2615", value: "☕", score: 1, sourceURLs: [])
      let content = MojiMojiContent(
        query: "zzzzzz", searchStore: EmojiSearchStore(), usageStore: store,
        enabledSearchProviders: [.miniLM, .openAI, .chatGPT],
        providerResults: answers + [.init(provider: .miniLM, matches: [valid])])
      #expect(content.navigationLayout.items.map(\.selection.id) == ["2615"])
      #expect(content.sections.map(\.title) == [""])
    }
  }

  @Test func timeoutRetryIsOnlyOfferedForAnOtherwiseCompleteMiss() {
    let timeout = failure(.chatGPT, .timedOut)
    #expect(feedback([timeout]).repairs.map(\.action) == [.retry])
    #expect(feedback([timeout, failure(.openAI, .timedOut)]).repairs.count == 1)
    #expect(feedback([timeout], hasMatches: true).repairs.isEmpty)
    #expect(feedback([timeout], preparing: true).repairs.isEmpty)
    #expect(
      feedback([timeout, .init(provider: .openAI, matches: [], isPending: true)]).repairs.isEmpty)
    #expect(
      feedback([timeout, failure(.openAI, .rejectedCredential)]).repairs.map(\.action) == [
        .updateKey
      ]
    )
    #expect(
      feedback([failure(.chatGPT, .planLimit)], hasMatches: true).repairs.map(\.action) == [.usage])
  }

  @Test func ignoredSuggestionsShareOneDayWhileSnoozesAreIndependent() throws {
    try withHistory { load, now in
      let day: TimeInterval = 86_400
      let first = load()
      #expect(first.recommendation(cloud: true, multilingual: true, now: now) == .cloud)
      first.didPresentRecommendation(now: now)
      #expect(load().recommendation(cloud: true, multilingual: true, now: now + day - 1) == nil)
      #expect(load().recommendation(cloud: true, multilingual: true, now: now + day) == .cloud)
      load().snoozeRecommendation(.cloud, now: now)
      #expect(load().recommendation(cloud: true, multilingual: false, now: now + 1) == nil)
      #expect(load().recommendation(cloud: true, multilingual: true, now: now + 1) == .multilingual)
      load().snoozeRecommendation(.multilingual, now: now + day)
      #expect(
        load().recommendation(cloud: true, multilingual: true, now: now + 30 * day - 1) == nil)
      #expect(load().recommendation(cloud: true, multilingual: true, now: now + 30 * day) == .cloud)
      load().snoozeRecommendation(.cloud, now: now + 30 * day)
      #expect(
        load().recommendation(cloud: true, multilingual: true, now: now + 31 * day) == .multilingual
      )
      #expect(load().recommendation(cloud: true, multilingual: true, now: now + 60 * day) == .cloud)
    }
  }

  @Test func repairsRequireAnActionForTheCorrectBillingPath() {
    for provider in [EmojiSearchProvider.openAI, .anthropic] {
      #expect(
        feedback([failure(provider, .quotaExceeded)], hasMatches: true).repairs.map(\.action) == [
          .quota
        ])
      #expect(
        feedback([failure(provider, .insufficientPermission)]).repairs.map(\.action) == [.keyAccess]
      )
      #expect(feedback([failure(provider, .planLimit)]).repairs.isEmpty)
      #expect(feedback([failure(provider, .rateLimited)]).repairs.isEmpty)
    }
    #expect(feedback([failure(.chatGPT, .quotaExceeded)]).repairs.isEmpty)
    #expect(feedback([failure(.anthropic, .billingProblem)]).repairs.map(\.action) == [.billing])
    #expect(feedback([failure(.openAI, .billingProblem)]).repairs.isEmpty)
    #expect(feedback([failure(.chatGPT, .planPermission)]).repairs.map(\.action) == [.allowPlan])
  }

  @Test func repairsAreQuietPerConnectionUntilTomorrowOrRecovery() throws {
    try withHistory { load, now in
      let credentials = feedback([
        failure(.openAI, .rejectedCredential), failure(.anthropic, .rejectedCredential)
      ])
      .repairs
      let other = try #require(feedback([failure(.openAI, .quotaExceeded)]).repairs.first)
      load().snooze([credentials[0]], now: now)
      #expect(!load().isVisible(credentials[0], now: now + 86_399))
      #expect(load().isVisible(credentials[1], now: now))
      #expect(load().isVisible(other, now: now))
      #expect(load().isVisible(credentials[0], now: now + 86_400))
      load().snooze(credentials, now: now)
      load().clearRepairs(for: .openAI)
      #expect(load().isVisible(credentials[0], now: now))
      #expect(!load().isVisible(credentials[1], now: now))
    }
  }

  private func feedback(
    _ answers: [EmojiSearchProviderResult], hasMatches: Bool = false,
    preparing: Bool = false, prefilled: Bool = false
  ) -> PickerSearchFeedback {
    PickerSearchFeedback(
      results: answers, hasMatches: hasMatches, preparing: preparing, prefilled: prefilled)
  }

  private func failure(
    _ source: EmojiSearchProvider, _ kind: EmojiSearchIssue.Kind
  ) -> EmojiSearchProviderResult {
    .init(provider: source, matches: [], issue: .init(kind))
  }

  private func withHistory(_ operation: (() -> PickerHintHistory, Date) throws -> Void) throws {
    let suite = "MojiMoji.HintHistory.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try operation(
      { PickerHintHistory(defaults: defaults, key: "history") }, Date(timeIntervalSince1970: 123456)
    )
  }

  @Test func rawInputLimitsCoverWordsWhitespaceAndCombiningSequences() {
    #expect(EmojiSearchQuery.accepts(String(repeating: "a", count: 256)))
    #expect(EmojiSearchQuery.accepts(String(repeating: "😀", count: 256)))
    #expect(!EmojiSearchQuery.accepts(String(repeating: "a", count: 257)))
    #expect(!EmojiSearchQuery.accepts(String(repeating: " ", count: 100_000)))
    #expect(!EmojiSearchQuery.accepts(String(repeating: "e\u{301}", count: 1_001)))
    #expect(EmojiSearchQuery.normalized("  coffee \n") == "coffee")
  }

  private func content(
    store: EmojiUsageStore, results: [EmojiSearchProviderResult]
  )
    -> MojiMojiContent
  {
    MojiMojiContent(
      query: "zzzzzz", searchStore: EmojiSearchStore(), usageStore: store,
      enabledSearchProviders: [.openAI],
      providerResults: results)
  }

  private func withStore(_ operation: (EmojiUsageStore) throws -> Void) throws {
    let suite = "MojiMoji.SearchFeedback.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    try operation(EmojiUsageStore(defaults: defaults, libraryDirectory: directory))
  }
}
