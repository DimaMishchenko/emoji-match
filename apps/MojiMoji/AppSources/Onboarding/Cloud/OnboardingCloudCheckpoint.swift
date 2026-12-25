import Foundation

nonisolated enum OnboardingCloudCheckpoint: Codable, Equatable {
  case intro
  case chatGPT(OnboardingRecommendation)
  case review(account: UUID, preferred: OnboardingRecommendation)
  case notice(account: UUID, model: OnboardingRecommendation)
  case api(OnboardingAPI, from: OnboardingRecommendation?)
}

nonisolated enum OnboardingRecommendation: String, Codable, CaseIterable {
  case luna = "gpt-6-luna"
  case sol = "gpt-6.2-sol"

  var name: String {
    switch self {
    case .luna: "Luna"
    case .sol: "Sol"
    }
  }

  var weeklyExample: String {
    switch self {
    case .luna: "≈0.01%"
    case .sol: "≈0.27%"
    }
  }
}

nonisolated enum OnboardingAPI: String, Codable, CaseIterable {
  case openAI, anthropic

  init?(_ provider: EmojiSearchProvider) {
    switch provider {
    case .openAI: self = .openAI
    case .anthropic: self = .anthropic
    default: return nil
    }
  }

  var provider: EmojiSearchProvider {
    self == .openAI ? .openAI : .anthropic
  }

  var name: String { provider.shortName }

  var defaultModel: CloudSearchModel {
    let api: EmojiAPIKeySearchProvider.API = self == .openAI ? .openAI : .anthropic
    return api.defaultModel
  }

  struct Recommendation: Identifiable {
    let model: CloudSearchModel
    let price: String
    var id: String { model.id }
  }

  var recommendations: [Recommendation] {
    switch self {
    case .openAI:
      [
        Recommendation(model: defaultModel, price: "3¢"),
        Recommendation(model: .init(apiID: CloudSearchModel.sol, name: "GPT-6.2 Sol"), price: "55¢")
      ]
    case .anthropic:
      [
        Recommendation(model: defaultModel, price: "5¢"),
        Recommendation(
          model: .init(apiID: CloudSearchModel.sonnet, name: "Claude Sonnet 5.6", lowEffort: true),
          price: "$1.29")
      ]
    }
  }

  func estimate(for model: CloudSearchModel, speed: SearchResponseSpeed) -> String {
    guard speed == .standard, let price = recommendations.first(where: { $0.id == model.id })?.price
    else {
      return "\(model.name) · \(name) API billing"
    }
    let label = model.id == CloudSearchModel.luna ? "Luna" : model.name
    return "\(label) · ≈\(price) for 1,000 requests a month"
  }

  var keysURL: URL? {
    switch self {
    case .openAI: URL(string: "https://platform.openai.com/api-keys")
    case .anthropic: URL(string: "https://platform.claude.com/keys/api-keys")
    }
  }

  var creditsURL: URL? {
    switch self {
    case .openAI:
      URL(string: "https://developers.openai.com/api/docs/guides/chatgpt-api-credits")
    case .anthropic:
      URL(
        string:
          "https://support.claude.com/en/articles/17154008-monthly-api-credits-for-max-ultra-and-team-plans"
      )
    }
  }

  var billingURL: URL? { provider.apiBillingURL }
}

extension EmojiSearchCredentialModel {
  func enableInOnboarding(
    _ api: OnboardingAPI, newKey: String?, model: CloudSearchModel? = nil, settings: AppSettings,
    resumeBilling: Bool = false
  ) async -> Bool {
    guard !isBusy, !readFailed, !Task.isCancelled else { return false }
    let provider = api.provider
    if let newKey {
      let choice: CloudSearchModel?
      if draftModels.isEmpty {
        guard model == nil || api.recommendations.contains(where: { $0.model == model })
        else { return false }
        choice = model == api.defaultModel ? nil : model
      } else {
        guard let model, draftModels.contains(model) else { return false }
        choice = model
      }
      guard await save(newKey, provider: provider, modelID: choice?.id) else { return false }
      settings.credentialsWillChange(for: provider)
    } else {
      guard let expected = connection, expected.provider == provider, model == nil else {
        return false
      }
      await refreshConnection(provider, settings: settings)
      guard !Task.isCancelled, connection == expected, settings.apiModel(for: expected) != nil
      else { return false }
      if resumeBilling, blocked?.requiresBillingReview == true {
        await resumeSearch()
        settings.pickerHints.clearRepairs(for: provider)
      }
      guard blocked == nil else { return false }
    }
    guard !Task.isCancelled, let connection else { return false }
    settings.enable(connection)
    if let model { settings.selectAPIModel(model, for: connection) }
    return true
  }
}

struct OnboardingPlan {
  let settings: AppSettings

  struct Choice: Equatable {
    let accountID: UUID
    let model: CloudSearchModel
    let recommendation: OnboardingRecommendation

    fileprivate init?(
      accountID: UUID, models: [CloudSearchModel], preferred: OnboardingRecommendation
    ) {
      let available = CloudSearchModel.recommended(in: models)
      guard let model = available.first(where: { $0.id == preferred.rawValue }) ?? available.first,
        let recommendation = OnboardingRecommendation(rawValue: model.id)
      else { return nil }
      self.accountID = accountID
      self.model = model
      self.recommendation = recommendation
    }
  }

  func signIn(
    previous: UUID?, switchAccount: Bool, requestConsent: Bool
  ) async throws
    -> ChatGPTAccount
  {
    let plan = settings.chatGPT
    let registrations = try await plan.accounts.accounts()
    let account: ChatGPTAccount?
    if switchAccount {
      account = nil
    } else if let id = previous ?? settings.chatGPTAccountID {
      guard let selected = registrations.first(where: { $0.id == id }) else {
        throw ChatGPTAuthError.changedAccount
      }
      account = selected
    } else {
      account = registrations.count == 1 ? registrations.first : nil
    }
    try Task.checkCancellation()
    let grant = try await plan.accounts.signIn(
      id: account?.id,
      requestConsent: account?.isSignedIn == true
        && (account?.permitsInference == false || requestConsent))
    try Task.checkCancellation()
    await plan.invalidate(grant.id)
    try Task.checkCancellation()
    return grant
  }

  func recommendation(
    for id: UUID, preferred: OnboardingRecommendation, resume: Bool = false
  )
    async throws -> Choice?
  {
    try Task.checkCancellation()
    if resume { await settings.chatGPT.resume(id) }
    do {
      let models = try await settings.chatGPT.models(for: id, reload: true)
      try Task.checkCancellation()
      return Choice(accountID: id, models: models, preferred: preferred)
    } catch let issue as EmojiSearchIssue where issue.kind == .modelUnavailable {
      try Task.checkCancellation()
      return nil
    }
  }

  enum Activation {
    case needsNotice, enabled
  }

  func choose(_ choice: Choice) async throws -> Activation {
    try await requireGrant(choice.accountID)
    settings.credentialsWillChange(for: .chatGPT)
    settings.selectChatGPTAccount(choice.accountID)
    settings.chatGPTModel = choice.model.id
    return activateIfConfirmed(for: choice.accountID)
  }

  func resumeNotice(
    for id: UUID, model: OnboardingRecommendation, acknowledgingUsage: Bool = false
  ) async throws -> Activation {
    try await requireGrant(id)
    guard settings.chatGPTAccountID == id, settings.chatGPTModel == model.rawValue
    else { throw ChatGPTAuthError.changedAccount }
    if acknowledgingUsage { settings.confirmedPlanUsage = true }
    return activateIfConfirmed(for: id)
  }

  private func activateIfConfirmed(for id: UUID) -> Activation {
    guard settings.confirmedPlanUsage else {
      settings.disable(.chatGPT, userInitiated: false)
      return .needsNotice
    }
    settings.enable(EmojiSearchConnection(chatGPTAccount: id))
    return .enabled
  }

  private func requireGrant(_ id: UUID) async throws {
    let profiles = try await settings.chatGPT.accounts.accounts()
    try Task.checkCancellation()
    guard profiles.contains(where: { $0.id == id && $0.isSignedIn && $0.permitsInference })
    else { throw EmojiSearchIssue(.planPermission) }
  }
}
