import Foundation
import NaturalLanguage
import Observation

enum PickerRecommendation: String {
  case cloud, multilingual

  @concurrent nonisolated static func isMultilingualQuery(_ query: String) async -> Bool {
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(query)
    guard let language = recognizer.dominantLanguage, language != .english,
      language != .undetermined
    else { return false }
    return recognizer.languageHypotheses(withMaximum: 1)[language, default: 0] >= 0.6
  }
}

struct PickerRepair: Hashable {
  enum Action: String {
    case signIn, updateKey, keyAccess, allowPlan, usage, quota, billing, retry

    var title: String {
      switch self {
      case .signIn: "Sign In…"
      case .updateKey, .keyAccess: "Update…"
      case .allowPlan, .billing: "Review…"
      case .usage: "Usage…"
      case .quota: "Billing…"
      case .retry: "Retry"
      }
    }
  }

  let provider: EmojiSearchProvider
  let action: Action

  init?(_ result: EmojiSearchProviderResult, allowRetry: Bool) {
    guard result.provider.isOnline, let issue = result.issue,
      !result.isPending, !result.isLoading
    else { return nil }
    provider = result.provider
    switch (result.provider, issue.kind) {
    case (.chatGPT, .signIn): action = .signIn
    case (.chatGPT, .planPermission): action = .allowPlan
    case (.chatGPT, .planLimit): action = .usage
    case (_, .rejectedCredential) where provider.usesAPIKey: action = .updateKey
    case (_, .insufficientPermission) where provider.usesAPIKey: action = .keyAccess
    case (_, .quotaExceeded) where provider.usesAPIKey: action = .quota
    case (.anthropic, .billingProblem): action = .billing
    case (_, .timedOut) where allowRetry: action = .retry
    default: return nil
    }
  }

  fileprivate var key: String { provider.rawValue + "." + action.rawValue }
}

struct PickerSearchFeedback: Equatable {
  let repairs: [PickerRepair]
  let canRecommend: Bool

  init(
    results: [EmojiSearchProviderResult], hasMatches: Bool, preparing: Bool, prefilled: Bool
  ) {
    let miss = !hasMatches && !preparing && !results.contains { $0.isPending || $0.isLoading }
    let failure = results.contains { $0.issue != nil }
    canRecommend = miss && !prefilled && !failure
    let actions = results.compactMap { PickerRepair($0, allowRetry: miss) }
    let persistent = actions.filter { $0.action != .retry }
    repairs = persistent.isEmpty ? Array(actions.prefix(1)) : persistent
  }
}

@Observable
final class PickerHintHistory {
  private struct State: Codable {
    var nextRecommendation: Date?
    var snoozedTips: [String: Date] = [:]
    var snoozedRepairs: [String: Date] = [:]
  }

  private let defaults: UserDefaults
  private let key: String
  private var state: State
  private static let day: TimeInterval = 24 * 60 * 60

  init(defaults: UserDefaults, key: String) {
    self.defaults = defaults
    self.key = key
    state =
      defaults.data(forKey: key)
      .flatMap {
        try? JSONDecoder().decode(State.self, from: $0)
      } ?? State()
  }

  func recommendation(cloud: Bool, multilingual: Bool, now: Date = .now) -> PickerRecommendation? {
    guard state.nextRecommendation.map({ now >= $0 }) ?? true else { return nil }
    if cloud && canShow(.cloud, now: now) { return .cloud }
    if multilingual && canShow(.multilingual, now: now) { return .multilingual }
    return nil
  }

  private func canShow(_ tip: PickerRecommendation, now: Date) -> Bool {
    state.snoozedTips[tip.rawValue].map { now >= $0 } ?? true
  }

  func didPresentRecommendation(now: Date = .now) {
    state.nextRecommendation = now.addingTimeInterval(Self.day)
    save()
  }

  func snoozeRecommendation(_ tip: PickerRecommendation, now: Date = .now) {
    state.snoozedTips[tip.rawValue] = now.addingTimeInterval(30 * Self.day)
    state.nextRecommendation = nil
    save()
  }

  func isVisible(_ repair: PickerRepair, now: Date = .now) -> Bool {
    state.snoozedRepairs[repair.key].map { now >= $0 } ?? true
  }

  func snooze(_ repairs: [PickerRepair], now: Date = .now) {
    for repair in repairs {
      state.snoozedRepairs[repair.key] = now.addingTimeInterval(Self.day)
    }
    save()
  }

  func clearRepairs(for provider: EmojiSearchProvider) {
    let remaining = state.snoozedRepairs.filter { !$0.key.hasPrefix(provider.rawValue + ".") }
    guard remaining.count != state.snoozedRepairs.count else { return }
    state.snoozedRepairs = remaining
    save()
  }

  private func save() {
    if let data = try? JSONEncoder().encode(state) { defaults.set(data, forKey: key) }
  }
}
