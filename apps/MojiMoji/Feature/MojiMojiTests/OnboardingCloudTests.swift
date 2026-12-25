import Foundation
import Synchronization
import Testing

@testable import MojiMoji

struct OnboardingCloudTests {
  @Test func pricesMatchOnlyTheMeasuredModelAndSpeed() {
    let api = OnboardingAPI.anthropic
    let sol = CloudSearchModel(apiID: "gpt-6.2-sol", name: "Sol")
    let sonnet = CloudSearchModel(apiID: "claude-sonnet-5-6", name: "Claude Sonnet 5.6")
    let next = CloudSearchModel(apiID: "claude-haiku-6", name: "Claude Haiku 6")
    #expect(
      api.estimate(for: api.defaultModel, speed: .standard)
        == "Claude Haiku 5.5 · ≈5¢ for 1,000 requests a month")
    #expect(api.estimate(for: sonnet, speed: .standard).contains("≈$1.29"))
    #expect(api.estimate(for: next, speed: .standard) == "Claude Haiku 6 · Anthropic API billing")
    let openAI = OnboardingAPI.openAI
    #expect(openAI.estimate(for: openAI.defaultModel, speed: .standard).contains("≈3¢"))
    #expect(openAI.estimate(for: sol, speed: .standard).contains("≈55¢"))
    #expect(openAI.estimate(for: sol, speed: .fast) == "Sol · OpenAI API billing")
  }

  @Test(arguments: OnboardingRecommendation.allCases)
  func theVisiblePreferredSlugWinsAndNoticeIsBoundToTheGrant(
    preferred: OnboardingRecommendation
  ) async throws {
    try await withPlan(visible: ["unrelated", "gpt-6.2-sol", "gpt-6-luna"]) { plan, fixture in
      let grant = try await plan.signIn(previous: nil, switchAccount: false, requestConsent: false)
      let settings = plan.settings
      let selection = try await plan.recommendation(for: grant.id, preferred: preferred)
      let choice = try #require(selection)
      #expect(choice.recommendation == preferred)
      #expect(choice.model.id == preferred.rawValue)
      #expect(settings.onlineProviders.isEmpty)
      #expect(try await plan.choose(choice) == .needsNotice)
      #expect(settings.onlineProviders.isEmpty)
      #expect(settings.chatGPTAccountID == grant.id)
      #expect(settings.chatGPTModel == preferred.rawValue)
      #expect(!settings.confirmedPlanUsage)
      #expect(!settings.sharesPrefill(with: .chatGPT))
      #expect(try await plan.resumeNotice(for: grant.id, model: preferred) == .needsNotice)
      await #expect(throws: EmojiSearchIssue(.planPermission)) {
        _ = try await plan.resumeNotice(for: UUID(), model: preferred, acknowledgingUsage: true)
      }
      await #expect(throws: ChatGPTAuthError.changedAccount) {
        _ = try await plan.resumeNotice(
          for: grant.id, model: preferred == .luna ? .sol : .luna, acknowledgingUsage: true)
      }
      #expect(!settings.confirmedPlanUsage)
      #expect(settings.onlineProviders.isEmpty)
      let accepted = try await plan.resumeNotice(
        for: grant.id, model: preferred, acknowledgingUsage: true)
      #expect(accepted == .enabled)
      #expect(settings.confirmedPlanUsage)
      #expect(settings.onlineProviders == [.chatGPT])
      let connection = EmojiSearchConnection(chatGPTAccount: grant.id)
      #expect(settings.verifyPrefill(for: .chatGPT, connection: connection))
      settings.disable(.chatGPT)
      #expect(!settings.sharesPrefill(with: .chatGPT))
      #expect(try await plan.choose(choice) == .enabled)
      #expect(settings.onlineProviders == [.chatGPT])
      #expect(settings.verifyPrefill(for: .chatGPT, connection: connection))
      #expect(fixture.state.withLock { $0.attempts.count } == 1)
    }
  }

  @Test func switchingRegistrationsRequiresItsOwnNoticeBeforeSharing() async throws {
    try await withPlan(visible: ["gpt-6-luna"]) { plan, fixture in
      let first = try await plan.signIn(previous: nil, switchAccount: false, requestConsent: false)
      let initial = try await plan.recommendation(for: first.id, preferred: .luna)
      let original = try #require(initial)
      #expect(try await plan.choose(original) == .needsNotice)
      let accepted = try await plan.resumeNotice(
        for: first.id, model: .luna, acknowledgingUsage: true)
      #expect(accepted == .enabled)

      fixture.state.withLock { $0.clientID = "oaiapp_fixture_2" }
      let second = try await plan.signIn(
        previous: first.id, switchAccount: true, requestConsent: false)
      let alternate = try await plan.recommendation(for: second.id, preferred: .luna)
      let choice = try #require(alternate)
      #expect(try await plan.choose(choice) == .needsNotice)
      #expect(!plan.settings.confirmedPlanUsage)
      #expect(plan.settings.onlineProviders.isEmpty)
      #expect(!plan.settings.sharesPrefill(with: .chatGPT))
      await #expect(throws: ChatGPTAuthError.changedAccount) {
        _ = try await plan.resumeNotice(for: first.id, model: .luna, acknowledgingUsage: true)
      }
      #expect(!plan.settings.confirmedPlanUsage)
      #expect(plan.settings.onlineProviders.isEmpty)
      #expect(try await plan.choose(original) == .enabled)
      #expect(
        plan.settings.verifyPrefill(for: .chatGPT, connection: .init(chatGPTAccount: first.id)))
    }
  }

  @Test func anAlternativeNeedsApprovalAndAnExpiredGrantCannotEnableIt() async throws {
    try await withPlan(visible: ["gpt-6.2-sol"]) { plan, _ in
      let grant = try await plan.signIn(previous: nil, switchAccount: false, requestConsent: false)
      let selection = try await plan.recommendation(for: grant.id, preferred: .luna)
      let alternative = try #require(selection)
      #expect(alternative.recommendation == .sol)
      #expect(plan.settings.chatGPTAccountID == nil)
      #expect(plan.settings.onlineProviders.isEmpty)
      _ = try await plan.settings.chatGPT.accounts.disconnect(id: grant.id, forget: false)
      await #expect(throws: EmojiSearchIssue(.planPermission)) {
        _ = try await plan.choose(alternative)
      }
      #expect(plan.settings.onlineProviders.isEmpty)
    }
  }

  @Test(arguments: [[], ["gpt-6-luna-other", "gpt-6.3-astra"]])
  func hiddenAndLookalikeModelsNeverTriggerAFallback(visible: [String]) async throws {
    try await withPlan(visible: visible) { plan, _ in
      let grant = try await plan.signIn(previous: nil, switchAccount: false, requestConsent: false)
      let choice = try await plan.recommendation(for: grant.id, preferred: .luna)
      #expect(choice == nil)
      #expect(plan.settings.chatGPTModel == nil)
      #expect(plan.settings.onlineProviders.isEmpty)
    }
  }

  @Test func restoringAChoiceNeverRestartsAuthorizationOrTrustsAFormerGrant() async throws {
    try await withPlan(visible: ["gpt-6.2-sol"]) { plan, fixture in
      let grant = try await plan.signIn(previous: nil, switchAccount: false, requestConsent: false)
      let review = OnboardingCloudCheckpoint.review(account: grant.id, preferred: .luna)
      let persisted = try JSONEncoder().encode(OnboardingProgress(step: .cloud, cloud: review))
      let restored = OnboardingProgress.load(persisted)
      #expect(restored.cloud == review)
      let selection = try await plan.recommendation(for: grant.id, preferred: .luna)
      let choice = try #require(selection)
      #expect(try await plan.choose(choice) == .needsNotice)
      let notice = OnboardingCloudCheckpoint.notice(account: grant.id, model: choice.recommendation)
      let pending = try JSONEncoder().encode(OnboardingProgress(step: .cloud, cloud: notice))
      #expect(OnboardingProgress.load(pending).cloud == notice)
      #expect(!plan.settings.confirmedPlanUsage)
      _ = try await plan.settings.chatGPT.accounts.disconnect(id: grant.id, forget: true)
      await #expect(throws: EmojiSearchIssue(.planPermission)) {
        _ = try await plan.resumeNotice(for: grant.id, model: .sol, acknowledgingUsage: true)
      }
      #expect(!plan.settings.confirmedPlanUsage)
      #expect(plan.settings.onlineProviders.isEmpty)
      let key = EmojiSearchCredentialModel(
        credentials: .init(read: { _ in "example-key" }, write: { _, _ in }),
        validate: { _, _, _ in
          Issue.record("Reading a saved key must not start a token count.")
          throw CancellationError()
        })
      await key.refreshConnection(.anthropic, settings: plan.settings)
      let enabled = await key.enableInOnboarding(.anthropic, newKey: nil, settings: plan.settings)
      #expect(enabled)
      #expect(plan.settings.onlineProviders == [.anthropic])
      #expect(fixture.state.withLock { $0.attempts.count } == 1)
    }
  }

  @Test func newPlanPermissionRequiresAnotherUserInitiatedAttemptOnTheSameRegistration()
    async throws
  {
    try await withPlan(visible: ["gpt-6-luna"]) { plan, fixture in
      fixture.state.withLock { $0.identityOnly = true }
      let first = try await plan.signIn(previous: nil, switchAccount: false, requestConsent: false)
      #expect(!first.permitsInference)
      await #expect(throws: EmojiSearchIssue(.planPermission)) {
        _ = try await plan.recommendation(for: first.id, preferred: .luna)
      }
      #expect(plan.settings.onlineProviders.isEmpty)
      fixture.state.withLock { $0.identityOnly = false }
      await #expect(throws: ChatGPTAuthError.changedAccount) {
        _ = try await plan.signIn(previous: UUID(), switchAccount: false, requestConsent: true)
      }
      let second = try await plan.signIn(
        previous: first.id, switchAccount: false, requestConsent: true)
      #expect(first.id == second.id)
      #expect(second.permitsInference)
      #expect(fixture.state.withLock { $0.attempts.map(\.requestConsent) } == [false, true])
      #expect(plan.settings.onlineProviders.isEmpty)
    }
  }

  @Test(arguments: OnboardingAPI.allCases)
  func keySetupRechecksPriorCredentialsAndNeverPersistsADraft(api: OnboardingAPI) async throws {
    let suite = "MojiMoji.OnboardingAPI.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    settings.onboarding = OnboardingProgress(step: .cloud, cloud: .api(api, from: .sol))
    var stored = "initial-key"
    var checked: [EmojiSearchProvider] = []
    let credentials = EmojiSearchCredentials(
      read: { _ in stored }, write: { _, key in stored = key ?? "" })
    let keyModel = EmojiSearchCredentialModel(credentials: credentials) { key, provider, _ in
      #expect(key == "user-key")
      checked.append(provider)
      return .verified
    }
    await keyModel.refreshConnection(api.provider, settings: settings)
    stored = "new-external-key"
    let stale = await keyModel.enableInOnboarding(api, newKey: nil, settings: settings)
    #expect(!stale)
    #expect(settings.onlineProviders.isEmpty)
    let invalid = await keyModel.enableInOnboarding(
      api, newKey: api == .openAI ? "sk-ant-secret" : "sk-proj-secret", settings: settings)
    #expect(!invalid)
    #expect(checked.isEmpty)
    #expect(stored == "new-external-key")
    let enabled = await keyModel.enableInOnboarding(api, newKey: "  user-key\n", settings: settings)
    #expect(enabled)
    #expect(stored == "user-key")
    #expect(checked == [api.provider])
    let restored = AppSettings(defaults: defaults, prefix: "settings")
    #expect(restored.onboarding == settings.onboarding)
    #expect(restored.onlineProviders == [api.provider])
    #expect(await keyModel.refreshConnection(api.provider, settings: restored))
    #expect(restored.searchProviders(prefilled: true).contains(api.provider))
    let state = try JSONEncoder().encode(restored.onboarding)
    #expect(!String(decoding: state, as: UTF8.self).contains(stored))
    stored = "changed-again"
    #expect(!(await keyModel.refreshConnection(api.provider, settings: restored)))
    #expect(!restored.searchProviders(prefilled: true).contains(api.provider))
    #expect(checked == [api.provider])
  }

  @Test(arguments: OnboardingAPI.allCases)
  func aFailedKeychainReadCannotBeMistakenForAnEmptySlot(api: OnboardingAPI) async throws {
    let suite = "MojiMoji.OnboardingLocked.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    let readable = Mutex(false)
    let model = EmojiSearchCredentialModel(
      credentials: .init(
        read: { _ in
          guard readable.withLock({ $0 }) else { throw EmojiSearchIssue(.unreadableCredential) }
          return "existing-key"
        },
        write: { _, _ in Issue.record("An unreadable item must never be replaced.") }),
      validate: { _, _, _ in
        Issue.record("An unreadable item must never trigger validation.")
        throw CancellationError()
      })
    await model.refreshConnection(api.provider, settings: settings)
    #expect(model.readFailed)
    let override = await model.enableInOnboarding(
      api, newKey: "replacement-key", settings: settings)
    #expect(!override)
    #expect(settings.onlineProviders.isEmpty)
    readable.withLock { $0 = true }
    await model.refreshConnection(api.provider, settings: settings)
    #expect(!model.readFailed)
    #expect(model.hasSavedKey)
    readable.withLock { $0 = false }
    let reused = await model.enableInOnboarding(api, newKey: nil, settings: settings)
    #expect(!reused)
    #expect(model.readFailed)
    #expect(settings.onlineProviders.isEmpty)
    readable.withLock { $0 = true }
    await model.refreshConnection(api.provider, settings: settings)
    #expect(await model.enableInOnboarding(api, newKey: nil, settings: settings))
    readable.withLock { $0 = false }
    #expect(!(await model.refreshConnection(api.provider, settings: settings)))
    #expect(settings.sharesPrefill(with: api.provider))
    readable.withLock { $0 = true }
    #expect(await model.refreshConnection(api.provider, settings: settings))
  }

  @Test func anInterruptedKeyWriteCannotAuthorizeAProviderOrReplayActivation() async throws {
    let suite = "MojiMoji.OnboardingInterrupted.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    var stored: String?
    let model = EmojiSearchCredentialModel(
      credentials: .init(
        read: { _ in stored },
        write: { _, key in
          stored = key
          withUnsafeCurrentTask { $0?.cancel() }
        }),
      validate: { _, _, _ in .verified })
    let saving = Task {
      await model.enableInOnboarding(.openAI, newKey: "example-key", settings: settings)
    }
    #expect(!(await saving.value))
    #expect(stored == "example-key")
    #expect(settings.onlineProviders.isEmpty)
    #expect(settings.searchProviders(prefilled: true).allSatisfy { !$0.isOnline })
    #expect(!(await model.refreshConnection(.openAI, settings: settings)))
    #expect(settings.onlineProviders.isEmpty)
    let approved = await model.enableInOnboarding(.openAI, newKey: nil, settings: settings)
    #expect(approved)
    #expect(settings.onlineProviders == [.openAI])
    #expect(settings.sharesPrefill(with: .openAI))
    stored = nil
    #expect(!(await model.refreshConnection(.openAI, settings: settings)))
    #expect(settings.onlineProviders.isEmpty)
  }

  @Test(arguments: OnboardingAPI.allCases)
  func recommendedAPIChoicesAreValidatedAndUsedOnTheNextLaunch(api: OnboardingAPI) async throws {
    let options = api.recommendations
    let ids =
      api == .openAI ? ["gpt-6-luna", "gpt-6.2-sol"] : ["claude-haiku-5-5", "claude-sonnet-5-6"]
    #expect(options.map(\.id) == ids)
    #expect(options.first?.model == api.defaultModel)
    #expect(options.map(\.model.recommendation) == ["Low cost", "More accurate"])
    #expect(options.map(\.price) == (api == .openAI ? ["3¢", "55¢"] : ["5¢", "$1.29"]))

    for option in options {
      let suite = "MojiMoji.OnboardingChoice.\(UUID().uuidString)"
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let settings = AppSettings(defaults: defaults)
      let requests = Mutex<[String]>([])
      let services = EmojiSearchServices(
        transport: { request in
          let path = try #require(request.url?.path)
          requests.withLock { $0.append(path) }
          let body = try #require(
            JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
          #expect(body["model"] as? String == option.id)
          if path.hasSuffix("tokens") {
            return try OnlineHTTPFixture.response(
              request, ["object": "response.input_tokens", "input_tokens": 1])
          }
          if api == .openAI {
            let effort = option.id == CloudSearchModel.luna ? "none" : "low"
            #expect(body["reasoning"] as? [String: String] == ["effort": effort])
            return try OnlineHTTPFixture.response(
              request, OnlineHTTPFixture.openAI(model: option.id))
          }
          #expect((body["output_config"] as? [String: Any])?["effort"] as? String == "low")
          if option.id == CloudSearchModel.haiku {
            #expect(body["thinking"] as? [String: String] == ["type": "disabled"])
          } else {
            #expect(body["thinking"] == nil)
          }
          var message = EmojiAnthropicSearchTests.message()
          message["model"] = option.id
          return try OnlineHTTPFixture.response(request, message)
        }, readKey: { _, _ in "example" })
      var stored: String?
      let key = EmojiSearchCredentialModel(
        credentials: .init(read: { _ in stored }, write: { _, value in stored = value }),
        validate: services.validate)
      let enabled = await key.enableInOnboarding(
        api, newKey: "example", model: option.model, settings: settings)
      #expect(enabled)
      let connection = try #require(key.connection)
      let restored = AppSettings(defaults: defaults)
      #expect(restored.apiModel(for: connection) == option.model)
      #expect(restored.apiSpeed(for: connection) == .standard)
      let sources = services.models(settings: restored, prefilled: true)
      let search = try #require(sources.first { $0.provider == api.provider })
      await search.model.request(query: "fruit", localeIdentifier: "en")
      #expect(search.model.issue == nil)
      let paths =
        api == .openAI
        ? ["/v1/responses/input_tokens", "/v1/responses"]
        : ["/v1/messages/count_tokens", "/v1/messages"]
      #expect(requests.withLock { $0 } == paths)
    }
  }

  @Test(arguments: OnboardingAPI.allCases)
  func unavailableRecommendationsCannotSilentlySwitchModels(api: OnboardingAPI) async throws {
    let suite = "MojiMoji.OnboardingDenied.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults)
    let other = api == .openAI ? OnboardingAPI.anthropic : .openAI
    let accurate = try #require(api.recommendations.last?.model)
    var saved: String?
    var checked: [String?] = []
    let key = EmojiSearchCredentialModel(
      credentials: .init(read: { _ in saved }, write: { _, value in saved = value })
    ) { _, _, id in
      checked.append(id)
      if id == accurate.id { throw EmojiSearchIssue(.modelUnavailable) }
      return .verified
    }
    for model in [other.defaultModel, accurate] {
      #expect(
        !(await key.enableInOnboarding(api, newKey: "example", model: model, settings: settings)))
    }
    #expect(checked == [accurate.id])
    #expect(saved == nil)
    #expect(settings.onlineProviders.isEmpty)
    let enabled = await key.enableInOnboarding(
      api, newKey: "example", model: api.defaultModel, settings: settings)
    #expect(enabled)
    #expect(checked == [accurate.id, nil])
    #expect(saved == "example")
  }

  @Test(arguments: OnboardingAPI.allCases)
  func aRestrictedKeyRequiresAnExplicitVerifiedModelBeforeActivation(
    api: OnboardingAPI
  ) async throws {
    let suite = "MojiMoji.OnboardingRestricted.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    let alternative =
      api == .openAI
      ? CloudSearchModel(apiID: CloudSearchModel.sol, name: "GPT-6.2 Sol")
      : CloudSearchModel(apiID: "claude-opus-5-5", name: "Claude Opus 5.5")
    var saved = "previous-key"
    var checks = 0
    let model = EmojiSearchCredentialModel(
      credentials: .init(read: { _ in saved }, write: { _, key in saved = key ?? "" })
    ) { key, provider, id in
      checks += 1
      #expect(provider == api.provider)
      #expect(key == "replacement-key")
      guard let id else { return .chooseModel([alternative]) }
      #expect(id == alternative.id)
      if checks == 2 { throw EmojiSearchIssue(.insufficientPermission) }
      return .verified
    }
    await model.refreshConnection(api.provider, settings: settings)
    let original = try #require(model.connection)
    settings.enable(original)
    #expect(!(await model.enableInOnboarding(api, newKey: "replacement-key", settings: settings)))
    #expect(model.draftModels == [alternative])
    #expect(!(await model.enableInOnboarding(api, newKey: "replacement-key", settings: settings)))
    #expect(checks == 1)
    let denied = await model.enableInOnboarding(
      api, newKey: "replacement-key", model: alternative, settings: settings)
    #expect(!denied)
    #expect(model.validationIssue == .insufficientPermission)
    #expect(saved == "previous-key")
    #expect(settings.verifyPrefill(for: api.provider, connection: original))
    let enabled = await model.enableInOnboarding(
      api, newKey: "replacement-key", model: alternative, settings: settings)
    #expect(enabled)
    #expect(checks == 3)
    #expect(saved == "replacement-key")
    #expect(model.draftModels.isEmpty)
    let restored = AppSettings(defaults: defaults, prefix: "settings")
    let replacement = try #require(model.connection)
    #expect(restored.verifyPrefill(for: api.provider, connection: replacement))
    #expect(restored.apiModel(for: replacement) == alternative)
  }

  @Test(arguments: OnboardingAPI.allCases)
  func reusingAPausedKeyRequiresAnExplicitBillingResume(api: OnboardingAPI) async throws {
    let suite = "MojiMoji.OnboardingPaused.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    let gate = EmojiOnlineDispatchGate()
    let admission = try await gate.waitToDispatch(credential: "saved-key")
    await gate.record(EmojiSearchIssue(.quotaExceeded), admission: admission)
    let model = EmojiSearchCredentialModel(
      credentials: .init(
        read: { _ in "saved-key" },
        write: { _, _ in Issue.record("Reusing a key should not reset its dispatch gate.") }),
      gate: gate, validate: { _, _, _ in .verified })
    await model.refreshConnection(api.provider, settings: settings)
    #expect(!(await model.enableInOnboarding(api, newKey: nil, settings: settings)))
    #expect(model.blocked == .quotaExceeded)
    #expect(settings.onlineProviders.isEmpty)
    let enabled = await model.enableInOnboarding(
      api, newKey: nil, settings: settings, resumeBilling: true)
    #expect(enabled)
    #expect(model.blocked == nil)
    #expect(settings.onlineProviders == [api.provider])
  }

  private func withPlan(
    visible: [String], _ check: (OnboardingPlan, ChatGPTFixture) async throws -> Void
  ) async throws {
    let suite = "MojiMoji.OnboardingPlan.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = try ChatGPTFixture()
    let chatGPT = ChatGPTPlan(
      accounts: fixture.store(),
      load: { request in
        #expect(request.url?.path == "/v1/models")
        let models =
          visible.map { ["slug": $0, "display_name": $0, "visibility": "list"] }
          + [["slug": "gpt-6-luna", "display_name": "Luna", "visibility": "hide"]]
        return try OnlineHTTPFixture.response(request, ["models": models])
      },
      stream: { _ in
        Issue.record("Setup must never send an inference request.")
        throw CancellationError()
      })
    let settings = AppSettings(defaults: defaults, prefix: "settings", chatGPT: chatGPT)
    try await check(OnboardingPlan(settings: settings), fixture)
  }
}
