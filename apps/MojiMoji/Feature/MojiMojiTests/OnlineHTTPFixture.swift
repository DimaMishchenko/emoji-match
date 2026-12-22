import Foundation
import Testing

nonisolated enum OnlineHTTPFixture {
  static func openAI(
    values: [String] = ["😀"], model: String = "gpt-6-luna"
  ) throws -> [String: Any] {
    let text = String(
      decoding: try JSONSerialization.data(withJSONObject: ["emojis": values]), as: UTF8.self)
    return [
      "status": "completed", "model": model, "error": NSNull(), "incomplete_details": NSNull(),
      "usage": ["input_tokens": 10, "output_tokens": 5],
      "output": [
        [
          "type": "message", "status": "completed", "role": "assistant",
          "content": [["type": "output_text", "text": text]]
        ]
      ]
    ]
  }

  static func response(
    _ request: URLRequest, _ object: [String: Any]?, status: Int = 200
  ) throws -> (Data, HTTPURLResponse) {
    let url = try #require(request.url)
    let response = try #require(
      HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
    return (try object.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data(), response)
  }
}
