import CoreFoundation
import Foundation

nonisolated struct EmojiAPIKeySearchProvider: Sendable {
  nonisolated enum API: Sendable { case openAI, anthropic }

  private let api: API
  private let apiKey: String
  private let mapper: EmojiCatalogMapping
  private let transport: EmojiOnlineHTTP.Transport
  private let now: @Sendable () -> Date

  init(
    api: API, apiKey: String, mapper: EmojiCatalogMapping,
    transport: @escaping EmojiOnlineHTTP.Transport = { try await EmojiOnlineHTTP.load($0) },
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.api = api
    self.apiKey = apiKey
    self.mapper = mapper
    self.transport = transport
    self.now = now
  }

  func matches(for query: String, localeIdentifier: String) async throws -> [EmojiSearchMatch] {
    guard let input = try EmojiOnlineQuery.input(query, locale: localeIdentifier) else { return [] }
    guard EmojiSearchCredentials.accepts(apiKey, for: api == .openAI ? .luna : .anthropic)
    else { throw EmojiSearchIssue(.rejectedCredential) }
    var request: URLRequest
    let body: [String: Any]
    switch api {
    case .openAI:
      request = try EmojiOnlineHTTP.request("https://api.openai.com/v1/responses", method: "POST")
      request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
      body = [
        "model": "gpt-6-luna", "reasoning": ["effort": "none"], "store": false,
        "instructions": EmojiOnlineQuery.instructions, "input": input, "max_output_tokens": 256,
        "text": [
          "format": [
            "type": "json_schema", "name": "emoji_generation", "strict": true,
            "schema": EmojiOnlineQuery.schema(boundedArray: true)
          ]
        ]
      ]
    case .anthropic:
      request = try EmojiOnlineHTTP.request("https://api.anthropic.com/v1/messages", method: "POST")
      request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
      request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
      body = [
        "model": "claude-haiku-5-5", "max_tokens": 256,
        "system": EmojiOnlineQuery.instructions,
        "messages": [["role": "user", "content": input]],
        "thinking": ["type": "disabled"],
        "output_config": [
          "effort": "low",
          "format": ["type": "json_schema", "schema": EmojiOnlineQuery.schema(boundedArray: false)]
        ]
      ]
    }
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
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
    if response.statusCode == 429 {
      throw EmojiOnlineSearchError.rateLimited(
        EmojiSearchRetryAfter.deadline(response: response, at: now()))
    }
    guard (200..<300).contains(response.statusCode) else {
      throw EmojiOnlineSearchError.httpStatus(response.statusCode)
    }
    let text = try api == .openAI ? Self.openAIText(data) : Self.anthropicText(data)
    return try EmojiOnlineQuery.matches(text, mapper: mapper)
  }

  private static func anthropicText(_ data: Data) throws -> String {
    guard let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      throw EmojiOnlineSearchError.malformedResponse
    }
    if message["type"] as? String == "error" || message["error"] != nil {
      throw EmojiOnlineSearchError.providerError
    }
    guard message["type"] as? String == "message", message["role"] as? String == "assistant"
    else { throw EmojiOnlineSearchError.malformedResponse }
    guard message["model"] as? String == "claude-haiku-5-5" else {
      throw EmojiOnlineSearchError.unexpectedModel
    }
    if message["stop_reason"] as? String == "refusal" { throw EmojiOnlineSearchError.refusal }
    guard message["stop_reason"] as? String == "end_turn" else {
      throw EmojiOnlineSearchError.incompleteResponse
    }
    guard let blocks = message["content"] as? [[String: Any]], blocks.count == 1,
      blocks[0]["type"] as? String == "text", let text = blocks[0]["text"] as? String
    else { throw EmojiOnlineSearchError.malformedResponse }
    return text
  }

  private static func openAIText(_ data: Data) throws -> String {
    guard let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      throw EmojiOnlineSearchError.malformedResponse
    }
    if let error = payload["error"], !(error is NSNull) {
      throw EmojiOnlineSearchError.providerError
    }
    guard payload["status"] as? String == "completed",
      payload["incomplete_details"] == nil || payload["incomplete_details"] is NSNull
    else { throw EmojiOnlineSearchError.incompleteResponse }
    guard let model = payload["model"] as? String,
      model.range(of: #"^gpt-6-luna(?:-\d{4}-\d{2}-\d{2})?\z"#, options: .regularExpression) != nil
    else { throw EmojiOnlineSearchError.unexpectedModel }
    guard let usage = payload["usage"] as? [String: Any],
      ["input_tokens", "output_tokens"]
        .allSatisfy({ key in
          guard let number = usage[key] as? NSNumber,
            CFGetTypeID(number) != CFBooleanGetTypeID()
          else { return false }
          return number.doubleValue.isFinite && number.doubleValue >= 0
            && number.doubleValue.rounded(.towardZero) == number.doubleValue
        })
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
