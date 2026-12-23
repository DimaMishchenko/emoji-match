import Foundation
import Testing

@testable import MojiMoji

@Suite struct EmojiAsyncSearchModelTests {
  @Test func clearingDropsCachedQueriesWhileEditingCanReuseThem() async {
    let recorder = SearchRecorder(result: [Self.cat])
    let model = EmojiAsyncSearchModel(search: { await recorder.search($0, $1) }, debounce: .zero)
    await model.request(query: "cat", localeIdentifier: "en")
    model.cancel()
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(await recorder.calls.count == 1)
    model.clear()
    #expect(model.matches(for: "cat", localeIdentifier: "en").isEmpty)
    await model.request(query: "cat", localeIdentifier: "en")
    await model.request(query: "  ", localeIdentifier: "en")
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(await recorder.calls.count == 3)
  }

  @Test func staleRouteAndLiteralCannotDispatchToWrongEncoder() async {
    let recorder = SearchRecorder(result: [Self.cat])
    let model = EmojiAsyncSearchModel(
      search: { await recorder.search($0, $1) }, debounce: .zero, provider: .miniLM)
    let enabled = Set(EmojiSearchProvider.allCases)
    let disabled = EmojiSearchRoute(enabled: [.multilingual], query: "coffee")
    await model.request(query: "coffee", localeIdentifier: "en", route: disabled)
    let route = EmojiSearchRoute(enabled: enabled, query: "coffee")
    await model.request(query: "good morning", localeIdentifier: "en", route: route)
    await model.request(query: "Ранкова кава", localeIdentifier: "en", route: route)
    let literal = EmojiSearchRoute(enabled: enabled, query: "👍🏽")
    await model.request(query: "👍🏽", localeIdentifier: "en", route: literal)
    #expect(await recorder.calls.isEmpty)
    await model.request(query: " coffee ", localeIdentifier: "en", route: route)
    #expect(await recorder.calls.count == 1)
  }

  @Test func initialPrefillAndLaterEditsAreBothSearchQueries() async {
    let recorder = SearchRecorder(result: [Self.cat])
    let model = EmojiAsyncSearchModel(
      search: { await recorder.search($0, $1) }, debounce: .zero)
    await model.request(query: " selected phrase ", localeIdentifier: "en-GB")
    await model.request(query: "edited phrase", localeIdentifier: "en-GB")
    #expect(
      await recorder.calls == [
        .init(query: "selected phrase", locale: "en-GB"),
        .init(query: "edited phrase", locale: "en-GB")
      ])
    #expect(model.matches(for: "selected phrase", localeIdentifier: "en-GB").isEmpty)
    #expect(model.matches(for: "edited phrase", localeIdentifier: "en-GB") == [Self.cat])
  }

  @Test func cloudSnapshotsDistinguishTypingFromSearchingAndCachedResults() async throws {
    let provider = SearchProviderFixture()
    let model = EmojiAsyncSearchModel(
      search: { try await provider.search($0, $1) }, debounce: .milliseconds(300), provider: .openAI
    )
    func snapshot() -> EmojiSearchProviderResult {
      model.result(for: "cat", localeIdentifier: "en", provider: .openAI)
    }
    let waiting = Task { await model.request(query: "cat", localeIdentifier: "en") }
    try await waitUntil { model.isLoading }
    #expect(snapshot().isPending)
    #expect(!snapshot().isLoading)
    try await provider.waitForCalls(1)
    #expect(!snapshot().isPending)
    #expect(snapshot().isLoading)
    await provider.complete(0, with: .success([Self.cat]))
    await waiting.value
    let completed = snapshot()
    #expect(!completed.isPending && !completed.isLoading)
    #expect(completed.matches == [Self.cat])
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(snapshot() == completed)
    #expect(await provider.calls.count == 1)
  }

  @Test func debounceAndWhitespacePreventDispatch() async throws {
    let provider = SearchProviderFixture()
    let model = EmojiAsyncSearchModel(
      search: { try await provider.search($0, $1) }, debounce: .milliseconds(40))
    let pending = Task { await model.request(query: "first", localeIdentifier: "en") }
    try await waitUntil { model.isLoading }
    await model.request(query: " \n\t ", localeIdentifier: "en")
    await pending.value
    try await Task.sleep(for: .milliseconds(60))
    #expect(await provider.calls.isEmpty)
    #expect(!model.isLoading)
    #expect(model.issue == nil)
    #expect(model.matches(for: "first", localeIdentifier: "en").isEmpty)

    let settled = Task { await model.request(query: "ordinary cat", localeIdentifier: "en") }
    try await provider.waitForCalls(1)
    await provider.complete(0, with: .success([Self.cat]))
    await settled.value
    #expect(model.matches(for: "ordinary cat", localeIdentifier: "en") == [Self.cat])
  }

  @Test func noncooperativeOldSuccessCannotReplaceNewResultsOrPopulateCache() async throws {
    let provider = SearchProviderFixture()
    let model = EmojiAsyncSearchModel(
      search: { try await provider.search($0, $1) }, debounce: .zero)
    let old = Task { await model.request(query: "old", localeIdentifier: "en") }
    try await provider.waitForCalls(1)
    let current = Task { await model.request(query: "new", localeIdentifier: "en") }
    try await provider.waitForCalls(2)
    await provider.complete(1, with: .success([Self.cat]))
    await current.value
    await provider.complete(0, with: .success([Self.dog]))
    await old.value
    #expect(model.matches(for: "new", localeIdentifier: "en") == [Self.cat])
    #expect(model.issue == nil)
    #expect(!model.isLoading)

    let retry = Task { await model.request(query: "old", localeIdentifier: "en") }
    try await provider.waitForCalls(3)
    await provider.complete(2, with: .success([]))
    await retry.value
  }

  @Test func obsoleteFailureDoesNotStopCurrentLoadingOrPublishAnError() async throws {
    let provider = SearchProviderFixture()
    let model = EmojiAsyncSearchModel(
      search: { try await provider.search($0, $1) }, debounce: .zero)
    let old = Task { await model.request(query: "old", localeIdentifier: "en") }
    try await provider.waitForCalls(1)
    let current = Task { await model.request(query: "current", localeIdentifier: "en") }
    try await provider.waitForCalls(2)
    await provider.complete(0, with: .failure(SearchFixtureError.privateServerBody))
    await old.value
    #expect(model.isLoading)
    #expect(model.issue == nil)
    await provider.complete(1, with: .success([Self.cat]))
    await current.value
    #expect(model.issue == nil)
  }

  @Test func currentFailureUsesOwnedIssueAndOldFailureCannotOverwriteIt() async throws {
    let provider = SearchProviderFixture()
    let model = EmojiAsyncSearchModel(
      search: { try await provider.search($0, $1) }, debounce: .zero)
    let old = Task { await model.request(query: "old", localeIdentifier: "en") }
    try await provider.waitForCalls(1)
    let current = Task { await model.request(query: "current", localeIdentifier: "en") }
    try await provider.waitForCalls(2)
    await provider.complete(1, with: .failure(SearchFixtureError.privateServerBody))
    await current.value
    #expect(model.issue?.kind == .unavailable)
    #expect(!model.isLoading)
    #expect(model.matches(for: "current", localeIdentifier: "en").isEmpty)
    await provider.complete(0, with: .failure(CancellationError()))
    await old.value
    #expect(model.issue?.kind == .unavailable)
    await model.request(query: "", localeIdentifier: "en")
    #expect(model.issue == nil)
  }

  @Test func cachePreservesFullPhraseLocaleAndUsesBoundedLeastRecentEntries() async {
    let recorder = SearchRecorder(result: [Self.cat])
    let model = EmojiAsyncSearchModel(
      search: { await recorder.search($0, $1) }, debounce: .zero, cacheCapacity: 2)
    await model.request(query: "  cat with a hat \n", localeIdentifier: "en")
    await model.request(query: "cat with a hat", localeIdentifier: "fr")
    await model.request(query: "cat with a hat", localeIdentifier: "en")
    #expect(await recorder.calls.count == 2)
    await model.request(query: "cat", localeIdentifier: "en")
    await model.request(query: "cat with a hat", localeIdentifier: "en")
    #expect(await recorder.calls.count == 3)
    await model.request(query: "cat with a hat", localeIdentifier: "fr")
    #expect(
      await recorder.calls == [
        .init(query: "cat with a hat", locale: "en"),
        .init(query: "cat with a hat", locale: "fr"),
        .init(query: "cat", locale: "en"),
        .init(query: "cat with a hat", locale: "fr")
      ])
  }

  @Test func cacheExpiresAtTTLAndCanBeDisabled() async {
    let clock = SearchClockFixture()
    let recorder = SearchRecorder(result: [])
    let model = EmojiAsyncSearchModel(
      search: { await recorder.search($0, $1) }, debounce: .zero,
      cacheTTL: .seconds(10), now: { clock.instant })
    await model.request(query: "cat", localeIdentifier: "en")
    clock.instant += .seconds(9)
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(await recorder.calls.count == 1)
    clock.instant += .seconds(1)
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(await recorder.calls.count == 2)
    let uncached = EmojiAsyncSearchModel(
      search: { await recorder.search($0, $1) }, debounce: .zero, cacheCapacity: 0)
    await uncached.request(query: "cat", localeIdentifier: "en")
    await uncached.request(query: "cat", localeIdentifier: "en")
    #expect(await recorder.calls.count == 4)
  }

  @Test func visibleResultsMatchQueryAndLocaleBeforeAnotherRequestStarts() async {
    let result = [Self.cat]
    let model = EmojiAsyncSearchModel(search: { _, _ in result }, debounce: .zero)
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(model.matches(for: " cat \n", localeIdentifier: "en") == result)
    #expect(model.matches(for: "cat with hat", localeIdentifier: "en").isEmpty)
    #expect(model.matches(for: "cat", localeIdentifier: "fr").isEmpty)
    #expect(model.matches(for: " \n", localeIdentifier: "en").isEmpty)
    #expect(model.matches(for: "cat", localeIdentifier: "en") == result)
  }

  @Test func providerSnapshotsHideStaleLoadingAndFailureAsWellAsMatches() async throws {
    let provider = SearchProviderFixture()
    let model = EmojiAsyncSearchModel(
      search: { try await provider.search($0, $1) }, debounce: .zero)
    let pending = Task { await model.request(query: "cat", localeIdentifier: "en") }
    try await provider.waitForCalls(1)
    #expect(model.result(for: "cat", localeIdentifier: "en", provider: .openAI).isLoading)
    for (query, locale) in [("dog", "en"), ("cat", "fr"), ("", "en")] {
      #expect(
        model.result(for: query, localeIdentifier: locale, provider: .openAI)
          == EmojiSearchProviderResult(provider: .openAI, matches: [], isPending: !query.isEmpty))
    }
    await provider.complete(0, with: .failure(SearchFixtureError.privateServerBody))
    await pending.value
    #expect(
      model.result(for: "cat", localeIdentifier: "en", provider: .openAI).issue?.kind
        == .unavailable)
    #expect(model.result(for: "dog", localeIdentifier: "en", provider: .openAI).issue == nil)
    model.cancel()
    #expect(model.result(for: "cat", localeIdentifier: "en", provider: .openAI).issue == nil)
  }

  @Test func dismissRejectsPendingResultsAndRetainsUsefulCache() async throws {
    let provider = SearchProviderFixture()
    let model = EmojiAsyncSearchModel(
      search: { try await provider.search($0, $1) }, debounce: .zero)
    let cached = Task { await model.request(query: "cached", localeIdentifier: "en") }
    try await provider.waitForCalls(1)
    await provider.complete(0, with: .success([Self.cat]))
    await cached.value
    let pending = Task { await model.request(query: "pending", localeIdentifier: "en") }
    try await provider.waitForCalls(2)
    model.cancel()
    #expect(!model.isLoading)
    #expect(model.matches(for: "cached", localeIdentifier: "en").isEmpty)
    await provider.complete(1, with: .success([Self.dog]))
    await pending.value
    #expect(model.matches(for: "pending", localeIdentifier: "en").isEmpty)
    #expect(model.issue == nil)
    await model.request(query: "cached", localeIdentifier: "en")
    #expect(model.matches(for: "cached", localeIdentifier: "en") == [Self.cat])
    #expect(await provider.calls.count == 2)
  }

  @Test func callerCancellationInvalidatesANoncooperativeOperation() async throws {
    let provider = SearchProviderFixture()
    let model = EmojiAsyncSearchModel(
      search: { try await provider.search($0, $1) }, debounce: .zero)
    let pending = Task { await model.request(query: "cat", localeIdentifier: "en") }
    try await provider.waitForCalls(1)
    pending.cancel()
    try await waitUntil { !model.isLoading }
    await provider.complete(0, with: .failure(SearchFixtureError.privateServerBody))
    await pending.value
    #expect(model.issue == nil)
    #expect(model.matches(for: "cat", localeIdentifier: "en").isEmpty)
  }

  @Test func oversizedRawInputIsRejectedBeforeNormalizationCachingOrDispatch() async {
    let recorder = SearchRecorder(result: [Self.cat])
    let model = EmojiAsyncSearchModel(
      search: { await recorder.search($0, $1) }, debounce: .zero)
    await model.request(query: "cat", localeIdentifier: "en")
    await model.request(query: String(repeating: " ", count: 2001) + "cat", localeIdentifier: "en")
    #expect(model.issue == EmojiSearchIssue(.inputTooLong))
    #expect(!model.isLoading)
    #expect(await recorder.calls.count == 1)
    #expect(model.matches(for: "cat", localeIdentifier: "en").isEmpty)
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(model.issue == nil)
    #expect(model.matches(for: "cat", localeIdentifier: "en") == [Self.cat])
    #expect(await recorder.calls.count == 1)
  }

  @Test func typedIssueSurvivesNoncooperativeStaleFailureAndClearsOnCancel() async throws {
    let provider = SearchProviderFixture()
    let model = EmojiAsyncSearchModel(
      search: { try await provider.search($0, $1) }, debounce: .zero)
    let old = Task { await model.request(query: "old", localeIdentifier: "en") }
    try await provider.waitForCalls(1)
    let current = Task { await model.request(query: "new", localeIdentifier: "en") }
    try await provider.waitForCalls(2)
    let expected = EmojiSearchIssue(.rateLimited, retryAt: Date(timeIntervalSince1970: 5000))
    await provider.complete(1, with: .failure(expected))
    await current.value
    await provider.complete(0, with: .failure(EmojiSearchIssue(.rejectedCredential)))
    await old.value
    #expect(model.issue == expected)
    #expect(model.result(for: "new", localeIdentifier: "en", provider: .openAI).issue == expected)
    #expect(!model.result(for: "new", localeIdentifier: "en", provider: .openAI).isPending)
    #expect(model.result(for: "old", localeIdentifier: "en", provider: .openAI).isPending)
    #expect(model.result(for: "old", localeIdentifier: "en", provider: .openAI).issue == nil)
    model.cancel()
    #expect(model.issue == nil)
  }

  @Test func providerIssuesMapToOwnedKindsAndDiscardUnknownErrors() async {
    let cases: [(any Error, EmojiSearchIssue.Kind)] = [
      (EmojiOnlineSearchError.httpStatus(401), .rejectedCredential),
      (EmojiOnlineSearchError.httpStatus(403), .insufficientPermission),
      (EmojiOnlineSearchError.httpStatus(404), .modelUnavailable),
      (EmojiOnlineSearchError.timedOut, .timedOut),
      (EmojiOnlineSearchError.offline, .offline),
      (EmojiOnlineSearchError.refusal, .refusal),
      (EmojiOnlineSearchError.malformedResponse, .malformedResponse),
      (URLError(.notConnectedToInternet), .offline)
    ]
    for (error, kind) in cases {
      let model = EmojiAsyncSearchModel(search: { _, _ in throw error }, debounce: .zero)
      await model.request(query: "cat", localeIdentifier: "en")
      #expect(model.issue?.kind == kind)
    }
    let model = EmojiAsyncSearchModel(
      search: { _, _ in throw SearchFixtureError.privateServerBody }, debounce: .zero)
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(model.issue == EmojiSearchIssue(.unavailable))
  }

  @Test(arguments: [
    EmojiSearchIssue.Kind.signIn, .rejectedCredential, .insufficientPermission,
    .quotaExceeded, .billingProblem, .planPermission, .planLimit, .planRestricted,
    .planConfiguration
  ])
  func blockedConnectionSkipsNewRowsAndRequestsForThisPicker(kind: EmojiSearchIssue.Kind) async {
    let recorder = SearchRecorder(result: [])
    let model = EmojiAsyncSearchModel(
      search: { query, locale in
        _ = await recorder.search(query, locale)
        throw EmojiSearchIssue(kind)
      }, debounce: .zero, provider: .chatGPT)
    await model.request(query: "fruit", localeIdentifier: "en")
    model.cancel()
    let snapshot = model.result(for: "tea", localeIdentifier: "en", provider: .chatGPT)
    #expect(!snapshot.isPending && !snapshot.isLoading)
    #expect(snapshot.issue?.kind == kind)
    #expect(model.result(for: "", localeIdentifier: "en", provider: .chatGPT).issue == nil)
    model.clear()
    await model.request(query: "tea", localeIdentifier: "en")
    #expect(model.issue?.kind == kind)
    #expect(await recorder.calls.count == 1)
    model.invalidate()
    #expect(model.result(for: "tea", localeIdentifier: "en", provider: .chatGPT).issue == nil)
  }

  @Test(arguments: [
    EmojiSearchIssue.Kind.offline, .timedOut, .rateLimited, .unavailable, .unreadableCredential
  ])
  func transientFailureAllowsTheNextQuery(kind: EmojiSearchIssue.Kind) async {
    let model = EmojiAsyncSearchModel(
      search: { query, _ in
        if query == "first" { throw EmojiSearchIssue(kind) }
        return [Self.cat]
      }, debounce: .zero, provider: .openAI)
    await model.request(query: "first", localeIdentifier: "en")
    #expect(model.issue?.kind == kind)
    #expect(model.result(for: "cat", localeIdentifier: "en", provider: .openAI).isPending)
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(model.issue == nil)
    #expect(model.matches(for: "cat", localeIdentifier: "en") == [Self.cat])
  }

  private static let cat = EmojiSearchMatch(id: "1F408", value: "🐈", score: 0.9, sourceURLs: [])
  private static let dog = EmojiSearchMatch(id: "1F415", value: "🐕", score: 0.8, sourceURLs: [])

  private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while !condition() {
      guard ContinuousClock.now < deadline else { throw SearchFixtureError.timeout }
      try await Task.sleep(for: .milliseconds(1))
    }
  }
}

private struct SearchCall: Equatable, Sendable {
  let query: String
  let locale: String
}

private enum SearchFixtureError: Error {
  case privateServerBody
  case timeout
}

private final class SearchClockFixture {
  var instant = ContinuousClock.now
}

private actor SearchRecorder {
  private(set) var calls: [SearchCall] = []
  private let result: [EmojiSearchMatch]

  init(result: [EmojiSearchMatch]) {
    self.result = result
  }

  func search(_ query: String, _ locale: String) -> [EmojiSearchMatch] {
    calls.append(SearchCall(query: query, locale: locale))
    return result
  }
}

private actor SearchProviderFixture {
  private(set) var calls: [SearchCall] = []
  private var continuations: [Int: CheckedContinuation<[EmojiSearchMatch], Error>] = [:]

  func search(_ query: String, _ locale: String) async throws -> [EmojiSearchMatch] {
    let index = calls.count
    calls.append(SearchCall(query: query, locale: locale))
    return try await withCheckedThrowingContinuation { continuations[index] = $0 }
  }

  func complete(_ index: Int, with result: Result<[EmojiSearchMatch], Error>) {
    continuations.removeValue(forKey: index)?.resume(with: result)
  }

  func waitForCalls(_ count: Int) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while calls.count < count {
      guard ContinuousClock.now < deadline else { throw SearchFixtureError.timeout }
      try await Task.sleep(for: .milliseconds(1))
    }
  }
}
