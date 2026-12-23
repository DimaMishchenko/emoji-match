import Foundation
import Synchronization
import Testing

@testable import MojiMoji

struct EmojiSearchServicesTests {
  @Test(arguments: EmojiSearchProvider.online)
  func prefilledPickerUsesTheEnabledConnectionsAndBothBundledSources(
    online: EmojiSearchProvider
  ) async throws {
    try await withSettings { settings in
      settings.multilingualSearchEnabled = false
      let services = EmojiSearchServices(readKey: { _, _ in
        Issue.record("Opening the picker must not read a credential before a search")
        return nil
      })
      #expect(settings.searchProviders(prefilled: true) == [.lexical, .miniLM])
      #expect(services.models(settings: settings, prefilled: true).map(\.provider) == [.miniLM])
      settings.configureTestConnections([online])
      #expect(settings.searchProviders(prefilled: true) == [.lexical, .miniLM, online])
      for prefilled in [false, true] {
        let models = services.models(settings: settings, prefilled: prefilled)
        #expect(models.map(\.provider) == [.miniLM, online])
      }
      settings.disable(online)
      #expect(services.models(settings: settings, prefilled: true).map(\.provider) == [.miniLM])
    }
  }

  @Test(arguments: EmojiSearchProvider.online)
  func longerDebounceIsLimitedToE5WhenResultsAreVisible(online: EmojiSearchProvider) async throws {
    try await withSettings { settings in
      settings.configureTestConnections([online])
      let sources = EmojiSearchServices().models(settings: settings)
      #expect(sources.count == 3)
      for source in sources {
        let delay = source.provider == online ? Duration.milliseconds(300) : .milliseconds(50)
        #expect(source.model.delay(hasLocalResults: false) == delay)
        #expect(
          source.model.delay(hasLocalResults: true)
            == (source.provider == .multilingual ? .milliseconds(150) : delay))
      }
    }
  }

  @Test func installedMultilingualModelWorksThroughApplicationRouting() async throws {
    let suite = "MojiMoji.MultilingualComposition.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = EmojiMultilingualModelStoreTests.Fixture()
    defer { fixture.clean() }
    let settings = try await AppSettings(
      defaults: defaults, prefix: "settings",
      multilingualModel: fixture.verifiedStore())
    let model = try #require(
      EmojiSearchServices(multilingualResourceDirectory: { Self.multilingualResources })
        .models(settings: settings).first { $0.provider == .multilingual }?
        .model
    )
    let query = "Ранкова кава"
    await model.request(query: query, localeIdentifier: "en-US")
    #expect(model.issue == nil)
    let matches = model.matches(for: query, localeIdentifier: "en-US")
    let direct = try EmojiMultilingualSearchProvider(
      resourceDirectory: Self.multilingualResources)
    let expected = try await direct.matches(for: query, localeIdentifier: "uk")
    #expect(matches == expected)
    #expect(!matches.isEmpty)
  }

  @Test func packagedModelWorksThroughApplicationCompositionWithoutAnOnlineKey() async throws {
    let suite = "MojiMoji.SearchServicesTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(false, forKey: "settings.miniLMSearchEnabled")
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    let models = EmojiSearchServices().models(settings: settings)
    #expect(models.map(\.provider) == [.miniLM])
    let local = try #require(models.first { $0.provider == .miniLM }?.model)
    await local.request(query: "A paper kite, in a breeze!", localeIdentifier: "en")
    #expect(local.issue == nil)
    let matches = local.matches(for: "A paper kite, in a breeze!", localeIdentifier: "en")
    #expect(!matches.isEmpty)
    #expect(matches.first?.id == "1FA81")
    #expect(matches.allSatisfy { $0.score.isFinite && $0.sourceURLs.isEmpty })
    #expect(Set(matches.map(\.id)).count == matches.count)
    await local.request(query: "A paper kite, in a breeze!", localeIdentifier: "en")
    #expect(local.matches(for: "A paper kite, in a breeze!", localeIdentifier: "en") == matches)
    await local.request(query: "", localeIdentifier: "en")
    #expect(local.matches(for: "A paper kite, in a breeze!", localeIdentifier: "en").isEmpty)
  }

  @Test func bothInstalledModelsAnswerSimpleQueriesRegardlessOfInterfaceLanguage() async throws {
    try await withSettings { settings in
      let services = EmojiSearchServices(multilingualResourceDirectory: {
        Self.multilingualResources
      })
      let models = services.models(settings: settings)
      let miniLM = try #require(models.first { $0.provider == .miniLM }?.model)
      let e5 = try #require(models.first { $0.provider == .multilingual }?.model)
      for query in ["cat", "dog", "heart", "good morning"] {
        let route = EmojiSearchRoute(enabled: settings.enabledSearchProviders, query: query)
        async let english: Void = miniLM.request(
          query: query, localeIdentifier: "uk-UA", route: route)
        async let multilingual: Void = e5.request(
          query: query, localeIdentifier: "uk-UA", route: route)
        _ = await (english, multilingual)
        for model in [miniLM, e5] {
          #expect(model.issue == nil)
          #expect(!model.matches(for: query, localeIdentifier: "uk-UA").isEmpty)
        }
      }
      await e5.request(query: "Ранкова кава", localeIdentifier: "en-US")
      #expect(e5.issue == nil)
      #expect(
        e5.matches(for: "Ранкова кава", localeIdentifier: "en-US").contains { $0.value == "☕" })
    }
  }

  @Test(arguments: [true, false])
  func fastProcessingIsOptInForTheApprovedOpenAIKeyOnly(fast: Bool) async throws {
    try await withSettings { settings in
      let openAI = try #require(EmojiSearchConnection(apiKey: "fixture-key", provider: .openAI))
      let anthropic = try #require(
        EmojiSearchConnection(apiKey: "fixture-key", provider: .anthropic))
      settings.enable(openAI)
      settings.enable(anthropic)
      settings.setAPISpeed(fast ? .fast : .standard, for: openAI)
      settings.setAPISpeed(.fast, for: anthropic)
      let services = EmojiSearchServices(
        transport: { request in
          let data = try #require(request.httpBody)
          let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
          if request.url?.host == "api.openai.com" {
            #expect(body["service_tier"] as? String == (fast ? "fast" : nil))
            #expect(body["model"] as? String == "gpt-6-luna")
            return try OnlineHTTPFixture.response(request, OnlineHTTPFixture.openAI(values: ["🍉"]))
          }
          #expect(request.url?.host == "api.anthropic.com")
          #expect(body["service_tier"] == nil)
          #expect(body["speed"] == nil)
          return try OnlineHTTPFixture.response(request, EmojiAnthropicSearchTests.message())
        }, readKey: { _, _ in "fixture-key" })
      let sources = services.models(settings: settings).filter { $0.provider.usesAPIKey }
      #expect(sources.count == 2)
      for source in sources {
        #expect(source.model.delay(hasLocalResults: true) == .milliseconds(300))
        await source.model.request(query: "fruit", localeIdentifier: "en")
        #expect(source.model.issue == nil)
        #expect(!source.model.matches(for: "fruit", localeIdentifier: "en").isEmpty)
      }
    }
  }

  @Test func credentialReadFailuresRemainDistinctAndNeverDispatch() async throws {
    try await withSettings { settings in
      for unreadable in [false, true] {
        settings.configureTestConnections([.openAI])
        let services = EmojiSearchServices(
          transport: { _ in
            Issue.record("Unexpected credentialless dispatch")
            throw CancellationError()
          },
          readKey: { _, _ in
            if unreadable { throw URLError(.noPermissionsToReadFile) }
            return nil
          })
        let model = try #require(
          services.models(settings: settings).first { $0.provider == .openAI }?.model)
        await model.request(query: "cat", localeIdentifier: "en")
        #expect(model.issue?.kind == (unreadable ? .unreadableCredential : nil))
        #expect(settings.onlineProviders.contains(.openAI) == unreadable)
        #expect(model.invalidated == !unreadable)
      }
    }
  }

  @Test(arguments: [EmojiSearchProvider.openAI, .anthropic])
  func replacedMissingOrMalformedKeyInvalidatesOnlyTheAffectedConnection(
    provider: EmojiSearchProvider
  )
    async throws
  {
    try await withSettings { settings in
      let other: EmojiSearchProvider = provider == .openAI ? .anthropic : .openAI
      let approved = try #require(EmojiSearchConnection(apiKey: "approved-key", provider: provider))
      let unrelated = try #require(EmojiSearchConnection(apiKey: "unrelated-key", provider: other))
      settings.enable(unrelated)
      for key in ["replacement-key", nil, "invalid header"] {
        settings.enable(approved)
        let services = EmojiSearchServices(
          transport: { _ in
            Issue.record("An unverified key received selected text")
            throw CancellationError()
          },
          readKey: { _, source in
            #expect(source == provider)
            return key
          })
        let models = services.models(settings: settings, prefilled: true)
        let model = try #require(models.first { $0.provider == provider }?.model)
        let unaffected = try #require(models.first { $0.provider == other }?.model)
        await model.request(query: "fixture selection", localeIdentifier: "en")
        #expect(model.invalidated)
        #expect(!unaffected.invalidated)
        #expect(!settings.sharesPrefill(with: provider))
        #expect(settings.verifyPrefill(for: other, connection: unrelated))
        #expect(settings.onlineProviders == (key == nil ? [other] : [provider, other]))
        model.clear()
        await model.request(query: "fixture edit", localeIdentifier: "en")
        await model.request(query: "fixture selection", localeIdentifier: "en")
        #expect(!settings.searchProviders(prefilled: true).contains(provider))
      }
    }
  }

  @Test func temporaryKeychainFailureRequiresTheOriginalKeyBeforeResuming() async throws {
    try await withSettings { settings in
      let connection = try #require(EmojiSearchConnection(apiKey: "saved-key", provider: .openAI))
      settings.enable(connection)
      let calls = CandidateCalls()
      let readable = Mutex(false)
      let services = EmojiSearchServices(
        transport: { request in
          await calls.record(request.value(forHTTPHeaderField: "Authorization") ?? "", ids: [])
          return try OnlineHTTPFixture.response(request, OnlineHTTPFixture.openAI(values: ["🐱"]))
        },
        readKey: { _, _ in
          guard readable.withLock({ $0 }) else { throw URLError(.noPermissionsToReadFile) }
          return "saved-key"
        })
      func openPicker() throws -> EmojiAsyncSearchModel {
        try #require(
          services.models(settings: settings, prefilled: true).first { $0.provider == .openAI }?
            .model
        )
      }
      let locked = try openPicker()
      await locked.request(query: "fixture selection", localeIdentifier: "en")
      #expect(locked.issue?.kind == .unreadableCredential)
      #expect(await calls.requests.isEmpty)
      #expect(settings.verifyPrefill(for: .openAI, connection: connection))
      readable.withLock { $0 = true }
      let unlocked = try openPicker()
      await unlocked.request(query: "fixture edit", localeIdentifier: "en")
      #expect(await calls.requests.map(\.0) == ["Bearer saved-key"])
      #expect(unlocked.matches(for: "fixture edit", localeIdentifier: "en").first?.value == "🐱")
    }
  }

  @Test func cancelledKeyReadCannotRevokeANewerBinding() async throws {
    try await withSettings { settings in
      let old = try #require(EmojiSearchConnection(apiKey: "old-key", provider: .openAI))
      let new = try #require(EmojiSearchConnection(apiKey: "new-key", provider: .openAI))
      settings.enable(old)
      let services = EmojiSearchServices(
        transport: { _ in
          Issue.record("Cancelled search reached transport")
          throw CancellationError()
        },
        readKey: { _, _ in
          settings.credentialsWillChange(for: .openAI)
          settings.enable(new)
          throw URLError(.noPermissionsToReadFile)
        })
      let model = try #require(
        services.models(settings: settings, prefilled: true).first { $0.provider == .openAI }?.model
      )
      await model.request(query: "fixture selection", localeIdentifier: "en")
      #expect(model.invalidated)
      #expect(settings.verifyPrefill(for: .openAI, connection: new))
    }
  }

  @Test(arguments: [401, 403])
  func rejectedCredentialBlocksOtherPickersUntilActualKeyChange(status: Int) async throws {
    try await withSettings { settings in
      let credential = OpenAICredentialFixture()
      settings.enable(
        try #require(EmojiSearchConnection(apiKey: credential.key, provider: .openAI)))
      let requests = CandidateCalls()
      let services = EmojiSearchServices(
        transport: { request in
          await requests.record(request.value(forHTTPHeaderField: "Authorization") ?? "", ids: [])
          let url = try #require(request.url)
          let response = try #require(
            HTTPURLResponse(
              url: url, statusCode: status, httpVersion: nil, headerFields: nil))
          return (Data("private server message".utf8), response)
        },
        readKey: { _, _ in credential.key },
        openAIGate: EmojiOnlineDispatchGate(minimumSpacing: 0))
      for query in ["cat", "dog", "bird"] {
        let model = try #require(
          services.models(settings: settings).first { $0.provider == .openAI }?.model)
        await model.request(query: query, localeIdentifier: "en")
        #expect(
          model.issue?.kind == (status == 401 ? .rejectedCredential : .insufficientPermission))
      }
      #expect(await requests.requests.count == 1)
      await services.apiGate(for: .openAI).credentialsDidChange()
      let resetModel = try #require(
        services.models(settings: settings).first { $0.provider == .openAI }?.model)
      await resetModel.request(query: "after explicit save", localeIdentifier: "en")
      #expect(await requests.requests.count == 2)
      credential.key = "synthetic-changed-key"
      settings.enable(
        try #require(EmojiSearchConnection(apiKey: credential.key, provider: .openAI)))
      let model = try #require(
        services.models(settings: settings).first { $0.provider == .openAI }?.model)
      await model.request(query: "fish", localeIdentifier: "en")
      #expect(await requests.requests.count == 3)
      #expect(await requests.requests.last?.0 == "Bearer synthetic-changed-key")
    }
  }

  @Test func serviceRateLimitBlocksNewPickerAndPreservesRetryDate() async throws {
    try await withSettings { settings in
      settings.enable(
        try #require(EmojiSearchConnection(apiKey: "synthetic-test-key", provider: .openAI)))
      let requests = CandidateCalls()
      let instant = Date(timeIntervalSince1970: 1000)
      let services = EmojiSearchServices(
        transport: { request in
          await requests.record("dispatch", ids: [])
          let url = try #require(request.url)
          let response = try #require(
            HTTPURLResponse(
              url: url, statusCode: 429, httpVersion: nil,
              headerFields: ["Retry-After": "3600"]))
          return (Data(), response)
        },
        readKey: { _, _ in "synthetic-test-key" },
        openAIGate: EmojiOnlineDispatchGate(now: { instant }), now: { instant })
      for query in ["cat", "dog"] {
        if query == "dog" { await services.apiGate(for: .openAI).credentialsDidChange() }
        let model = try #require(
          services.models(settings: settings).first { $0.provider == .openAI }?.model)
        await model.request(query: query, localeIdentifier: "en")
        #expect(
          model.issue == EmojiSearchIssue(.rateLimited, retryAt: instant.addingTimeInterval(3600)))
      }
      #expect(await requests.requests.count == 1)
    }
  }

  nonisolated private static var multilingualResources: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appending(path: "ModelResources/Multilingual")
  }

  @Test func firstPickerCanUseAnInstallationThatFinishesValidationAfterOpening() async throws {
    let suite = "MojiMoji.FirstPicker.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = EmojiMultilingualModelStoreTests.Fixture()
    defer { fixture.clean() }
    try fixture.writeResources(to: fixture.installed)
    let store = try EmojiMultilingualModelStore(
      descriptor: fixture.descriptor, applicationSupportRoot: fixture.root,
      operations: fixture.operations)
    defaults.set(
      Data(#"{"enabled":["luna"],"sharing":{}}"#.utf8),
      forKey: "settings.onlineSearch")
    let settings = AppSettings(defaults: defaults, prefix: "settings", multilingualModel: store)
    #expect(settings.onlineProviders == [.openAI])
    let services = EmojiSearchServices(multilingualResourceDirectory: {
      _ = try await store.availableResourceDirectory()
      return Self.multilingualResources
    })
    let models = services.models(settings: settings, prefilled: true)
    #expect(!models.contains { $0.provider.isOnline })
    let e5 = try #require(models.first { $0.provider == .multilingual }?.model)
    #expect(!settings.multilingualSearchEnabled)
    let query = "Я хочу випити кави"
    let route = EmojiSearchRoute(enabled: settings.searchProviders(prefilled: true), query: query)
    await e5.request(query: query, localeIdentifier: "en", route: route)
    #expect(settings.multilingualSearchEnabled)
    #expect(e5.matches(for: query, localeIdentifier: "en").first?.value == "☕")
  }

  @Test func absentMultilingualInstallationNeverStartsSearch() async throws {
    let suite = "MojiMoji.AbsentModel.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: "settings.multilingualSearchEnabled")
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    #expect(!settings.multilingualSearchEnabled)
    #expect(
      !EmojiSearchServices().models(settings: settings).contains { $0.provider == .multilingual })
  }

  private final class OpenAICredentialFixture {
    var key = "synthetic-initial-key"
  }

  private actor CandidateCalls {
    private(set) var requests: [(String, [String])] = []

    func record(_ query: String, ids: [String]) { requests.append((query, ids)) }
  }

  private func withSettings(_ operation: (AppSettings) async throws -> Void) async throws {
    let suite = "MojiMoji.ModelComposition.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = EmojiMultilingualModelStoreTests.Fixture()
    defer { fixture.clean() }
    let model = try await fixture.verifiedStore()
    let settings = AppSettings(defaults: defaults, prefix: "settings", multilingualModel: model)
    try await operation(settings)
  }

}
