import Foundation
import Testing

@testable import EmojiMatch

struct EmojiSearchServicesTests {
  @Test(arguments: EmojiSearchProvider.online)
  func prefilledPickerHasNoOnlineModelWithoutConsentEvenWhenLocalSourcesAreOff(
    online: EmojiSearchProvider
  )
    async throws
  {
    try await withSettings { settings in
      settings.onlineProviders = [online]
      settings.lexicalSearchEnabled = false
      settings.miniLMSearchEnabled = false
      settings.multilingualSearchEnabled = false
      let services = EmojiSearchServices(readKey: { _, _ in
        Issue.record("Prefill must never read a credential before consent")
        return nil
      })
      #expect(services.models(settings: settings, prefilled: true).isEmpty)
      #expect(services.models(settings: settings).map(\.provider) == [online])
      let id = UUID()
      if online == .chatGPT { settings.selectChatGPTAccount(id) }
      let connection = try #require(
        online == .chatGPT
          ? EmojiSearchConnection(chatGPTAccount: id)
          : EmojiSearchConnection(apiKey: "fixture-key", provider: online))
      settings.grantPrefill(to: connection)
      #expect(services.models(settings: settings, prefilled: true).map(\.provider) == [online])
      settings.onlineProviders = []
      #expect(services.models(settings: settings, prefilled: true).isEmpty)
    }
  }

  @Test(arguments: EmojiSearchProvider.online)
  func longerDebounceIsLimitedToE5WhenResultsAreVisible(online: EmojiSearchProvider) async throws {
    try await withSettings { settings in
      settings.onlineProviders = [online]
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
    let suite = "EmojiMatch.MultilingualComposition.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    let model = try #require(
      EmojiSearchServices(multilingualResourceDirectory: { Self.multilingualResources })
        .models(settings: settings).first { $0.provider == .multilingual }?
        .model
    )
    let query = "Ранкова кава"
    await model.request(query: query, localeIdentifier: "en-US")
    #expect(model.failure == nil)
    let matches = model.matches(for: query, localeIdentifier: "en-US")
    let direct = try EmojiMultilingualSearchProvider(
      resourceDirectory: Self.multilingualResources)
    let expected = try await direct.matches(for: query, localeIdentifier: "uk")
    #expect(matches == expected)
    #expect(!matches.isEmpty)
  }

  @Test func packagedModelWorksThroughApplicationCompositionWithoutAnOnlineKey() async throws {
    let suite = "EmojiMatch.SearchServicesTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    let models = EmojiSearchServices().models(settings: settings)
    #expect(!models.contains { $0.provider.isOnline })
    let local = try #require(models.first { $0.provider == .miniLM }?.model)
    await local.request(query: "A paper kite, in a breeze!", localeIdentifier: "en")
    #expect(local.failure == nil)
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

  @Test func disablingSemanticAndOnlineRequiresNoModelResources() throws {
    let suite = "EmojiMatch.SearchDisabledTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    settings.miniLMSearchEnabled = false
    settings.multilingualSearchEnabled = false
    let models = EmojiSearchServices().models(settings: settings)
    #expect(models.first { $0.provider == .miniLM }?.model == nil)
    #expect(!models.contains { $0.provider.isOnline })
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
          #expect(model.failure == nil)
          #expect(!model.matches(for: query, localeIdentifier: "uk-UA").isEmpty)
        }
      }
      await e5.request(query: "Ранкова кава", localeIdentifier: "en-US")
      #expect(e5.failure == nil)
      #expect(
        e5.matches(for: "Ранкова кава", localeIdentifier: "en-US").contains { $0.value == "☕" })
    }
  }

  @Test func fastModeShortensOnlyTheCloudDelay() async throws {
    try await withSettings { settings in
      settings.onlineProviders = Set(EmojiSearchProvider.online)
      let services = EmojiSearchServices()
      for fast in [false, true] {
        settings.fastCloudSearch = fast
        let sources = services.models(settings: settings)
        #expect(sources.count == 5)
        for source in sources {
          if source.provider.isOnline {
            #expect(source.model.delay(hasLocalResults: true) == .milliseconds(fast ? 120 : 300))
          } else {
            #expect(source.model.delay(hasLocalResults: false) == .milliseconds(50))
          }
        }
      }
    }
  }

  @Test func credentialReadFailuresRemainDistinctAndNeverDispatch() async throws {
    try await withSettings { settings in
      settings.onlineProviders = [.luna]
      for unreadable in [false, true] {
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
          services.models(settings: settings).first { $0.provider == .luna }?.model)
        await model.request(query: "cat", localeIdentifier: "en")
        #expect(model.issue?.kind == (unreadable ? .unreadableCredential : .missingCredential))
        #expect(model.issue?.recovery == .settings)
      }
    }
  }

  @Test(arguments: [EmojiSearchProvider.luna, .anthropic])
  func replacedMissingOrUnreadableKeyRevokesOnlyItsOwnPrefillGrant(
    provider: EmojiSearchProvider
  )
    async throws
  {
    try await withSettings { settings in
      let other: EmojiSearchProvider = provider == .luna ? .anthropic : .luna
      let approved = try #require(EmojiSearchConnection(apiKey: "approved-key", provider: provider))
      let unrelated = try #require(EmojiSearchConnection(apiKey: "unrelated-key", provider: other))
      settings.onlineProviders = [provider, other]
      settings.fastCloudSearch = true
      settings.grantPrefill(to: unrelated)
      for key in ["replacement-key", "", nil, "invalid header"] {
        settings.grantPrefill(to: approved)
        let services = EmojiSearchServices(
          transport: { _ in
            Issue.record("An unverified key received selected text")
            throw CancellationError()
          },
          readKey: { _, source in
            #expect(source == provider)
            if key == "" { throw URLError(.noPermissionsToReadFile) }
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
        #expect(settings.onlineProviders == [provider, other])
        model.clear()
        await model.request(query: "fixture edit", localeIdentifier: "en")
        await model.request(query: "fixture selection", localeIdentifier: "en")
        #expect(!settings.searchProviders(prefilled: true).contains(provider))
      }
    }
  }

  @Test func cancelledKeyReadCannotRevokeANewerGrant() async throws {
    try await withSettings { settings in
      let old = try #require(EmojiSearchConnection(apiKey: "old-key", provider: .luna))
      let new = try #require(EmojiSearchConnection(apiKey: "new-key", provider: .luna))
      settings.onlineProviders = [.luna]
      settings.grantPrefill(to: old)
      let services = EmojiSearchServices(
        transport: { _ in
          Issue.record("Cancelled search reached transport")
          throw CancellationError()
        },
        readKey: { _, _ in
          settings.credentialsWillChange(for: .luna)
          settings.grantPrefill(to: new)
          throw URLError(.noPermissionsToReadFile)
        })
      let model = try #require(
        services.models(settings: settings, prefilled: true).first { $0.provider == .luna }?.model)
      await model.request(query: "fixture selection", localeIdentifier: "en")
      #expect(model.invalidated)
      #expect(settings.verifyPrefill(for: .luna, connection: new))
    }
  }

  @Test(arguments: [401, 403])
  func rejectedCredentialBlocksOtherPickersUntilActualKeyChange(status: Int) async throws {
    try await withSettings { settings in
      settings.onlineProviders = [.luna]
      let credential = LunaCredentialFixture()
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
          services.models(settings: settings).first { $0.provider == .luna }?.model)
        await model.request(query: query, localeIdentifier: "en")
        #expect(model.issue?.kind == .rejectedCredential)
      }
      #expect(await requests.requests.count == 1)
      await services.credentialsDidChange(.luna)
      let resetModel = try #require(
        services.models(settings: settings).first { $0.provider == .luna }?.model)
      await resetModel.request(query: "after explicit save", localeIdentifier: "en")
      #expect(await requests.requests.count == 2)
      credential.key = "synthetic-changed-key"
      let model = try #require(
        services.models(settings: settings).first { $0.provider == .luna }?.model)
      await model.request(query: "fish", localeIdentifier: "en")
      #expect(await requests.requests.count == 3)
      #expect(await requests.requests.last?.0 == "Bearer synthetic-changed-key")
    }
  }

  @Test func serviceRateLimitBlocksNewPickerAndPreservesRetryDate() async throws {
    try await withSettings { settings in
      settings.onlineProviders = [.luna]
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
        if query == "dog" { await services.credentialsDidChange(.luna) }
        let model = try #require(
          services.models(settings: settings).first { $0.provider == .luna }?.model)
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

  @Test func absentMultilingualInstallationOffersSettingsWithoutDownload() async throws {
    let suite = "EmojiMatch.AbsentModel.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    let model = try #require(
      EmojiSearchServices().models(settings: settings)
        .first { $0.provider == .multilingual }?
        .model)
    await model.request(query: "Ранкова кава", localeIdentifier: "uk")
    #expect(model.issue?.kind == .modelNotInstalled)
    #expect(model.issue?.recovery == .settings)
    #expect(model.matches(for: "Ранкова кава", localeIdentifier: "uk").isEmpty)
  }

  private final class LunaCredentialFixture {
    var key = "synthetic-initial-key"
  }

  private actor CandidateCalls {
    private(set) var requests: [(String, [String])] = []

    func record(_ query: String, ids: [String]) { requests.append((query, ids)) }
  }

  private func withSettings(_ operation: (AppSettings) async throws -> Void) async throws {
    let suite = "EmojiMatch.ModelComposition.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    try await operation(settings)
  }

}
