import Foundation
import Testing

@testable import EmojiMatch

struct EmojiSearchServicesTests {
  @Test func prefilledPickerHasNoOnlineModelWithoutConsentEvenWhenLocalSourcesAreOff()
    async throws
  {
    try await withSettings { settings in
      settings.lunaSearchEnabled = true
      settings.lexicalSearchEnabled = false
      settings.miniLMSearchEnabled = false
      settings.multilingualSearchEnabled = false
      let services = EmojiSearchServices(lunaCredential: { _ in
        Issue.record("Prefill must never read a credential before consent")
        return nil
      })
      #expect(services.models(settings: settings, prefilled: true).isEmpty)
      #expect(services.models(settings: settings).map(\.provider) == [.luna])
      settings.sharePrefilledSearchesWithLuna = true
      #expect(services.models(settings: settings, prefilled: true).map(\.provider) == [.luna])
      settings.lunaSearchEnabled = false
      #expect(services.models(settings: settings, prefilled: true).isEmpty)
    }
  }

  @Test func longerDebounceIsLimitedToE5WhenResultsAreVisible() async throws {
    try await withSettings { settings in
      settings.lunaSearchEnabled = true
      let sources = EmojiSearchServices().models(settings: settings)
      #expect(sources.count == 3)
      for source in sources {
        let delay = source.provider == .luna ? Duration.milliseconds(300) : .milliseconds(50)
        #expect(source.model.delay(hasLocalResults: false) == delay)
        #expect(
          source.model.delay(hasLocalResults: true)
            == (source.provider == .multilingual ? .milliseconds(225) : delay))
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
    #expect(matches.count == 6)
  }

  @Test func packagedModelWorksThroughApplicationCompositionWithoutAnOnlineKey() async throws {
    let suite = "EmojiMatch.SearchServicesTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    let models = EmojiSearchServices().models(settings: settings)
    #expect(!models.contains { $0.provider == .luna })
    let local = try #require(models.first { $0.provider == .miniLM }?.model)
    await local.request(query: "A paper kite, in a breeze!", localeIdentifier: "en")
    #expect(local.failure == nil)
    let matches = local.matches(for: "A paper kite, in a breeze!", localeIdentifier: "en")
    #expect(matches.count == 6)
    #expect(matches.first?.id == "1FA81")
    #expect(matches.allSatisfy { $0.score.isFinite && $0.sourceURLs.isEmpty })
    #expect(Set(matches.map(\.id)).count == 6)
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
    #expect(!models.contains { $0.provider == .luna })
  }

  @Test func bothEnabledModelsOnlyAnswerTheirOwnQueryLanguage() async throws {
    let suite = "EmojiMatch.LanguageRouting.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    let models = EmojiSearchServices(multilingualResourceDirectory: { Self.multilingualResources })
      .models(settings: settings)
    let miniLM = try #require(models.first { $0.provider == .miniLM }?.model)
    let e5 = try #require(models.first { $0.provider == .multilingual }?.model)
    await miniLM.request(query: "Ранкова кава", localeIdentifier: "en-US")
    #expect(miniLM.failure == nil)
    #expect(miniLM.matches(for: "Ранкова кава", localeIdentifier: "en-US").isEmpty)
    await e5.request(query: "good morning", localeIdentifier: "uk-UA")
    #expect(e5.failure == nil)
    #expect(e5.matches(for: "good morning", localeIdentifier: "uk-UA").isEmpty)
    await miniLM.request(query: "good morning", localeIdentifier: "uk-UA")
    #expect(miniLM.failure == nil)
    #expect(miniLM.matches(for: "good morning", localeIdentifier: "uk-UA").count == 6)
    await e5.request(query: "Ранкова кава", localeIdentifier: "en-US")
    #expect(e5.failure == nil)
    #expect(e5.matches(for: "Ранкова кава", localeIdentifier: "en-US").count == 6)
  }

  @Test func credentialReadFailuresRemainDistinctAndNeverDispatch() async throws {
    try await withSettings { settings in
      settings.lunaSearchEnabled = true
      for unreadable in [false, true] {
        let services = EmojiSearchServices(
          lunaTransport: { _ in
            Issue.record("Unexpected credentialless dispatch")
            throw CancellationError()
          },
          lunaCredential: { _ in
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

  @Test(arguments: [401, 403])
  func rejectedCredentialBlocksOtherPickersUntilActualKeyChange(status: Int) async throws {
    try await withSettings { settings in
      settings.lunaSearchEnabled = true
      let credential = LunaCredentialFixture()
      let requests = CandidateCalls()
      let services = EmojiSearchServices(
        lunaTransport: { request in
          await requests.record(request.value(forHTTPHeaderField: "Authorization") ?? "", ids: [])
          let url = try #require(request.url)
          let response = try #require(
            HTTPURLResponse(
              url: url, statusCode: status, httpVersion: nil, headerFields: nil))
          return (Data("private server message".utf8), response)
        },
        lunaCredential: { _ in credential.key },
        lunaGate: EmojiLunaDispatchGate(minimumSpacing: 0))
      for query in ["cat", "dog", "bird"] {
        let model = try #require(
          services.models(settings: settings).first { $0.provider == .luna }?.model)
        await model.request(query: query, localeIdentifier: "en")
        #expect(model.issue?.kind == .rejectedCredential)
      }
      #expect(await requests.requests.count == 1)
      await services.credentialsDidChange()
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
      settings.lunaSearchEnabled = true
      let requests = CandidateCalls()
      let instant = Date(timeIntervalSince1970: 1000)
      let services = EmojiSearchServices(
        lunaTransport: { request in
          await requests.record("dispatch", ids: [])
          let url = try #require(request.url)
          let response = try #require(
            HTTPURLResponse(
              url: url, statusCode: 429, httpVersion: nil,
              headerFields: ["Retry-After": "3600"]))
          return (Data(), response)
        },
        lunaCredential: { _ in "synthetic-test-key" },
        lunaGate: EmojiLunaDispatchGate(now: { instant }), now: { instant })
      for query in ["cat", "dog"] {
        if query == "dog" { await services.credentialsDidChange() }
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
