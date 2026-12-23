import Foundation
import Synchronization
import Testing

@testable import MojiMoji

struct EmojiAPIModelCatalogTests {
  private typealias API = EmojiAPIKeySearchProvider.API

  @Test func openAIReadsAllPagesAndKeepsNewTextModelsInProviderOrder() async throws {
    let calls = Mutex<[URLRequest]>([])
    let models = try await API.openAI.models(key: "fixture") { request in
      let first = calls.withLock {
        $0.append(request)
        return $0.count == 1
      }
      let ids =
        first
        ? [
          "gpt-7-sample", "gpt-6.1-terra", "gpt-6.2-sol", "gpt-image-2", "gpt-4o-realtime-preview",
          "gpt-4o-mini-transcribe", "text-embedding-3-small", "gpt-3.5-turbo", "gpt-4-turbo"
        ]
        : [
          "gpt-6-luna", "gpt-6.2-sol", "gpt-4o-mini", "o4-mini", "gpt-5.4-mini", "gpt-6.3-astra",
          "gpt-6.4-audio", "gpt-6.4-sample\n", "claude-haiku-5-5"
        ]
      return try OnlineHTTPFixture.response(
        request, ["data": ids.map { ["id": $0] }, "has_more": first, "last_id": "gpt-4-turbo"])
    }
    #expect(
      models.map(\.id) == [
        "gpt-7-sample", "gpt-6.1-terra", "gpt-6.2-sol", "gpt-6-luna", "gpt-4o-mini", "o4-mini",
        "gpt-5.4-mini", "gpt-6.3-astra"
      ])
    #expect(CloudSearchModel.preferred(in: models)?.id == "gpt-6-luna")
    #expect(CloudSearchModel.recommended(in: models).map(\.id) == ["gpt-6-luna", "gpt-6.2-sol"])
    #expect(models.first?.speeds == [.standard])
    let requests = calls.withLock { $0 }
    #expect(requests.count == 2)
    for request in requests {
      #expect(request.url?.host == "api.openai.com")
      #expect(request.url?.path == "/v1/models")
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
      #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
      #expect(request.httpMethod == "GET")
      #expect(request.httpBody == nil)
    }
    #expect(requests.last?.url?.query?.contains("after=gpt-4-turbo") == true)
  }

  @Test func anthropicHonorsCapabilitiesAndDoesNotInventRecommendations() async throws {
    let models = try await API.anthropic.models(key: "sk-ant-fixture") { request in
      #expect(request.url?.host == "api.anthropic.com")
      #expect(request.url?.path == "/v1/models")
      #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
      #expect(request.value(forHTTPHeaderField: "x-api-key") == "sk-ant-fixture")
      #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
      #expect(request.httpMethod == "GET")
      #expect(request.httpBody == nil)
      let second = request.url?.query?.contains("after_id=claude-opus-5-5") == true
      if second {
        return try OnlineHTTPFixture.response(
          request,
          [
            "data": [
              ["id": "claude-haiku-5-5", "display_name": "Claude Haiku 5.5"],
              ["id": "claude-opus-5-5"], ["id": "claude-new-6", "display_name": "Claude New 6"]
            ], "has_more": false
          ])
      }
      let entries: [[String: Any]] = [
        ["id": "claude-retired", "lifecycle": "retired"],
        ["id": "claude-other", "capabilities": ["structured_outputs": ["supported": false]]],
        ["id": "gpt-6-luna"],
        [
          "id": "claude-opus-5-5", "display_name": "Claude Opus 5.5",
          "capabilities": [
            "structured_outputs": ["supported": true], "effort": ["low": ["supported": true]]
          ]
        ]
      ]
      return try OnlineHTTPFixture.response(
        request, ["data": entries, "has_more": true, "last_id": "claude-opus-5-5"])
    }
    #expect(models.map(\.id) == ["claude-opus-5-5", "claude-haiku-5-5", "claude-new-6"])
    #expect(models.first?.name == "Claude Opus 5.5")
    #expect(models.first?.supportsLowEffort == true)
    #expect(models.first?.speeds == [.standard, .fast])
    #expect(models.last?.speeds == [.standard])
    #expect(CloudSearchModel.recommended(in: models).isEmpty)
    #expect(API.anthropic.defaultModel.id == "claude-haiku-5-5")
    #expect(API.openAI.defaultModel.id == "gpt-6-luna")
  }

  @Test func malformedPaginationAndCancellationNeverPublishPartialResults() async throws {
    for cursor in ["", "loop"] {
      let count = Mutex(0)
      await #expect(throws: EmojiOnlineSearchError.malformedResponse) {
        try await API.openAI.models(key: "fixture") { request in
          count.withLock { $0 += 1 }
          return try OnlineHTTPFixture.response(
            request, ["data": [["id": "gpt-6-luna"]], "has_more": true, "last_id": cursor])
        }
      }
      #expect(count.withLock { $0 } == (cursor.isEmpty ? 1 : 2))
    }
    let task = Task {
      try await API.anthropic.models(key: "fixture") { request in
        withUnsafeCurrentTask { $0?.cancel() }
        return try OnlineHTTPFixture.response(request, ["data": [["id": "claude-haiku-5-5"]]])
      }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test func malformedCatalogIsNotAnAuthoritativeEmptyList() async throws {
    for entry in [[:], ["id": " "]] {
      await #expect(throws: EmojiOnlineSearchError.malformedResponse) {
        try await API.openAI.models(key: "fixture") { request in
          try OnlineHTTPFixture.response(request, ["data": [entry]])
        }
      }
    }
  }

  @Test func catalogRequestsNeverUseTheWrongOrReplacedKey() async throws {
    let services = EmojiSearchServices(
      transport: { _ in
        Issue.record("Unexpected catalog request")
        throw CancellationError()
      }, readKey: { _, _ in "replacement" })
    let key = try #require(EmojiSearchConnection(apiKey: "original", provider: .openAI))
    await #expect(throws: EmojiSearchIssue(.unreadableCredential)) {
      try await services.availableModels(for: key, service: "fixture")
    }
    await #expect(throws: EmojiSearchIssue(.rejectedCredential)) {
      try await API.openAI.models(key: "sk-ant-fixture") { _ in
        Issue.record("Wrong provider")
        throw CancellationError()
      }
    }
  }

  @Test func restrictedKeyNeedsAnExplicitAlternativeBeforeItCanBeSaved() async throws {
    var saved: String?
    let services = EmojiSearchServices(transport: { request in
      if request.url?.path == "/v1/models" {
        return try OnlineHTTPFixture.response(
          request,
          [
            "data": [["id": "gpt-6-luna"], ["id": "gpt-6.2-sol"]]
          ])
      }
      #expect(request.url?.path == "/v1/responses/input_tokens")
      let data = try #require(request.httpBody)
      let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
      #expect(body["input"] == ".")
      #expect(body.count == 2)
      if body["model"] == "gpt-6-luna" {
        return try OnlineHTTPFixture.response(request, nil, status: 404)
      }
      #expect(body["model"] == "gpt-6.2-sol")
      return try OnlineHTTPFixture.response(
        request, ["object": "response.input_tokens", "input_tokens": 1])
    })
    let credentials = EmojiSearchCredentials(
      read: { _ in saved }, write: { _, value in saved = value })
    let entry = EmojiSearchCredentialModel(credentials: credentials, validate: services.validate)
    #expect(!(await entry.save("fixture", provider: .openAI)))
    #expect(saved == nil)
    let choice = try #require(entry.draftModels.first)
    #expect(choice.id == "gpt-6.2-sol")
    #expect(await entry.save("fixture", provider: .openAI, modelID: choice.id))
    #expect(saved == "fixture")
    #expect(entry.draftModels.isEmpty)
  }

  @Test func modelChoicePersistsAndCancelsOnlyItsOwnSearch() throws {
    let suite = "MojiMoji.ModelChoice.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults)
    let openAI = try #require(EmojiSearchConnection(apiKey: "fixture", provider: .openAI))
    let claude = try #require(EmojiSearchConnection(apiKey: "fixture", provider: .anthropic))
    settings.enable(openAI)
    settings.enable(claude)
    settings.setAPISpeed(.fast, for: openAI)
    let services = EmojiSearchServices()
    let sources = services.models(settings: settings, prefilled: true)
    let sol = CloudSearchModel(
      id: "gpt-6.2-sol", name: "GPT-6.2 Sol", serviceTiers: ["fast", "ultrafast"])
    settings.selectAPIModel(sol, for: openAI)
    #expect(settings.apiSpeed(for: openAI) == .standard)
    #expect(settings.verifyPrefill(for: .openAI, connection: openAI))
    #expect(sources.filter { $0.model.invalidated }.map(\.provider) == [.openAI])
    settings.setAPISpeed(.ultrafast, for: openAI)
    settings.selectAPIModel(sol, for: claude)
    #expect(settings.apiModel(for: claude)?.id == "claude-haiku-5-5")
    let restored = AppSettings(defaults: defaults)
    #expect(restored.apiModel(for: openAI)?.id == sol.id)
    #expect(restored.apiSpeed(for: openAI) == .ultrafast)
    #expect(restored.apiModel(for: claude)?.id == "claude-haiku-5-5")
    restored.disable(.openAI)
    #expect(restored.apiModel(for: openAI)?.id == sol.id)
    restored.enable(openAI)
    #expect(restored.apiSpeed(for: openAI) == .standard)
    let other = try #require(EmojiSearchConnection(apiKey: "replacement", provider: .openAI))
    restored.enable(other)
    restored.selectAPIModel(sol, for: openAI)
    #expect(restored.apiModel(for: other)?.id == "gpt-6-luna")
    #expect(restored.apiSpeed(for: other) == .standard)
  }

  @Test func selectedIDsAndCapabilitiesReachSearchWithoutFetchingModelsWhileTyping() async throws {
    let suite = "MojiMoji.SelectedRequests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults)
    let requests = Mutex<[String]>([])
    let services = EmojiSearchServices(
      transport: { request in
        let path = try #require(request.url?.path)
        requests.withLock { $0.append(path) }
        let openAI = request.url?.host == "api.openai.com"
        if path == "/v1/models" {
          let item: [String: Any] = [
            "id": openAI ? "gpt-6.2-sol" : "claude-opus-5-5",
            "capabilities": ["effort": ["low": ["supported": true]]]
          ]
          return try OnlineHTTPFixture.response(request, ["data": [item]])
        }
        let body = try #require(
          JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        if openAI {
          #expect(body["model"] as? String == "gpt-6.2-sol")
          #expect(body["service_tier"] as? String == "ultrafast")
          #expect(body["reasoning"] as? [String: String] == ["effort": "low"])
          return try OnlineHTTPFixture.response(
            request, OnlineHTTPFixture.openAI(model: "gpt-6.2-sol-2026-10-11"))
        }
        #expect(body["model"] as? String == "claude-opus-5-5")
        #expect(body["speed"] as? String == "fast")
        #expect(body["thinking"] == nil)
        #expect((body["output_config"] as? [String: Any])?["effort"] as? String == "low")
        var message = EmojiAnthropicSearchTests.message()
        message["model"] = "claude-opus-5-5"
        message["content"] = [
          ["type": "thinking", "thinking": "ignored"],
          ["type": "text", "text": #"{"emojis":["🍋"]}"#]
        ]
        return try OnlineHTTPFixture.response(request, message)
      }, readKey: { _, _ in "example" })
    for provider in [EmojiSearchProvider.openAI, .anthropic] {
      let key = try #require(EmojiSearchConnection(apiKey: "example", provider: provider))
      settings.enable(key)
      let models = try await services.availableModels(
        for: key, service: settings.searchCredentialService)
      let selected = try #require(models.first)
      settings.selectAPIModel(selected, for: key)
      settings.setAPISpeed(provider == .openAI ? .ultrafast : .fast, for: key)
    }
    let persisted = AppSettings(defaults: defaults)
    for source in services.models(settings: persisted, prefilled: true)
    where source.provider.usesAPIKey {
      await source.model.request(query: "fruit", localeIdentifier: "en")
      #expect(source.model.issue == nil)
      #expect(!source.model.matches(for: "fruit", localeIdentifier: "en").isEmpty)
    }
    #expect(
      requests.withLock { $0 } == ["/v1/models", "/v1/models", "/v1/responses", "/v1/messages"])
  }

  @Test func removedModelPausesOnlyItsKeyAndNeedsNoNewGrantWhenItReturns() async throws {
    let suite = "MojiMoji.ModelUnavailable.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults)
    let key = try #require(EmojiSearchConnection(apiKey: "fixture", provider: .openAI))
    let sol = CloudSearchModel(apiID: "gpt-6.2-sol", name: "GPT-6.2 Sol")
    let luna = API.openAI.defaultModel
    settings.enable(key)
    settings.selectAPIModel(sol, for: key)
    settings.setAPISpeed(.fast, for: key)
    settings.reconcileAPIModels([luna], for: key)
    let reopened = AppSettings(defaults: defaults)
    #expect(reopened.apiModel(for: key) == nil)
    #expect(reopened.apiSpeed(for: key) == .standard)
    let services = EmojiSearchServices(
      transport: { _ in
        Issue.record("A missing selection cannot switch to another model")
        throw CancellationError()
      }, readKey: { _, _ in "fixture" })
    let search = try #require(
      services.models(settings: reopened, prefilled: true).first { $0.provider == .openAI })
    await search.model.request(query: "fruit", localeIdentifier: "en")
    #expect(search.model.issue?.kind == .modelUnavailable)
    reopened.reconcileAPIModels([sol, luna], for: key)
    #expect(reopened.apiModel(for: key) == sol)
    #expect(reopened.apiSpeed(for: key) == .standard)
    #expect(reopened.verifyPrefill(for: .openAI, connection: key))
  }

  @Test func choosingAnotherModelRepairsOnlyModelAccessAndWaitsForANewQuery() async throws {
    let suite = "MojiMoji.ModelAccess.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults)
    let key = try #require(EmojiSearchConnection(apiKey: "fixture", provider: .openAI))
    settings.enable(key)
    let gate = EmojiOnlineDispatchGate(minimumSpacing: 0)
    let count = Mutex(0)
    let services = EmojiSearchServices(
      transport: { request in
        count.withLock { $0 += 1 }
        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        if body["model"] as? String == "gpt-6-luna" {
          return try OnlineHTTPFixture.response(request, nil, status: 403)
        }
        #expect(body["model"] as? String == "gpt-6.2-sol")
        return try OnlineHTTPFixture.response(
          request, OnlineHTTPFixture.openAI(model: "gpt-6.2-sol"))
      }, readKey: { _, _ in "fixture" }, openAIGate: gate)
    let credentials = EmojiSearchCredentials(
      read: { _ in "fixture" },
      write: { _, _ in
        Issue.record("Changing the model cannot replace the key")
      })
    let entry = EmojiSearchCredentialModel(
      credentials: credentials, gate: gate, validate: services.validate)
    let original = try #require(
      services.models(settings: settings).first { $0.provider == .openAI })
    await original.model.request(query: "fruit", localeIdentifier: "en")
    await entry.refresh(provider: .openAI)
    #expect(entry.blocked == .insufficientPermission)
    await entry.selectModel(API.openAI.defaultModel, settings: settings)
    #expect(await gate.block(for: key) == .insufficientPermission)
    let sol = CloudSearchModel(apiID: "gpt-6.2-sol", name: "GPT-6.2 Sol")
    await entry.selectModel(sol, settings: settings)
    #expect(entry.blocked == nil)
    #expect(count.withLock { $0 } == 1)
    #expect(original.model.invalidated)
    let updated = try #require(
      services.models(settings: settings, prefilled: true).first { $0.provider == .openAI })
    await updated.model.request(query: "pear", localeIdentifier: "en")
    #expect(updated.model.issue == nil)
    #expect(count.withLock { $0 } == 2)
  }

  @Test func planDefaultsToLunaEvenWhenAnotherModelIsListedFirst() async throws {
    let fixture = try ChatGPTFixture()
    let accounts = fixture.store()
    let account = try await accounts.signIn(id: nil)
    let plan = ChatGPTPlan(
      accounts: accounts,
      load: { request in
        try OnlineHTTPFixture.response(
          request,
          [
            "models": ["gpt-6.3-astra", "gpt-6.2-sol", "gpt-6-luna"]
              .map {
                ["slug": $0, "visibility": "list", "display_name": $0]
              }
          ])
      },
      stream: { request in
        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["model"] as? String == "gpt-6-luna")
        #expect(body["service_tier"] == nil)
        return #"{"emojis":["🍋"]}"#
      })
    let matches = try await plan.matches(
      query: "fruit", locale: "en", accountID: account.id, model: nil)
    #expect(matches.first?.value == "🍋")
    let models = try await plan.models(for: account.id, reload: false)
    #expect(CloudSearchModel.preferred(in: Array(models.prefix(2)))?.id == "gpt-6.2-sol")
    #expect(CloudSearchModel.preferred(in: Array(models.prefix(1)))?.id == "gpt-6.3-astra")
  }
}
