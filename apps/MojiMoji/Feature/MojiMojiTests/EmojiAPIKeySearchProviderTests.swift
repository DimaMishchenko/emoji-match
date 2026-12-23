import Emojis
import Foundation
import Testing

@testable import MojiMoji

@Suite struct EmojiAPIKeySearchProviderTests {
  @Test(arguments: [EmojiSearchProvider.openAI, .anthropic])
  func validationOnlyCountsAFixedInputWithTheSelectedAPI(provider: EmojiSearchProvider) async throws
  {
    let counter = APIRequestCounter()
    try await EmojiAPIKeySearchProvider.validate(key: "fixture", for: provider) { request in
      await counter.increment()
      #expect(request.httpMethod == "POST")
      #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
      #expect(request.timeoutInterval == 10)
      let payload = try #require(request.httpBody)
      let body = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
      if provider == .openAI {
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses/input_tokens")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
        #expect(body as? [String: String] == ["model": "gpt-6-luna", "input": "."])
        return try OnlineHTTPFixture.response(
          request, ["object": "response.input_tokens", "input_tokens": 4])
      }
      #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages/count_tokens")
      #expect(request.value(forHTTPHeaderField: "x-api-key") == "fixture")
      #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
      #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
      #expect(Set(body.keys) == ["model", "messages"])
      #expect(body["model"] as? String == "claude-haiku-5-5")
      #expect(body["messages"] as? [[String: String]] == [["role": "user", "content": "."]])
      return try OnlineHTTPFixture.response(request, ["input_tokens": 6])
    }
    #expect(await counter.value == 1)
  }

  @Test func malformedAndMisroutedKeysAreRejectedWithoutDispatch() async throws {
    let inputs: [(EmojiSearchProvider, String)] = [
      (.openAI, ""), (.openAI, "sk-ant-fixture"), (.anthropic, "sk-proj-fixture"),
      (.anthropic, "a\r\nb"), (.chatGPT, "fixture"), (.lexical, "fixture")
    ]
    for (provider, key) in inputs {
      await #expect(throws: EmojiSearchIssue(.rejectedCredential)) {
        try await EmojiAPIKeySearchProvider.validate(key: key, for: provider) { _ in
          Issue.record("Unexpected dispatch")
          throw CancellationError()
        }
      }
    }
  }

  @Test func validationRequiresAGenuineTokenCountAndChecksCancellation() async throws {
    let invalid: [[String: Any]] = [
      ["input_tokens": 1],
      ["object": "response.input_tokens", "input_tokens": -1],
      ["object": "response.input_tokens", "input_tokens": true],
      ["object": "response.input_tokens", "input_tokens": 1.5],
      ["object": "response.input_tokens", "input_tokens": 2, "error": ["message": "private"]]
    ]
    for value in invalid {
      let data = try JSONSerialization.data(withJSONObject: value)
      await #expect(throws: EmojiSearchIssue(.malformedResponse)) {
        try await EmojiAPIKeySearchProvider.validate(key: "fixture", for: .openAI) {
          try response($0, data: data)
        }
      }
    }
    let task = Task {
      try await EmojiAPIKeySearchProvider.validate(key: "fixture", for: .anthropic) { request in
        withUnsafeCurrentTask { $0?.cancel() }
        return try OnlineHTTPFixture.response(request, ["input_tokens": 6])
      }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test func verificationDistinguishesKeyAccessAndServiceErrorsWithoutProviderText() async {
    let cases: [(Int, EmojiSearchIssue.Kind)] = [
      (401, .rejectedCredential), (403, .insufficientPermission), (404, .modelUnavailable),
      (429, .rateLimited), (500, .unavailable)
    ]
    for (status, expected) in cases {
      do {
        try await EmojiAPIKeySearchProvider.validate(key: "fixture", for: .openAI) { request in
          try OnlineHTTPFixture.response(
            request, ["error": ["message": "private credit_balance_exhausted"]], status: status)
        }
        Issue.record("Expected an error")
      } catch {
        let issue = error as? EmojiSearchIssue
        #expect(issue?.kind == expected)
        #expect(issue?.diagnostic == nil)
        #expect(!String(describing: error).contains("private"))
      }
    }
    await #expect(throws: EmojiSearchIssue(.offline)) {
      try await EmojiAPIKeySearchProvider.validate(key: "fixture", for: .anthropic) { _ in
        throw URLError(.notConnectedToInternet)
      }
    }
    await #expect(throws: EmojiSearchIssue(.timedOut)) {
      try await EmojiAPIKeySearchProvider.validate(key: "fixture", for: .openAI) { _ in
        throw URLError(.timedOut)
      }
    }
  }

  @Test(arguments: [
    "credit_balance_exhausted", "organization_spend_limit_exceeded", "api_key_spend_limit_exceeded",
    "project_spend_limit_exceeded", "organization_usage_limit_exceeded", "insufficient_quota"
  ])
  func confirmedOpenAIQuotaPausesSearchUntilManualResume(code: String) async throws {
    let gate = EmojiOnlineDispatchGate(minimumSpacing: 0)
    let counter = APIRequestCounter()
    let source = EmojiAPIKeySearchProvider(
      api: .openAI, apiKey: "fixture", mapper: try EmojiCatalogMapping.apple.get(),
      transport: { request in
        await counter.increment()
        return try OnlineHTTPFixture.response(
          request, ["error": ["code": code, "message": "private"]], status: 429)
      }, gate: gate)
    for query in ["cat", "dog"] {
      await #expect(throws: EmojiSearchIssue(.quotaExceeded)) {
        try await source.matches(for: query, localeIdentifier: "en")
      }
    }
    #expect(await counter.value == 1)
    #expect(await gate.isPausedForBilling)
    await gate.resumeAfterBillingReview()
    await #expect(throws: EmojiSearchIssue(.quotaExceeded)) {
      try await source.matches(for: "coffee", localeIdentifier: "en")
    }
    #expect(await counter.value == 2)
  }

  @Test func quotaClassificationUsesProviderSpecificStructuredFields() async throws {
    let cases: [(EmojiSearchProvider, Int, [String: Any], EmojiSearchIssue.Kind)] = [
      (.openAI, 429, ["type": "insufficient_quota"], .quotaExceeded),
      (.openAI, 429, ["code": "rate_limit_exceeded", "type": "insufficient_quota"], .rateLimited),
      (.openAI, 400, ["code": "context_length_exceeded"], .unavailable),
      (.openAI, 500, ["code": "insufficient_quota"], .unavailable),
      (.openAI, 429, ["details": ["error_code": "enforced_spend_limit_reached"]], .rateLimited),
      (.anthropic, 429, ["code": "insufficient_quota"], .rateLimited),
      (.anthropic, 429, ["type": "rate_limit_error"], .rateLimited),
      (
        .anthropic, 429, ["details": ["error_code": "enforced_spend_limit_reached"]], .quotaExceeded
      ),
      (
        .anthropic, 400, ["details": ["error_code": "enforced_spend_limit_reached"]], .quotaExceeded
      ),
      (.anthropic, 402, ["type": "billing_error"], .billingProblem),
      (.anthropic, 400, ["message": "Your credit balance is too low."], .unavailable)
    ]
    for (provider, status, fields, expected) in cases {
      let body = try JSONSerialization.data(withJSONObject: ["error": fields])
      do {
        try await EmojiAPIKeySearchProvider.validate(key: "fixture", for: provider) {
          try response($0, data: body, status: status)
        }
        Issue.record("Expected an error")
      } catch {
        let issue = try #require(error as? EmojiSearchIssue)
        #expect(issue.kind == expected)
        #expect((issue.retryAt != nil) == (expected == .rateLimited))
      }
    }
  }

  @Test func frozenRequestUsesOnlyQueryAndLocale() async throws {
    let provider = try provider { request in
      #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
      #expect(request.httpMethod == "POST")
      #expect(request.timeoutInterval == 10)
      #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-test-key")
      #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
      let requestBody = try #require(request.httpBody)
      let body = try #require(
        JSONSerialization.jsonObject(with: requestBody) as? [String: Any])
      #expect(
        Set(body.keys) == [
          "model", "reasoning", "store", "instructions", "input", "max_output_tokens", "text"
        ])
      #expect(body["model"] as? String == "gpt-6-luna")
      #expect(body["store"] as? Bool == false)
      #expect(body["reasoning"] as? [String: String] == ["effort": "none"])
      #expect(body["max_output_tokens"] as? Int == 256)
      let instructions = try #require(body["instructions"] as? String)
      #expect(instructions == EmojiOnlineQuery.instructions)
      #expect(instructions.contains("up to 12"))
      #expect(instructions.contains("Leave the emojis array empty"))
      let input = try #require(body["input"] as? String)
      #expect(
        try JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: String] == [
          "query": "  scientist & café  ", "locale": "uk_UA"
        ])
      let text = try #require(body["text"] as? [String: Any])
      let expected =
        #"{"format":{"type":"json_schema","name":"emoji_generation","strict":true,"schema":{"type":"object","properties":{"emojis":{"type":"array","items":{"type":"string"},"minItems":0,"maxItems":12}},"required":["emojis"],"additionalProperties":false}}}"#
      #expect(
        NSDictionary(dictionary: text)
          == NSDictionary(
            dictionary: try #require(
              JSONSerialization.jsonObject(with: Data(expected.utf8)) as? [String: Any])))
      return try response(
        request, envelope: OnlineHTTPFixture.openAI(values: ["unknown", "👩🏿‍🔬", "👩‍🔬", "🧪"]))
    }
    let matches = try await provider.matches(for: "  scientist & café  ", localeIdentifier: "uk_UA")
    #expect(matches.map(\.value) == ["👩‍🔬", "🧪"])
  }

  @Test(arguments: [0, 7, 12])
  func completedResponsesPreserveEmptyAndBroadResults(count: Int) async throws {
    let values = "🍎🍏🍊🍋🍌🍉🍇🍓🍒🍍🥝🍑".prefix(count).map(String.init)
    let provider = try provider { request in
      try response(request, envelope: OnlineHTTPFixture.openAI(values: values))
    }
    let matches = try await provider.matches(for: "fruit", localeIdentifier: "en")
    #expect(matches.map(\.value) == values)
  }

  @Test func emptyAndCancelledRequestsDoNotDispatch() async throws {
    let provider = try provider { _ in
      Issue.record("Unexpected dispatch")
      throw CancellationError()
    }
    #expect(try await provider.matches(for: " \n\t", localeIdentifier: "en").isEmpty)
    await #expect(throws: EmojiOnlineSearchError.invalidInput) {
      try await provider.matches(for: String(repeating: " ", count: 2001), localeIdentifier: "en")
    }
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await provider.matches(for: "test", localeIdentifier: "en")
    }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test func cancellationAfterTransportDoesNotReturnMatches() async throws {
    let provider = try provider { request in
      withUnsafeCurrentTask { $0?.cancel() }
      return try response(request, envelope: OnlineHTTPFixture.openAI())
    }
    let task = Task {
      try await provider.matches(for: "happy", localeIdentifier: "en")
    }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test func acceptsOnlySameModelAliasOrSnapshot() async throws {
    for model in ["gpt-6-luna", "gpt-6-luna-2026-11-01"] {
      let provider = try provider { request in
        try response(request, envelope: OnlineHTTPFixture.openAI(model: model))
      }
      #expect(try await provider.matches(for: "happy", localeIdentifier: "en").count == 1)
    }
    for model in ["gpt-6", "gpt-6-luna-other", "gpt-6-luna-2026-11-01-extra", "gpt-6-luna\n"] {
      let provider = try provider { request in
        try response(request, envelope: OnlineHTTPFixture.openAI(model: model))
      }
      await #expect(throws: EmojiOnlineSearchError.unexpectedModel) {
        try await provider.matches(for: "test", localeIdentifier: "en")
      }
    }
  }

  @Test func incompleteErrorRefusalAndInvalidOutputsAreTyped() async throws {
    var incomplete = try OnlineHTTPFixture.openAI()
    incomplete["status"] = "incomplete"
    var apiError = try OnlineHTTPFixture.openAI()
    apiError["error"] = ["message": "private server data"]
    var refusal = try OnlineHTTPFixture.openAI()
    refusal["output"] = [
      [
        "type": "message", "role": "assistant", "status": "completed",
        "content": [["type": "refusal", "refusal": "private refusal"]]
      ]
    ]
    var duplicate = try OnlineHTTPFixture.openAI()
    duplicate["output"] =
      (duplicate["output"] as? [[String: Any]] ?? [])
      + (duplicate["output"] as? [[String: Any]] ?? [])
    var missingUsage = try OnlineHTTPFixture.openAI()
    missingUsage.removeValue(forKey: "usage")
    var invalidUsage = try OnlineHTTPFixture.openAI()
    invalidUsage["usage"] = ["input_tokens": true, "output_tokens": false]
    var incompleteDetails = try OnlineHTTPFixture.openAI()
    incompleteDetails["incomplete_details"] = ["reason": "max_output_tokens"]
    var wrongRole = try OnlineHTTPFixture.openAI()
    wrongRole["output"] = [
      [
        "type": "message", "role": "user", "status": "completed",
        "content": [["type": "output_text", "text": "{}"]]
      ]
    ]
    let cases: [([String: Any], EmojiOnlineSearchError)] = [
      (incomplete, .incompleteResponse), (apiError, .providerError), (refusal, .refusal),
      (duplicate, .malformedResponse), (missingUsage, .malformedResponse),
      (invalidUsage, .malformedResponse), (incompleteDetails, .incompleteResponse),
      (wrongRole, .malformedResponse),
      (try OnlineHTTPFixture.openAI(values: Array(repeating: "😀", count: 13)), .malformedResponse),
      (try OnlineHTTPFixture.openAI(values: ["unknown", "😀😃", "🏿"]), .noValidMatches)
    ]
    for (body, expected) in cases {
      let data = try JSONSerialization.data(withJSONObject: body)
      let provider = try provider { request in try response(request, data: data) }
      await #expect(throws: expected) {
        try await provider.matches(for: "test", localeIdentifier: "en")
      }
    }
  }

  @Test func URLSessionConsumptionEnforcesDeclaredAndActualStreamingLimits() async throws {
    for path in ["declared", "streamed"] {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.protocolClasses = [APIBoundedResponseProtocol.self]
      let url = try #require(URL(string: "https://example.invalid/\(path)"))
      await #expect(throws: EmojiOnlineSearchError.responseTooLarge) {
        _ = try await EmojiOnlineHTTP.load(
          URLRequest(url: url), configuration: configuration)
      }
    }
  }

  @Test func responseCapAppliesBeforeJSONIncludingInjectedData() async throws {
    let oversized = try provider { request in
      try response(
        request, data: Data(repeating: 32, count: EmojiOnlineHTTP.maximumResponseBytes + 1))
    }
    await #expect(throws: EmojiOnlineSearchError.responseTooLarge) {
      try await oversized.matches(for: "test", localeIdentifier: "en")
    }
    let declared = try provider { request in
      let url = try #require(request.url)
      let http = try #require(
        HTTPURLResponse(
          url: url, statusCode: 200, httpVersion: nil,
          headerFields: ["Content-Length": "1048577"]))
      return (Data(), http)
    }
    await #expect(throws: EmojiOnlineSearchError.responseTooLarge) {
      try await declared.matches(for: "test", localeIdentifier: "en")
    }
  }

  @Test func rateLimitPreservesNumericAndDateDeadlines() async throws {
    for value in ["3600", "Thu, 01 Jan 1970 01:16:40 GMT"] {
      let limited = try provider { request in
        let url = try #require(request.url)
        let http = try #require(
          HTTPURLResponse(
            url: url, statusCode: 429, httpVersion: nil,
            headerFields: ["Retry-After": value]))
        return (Data("private rate limit body".utf8), http)
      }
      await #expect(throws: EmojiOnlineSearchError.rateLimited(Date(timeIntervalSince1970: 4600))) {
        try await limited.matches(for: "test", localeIdentifier: "en")
      }
    }
  }

  @Test func providerFailureMakesExactlyOneAttempt() async throws {
    let counter = APIRequestCounter()
    let provider = try provider { request in
      await counter.increment()
      return try response(request, data: Data("private data".utf8), status: 503)
    }
    await #expect(throws: EmojiOnlineSearchError.httpStatus(503)) {
      try await provider.matches(for: "test", localeIdentifier: "en")
    }
    #expect(await counter.value == 1)
  }

  @Test func transportErrorsAreSanitizedWithoutRetry() async throws {
    for (underlying, expected) in [
      (URLError(.timedOut), EmojiOnlineSearchError.timedOut),
      (URLError(.notConnectedToInternet), .offline),
      (
        URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "private secret"]),
        .transportFailure
      )
    ] {
      let provider = try provider { _ in throw underlying }
      await #expect(throws: expected) {
        try await provider.matches(for: "test", localeIdentifier: "en")
      }
    }
    let cancelled = try provider { _ in throw URLError(.cancelled) }
    await #expect(throws: CancellationError.self) {
      try await cancelled.matches(for: "test", localeIdentifier: "en")
    }
    let http = try provider { request in
      try response(request, data: Data("private server data".utf8), status: 429)
    }
    await #expect(throws: EmojiOnlineSearchError.rateLimited(Date(timeIntervalSince1970: 1060))) {
      try await http.matches(for: "test", localeIdentifier: "en")
    }
    let malformed = try provider { request in try response(request, data: Data("invalid JSON".utf8))
    }
    await #expect(throws: EmojiOnlineSearchError.malformedResponse) {
      try await malformed.matches(for: "test", localeIdentifier: "en")
    }
  }
}

nonisolated private func provider(
  transport: @escaping EmojiOnlineHTTP.Transport
) throws -> EmojiAPIKeySearchProvider {
  EmojiAPIKeySearchProvider(
    api: .openAI, apiKey: "synthetic-test-key",
    mapper: EmojiCatalogMapping(
      emojis: try Emojis.fetch(locale: Locale(identifier: "en"), filter: .none)),
    transport: transport, now: { Date(timeIntervalSince1970: 1000) })
}

nonisolated private func response(
  _ request: URLRequest, envelope: [String: Any]
) throws -> (Data, HTTPURLResponse) {
  try response(request, data: JSONSerialization.data(withJSONObject: envelope))
}

nonisolated private func response(
  _ request: URLRequest, data: Data, status: Int = 200
) throws -> (Data, HTTPURLResponse) {
  let url = try #require(request.url)
  let response = try #require(
    HTTPURLResponse(
      url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil))
  return (data, response)
}

private actor APIRequestCounter {
  private(set) var value = 0

  func increment() {
    value += 1
  }
}

nonisolated private final class APIBoundedResponseProtocol: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url,
      let response = HTTPURLResponse(
        url: url, statusCode: 200, httpVersion: nil,
        headerFields: url.path == "/declared" ? ["Content-Length": "2097152"] : nil)
    else { return }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    if url.path == "/streamed" {
      let chunk = Data(repeating: 32, count: 65_536)
      for _ in 0..<32 { client?.urlProtocol(self, didLoad: chunk) }
    }
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}
