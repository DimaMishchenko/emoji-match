import Foundation
import Observation

@Observable
final class EmojiAsyncSearchModel {
  private struct Key: Hashable {
    let query: String
    let localeIdentifier: String

    init(query: String, localeIdentifier: String) {
      self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
      self.localeIdentifier = localeIdentifier
    }
  }

  private struct CacheEntry {
    let matches: [EmojiSearchMatch]
    let insertedAt: ContinuousClock.Instant
  }

  private(set) var isLoading = false
  private(set) var failure: String?
  private(set) var issue: EmojiSearchIssue?
  private var visibleKey: Key?
  private var visibleMatches: [EmojiSearchMatch] = []
  @ObservationIgnored private var requestID: UInt = 0
  @ObservationIgnored private var nextExpiration: ContinuousClock.Instant?
  @ObservationIgnored private var operation: Task<[EmojiSearchMatch], Error>?
  @ObservationIgnored private var cache: [Key: CacheEntry] = [:]
  @ObservationIgnored private var recency: [Key] = []
  private let failureMessage: String
  private let search: @Sendable (String, String) async throws -> [EmojiSearchMatch]
  private let debounce: Duration
  private let encoder: EmojiSearchProvider?
  private let cacheCapacity: Int
  private let cacheTTL: Duration
  private let now: () -> ContinuousClock.Instant

  init(
    search: @escaping @Sendable (String, String) async throws -> [EmojiSearchMatch],
    debounce: Duration = .milliseconds(300),
    encoder: EmojiSearchProvider? = nil,
    failureMessage: String = "Online search is unavailable. Local results are still available.",
    cacheCapacity: Int = 64,
    cacheTTL: Duration = .seconds(300),
    now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }
  ) {
    self.search = search
    self.encoder = encoder
    self.failureMessage = failureMessage
    self.debounce = max(.zero, debounce)
    self.cacheCapacity = max(0, cacheCapacity)
    self.cacheTTL = max(.zero, cacheTTL)
    self.now = now
  }

  func delay(hasLocalResults: Bool) -> Duration {
    // Core ML cannot interrupt an in-flight prediction. Let ordinary typing
    // settle before starting E5 when the picker already has something to show.
    encoder == .multilingual && hasLocalResults ? .milliseconds(225) : debounce
  }

  func request(
    query: String, localeIdentifier: String,
    route: EmojiSemanticLanguageRouter.Route? = nil, hasLocalResults: Bool = false
  ) async {
    guard !Task.isCancelled else { return }
    cancel()
    guard EmojiSearchQuery.accepts(query) else {
      issue = EmojiSearchIssue(.inputTooLong)
      failure = issue?.message
      return
    }
    let key = Key(query: query, localeIdentifier: localeIdentifier)
    guard !key.query.isEmpty else {
      discardCache()
      return
    }
    let id = requestID
    if let encoder {
      let active: EmojiSemanticLanguageRouter.Route
      if let route {
        active = route
      } else {
        active = await EmojiSemanticLanguageRouter.Route(enabled: [encoder], query: key.query)
          .resolved()
      }
      guard !Task.isCancelled, requestID == id, active.allows(encoder, for: key.query) else {
        return
      }
    }
    visibleKey = key
    if let cached = cachedMatches(for: key) {
      visibleMatches = cached
      return
    }

    let search = search
    let debounce = delay(hasLocalResults: hasLocalResults)
    let task = Task {
      try await Task.sleep(for: debounce)
      try Task.checkCancellation()
      PickerPerformance.mark("ProviderStarted")
      defer { PickerPerformance.mark("ProviderFinished") }
      return try await search(key.query, key.localeIdentifier)
    }
    operation = task
    isLoading = true

    await withTaskCancellationHandler {
      do {
        let results = try await task.value
        guard requestID == id, !Task.isCancelled, !task.isCancelled else { return }
        visibleMatches = results
        store(results, for: key)
        isLoading = false
        operation = nil
      } catch {
        guard requestID == id, !Task.isCancelled, !task.isCancelled else { return }
        isLoading = false
        operation = nil
        if !(error is CancellationError) {
          issue = EmojiSearchIssue.from(error, fallbackMessage: failureMessage)
          failure = issue?.message
        }
      }
    } onCancel: {
      task.cancel()
      Task { @MainActor [weak self] in
        guard let self, self.requestID == id else { return }
        self.cancel()
      }
    }
  }

  func matches(for query: String, localeIdentifier: String) -> [EmojiSearchMatch] {
    guard EmojiSearchQuery.accepts(query) else { return [] }
    let key = Key(query: query, localeIdentifier: localeIdentifier)
    guard !key.query.isEmpty, visibleKey == key else { return [] }
    return visibleMatches
  }

  func result(
    for query: String, localeIdentifier: String, provider: EmojiSearchProvider
  ) -> EmojiSearchProviderResult {
    guard EmojiSearchQuery.accepts(query) else {
      return EmojiSearchProviderResult(provider: provider, matches: [])
    }
    let key = Key(query: query, localeIdentifier: localeIdentifier)
    guard !key.query.isEmpty else {
      return EmojiSearchProviderResult(provider: provider, matches: [])
    }
    guard visibleKey == key else {
      return EmojiSearchProviderResult(provider: provider, matches: [], isPending: true)
    }
    return EmojiSearchProviderResult(
      provider: provider, matches: visibleMatches, isLoading: isLoading, failure: failure,
      issue: issue)
  }

  func clear() {
    cancel()
    discardCache()
  }

  private func discardCache() {
    cache.removeAll()
    recency.removeAll()
    nextExpiration = nil
  }

  func cancel() {
    requestID &+= 1
    guard operation != nil || visibleKey != nil || issue != nil else { return }
    operation?.cancel()
    operation = nil
    visibleKey = nil
    visibleMatches = []
    isLoading = false
    failure = nil
    issue = nil
  }

  private func cachedMatches(for key: Key) -> [EmojiSearchMatch]? {
    let instant = now()
    if let nextExpiration, instant >= nextExpiration {
      cache = cache.filter { $0.value.insertedAt.duration(to: instant) < cacheTTL }
      recency.removeAll { cache[$0] == nil }
      self.nextExpiration = cache.values.map(\.insertedAt).min()?.advanced(by: cacheTTL)
    }
    guard let entry = cache[key] else { return nil }
    recency.removeAll { $0 == key }
    recency.append(key)
    return entry.matches
  }

  private func store(_ matches: [EmojiSearchMatch], for key: Key) {
    guard cacheCapacity > 0, cacheTTL > .zero else { return }
    let instant = now()
    if nextExpiration == nil { nextExpiration = instant.advanced(by: cacheTTL) }
    cache[key] = CacheEntry(matches: matches, insertedAt: instant)
    recency.removeAll { $0 == key }
    recency.append(key)
    while recency.count > cacheCapacity {
      cache[recency.removeFirst()] = nil
    }
  }
}
