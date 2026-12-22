import Foundation

nonisolated struct ChatGPTEventStream {
  private let http: HTTPURLResponse?
  private(set) var receivedEvent = false
  private var readCount = 0
  private var line = Data()
  private var previousCR = false
  private var fields: [String] = []
  private var text = ""
  private var refused = false

  init(http: HTTPURLResponse? = nil) { self.http = http }

  mutating func receive(_ byte: UInt8) throws -> String? {
    guard readCount < EmojiOnlineHTTP.maximumResponseBytes else {
      throw EmojiOnlineSearchError.responseTooLarge
    }
    readCount += 1
    let skip = byte == 10 && previousCR
    previousCR = byte == 13
    if skip { return nil }
    guard byte == 10 || byte == 13 else {
      line.append(byte)
      return nil
    }
    guard !line.isEmpty else { return try finishEvent() }
    guard let field = String(data: line, encoding: .utf8) else {
      throw EmojiOnlineSearchError.malformedResponse
    }
    line.removeAll(keepingCapacity: true)
    if field.hasPrefix("data:") {
      let value = field.dropFirst(5)
      fields.append(String(value.first == " " ? value.dropFirst() : value))
    }
    return nil
  }

  private mutating func finishEvent() throws -> String? {
    guard !fields.isEmpty else { return nil }
    let payload = fields.joined(separator: "\n")
    fields.removeAll(keepingCapacity: true)
    if payload == "[DONE]" { throw EmojiOnlineSearchError.incompleteResponse }
    guard
      let event = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any],
      let type = event["type"] as? String
    else { throw EmojiOnlineSearchError.malformedResponse }
    receivedEvent = true
    let response = event["response"] as? [String: Any]
    switch type {
    case "response.output_text.delta":
      guard let delta = event["delta"] as? String else {
        throw EmojiOnlineSearchError.malformedResponse
      }
      text.append(delta)
    case "response.refusal.delta", "response.refusal.done":
      refused = true
    case "response.failed", "error", "response.error":
      throw ChatGPTInference.failure(body: response ?? event, http: http)
    case "response.incomplete", "response.cancelled":
      throw EmojiOnlineSearchError.incompleteResponse
    case "response.completed":
      if refused { throw EmojiOnlineSearchError.refusal }
      if event["response"] != nil && response == nil {
        throw EmojiOnlineSearchError.malformedResponse
      }
      if let error = response?["error"], !(error is NSNull) {
        throw ChatGPTInference.failure(body: response, http: http)
      }
      if let status = response?["status"] {
        guard let status = status as? String else { throw EmojiOnlineSearchError.malformedResponse }
        guard status == "completed" else { throw EmojiOnlineSearchError.incompleteResponse }
      }
      if let details = response?["incomplete_details"], !(details is NSNull) {
        throw EmojiOnlineSearchError.incompleteResponse
      }
      if let output = response?["output"], !(output is [[String: Any]]) {
        throw EmojiOnlineSearchError.malformedResponse
      }
      if let items = response?["output"] as? [[String: Any]], !items.isEmpty {
        var finalText = ""
        for item in items {
          if item["type"] as? String == "reasoning" { continue }
          guard item["type"] as? String == "message", item["role"] as? String == "assistant",
            item["status"] as? String == "completed",
            let content = item["content"] as? [[String: Any]]
          else {
            throw EmojiOnlineSearchError.malformedResponse
          }
          for part in content {
            if part["type"] as? String == "refusal" { throw EmojiOnlineSearchError.refusal }
            guard part["type"] as? String == "output_text", let value = part["text"] as? String
            else { throw EmojiOnlineSearchError.malformedResponse }
            finalText.append(value)
          }
        }
        guard !finalText.isEmpty, text.isEmpty || text == finalText else {
          throw EmojiOnlineSearchError.malformedResponse
        }
        return finalText
      }
      guard !text.isEmpty else { throw EmojiOnlineSearchError.malformedResponse }
      return text
    default: break
    }
    return nil
  }
}
