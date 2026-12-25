import Foundation
import Synchronization
import Testing

@testable import MojiMoji

struct EmojiOnlineIsolationTests {
  @Test func retryingChatGPTUsageRequiresAnActualSuccessfulSearch() async throws {
    let suite = "MojiMoji.UsageRecovery.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = try ChatGPTFixture()
    let accounts = fixture.store()
    let account = try await accounts.signIn(id: nil)
    let attempts = Mutex(0)
    let plan = ChatGPTPlan(
      accounts: accounts, load: { try fixture.load($0) },
      stream: { _ in
        let first = attempts.withLock {
          $0 += 1; return $0 == 1
        }
        if first {
          throw ChatGPTInference.failure(
            body: ["error": ["code": "subscription_sharing_usage_limit_exceeded"]])
        }
        return #"{"emojis":["☕"]}"#
      })
    let settings = AppSettings(defaults: defaults, prefix: "settings", chatGPT: plan)
    settings.selectChatGPTAccount(account.id)
    settings.enable(EmojiSearchConnection(chatGPTAccount: account.id))
    let model = ChatGPTSettingsModel(settings: settings)
    defer { model.cancel() }
    func waitForModels() async throws {
      let deadline = ContinuousClock.now + .seconds(5)
      while model.isLoadingModels && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
      }
      try #require(!model.isLoadingModels)
    }

    await #expect(throws: EmojiSearchIssue.self) {
      try await plan.matches(query: "coffee", locale: "en", accountID: account.id, model: nil)
    }
    await model.refresh()
    #expect(model.recovery == .reviewUsage)
    #expect(!model.needsAuthorization)
    model.openConnectionSettings()
    try await waitForModels()
    #expect(model.recovery == .reviewUsage)
    model.loadModels(resume: true)
    try await waitForModels()
    #expect(!model.models.isEmpty)
    #expect(model.recovery == .retryPending)
    model.closeConnectionSettings()
    await model.refresh()
    #expect(model.recovery == .retryPending)
    #expect(attempts.withLock { $0 } == 1)
    let matches = try await plan.matches(
      query: "coffee", locale: "en", accountID: account.id, model: nil)
    #expect(matches.first?.value == "☕")
    await model.refresh()
    #expect(model.recovery == nil)
    #expect(attempts.withLock { $0 } == 2)
    #expect(settings.onlineProviders == [.chatGPT])
    #expect(fixture.state.withLock { $0.attempts.count } == 1)
  }

  @Test(arguments: [true, false], [true, false])
  func firstSignInRequiresPlanAccessBeforeEnablingSearch(
    failedExchange: Bool, forget: Bool
  )
    async throws
  {
    let suite = "MojiMoji.FirstSignIn.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = try ChatGPTFixture()
    let plan = ChatGPTPlan(accounts: fixture.store(), load: { try fixture.load($0) })
    let settings = AppSettings(defaults: defaults, prefix: "settings", chatGPT: plan)
    let model = ChatGPTSettingsModel(settings: settings)
    defer { model.cancel() }
    settings.configureTestConnections([.anthropic])

    model.connect()
    model.closeConnectionSettings()
    #expect(!model.isBusy)
    #expect(settings.onlineProviders == [.anthropic])

    fixture.state.withLock {
      $0.tokenFailure = failedExchange ? "invalid_grant" : nil
      $0.grantedPlan = false
    }
    model.connect()
    try await waitForAccountChange(model)
    let registration = try #require(model.selected)
    #expect(model.needsSetup)
    #expect(model.connection == nil)
    #expect(settings.onlineProviders == [.anthropic])
    #expect(!settings.confirmedPlanUsage)

    fixture.state.withLock {
      $0.tokenFailure = nil
      $0.grantedPlan = true
    }
    model.connect()
    try await waitForAccountChange(model)
    #expect(!model.needsSetup)
    #expect(settings.chatGPTAccountID == registration.id)
    #expect(model.showConfirmation)
    #expect(settings.onlineProviders == [.anthropic])
    #expect(!settings.sharesPrefill(with: .chatGPT))
    #expect(!settings.confirmedPlanUsage)
    model.acknowledgePlanUsage()
    #expect(!model.showConfirmation)
    #expect(settings.confirmedPlanUsage)
    #expect(settings.onlineProviders == [.anthropic, .chatGPT])
    #expect(settings.verifyPrefill(for: .chatGPT, connection: model.connection))
    #expect(fixture.state.withLock { $0.attempts.last?.requestConsent } == !failedExchange)

    model.disconnect(registration.id, forget: forget)
    try await waitForAccountChange(model)
    #expect(settings.onlineProviders == [.anthropic])
    #expect(!settings.sharesPrefill(with: .chatGPT))
    #expect(settings.chatGPTAccountID == (forget ? nil : registration.id))
    #expect(model.needsSetup)
  }

  private func waitForAccountChange(_ model: ChatGPTSettingsModel) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while model.isBusy && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    try #require(!model.isBusy)
  }

  @Test func dismissingThePlanNoticeKeepsSearchOffUntilExplicitlyEnabled() async throws {
    let suite = "MojiMoji.DismissPlanNotice.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = try ChatGPTFixture()
    let plan = ChatGPTPlan(accounts: fixture.store(), load: { try fixture.load($0) })
    let settings = AppSettings(defaults: defaults, prefix: "settings", chatGPT: plan)
    let model = ChatGPTSettingsModel(settings: settings)
    defer { model.cancel() }
    model.openConnectionSettings()
    model.connect()
    try await waitForAccountChange(model)
    let saved = try #require(model.connection)
    #expect(model.showConfirmation)
    model.closeConnectionSettings()
    #expect(!model.showConfirmation)
    model.acknowledgePlanUsage()
    #expect(!settings.confirmedPlanUsage)
    #expect(settings.onlineProviders.isEmpty)
    #expect(!settings.sharesPrefill(with: .chatGPT))

    let restored = AppSettings(defaults: defaults, prefix: "settings", chatGPT: plan)
    let reopened = ChatGPTSettingsModel(settings: restored)
    defer { reopened.cancel() }
    await reopened.refresh()
    #expect(reopened.connection == saved)
    #expect(!reopened.showConfirmation)
    reopened.enable(saved)
    #expect(reopened.showConfirmation)
    #expect(restored.onlineProviders.isEmpty)
    #expect(!restored.confirmedPlanUsage)
    reopened.acknowledgePlanUsage()
    #expect(restored.confirmedPlanUsage)
    #expect(restored.verifyPrefill(for: .chatGPT, connection: saved))
    restored.disable(.chatGPT)
    reopened.enable(saved)
    #expect(!reopened.showConfirmation)
    #expect(restored.onlineProviders == [.chatGPT])
    #expect(fixture.state.withLock { $0.attempts.count } == 1)
  }

  @Test func addingAnAccountCannotGrantThePreviousRegistrationAccess() async throws {
    let suite = "MojiMoji.AccountSelection.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = try ChatGPTFixture()
    let accounts = fixture.store()
    let account = try await accounts.signIn(id: nil)
    let plan = ChatGPTPlan(accounts: accounts, load: { try fixture.load($0) })
    let prior = try JSONSerialization.data(withJSONObject: [
      "enabled": ["chatGPT"], "accountID": account.id.uuidString, "sharing": [:]
    ])
    defaults.set(prior, forKey: "settings.onlineSearch")
    let settings = AppSettings(defaults: defaults, prefix: "settings", chatGPT: plan)
    let model = ChatGPTSettingsModel(settings: settings)
    defer { model.cancel() }
    await model.refresh()
    let selected = try #require(model.connection)
    #expect(selected == EmojiSearchConnection(chatGPTAccount: account.id))
    model.addingAccount = true
    #expect(model.connection == nil)
    model.closeConnectionSettings()
    #expect(!model.addingAccount)
    #expect(!settings.sharesPrefill(with: .chatGPT))
    #expect(model.connection == selected)
    fixture.state.withLock {
      $0.clientID = "oaiapp_fixture_2"
      $0.grantedPlan = false
    }
    model.addingAccount = true
    model.connect()
    try await waitForAccountChange(model)
    #expect(settings.chatGPTAccountID == account.id)
    #expect(!settings.sharesPrefill(with: .chatGPT))
    #expect(settings.onlineProviders == [.chatGPT])
  }

  @Test func switchingRegistrationsBindsOnlyAnEnabledAndAuthorizedAccount() async throws {
    let suite = "MojiMoji.AccountSwitch.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = try ChatGPTFixture()
    let accounts = fixture.store()
    let first = try await accounts.signIn(id: nil)
    fixture.state.withLock { $0.clientID = "oaiapp_fixture_2" }
    let second = try await accounts.signIn(id: nil)
    fixture.state.withLock {
      $0.clientID = "oaiapp_fixture_3"
      $0.grantedPlan = false
    }
    let unavailable = try await accounts.signIn(id: nil)
    let plan = ChatGPTPlan(accounts: accounts, load: { try fixture.load($0) })
    let settings = AppSettings(defaults: defaults, prefix: "settings", chatGPT: plan)
    let model = ChatGPTSettingsModel(settings: settings)
    defer { model.cancel() }
    await model.refresh()
    model.select(first.id)
    #expect(settings.onlineProviders.isEmpty)
    let original = try #require(model.connection)
    model.enable(original)
    model.acknowledgePlanUsage()
    #expect(settings.verifyPrefill(for: .chatGPT, connection: original))
    settings.chatGPTModel = "fixture-balanced"
    model.select(second.id)
    #expect(settings.chatGPTModel == nil)
    let replacement = try #require(model.connection)
    #expect(replacement == EmojiSearchConnection(chatGPTAccount: second.id))
    #expect(model.showConfirmation)
    #expect(!settings.confirmedPlanUsage)
    #expect(settings.onlineProviders.isEmpty)
    #expect(!settings.sharesPrefill(with: .chatGPT))
    model.acknowledgePlanUsage()
    #expect(settings.confirmedPlanUsage)
    #expect(settings.onlineProviders == [.chatGPT])
    #expect(settings.verifyPrefill(for: .chatGPT, connection: replacement))
    settings.enable(original)
    #expect(settings.verifyPrefill(for: .chatGPT, connection: replacement))
    model.select(unavailable.id)
    #expect(settings.onlineProviders.isEmpty)
    #expect(!settings.sharesPrefill(with: .chatGPT))
    #expect(model.connection == nil)
    model.select(first.id)
    #expect(!settings.sharesPrefill(with: .chatGPT))
    #expect(settings.onlineProviders.isEmpty)
  }

  @Test func keyReplacementBetweenEditsDropsCachedResultsAndRequiresReactivation() async throws {
    let suite = "MojiMoji.KeyReplacement.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let initial = AppSettings(defaults: defaults, prefix: "settings")
    let original = try #require(EmojiSearchConnection(apiKey: "original-key", provider: .openAI))
    initial.enable(original)
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    let calls = Mutex<[String]>([])
    let services = EmojiSearchServices(
      transport: { request in
        let authorization = try #require(request.value(forHTTPHeaderField: "Authorization"))
        calls.withLock { $0.append(authorization) }
        return try OnlineHTTPFixture.response(request, OnlineHTTPFixture.openAI(values: ["🐱"]))
      },
      readKey: { _, _ in
        calls.withLock { $0.isEmpty ? "original-key" : "replacement-key" }
      }, openAIGate: EmojiOnlineDispatchGate(minimumSpacing: 0))
    let model = try #require(
      services.models(settings: settings, prefilled: true).first { $0.provider == .openAI }?.model)
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(model.matches(for: "cat", localeIdentifier: "en").first?.value == "🐱")
    await model.request(query: "cats", localeIdentifier: "en")
    #expect(model.invalidated)
    model.clear()
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(model.matches(for: "cat", localeIdentifier: "en").isEmpty)
    #expect(calls.withLock { $0 } == ["Bearer original-key"])
    let reopened = AppSettings(defaults: defaults, prefix: "settings")
    #expect(!reopened.searchProviders(prefilled: true).contains(.openAI))
    let replacement = try #require(
      EmojiSearchConnection(apiKey: "replacement-key", provider: .openAI))
    reopened.enable(replacement)
    let approved = try #require(
      services.models(settings: reopened, prefilled: true).first { $0.provider == .openAI }?.model)
    await approved.request(query: "cat", localeIdentifier: "en")
    #expect(calls.withLock { $0 } == ["Bearer original-key", "Bearer replacement-key"])
  }

  @Test func threeSearchesCanOverlapAndReuseOnlyTheirOwnResults() async throws {
    let suite = "MojiMoji.ConcurrentCloud.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = try ChatGPTFixture()
    let accounts = fixture.store()
    let account = try await accounts.signIn(id: nil)
    let paused = DelayedCompletion()
    let plan = ChatGPTPlan(
      accounts: accounts, load: { try fixture.load($0) },
      stream: { request in
        #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
        #expect(
          request.value(forHTTPHeaderField: "Authorization") == "Bearer access-oaiapp_fixture_1-0")
        let body = try #require(request.httpBody)
        let input = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(input["model"] as? String == "fixture-balanced")
        await paused.block()
        return #"{"emojis":["🔬"]}"#
      })
    let settings = AppSettings(defaults: defaults, prefix: "settings", chatGPT: plan)
    settings.selectChatGPTAccount(account.id)
    settings.chatGPTModel = "fixture-balanced"
    settings.enable(EmojiSearchConnection(chatGPTAccount: account.id))
    for provider in [EmojiSearchProvider.openAI, .anthropic] {
      let connection = try #require(
        EmojiSearchConnection(apiKey: "\(provider.rawValue)-key", provider: provider))
      settings.enable(connection)
    }
    let services = EmojiSearchServices(
      transport: { request in
        await paused.block()
        if request.url?.host == "api.openai.com" {
          #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer luna-key")
          #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
          return try OnlineHTTPFixture.response(request, OnlineHTTPFixture.openAI(values: ["🧬"]))
        }
        #expect(request.url?.host == "api.anthropic.com")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.value(forHTTPHeaderField: "x-api-key") == "anthropic-key")
        return try OnlineHTTPFixture.response(request, EmojiAnthropicSearchTests.message())
      }, readKey: { _, provider in "\(provider.rawValue)-key" })
    let sources = services.models(settings: settings, prefilled: true)
      .filter { $0.provider.isOnline }
    #expect(sources.map(\.provider) == [.chatGPT, .openAI, .anthropic])
    let tasks = sources.map { source in
      Task { await source.model.request(query: "science", localeIdentifier: "en") }
    }
    let deadline = ContinuousClock.now + .seconds(5)
    while await paused.count < 3 && ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(5))
    }
    #expect(await paused.count == 3)
    #expect(sources.allSatisfy { $0.model.isLoading })
    await paused.release()
    for task in tasks { await task.value }
    func firstResults() -> [String?] {
      sources.map { $0.model.matches(for: "science", localeIdentifier: "en").first?.value }
    }
    #expect(firstResults() == ["🔬", "🧬", "👩‍🔬"])
    for source in sources {
      await source.model.request(query: "science", localeIdentifier: "en")
    }
    #expect(await paused.count == 3)
    #expect(firstResults() == ["🔬", "🧬", "👩‍🔬"])
    settings.credentialsWillChange(for: .openAI)
    #expect(firstResults() == ["🔬", nil, "👩‍🔬"])
    #expect(settings.sharesPrefill(with: .anthropic))
    #expect(!settings.sharesPrefill(with: .openAI))
    settings.selectChatGPTAccount(UUID())
    #expect(firstResults() == [nil, nil, "👩‍🔬"])
    #expect(!settings.sharesPrefill(with: .chatGPT))
    #expect(
      services.models(settings: settings, prefilled: true).filter { $0.provider.isOnline }
        .map(\.provider) == [.anthropic])
  }

  @Test func keychainKeepsTheTwoKeysAndAccountVaultIndependentAcrossRestarts() async throws {
    let service = "com.dimasike.mojimoji.Tests.\(UUID().uuidString)"
    let directory = FileManager.default.temporaryDirectory.appending(path: service)
    let storage = ChatGPTAccounts.Storage.keychain(service: service, directory: directory)
    defer {
      for provider in EmojiSearchProvider.online {
        try? EmojiKeychain(service: service, account: provider.rawValue).write(nil)
      }
      try? FileManager.default.removeItem(at: directory)
    }
    let keys = EmojiSearchCredentials.keychain(service: service)
    try await keys.write(.openAI, "openai-fixture")
    try await keys.write(.anthropic, "anthropic-fixture")
    let signing = try ChatGPTFixture()
    let store = signing.store(storage: storage)
    let first = try await store.signIn(id: nil)
    signing.state.withLock { $0.clientID = "oaiapp_fixture_2" }
    let second = try await store.signIn(id: nil)
    #expect(try await keys.read(.chatGPT) == nil)
    #expect(try await keys.read(.openAI) == "openai-fixture")
    #expect(try await keys.read(.anthropic) == "anthropic-fixture")
    try await keys.write(.openAI, nil)
    let restart = signing.store(storage: storage)
    #expect(try await restart.accounts() == [first, second])
    #expect(try await keys.read(.openAI) == nil)
    #expect(try await keys.read(.anthropic) == "anthropic-fixture")
    try await keys.write(.anthropic, nil)
    #expect(try await restart.disconnect(id: second.id, forget: true))
    #expect(try await restart.accounts() == [first])
    #expect(try await restart.disconnect(id: first.id, forget: true))
    #expect(try await restart.accounts().isEmpty)
    #expect(try await keys.read(.anthropic) == nil)
  }

  @Test func rateLimitedOpenAIAndUnconnectedChatGPTNeverUseTheSavedAnthropicKey() async throws {
    let suite = "MojiMoji.OnlineRouting.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    let calls = Mutex<[String]>([])
    var reads: [EmojiSearchProvider] = []
    let services = EmojiSearchServices(
      transport: { request in
        let host = try #require(request.url?.host)
        calls.withLock { $0.append(host) }
        switch host {
        case "api.openai.com":
          #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer openai-fixture")
          #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
          return try OnlineHTTPFixture.response(request, nil, status: 429)
        case "api.anthropic.com":
          #expect(request.value(forHTTPHeaderField: "x-api-key") == "anthropic-fixture")
          #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
          return try OnlineHTTPFixture.response(request, EmojiAnthropicSearchTests.message())
        default:
          Issue.record("Unexpected API host")
          throw CancellationError()
        }
      },
      readKey: { _, provider in
        reads.append(provider)
        return provider == .openAI ? "openai-fixture" : "anthropic-fixture"
      })
    for provider in [EmojiSearchProvider.openAI, .chatGPT, .anthropic, .openAI] {
      if provider == .chatGPT {
        settings.configureTestConnections([])
        settings.enable(EmojiSearchConnection(chatGPTAccount: UUID()))
        #expect(!services.models(settings: settings).contains { $0.provider.isOnline })
        continue
      }
      settings.configureTestConnections([])
      let key = provider == .openAI ? "openai-fixture" : "anthropic-fixture"
      settings.enable(try #require(EmojiSearchConnection(apiKey: key, provider: provider)))
      let sources = services.models(settings: settings).filter { $0.provider.isOnline }
      #expect(sources.map(\.provider) == [provider])
      let model = try #require(sources.first?.model)
      await model.request(query: "science", localeIdentifier: "en")
      switch provider {
      case .anthropic:
        #expect(model.issue == nil)
        #expect(model.matches(for: "science", localeIdentifier: "en").first?.value == "👩‍🔬")
      default: #expect(model.issue?.kind == .rateLimited)
      }
    }
    #expect(calls.withLock { $0 } == ["api.openai.com", "api.anthropic.com"])
    #expect(reads == [.openAI, .anthropic, .openAI])
  }

  @Test(arguments: EmojiSearchProvider.online)
  func lateCompletionCannotRestoreResultsOrRestartAfterProviderSwitch(
    provider: EmojiSearchProvider
  ) async throws {
    let suite = "MojiMoji.LateResult.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let paused = DelayedCompletion()
    let fixture = try ChatGPTFixture()
    let accounts = fixture.store()
    let plan = ChatGPTPlan(
      accounts: accounts, load: { try fixture.load($0) },
      stream: { _ in
        await paused.block()
        return #"{"emojis":["☕"]}"#
      })
    let settings = AppSettings(defaults: defaults, prefix: "settings", chatGPT: plan)
    settings.configureTestConnections([provider])
    if provider == .chatGPT {
      let account = try await accounts.signIn(id: nil)
      settings.selectChatGPTAccount(account.id)
    }
    let services = EmojiSearchServices(
      transport: { request in
        await paused.block()
        return try OnlineHTTPFixture.response(request, EmojiAnthropicSearchTests.message())
      },
      readKey: { _, _ in "fixture-key" })
    let model = try #require(
      services.models(settings: settings).first { $0.provider == provider }?.model)
    let first = Task { await model.request(query: "coffee", localeIdentifier: "en") }
    let deadline = ContinuousClock.now + .seconds(5)
    while await paused.count == 0 && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await paused.count == 1)
    #expect(model.isLoading)
    settings.configureTestConnections([provider == .anthropic ? .openAI : .anthropic])
    #expect(!model.isLoading)
    await paused.release()
    await first.value
    #expect(model.issue == nil)
    #expect(model.matches(for: "coffee", localeIdentifier: "en").isEmpty)
    await model.request(query: "coffee", localeIdentifier: "en")
    #expect(await paused.count == 1)
    let result = model.result(for: "coffee", localeIdentifier: "en", provider: provider)
    #expect(!result.isPending && !result.isLoading && result.matches.isEmpty)
  }

  private actor DelayedCompletion {
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var released = false
    private(set) var count = 0

    func block() async {
      count += 1
      if !released { await withCheckedContinuation { continuations.append($0) } }
    }

    func release() {
      released = true
      for continuation in continuations { continuation.resume() }
      continuations.removeAll()
    }
  }
}
