import Foundation

nonisolated extension EmojiAPIKeySearchProvider.API {
  init?(provider: EmojiSearchProvider) {
    switch provider {
    case .openAI: self = .openAI
    case .anthropic: self = .anthropic
    default: return nil
    }
  }

  var defaultModel: CloudSearchModel {
    switch self {
    case .openAI: CloudSearchModel(apiID: CloudSearchModel.luna, name: "GPT-6 Luna")
    case .anthropic:
      CloudSearchModel(apiID: CloudSearchModel.haiku, name: "Claude Haiku 5.5", lowEffort: true)
    }
  }

  func models(
    key: String, transport: EmojiOnlineHTTP.Transport
  ) async throws -> [CloudSearchModel] {
    var models: [CloudSearchModel] = []
    var seen = Set<String>()
    var cursors = Set<String>()
    var cursor: String?
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    while true {
      try Task.checkCancellation()
      var request = try authorizedRequest(key: key, path: "/models", method: "GET")
      var query = [URLQueryItem(name: "limit", value: "100")]
      if let cursor {
        query.append(URLQueryItem(name: self == .openAI ? "after" : "after_id", value: cursor))
      }
      request.url?.append(queryItems: query)
      let data = try await EmojiAPIKeySearchProvider.load(
        request, api: self, transport: transport, now: { Date() })
      guard let page = try? decoder.decode(ModelPage.self, from: data),
        page.data.allSatisfy({ !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
      else {
        throw EmojiOnlineSearchError.malformedResponse
      }
      for item in page.data {
        guard let model = listedModel(item), seen.insert(model.id).inserted else { continue }
        models.append(model)
      }
      guard page.hasMore == true else { break }
      guard let last = page.lastId, (1...512).contains(last.utf8.count),
        !page.data.isEmpty, cursors.count < 99, cursors.insert(last).inserted
      else { throw EmojiOnlineSearchError.malformedResponse }
      cursor = last
    }
    try Task.checkCancellation()
    return models
  }

  func accepts(_ id: String) -> Bool {
    guard (1...128).contains(id.utf8.count),
      id.range(of: #"^[a-z0-9]+(?:[.-][a-z0-9]+)*\z"#, options: .regularExpression) != nil
    else { return false }
    switch self {
    case .openAI:
      let family = #"^(?:gpt-(?:4o|4\.1|[5-9]|[1-9]\d+)(?:\.\d+)?|o(?:[3-9]|[1-9]\d+))(?:-|\z)"#
      let unsupported: Set<Substring> = [
        "audio", "computer", "deep", "embedding", "image", "moderation", "preview", "realtime",
        "research", "search", "transcribe", "tts", "chat", "instruct"
      ]
      return id.range(of: family, options: .regularExpression) != nil
        && !id.hasPrefix("gpt-4o-2024-05-")
        && unsupported.isDisjoint(with: id.split(separator: "-"))
    case .anthropic:
      return id.hasPrefix("claude-") && !id.hasPrefix("claude-3-") && !id.hasPrefix("claude-2")
    }
  }

  private func listedModel(_ item: ModelPage.Entry) -> CloudSearchModel? {
    let id = item.id
    guard accepts(id), item.lifecycle != "retired" else { return nil }
    switch self {
    case .openAI:
      var model = CloudSearchModel(apiID: id, name: openAIName(id))
      model.retiring = item.shutdownDate != nil
      return model
    case .anthropic:
      guard item.capabilities?.structuredOutputs?.supported != false else { return nil }
      let name = item.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let supportsLow =
        item.capabilities?.effort?.low?.supported
        ?? (id == CloudSearchModel.haiku || id == CloudSearchModel.sonnet)
      var model = CloudSearchModel(
        apiID: id, name: name.isEmpty ? id : name, lowEffort: supportsLow)
      model.line = item.line
      model.released = item.createdAt.flatMap { try? Date($0, strategy: .iso8601) }
      model.retiring = item.lifecycle == "deprecated"
      return model
    }
  }

  private func openAIName(_ id: String) -> String {
    let date = id.firstMatch(of: /-(\d{4}-\d{2}-\d{2})$/)
    let base = date.map { String(id[..<$0.range.lowerBound]) } ?? id
    let parts = base.split(separator: "-")
    guard let first = parts.first else { return id }
    let isGPT = first == "gpt" && parts.count > 1
    let prefix = isGPT ? "GPT-\(parts[1])" : String(first)
    let name = parts.dropFirst(isGPT ? 2 : 1)
      .reduce(prefix) { name, part in
        name + " " + (part == "mini" || part == "nano" ? String(part) : part.capitalized)
      }
    return name + (date.map { " (\($0.1))" } ?? "")
  }
}

private nonisolated struct ModelPage: Decodable {
  struct Entry: Decodable {
    let id: String
    let displayName: String?
    let lifecycle: String?
    let line: String?
    let createdAt: String?
    let shutdownDate: String?
    let capabilities: Capabilities?
  }

  struct Capabilities: Decodable {
    struct Support: Decodable { let supported: Bool }
    struct Effort: Decodable { let low: Support? }
    let structuredOutputs: Support?
    let effort: Effort?
  }

  let data: [Entry]
  let hasMore: Bool?
  let lastId: String?
}
