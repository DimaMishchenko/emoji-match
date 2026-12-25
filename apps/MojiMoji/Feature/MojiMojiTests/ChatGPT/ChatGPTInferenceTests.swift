import Foundation
import Synchronization
import Testing

@testable import MojiMoji

struct ChatGPTInferenceTests {
  @Test func processingSpeedsFollowTheCurrentModelCatalog() async throws {
    let choices = try await ChatGPTInference.models(accessToken: "fixture") { request in
      try OnlineHTTPFixture.response(
        request,
        [
          "models": [
            [
              "slug": "one", "display_name": "One", "visibility": "list",
              "service_tiers": [["id": "ultrafast"], ["id": "priority"], ["id": "unsupported"]]
            ],
            [
              "slug": "two", "display_name": "Two", "visibility": "list",
              "service_tiers": [], "additional_speed_tiers": ["ultrafast"]
            ],
            [
              "slug": "three", "display_name": "Three", "visibility": "list",
              "additional_speed_tiers": ["fast", "fast"]
            ],
            ["slug": "four", "display_name": "Four", "visibility": "list"],
            [
              "slug": "five", "display_name": "Five", "visibility": "hide",
              "service_tiers": [["id": "ultrafast"]]
            ]
          ]
        ])
    }
    #expect(
      choices.map(\.speeds) == [
        [.standard, .fast, .ultrafast], [.standard], [.standard, .fast], [.standard]
      ])
    let first = try #require(choices.first)
    let last = try #require(choices.last)
    func tier(_ model: CloudSearchModel, speed: SearchResponseSpeed) throws -> String? {
      let request = try ChatGPTInference.request(
        input: "fruit", model: model, speed: speed, accessToken: "fixture")
      let data = try #require(request.httpBody)
      let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
      return body["service_tier"] as? String
    }
    #expect(try tier(first, speed: .standard) == nil)
    #expect(try tier(first, speed: .fast) == "priority")
    #expect(try tier(first, speed: .ultrafast) == "ultrafast")
    #expect(try tier(last, speed: .ultrafast) == nil)
    #expect(try tier(last, speed: .fast) == nil)
  }

  @Test(arguments: [true, false])
  func planDispatchRechecksUltrafastSupport(advertised: Bool) async throws {
    let fixture = try ChatGPTFixture()
    let accounts = fixture.store()
    let account = try await accounts.signIn(id: nil)
    let plan = ChatGPTPlan(
      accounts: accounts,
      load: { request in
        try OnlineHTTPFixture.response(
          request,
          [
            "models": [
              [
                "slug": "fixture-sol", "display_name": "Sol", "visibility": "list",
                "service_tiers": advertised ? [["id": "ultrafast"]] : []
              ]
            ]
          ])
      },
      stream: { request in
        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["model"] as? String == "fixture-sol")
        #expect(body["service_tier"] as? String == (advertised ? "ultrafast" : nil))
        return #"{"emojis":["🍋"]}"#
      })
    let matches = try await plan.matches(
      query: "fruit", locale: "en", accountID: account.id, model: "fixture-sol", speed: .ultrafast)
    #expect(matches.first?.value == "🍋")
  }

  @Test func authorizedQueryUsesOnlyAccountModelsAndPublicStreamingContract() async throws {
    let fixture = try ChatGPTFixture()
    let accounts = fixture.store()
    let account = try await accounts.signIn(id: nil)
    let calls = Mutex<[URLRequest]>([])
    let plan = ChatGPTPlan(
      accounts: accounts, load: { try fixture.load($0) },
      stream: { request in
        calls.withLock { $0.append(request) }
        return try await Self.stream(path: "complete")
      })
    let choices = try await plan.models(for: account.id, reload: true)
    #expect(choices.map(\.name) == ["Fast", "Balanced"])
    let results = try await plan.matches(
      query: "morning coffee", locale: "en-US", accountID: account.id, model: choices[1].id)
    #expect(results.map(\.value) == ["☕", "🌅"])
    let models = fixture.state.withLock { $0.requests }.filter { $0.url?.path == "/v1/models" }
    #expect(models.count == 1)
    #expect(models.first?.url?.absoluteString == "https://api.openai.com/v1/models")
    #expect(models.first?.httpMethod == "GET")
    let captured = calls.withLock { $0 }
    let request = try #require(captured.first)
    #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
    #expect(
      request.value(forHTTPHeaderField: "Authorization") == "Bearer access-oaiapp_fixture_1-0")
    #expect(
      request.value(forHTTPHeaderField: "Authorization")
        == models.first?.value(forHTTPHeaderField: "Authorization"))
    let data = try #require(request.httpBody)
    let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(Set(body.keys) == ["input", "instructions", "store", "stream", "model"])
    #expect(body["store"] as? Bool == false)
    #expect(body["stream"] as? Bool == true)
    #expect(body["model"] as? String == "fixture-balanced")
    let instructions = try #require(body["instructions"] as? String)
    #expect(instructions.hasPrefix(EmojiOnlineQuery.instructions))
    #expect(instructions.contains(#"{"emojis":["😀"]}"#))
    let input = try #require(body["input"] as? [[String: String]])
    #expect(input == [["role": "user", "content": #"{"locale":"en-US","query":"morning coffee"}"#]])
    await #expect(throws: EmojiSearchIssue(.modelUnavailable)) {
      try await plan.matches(query: "tea", locale: "en", accountID: account.id, model: "hidden")
    }
    #expect(calls.withLock { $0.count } == 1)
  }

  @Test(arguments: ["empty", "broad"])
  func completedStreamsPreserveEmptyAndBroadResults(path: String) async throws {
    let fixture = try ChatGPTFixture()
    let accounts = fixture.store()
    let account = try await accounts.signIn(id: nil)
    let plan = ChatGPTPlan(
      accounts: accounts, load: { try fixture.load($0) },
      stream: { _ in try await Self.stream(path: path) })
    let matches = try await plan.matches(
      query: "fruit", locale: "en", accountID: account.id, model: nil)
    let expected = path == "empty" ? [] : "🍎🍏🍊🍋🍌🍉🍇🍓🍒🍍🥝🍑".map(String.init)
    #expect(matches.map(\.value) == expected)
  }

  @Test func streamRequiresCompletedAndRejectsLateFailuresEvenAfterValidText() async {
    for path in ["truncated", "done", "incomplete", "cancelled"] {
      await #expect(throws: EmojiOnlineSearchError.incompleteResponse) {
        try await Self.stream(path: path)
      }
    }
    await #expect(throws: EmojiOnlineSearchError.refusal) { try await Self.stream(path: "refused") }
    for path in ["malformed", "disagree", "plain-json", "html", "bad-response", "bad-status"] {
      await #expect(throws: EmojiOnlineSearchError.malformedResponse) {
        try await Self.stream(path: path)
      }
    }
    for (path, expected) in [
      ("limited", EmojiSearchIssue.Kind.planLimit),
      ("error", .unavailable), ("forbidden", .planRestricted)
    ] {
      do {
        _ = try await Self.stream(path: path)
        Issue.record("Expected a stream or admission error")
      } catch let issue as EmojiSearchIssue {
        #expect(issue.kind == expected)
        #expect(issue.diagnostic?.status == (path == "forbidden" ? 403 : 200))
        #expect(issue.diagnostic?.requestID == "req_fixture")
        if path == "forbidden" { #expect(issue.diagnostic?.shape == .detail) }
        if path == "limited" {
          #expect(issue.diagnostic?.shape == .structured)
          #expect(issue.diagnostic?.code == "subscription_sharing_usage_limit_exceeded")
        }
      } catch { Issue.record("Unexpected stream failure") }
    }
    await #expect(throws: EmojiOnlineSearchError.responseTooLarge) {
      try await Self.stream(path: "too-big")
    }
  }

  @Test(arguments: ["wrong-mime", "no-mime"])
  func validEventBodiesStillRequireCompletionRegardlessOfHeaders(path: String) async throws {
    let output = try await Self.stream(path: path)
    #expect(output == #"{"emojis":["☕","🌅","☕","unknown"]}"#)
  }

  @Test func readsMultilineEventsAndFinalMessageWhenDeltasAreAbsent() throws {
    let event = #"""
      : stream begins
      event: response.completed
      data: {"type":"response.completed",
      data: "response":{"status":"completed","output":[{"type":"reasoning"},{"type":"message","role":"assistant","status":"completed","content":[{"type":"output_text","text":"{\"emojis\":[\"👩‍🔬\"]}"}]}]}}
      """#
    for separator in ["\r", "\n", "\r\n"] {
      let bytes = event.replacingOccurrences(of: "\n", with: separator) + separator + separator
      var stream = ChatGPTEventStream()
      let outputs = try bytes.utf8.compactMap { try stream.receive($0) }
      #expect(outputs == [#"{"emojis":["👩‍🔬"]}"#])
    }
  }

  @Test func planLimitPausesOneAccountAndNeverUsesCredentialsFromAnother() async throws {
    let fixture = try ChatGPTFixture()
    let store = fixture.store()
    let account = try await store.signIn(id: nil)
    fixture.state.withLock { $0.clientID = "oaiapp_fixture_2" }
    let other = try await store.signIn(id: nil)
    let attempts = Mutex<[String]>([])
    let plan = ChatGPTPlan(
      accounts: store, load: { try fixture.load($0) },
      stream: { request in
        let authorization = request.value(forHTTPHeaderField: "Authorization") ?? ""
        attempts.withLock { $0.append(authorization) }
        if authorization.contains("fixture_1") { throw EmojiSearchIssue(.planLimit) }
        return #"{"emojis":["🐈"]}"#
      })
    for query in ["cat", "dog"] {
      await #expect(throws: EmojiSearchIssue(.planLimit)) {
        try await plan.matches(query: query, locale: "en", accountID: account.id, model: nil)
      }
    }
    #expect(await plan.recovery(for: account.id) == .reviewUsage)
    #expect(await plan.recovery(for: other.id) == nil)
    let results = try await plan.matches(
      query: "cat", locale: "en", accountID: other.id, model: nil)
    #expect(results.first?.value == "🐈")
    #expect(
      attempts.withLock { $0 } == [
        "Bearer access-oaiapp_fixture_1-0", "Bearer access-oaiapp_fixture_2-0"
      ])
    await plan.resume(account.id)
    #expect(await plan.recovery(for: account.id) == .retryPending)
    _ = try await plan.models(for: account.id, reload: true)
    #expect(await plan.recovery(for: account.id) == .retryPending)
    #expect(attempts.withLock { $0.count } == 2)
    await #expect(throws: EmojiSearchIssue(.planLimit)) {
      try await plan.matches(query: "coffee", locale: "en", accountID: account.id, model: nil)
    }
    #expect(await plan.recovery(for: account.id) == .reviewUsage)
    #expect(await plan.recovery(for: other.id) == nil)
  }

  @Test func malformedModelCatalogAndMissingGrantCannotTriggerInference() async throws {
    let fixture = try ChatGPTFixture()
    let store = fixture.store()
    let account = try await store.signIn(id: nil)
    let plan = ChatGPTPlan(
      accounts: store,
      load: { request in try OnlineHTTPFixture.response(request, ["data": [["id": "byok-model"]]])
      },
      stream: { _ in
        Issue.record("Unexpected inference")
        throw CancellationError()
      })
    await #expect(throws: EmojiOnlineSearchError.malformedResponse) {
      try await plan.matches(query: "coffee", locale: "en", accountID: account.id, model: nil)
    }
    await #expect(throws: EmojiSearchIssue(.signIn)) {
      try await plan.matches(query: "coffee", locale: "en", accountID: UUID(), model: nil)
    }
  }

  @Test func invalidatedRefreshRequiresSignInAndCannotBeResumedAsUsage() async throws {
    let fixture = try ChatGPTFixture()
    let accounts = fixture.store()
    let account = try await accounts.signIn(id: nil)
    fixture.state.withLock {
      $0.now.addTimeInterval(3601)
      $0.tokenFailure = "refresh_token_invalidated"
    }
    let plan = ChatGPTPlan(
      accounts: accounts, load: { try fixture.load($0) },
      stream: { _ in
        Issue.record("A disconnected account cannot search")
        throw CancellationError()
      })
    await #expect(throws: EmojiSearchIssue(.signIn)) {
      try await plan.matches(query: "cat", locale: "en", accountID: account.id, model: nil)
    }
    #expect(await plan.recovery(for: account.id) == .signIn)
    await plan.resume(account.id)
    #expect(await plan.recovery(for: account.id) == .signIn)
    #expect(try await accounts.accounts().first?.isSignedIn == false)
  }

  @Test func machineReadableErrorsHaveSafeActionsWithoutProviderDetails() {
    let cases: [String: EmojiSearchIssue.Kind] = [
      "subscription_sharing_usage_limit_exceeded": .planLimit,
      "subscription_sharing_usage_unavailable": .unavailable,
      "subscription_sharing_invalid_user": .signIn,
      "subscription_sharing_user_not_eligible": .planRestricted,
      "subscription_sharing_route_not_supported": .planConfiguration,
      "subscription_sharing_unsupported_capability": .planConfiguration,
      "chatpass_v2_scope_not_authorized": .planPermission,
      "unknown": .unavailable
    ]
    for (code, expected) in cases {
      let issue = ChatGPTInference.failure(body: ["error": ["code": code, "message": "private"]])
      #expect(issue.kind == expected)
      #expect(!String(describing: issue).contains("private"))
    }
  }

  nonisolated private static func stream(path: String) async throws -> String {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ChatGPTStreamProtocol.self]
    let url = try #require(URL(string: "https://example.invalid/" + path))
    return try await ChatGPTInference.liveStream(URLRequest(url: url), configuration: configuration)
  }
}

nonisolated private final class ChatGPTStreamProtocol: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url else { return }
    let path = url.lastPathComponent
    var headers = [
      "Content-Type": path == "wrong-mime" ? "application/json" : "text/event-stream; charset=utf-8"
    ]
    if path == "no-mime" { headers["Content-Type"] = nil }
    if path == "plain-json" { headers["Content-Type"] = "application/json" }
    if path == "html" { headers["Content-Type"] = "text/html" }
    headers["x-request-id"] = "req_fixture"
    if path == "too-big" { headers["Content-Length"] = "1048577" }
    guard
      let response = HTTPURLResponse(
        url: url, statusCode: path == "forbidden" ? 403 : 200, httpVersion: nil,
        headerFields: headers)
    else { return }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    let records: [String]
    switch path {
    case "empty":
      records = [#"{"type":"response.output_text.delta","delta":"{\"emojis\":[]}"}"#]
    case "broad":
      records = [
        #"{"type":"response.output_text.delta","delta":"{\"emojis\":[\"🍎\",\"🍏\",\"🍊\",\"🍋\",\"🍌\",\"🍉\","}"#,
        #"{"type":"response.output_text.delta","delta":"\"🍇\",\"🍓\",\"🍒\",\"🍍\",\"🥝\",\"🍑\"]}"}"#
      ]
    default:
      records = [
        #"{"type":"response.created","response":{"status":"in_progress"}}"#,
        #"{"type":"response.output_text.delta","delta":"{\"emojis\":[\"☕\","}"#,
        #"{"type":"response.output_text.delta","delta":"\"🌅\",\"☕\",\"unknown\"]}"}"#
      ]
    }
    let tail: [String]
    switch path {
    case "truncated": tail = []
    case "done": tail = ["[DONE]"]
    case "incomplete": tail = [#"{"type":"response.incomplete"}"#]
    case "cancelled":
      tail = [#"{"type":"response.cancelled"}"#, #"{"type":"response.completed"}"#]
    case "bad-response": tail = [#"{"type":"response.completed","response":false}"#]
    case "bad-status": tail = [#"{"type":"response.completed","response":{"status":false}}"#]
    case "error": tail = [#"{"type":"error","code":"subscription_sharing_usage_unavailable"}"#]
    case "limited":
      tail = [
        #"{"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#
      ]
    case "refused": tail = [#"{"type":"response.refusal.done"}"#, #"{"type":"response.completed"}"#]
    case "malformed": tail = ["not-json"]
    case "disagree":
      tail = [
        #"{"type":"response.completed","response":{"output":[{"type":"message","role":"assistant","status":"completed","content":[{"type":"output_text","text":"different"}]}]}}"#
      ]
    default: tail = [#"{"type":"response.completed","response":{"status":"completed"}}"#]
    }
    let payload: String
    switch path {
    case "forbidden": payload = #"{"detail":"restricted"}"#
    case "plain-json": payload = #"{"emojis":["☕"]}"#
    case "html": payload = "<html><body>Unavailable</body></html>"
    default: payload = (records + tail).map { "data: " + $0 + "\r\n\r\n" }.joined()
    }
    let bytes = Data(payload.utf8)
    for i in stride(from: 0, to: bytes.count, by: 7) {
      client?.urlProtocol(self, didLoad: bytes.subdata(in: i..<min(i + 7, bytes.count)))
    }
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}
