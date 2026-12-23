import CoreFoundation
import Foundation

nonisolated struct EmojiAPIKeySearchProvider: Sendable {
  nonisolated enum API: Sendable {
    case openAI, anthropic

    func authorizedRequest(key: String, path: String, method: String) throws -> URLRequest {
      guard EmojiSearchCredentials.accepts(key, for: self == .openAI ? .openAI : .anthropic)
      else { throw EmojiSearchIssue(.rejectedCredential) }
      let host = self == .openAI ? "api.openai.com" : "api.anthropic.com"
      var request = try EmojiOnlineHTTP.request("https://\(host)/v1" + path, method: method)
      switch self {
      case .openAI:
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
      case .anthropic:
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
      }
      return request
    }

    fileprivate func request(
      key: String, model: String, validating: Bool, body: [String: Any]
    ) throws -> URLRequest {
      guard accepts(model) else { throw EmojiSearchIssue(.modelUnavailable) }
      let path =
        switch self {
        case .openAI: validating ? "/responses/input_tokens" : "/responses"
        case .anthropic: validating ? "/messages/count_tokens" : "/messages"
        }
      var request = try authorizedRequest(key: key, path: path, method: "POST")
      var payload = body
      payload["model"] = model
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
      return request
    }

    fileprivate func billingIssue(status: Int, data: Data) -> EmojiSearchIssue? {
      guard (status == 429 || status == 400 || status == 402),
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
        let error = body["error"] as? [String: Any]
      else { return nil }
      let type = error["type"] as? String
      switch self {
      case .openAI:
        guard status == 429 else { return nil }
        switch error["code"] as? String ?? type {
        case "insufficient_quota", "credit_balance_exhausted", "organization_spend_limit_exceeded",
          "project_spend_limit_exceeded", "api_key_spend_limit_exceeded",
          "organization_usage_limit_exceeded":
          return EmojiSearchIssue(.quotaExceeded)
        default: return nil
        }
      case .anthropic:
        if status == 402 {
          return type == "billing_error" ? EmojiSearchIssue(.billingProblem) : nil
        }
        let details = error["details"] as? [String: Any]
        guard details?["error_code"] as? String == "enforced_spend_limit_reached" else {
          return nil
        }
        return EmojiSearchIssue(.quotaExceeded)
      }
    }
  }

  private let api: API
  private let apiKey: String
  private let model: CloudSearchModel
  private let speed: SearchResponseSpeed
  private let mapper: EmojiCatalogMapping
  private let transport: EmojiOnlineHTTP.Transport
  private let gate: EmojiOnlineDispatchGate?
  private let now: @Sendable () -> Date

  init(
    api: API, apiKey: String, mapper: EmojiCatalogMapping,
    model: CloudSearchModel? = nil, speed: SearchResponseSpeed = .standard,
    transport: @escaping EmojiOnlineHTTP.Transport = { try await EmojiOnlineHTTP.load($0) },
    gate: EmojiOnlineDispatchGate? = nil,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.api = api
    self.apiKey = apiKey
    self.model = model ?? api.defaultModel
    self.speed = speed
    self.mapper = mapper
    self.transport = transport
    self.gate = gate
    self.now = now
  }

  static func validate(
    key: String, for provider: EmojiSearchProvider, modelID: String? = nil,
    transport: EmojiOnlineHTTP.Transport = { try await EmojiOnlineHTTP.load($0) }
  ) async throws {
    try Task.checkCancellation()
    guard let api = API(provider: provider) else { throw EmojiSearchIssue(.rejectedCredential) }
    let body: [String: Any] =
      switch api {
      case .openAI: ["input": "."]
      case .anthropic: ["messages": [["role": "user", "content": "."]]]
      }
    do {
      let request = try api.request(
        key: key, model: modelID ?? api.defaultModel.id, validating: true, body: body)
      let data = try await load(request, api: api, transport: transport, now: { Date() })
      guard let result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
        result["error"] == nil, isTokenCount(result["input_tokens"]),
        api != .openAI || result["object"] as? String == "response.input_tokens"
      else { throw EmojiSearchIssue(.malformedResponse) }
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw EmojiSearchIssue.from(error)
    }
  }

  func matches(for query: String, localeIdentifier: String) async throws -> [EmojiSearchMatch] {
    guard let input = try EmojiOnlineQuery.input(query, locale: localeIdentifier) else { return [] }
    var body: [String: Any]
    switch api {
    case .openAI:
      body = [
        "store": false,
        "instructions": EmojiOnlineQuery.instructions, "input": input, "max_output_tokens": 256,
        "text": [
          "format": [
            "type": "json_schema", "name": "emoji_generation", "strict": true,
            "schema": EmojiOnlineQuery.schema(boundedArray: true)
          ]
        ]
      ]
      switch model.id {
      case CloudSearchModel.luna, "gpt-6.1-terra": body["reasoning"] = ["effort": "none"]
      case CloudSearchModel.sol, "gpt-6.3-astra", "gpt-6.2-astra", "gpt-6-astra", "gpt-6.1-sol":
        body["reasoning"] = ["effort": "low"]
      default: break
      }
      body["service_tier"] = model.serviceTier(for: speed)
    case .anthropic:
      var config: [String: Any] = [
        "format": ["type": "json_schema", "schema": EmojiOnlineQuery.schema(boundedArray: false)]
      ]
      if model.supportsLowEffort { config["effort"] = "low" }
      body = [
        "max_tokens": 256, "system": EmojiOnlineQuery.instructions,
        "messages": [["role": "user", "content": input]], "output_config": config
      ]
      if model.id == CloudSearchModel.haiku { body["thinking"] = ["type": "disabled"] }
      body["speed"] = model.serviceTier(for: speed)
    }
    let request = try api.request(key: apiKey, model: model.id, validating: false, body: body)
    let admission = try await gate?.waitToDispatch(credential: apiKey)
    let data: Data
    do {
      data = try await Self.load(request, api: api, transport: transport, now: now)
    } catch {
      if let gate, let admission {
        await gate.record(EmojiSearchIssue.from(error), admission: admission)
      }
      throw error
    }
    let text = try api == .openAI ? openAIText(data) : anthropicText(data)
    return try EmojiOnlineQuery.matches(text, mapper: mapper)
  }

  static func load(
    _ request: URLRequest, api: API, transport: EmojiOnlineHTTP.Transport, now: @Sendable () -> Date
  ) async throws -> Data {
    try Task.checkCancellation()
    let data: Data
    let response: HTTPURLResponse
    do {
      (data, response) = try await transport(request)
    } catch {
      if Task.isCancelled || error is CancellationError
        || (error as? URLError)?.code == .cancelled
      {
        throw CancellationError()
      }
      if let issue = error as? EmojiSearchIssue { throw issue }
      if let error = error as? EmojiOnlineSearchError { throw error }
      if let code = (error as? URLError)?.code,
        [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(code)
      {
        throw EmojiOnlineSearchError.offline
      }
      if (error as? URLError)?.code == .timedOut { throw EmojiOnlineSearchError.timedOut }
      throw EmojiOnlineSearchError.transportFailure
    }
    try Task.checkCancellation()
    try EmojiOnlineHTTP.checkSize(data.count, response)
    if let issue = api.billingIssue(status: response.statusCode, data: data) { throw issue }
    if response.statusCode == 429 {
      throw EmojiOnlineSearchError.rateLimited(
        EmojiSearchRetryAfter.deadline(response: response, at: now()))
    }
    guard (200..<300).contains(response.statusCode) else {
      throw EmojiOnlineSearchError.httpStatus(response.statusCode)
    }
    return data
  }

  private static func isTokenCount(_ value: Any?) -> Bool {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID()
    else { return false }
    return number.doubleValue.isFinite && number.doubleValue >= 0
      && number.doubleValue.rounded(.towardZero) == number.doubleValue
  }

  private func anthropicText(_ data: Data) throws -> String {
    guard let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      throw EmojiOnlineSearchError.malformedResponse
    }
    if message["type"] as? String == "error" || message["error"] != nil {
      throw EmojiOnlineSearchError.providerError
    }
    guard message["type"] as? String == "message", message["role"] as? String == "assistant"
    else { throw EmojiOnlineSearchError.malformedResponse }
    guard message["model"] as? String == model.id else {
      throw EmojiOnlineSearchError.unexpectedModel
    }
    if message["stop_reason"] as? String == "refusal" { throw EmojiOnlineSearchError.refusal }
    guard message["stop_reason"] as? String == "end_turn" else {
      throw EmojiOnlineSearchError.incompleteResponse
    }
    guard let blocks = message["content"] as? [[String: Any]], let last = blocks.last,
      last["type"] as? String == "text", let text = last["text"] as? String,
      blocks.dropLast()
        .allSatisfy({
          $0["type"] as? String == "thinking" || $0["type"] as? String == "redacted_thinking"
        })
    else { throw EmojiOnlineSearchError.malformedResponse }
    return text
  }

  private func openAIText(_ data: Data) throws -> String {
    guard let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      throw EmojiOnlineSearchError.malformedResponse
    }
    if let error = payload["error"], !(error is NSNull) {
      throw EmojiOnlineSearchError.providerError
    }
    guard payload["status"] as? String == "completed",
      payload["incomplete_details"] == nil || payload["incomplete_details"] is NSNull
    else { throw EmojiOnlineSearchError.incompleteResponse }
    guard let returned = payload["model"] as? String, returned.hasPrefix(model.id),
      returned.dropFirst(model.id.count).wholeMatch(of: /(?:-\d{4}-\d{2}-\d{2})?/) != nil
    else { throw EmojiOnlineSearchError.unexpectedModel }
    guard let usage = payload["usage"] as? [String: Any],
      Self.isTokenCount(usage["input_tokens"]), Self.isTokenCount(usage["output_tokens"])
    else { throw EmojiOnlineSearchError.malformedResponse }
    guard let output = payload["output"] as? [[String: Any]], !output.isEmpty else {
      throw EmojiOnlineSearchError.malformedResponse
    }
    var texts: [String] = []
    for item in output {
      if item["type"] as? String == "reasoning" { continue }
      guard item["type"] as? String == "message", item["role"] as? String == "assistant",
        item["status"] as? String == "completed", let content = item["content"] as? [[String: Any]],
        !content.isEmpty
      else { throw EmojiOnlineSearchError.malformedResponse }
      for part in content {
        if part["type"] as? String == "refusal" { throw EmojiOnlineSearchError.refusal }
        guard part["type"] as? String == "output_text", let text = part["text"] as? String else {
          throw EmojiOnlineSearchError.malformedResponse
        }
        texts.append(text)
      }
    }
    guard texts.count == 1 else { throw EmojiOnlineSearchError.malformedResponse }
    return texts[0]
  }
}
