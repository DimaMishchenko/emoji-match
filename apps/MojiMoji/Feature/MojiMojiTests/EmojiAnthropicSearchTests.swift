import Foundation
import Synchronization
import Testing

@testable import MojiMoji

struct EmojiAnthropicSearchTests {
  @Test func messagesContractAndCatalogFiltering() async throws {
    let source = try provider { request in
      #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
      #expect(request.httpMethod == "POST")
      #expect(request.value(forHTTPHeaderField: "x-api-key") == "fixture-only")
      #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
      #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
      #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
      let data = try #require(request.httpBody)
      let payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
      #expect(
        Set(payload.keys) == [
          "messages", "model", "system", "max_tokens", "thinking", "output_config"
        ])
      #expect(payload["model"] as? String == "claude-haiku-5-5")
      #expect(payload["max_tokens"] as? Int == 256)
      #expect(payload["thinking"] as? [String: String] == ["type": "disabled"])
      #expect(payload["system"] as? String == EmojiOnlineQuery.instructions)
      let config = try #require(payload["output_config"] as? [String: Any])
      #expect(config["effort"] as? String == "low")
      let format = try #require(config["format"] as? [String: Any])
      #expect(format["type"] as? String == "json_schema")
      let schema = try #require(format["schema"] as? [String: Any])
      #expect(schema["required"] as? [String] == ["emojis"])
      #expect(schema["additionalProperties"] as? Bool == false)
      let properties = try #require(schema["properties"] as? [String: Any])
      let emojis = try #require(properties["emojis"] as? [String: Any])
      #expect(Set(emojis.keys) == ["type", "items"])
      #expect(emojis["type"] as? String == "array")
      #expect(emojis["items"] as? [String: String] == ["type": "string"])
      let messages = try #require(payload["messages"] as? [[String: String]])
      #expect(messages.count == 1)
      #expect(messages.first?["role"] == "user")
      let input = try #require(messages.first?["content"])
      #expect(
        try JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: String] == [
          "query": "наука & \"test\"", "locale": "uk_UA"
        ])
      return try OnlineHTTPFixture.response(request, Self.message())
    }
    let results = try await source.matches(for: "наука & \"test\"", localeIdentifier: "uk_UA")
    #expect(results.map(\.value) == ["👩‍🔬", "🧪", "🇺🇦"])
  }

  @Test func staleFastSelectionNeverRequestsPremiumProcessing() async throws {
    let model = CloudSearchModel(
      id: "claude-fable-5-2", name: "Claude Fable 5.2", serviceTiers: ["fast"])
    let provider = EmojiAPIKeySearchProvider(
      api: .anthropic, apiKey: "fixture-only", mapper: try EmojiCatalogMapping.apple.get(),
      model: model, speed: .fast,
      transport: { request in
        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["model"] as? String == model.id)
        #expect(body["speed"] == nil)
        #expect(body["service_tier"] == nil)
        var message = Self.message()
        message["model"] = model.id
        return try OnlineHTTPFixture.response(request, message)
      })
    let matches = try await provider.matches(for: "science", localeIdentifier: "en")
    #expect(!matches.isEmpty)
  }

  @Test(arguments: [0, 7, 12])
  func messagesAcceptEmptyAndBroadResultsWithoutArraySchemaBounds(count: Int) async throws {
    let values = "🍎🍏🍊🍋🍌🍉🍇🍓🍒🍍🥝🍑".prefix(count).map(String.init)
    let source = try provider { request in
      let data = try JSONSerialization.data(withJSONObject: ["emojis": values])
      var message = Self.message()
      message["content"] = [["type": "text", "text": String(decoding: data, as: UTF8.self)]]
      return try OnlineHTTPFixture.response(request, message)
    }
    let matches = try await source.matches(for: "fruit", localeIdentifier: "en")
    #expect(matches.map(\.value) == values)
  }

  @Test func rejectsRefusalsTruncationNonTextMalformedAndInvalidCatalogResults() async throws {
    let cases: [([String: Any], EmojiOnlineSearchError)] = [
      (
        ["type": "error", "error": ["type": "overloaded_error", "message": "private"]],
        .providerError
      ),
      (["stop_reason": "refusal"], .refusal),
      (["stop_reason": "max_tokens"], .incompleteResponse),
      (["stop_reason": "pause_turn"], .incompleteResponse),
      (["stop_reason": "tool_use"], .incompleteResponse),
      (["model": "unexpected"], .unexpectedModel),
      (["role": "user"], .malformedResponse),
      (["content": [["type": "tool_use", "name": "ignored"]]], .malformedResponse),
      (["content": [["type": "text", "text": "broken"]]], .malformedResponse),
      (
        ["content": [["type": "text", "text": #"{"emojis":["😀"],"other":true}"#]]],
        .malformedResponse
      ),
      (
        [
          "content": [
            [
              "type": "text",
              "text": #"{"emojis":["🍎","🍏","🍊","🍋","🍌","🍉","🍇","🍓","🍒","🍍","🥝","🍑","🥭"]}"#
            ]
          ]
        ],
        .malformedResponse
      ),
      (
        ["content": [["type": "text", "text": #"{"emojis":["🏿","😀😀","not an emoji"]}"#]]],
        .noValidMatches
      )
    ]
    for (fields, expected) in cases {
      let data = try JSONSerialization.data(
        withJSONObject: Self.message().merging(fields) { _, rhs in rhs })
      let source = try provider { request in
        let (_, http) = try OnlineHTTPFixture.response(request, nil)
        return (data, http)
      }
      await #expect(throws: expected) {
        try await source.matches(for: "test", localeIdentifier: "en")
      }
    }
  }

  @Test func HTTPFailuresNeverRetryAndDoNotExposeProviderText() async throws {
    let statuses: [(Int, EmojiSearchIssue.Kind)] = [
      (401, .rejectedCredential), (403, .insufficientPermission), (404, .modelUnavailable),
      (429, .rateLimited), (500, .unavailable), (529, .unavailable)
    ]
    for (status, kind) in statuses {
      let count = Mutex(0)
      let source = try provider { request in
        count.withLock { $0 += 1 }
        return try OnlineHTTPFixture.response(
          request,
          [
            "type": "error", "request_id": "req_fixture",
            "error": ["type": "api_error", "message": "private diagnostic"]
          ], status: status)
      }
      do {
        _ = try await source.matches(for: "test", localeIdentifier: "en")
        Issue.record("Expected an API failure")
      } catch {
        let issue = EmojiSearchIssue.from(error)
        #expect(issue.kind == kind)
        #expect(!String(describing: issue).contains("private"))
        if status == 429 { #expect(issue.retryAt != nil) }
      }
      #expect(count.withLock { $0 } == 1)
    }
  }

  @Test func cancelledOrOversizedInputNeverReachesTransport() async throws {
    let source = try provider { _ in
      Issue.record("An invalid or cancelled query was sent")
      throw CancellationError()
    }
    await #expect(throws: EmojiOnlineSearchError.invalidInput) {
      try await source.matches(for: String(repeating: "a", count: 257), localeIdentifier: "en")
    }
    #expect(try await source.matches(for: "  ", localeIdentifier: "en").isEmpty)
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await source.matches(for: "cat", localeIdentifier: "en")
    }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  private func provider(
    transport: @escaping EmojiOnlineHTTP.Transport
  ) throws -> EmojiAPIKeySearchProvider {
    EmojiAPIKeySearchProvider(
      api: .anthropic, apiKey: "fixture-only", mapper: try EmojiCatalogMapping.apple.get(),
      transport: transport)
  }

  nonisolated static func message() -> [String: Any] {
    [
      "id": "msg_fixture", "model": "claude-haiku-5-5",
      "type": "message", "role": "assistant", "stop_reason": "end_turn",
      "stop_sequence": NSNull(), "stop_details": NSNull(),
      "usage": ["input_tokens": 130, "output_tokens": 22],
      "content": [
        [
          "type": "text",
          "text": #"{"emojis":["👩🏿‍🔬","👩‍🔬","🧪","🧪🌡️","🇺🇦","unknown"]}"#
        ]
      ]
    ]
  }
}
