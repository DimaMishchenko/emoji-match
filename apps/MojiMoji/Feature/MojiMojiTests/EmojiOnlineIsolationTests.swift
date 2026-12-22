import Foundation
import Synchronization
import Testing

@testable import MojiMoji

struct EmojiOnlineIsolationTests {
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
    settings.onlineProviders = [.anthropic]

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
    #expect(model.sharingConnection == nil)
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
    #expect(settings.onlineProviders == [.anthropic, .chatGPT])
    #expect(!settings.sharesPrefill(with: .chatGPT))
    #expect(settings.confirmedPlanUsage)
    #expect(fixture.state.withLock { $0.attempts.last?.requestConsent } == !failedExchange)

    settings.grantPrefill(to: try #require(model.sharingConnection))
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

  @Test func addingAnAccountCannotGrantThePreviousRegistrationAccess() async throws {
    let suite = "MojiMoji.AccountSelection.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = try ChatGPTFixture()
    let accounts = fixture.store()
    let account = try await accounts.signIn(id: nil)
    let plan = ChatGPTPlan(accounts: accounts, load: { try fixture.load($0) })
    let settings = AppSettings(defaults: defaults, prefix: "settings", chatGPT: plan)
    settings.selectChatGPTAccount(account.id)
    settings.onlineProviders = [.chatGPT]
    let model = ChatGPTSettingsModel(settings: settings)
    defer { model.cancel() }
    await model.refresh()
    let selected = try #require(model.sharingConnection)
    #expect(selected == EmojiSearchConnection(chatGPTAccount: account.id))
    model.addingAccount = true
    #expect(model.sharingConnection == nil)
    model.closeConnectionSettings()
    #expect(!model.addingAccount)
    #expect(!settings.sharesPrefill(with: .chatGPT))
    #expect(model.sharingConnection == selected)
  }

  @Test func keyReplacementBetweenEditsDropsCachedResultsAndRequiresANewGrant() async throws {
    let suite = "MojiMoji.KeyReplacement.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let initial = AppSettings(defaults: defaults, prefix: "settings")
    initial.onlineProviders = [.luna]
    initial.fastCloudSearch = true
    let original = try #require(EmojiSearchConnection(apiKey: "original-key", provider: .luna))
    initial.grantPrefill(to: original)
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
      services.models(settings: settings, prefilled: true).first { $0.provider == .luna }?.model)
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(model.matches(for: "cat", localeIdentifier: "en").first?.value == "🐱")
    await model.request(query: "cats", localeIdentifier: "en")
    #expect(model.invalidated)
    model.clear()
    await model.request(query: "cat", localeIdentifier: "en")
    #expect(model.matches(for: "cat", localeIdentifier: "en").isEmpty)
    #expect(calls.withLock { $0 } == ["Bearer original-key"])
    let reopened = AppSettings(defaults: defaults, prefix: "settings")
    #expect(!reopened.searchProviders(prefilled: true).contains(.luna))
    let replacement = try #require(
      EmojiSearchConnection(apiKey: "replacement-key", provider: .luna))
    reopened.grantPrefill(to: replacement)
    let approved = try #require(
      services.models(settings: reopened, prefilled: true).first { $0.provider == .luna }?.model)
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
    settings.onlineProviders = Set(EmojiSearchProvider.online)
    settings.fastCloudSearch = true
    settings.grantPrefill(to: EmojiSearchConnection(chatGPTAccount: account.id))
    for provider in [EmojiSearchProvider.luna, .anthropic] {
      let connection = try #require(
        EmojiSearchConnection(apiKey: "\(provider.rawValue)-key", provider: provider))
      settings.grantPrefill(to: connection)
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
    #expect(sources.map(\.provider) == [.chatGPT, .luna, .anthropic])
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
    settings.credentialsWillChange(for: .luna)
    #expect(firstResults() == ["🔬", nil, "👩‍🔬"])
    #expect(settings.sharesPrefill(with: .anthropic))
    #expect(!settings.sharesPrefill(with: .luna))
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
    try await keys.write(.luna, "openai-fixture")
    try await keys.write(.anthropic, "anthropic-fixture")
    let signing = try ChatGPTFixture()
    let store = signing.store(storage: storage)
    let first = try await store.signIn(id: nil)
    signing.state.withLock { $0.clientID = "oaiapp_fixture_2" }
    let second = try await store.signIn(id: nil)
    #expect(try await keys.read(.chatGPT) == nil)
    #expect(try await keys.read(.luna) == "openai-fixture")
    #expect(try await keys.read(.anthropic) == "anthropic-fixture")
    try await keys.write(.luna, nil)
    let restart = signing.store(storage: storage)
    #expect(try await restart.accounts() == [first, second])
    #expect(try await keys.read(.luna) == nil)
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
        return provider == .luna ? "openai-fixture" : "anthropic-fixture"
      })
    for provider in [EmojiSearchProvider.luna, .chatGPT, .anthropic, .luna] {
      settings.onlineProviders = [provider]
      let sources = services.models(settings: settings).filter { $0.provider.isOnline }
      #expect(sources.map(\.provider) == [provider])
      let model = try #require(sources.first?.model)
      await model.request(query: "science", localeIdentifier: "en")
      switch provider {
      case .chatGPT: #expect(model.issue?.kind == .signIn)
      case .anthropic:
        #expect(model.issue == nil)
        #expect(model.matches(for: "science", localeIdentifier: "en").first?.value == "👩‍🔬")
      default: #expect(model.issue?.kind == .rateLimited)
      }
    }
    #expect(calls.withLock { $0 } == ["api.openai.com", "api.anthropic.com"])
    #expect(reads == [.luna, .anthropic, .luna])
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
    settings.onlineProviders = [provider]
    if provider == .chatGPT {
      let account = try await accounts.signIn(id: nil)
      settings.selectChatGPTAccount(account.id)
    }
    let services = EmojiSearchServices(
      transport: { request in
        await paused.block()
        return try OnlineHTTPFixture.response(request, EmojiAnthropicSearchTests.message())
      },
      readKey: { _, _ in "fixture-only" })
    let model = try #require(
      services.models(settings: settings).first { $0.provider == provider }?.model)
    let first = Task { await model.request(query: "coffee", localeIdentifier: "en") }
    let deadline = ContinuousClock.now + .seconds(5)
    while await paused.count == 0 && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await paused.count == 1)
    #expect(model.isLoading)
    settings.onlineProviders = [provider == .anthropic ? .luna : .anthropic]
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
