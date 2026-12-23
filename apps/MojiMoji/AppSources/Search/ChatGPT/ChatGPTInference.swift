import Foundation

nonisolated enum ChatGPTInference {
  typealias Stream = @Sendable (URLRequest) async throws -> String

  static func models(
    accessToken: String, load: EmojiOnlineHTTP.Transport
  ) async throws
    -> [CloudSearchModel]
  {
    var request = try EmojiOnlineHTTP.request(ChatGPTAuthorization.resource + "/models")
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    try Task.checkCancellation()
    let (data, http) = try await load(request)
    try Task.checkCancellation()
    try EmojiOnlineHTTP.checkSize(data.count, http)
    let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    guard http.statusCode == 200 else { throw failure(body: body, http: http) }
    guard let items = body?["models"] as? [[String: Any]] else {
      throw EmojiOnlineSearchError.malformedResponse
    }
    var seen = Set<String>()
    let choices = items.compactMap { item -> CloudSearchModel? in
      guard item["visibility"] as? String == "list", let id = item["slug"] as? String,
        !id.isEmpty, let name = item["display_name"] as? String, !name.isEmpty,
        seen.insert(id).inserted
      else { return nil }
      let tiers: [String]
      if let advertised = item["service_tiers"] {
        tiers = (advertised as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? []
      } else {
        tiers = item["additional_speed_tiers"] as? [String] ?? []
      }
      return CloudSearchModel(id: id, name: name, serviceTiers: tiers)
    }
    guard !choices.isEmpty else { throw EmojiSearchIssue(.modelUnavailable) }
    return choices
  }

  static func request(
    input: String, model: CloudSearchModel, speed: SearchResponseSpeed, accessToken: String
  ) throws -> URLRequest {
    var request = try EmojiOnlineHTTP.request(
      ChatGPTAuthorization.resource + "/responses", method: "POST", timeout: 30)
    request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    var body: [String: Any] = [
      "model": model.id, "store": false, "stream": true,
      "instructions": EmojiOnlineQuery.instructions
        + #" Respond only with a JSON object of the form {"emojis":["😀"]}. No markdown."#,
      "input": [["role": "user", "content": input]]
    ]
    if let tier = model.serviceTier(for: speed) { body["service_tier"] = tier }
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    return request
  }

  static func liveStream(
    _ request: URLRequest, configuration: URLSessionConfiguration = .ephemeral
  ) async throws -> String {
    try await EmojiOnlineHTTP.withResponse(request, configuration: configuration) { bytes, http in
      guard http.statusCode == 200 else {
        let data = try await EmojiOnlineHTTP.read(bytes)
        throw failure(
          body: (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], http: http)
      }
      var stream = ChatGPTEventStream(http: http)
      for try await byte in bytes {
        try Task.checkCancellation()
        if let result = try stream.receive(byte) { return result }
      }
      guard stream.receivedEvent else { throw EmojiOnlineSearchError.malformedResponse }
      throw EmojiOnlineSearchError.incompleteResponse
    }
  }

  static func failure(body: [String: Any]?, http: HTTPURLResponse? = nil) -> EmojiSearchIssue {
    let error = body?["error"] as? [String: Any]
    let code = (error ?? body)?["code"] as? String
    let shape: EmojiSearchIssue.Diagnostic.Shape
    if error != nil {
      shape = .structured
    } else if body?["detail"] != nil {
      shape = .detail
    } else if body?["type"] != nil {
      shape = .event
    } else {
      shape = .other
    }
    func identifier(_ value: String?) -> String? {
      guard let value, (1...128).contains(value.utf8.count),
        value.utf8.allSatisfy({
          (48...57).contains($0) || (65...90).contains($0)
            || (97...122).contains($0) || $0 == 45 || $0 == 95
        })
      else { return nil }
      return value
    }
    var issue = recovery(code: code, http: http)
    issue.diagnostic = .init(
      status: http?.statusCode, shape: shape, code: identifier(code),
      requestID: identifier(http?.value(forHTTPHeaderField: "x-request-id")))
    return issue
  }

  private static func recovery(code: String?, http: HTTPURLResponse?) -> EmojiSearchIssue {
    switch code {
    case "subscription_sharing_usage_limit_exceeded": return EmojiSearchIssue(.planLimit)
    case "subscription_sharing_user_not_eligible": return EmojiSearchIssue(.planRestricted)
    case "subscription_sharing_invalid_user": return EmojiSearchIssue(.signIn)
    case "chatpass_v2_scope_not_authorized", "chatpass_v2_invalid_authorization_context":
      return EmojiSearchIssue(.planPermission)
    case "subscription_sharing_unsupported_capability", "subscription_sharing_route_not_supported":
      return EmojiSearchIssue(.planConfiguration)
    case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable":
      return EmojiSearchIssue(.unavailable)
    case "model_not_found": return EmojiSearchIssue(.modelUnavailable)
    default: break
    }
    switch http?.statusCode {
    case 401: return EmojiSearchIssue(.signIn)
    case 403: return EmojiSearchIssue(.planRestricted)
    case 429:
      return EmojiSearchIssue(
        .rateLimited, retryAt: EmojiSearchRetryAfter.deadline(response: http, at: Date()))
    case 400, 404: return EmojiSearchIssue(.planConfiguration)
    default: return EmojiSearchIssue(.unavailable)
    }
  }
}
