import Foundation

actor ChatGPTPlan {
  private struct Connection {
    var revision = UUID()
    var models: [CloudSearchModel] = []
    var blocked: EmojiSearchIssue?
    let gate = EmojiOnlineDispatchGate()
  }

  nonisolated let accounts: ChatGPTAccounts
  private let load: EmojiOnlineHTTP.Transport
  private let stream: ChatGPTInference.Stream
  private var connections: [UUID: Connection] = [:]

  init(
    accounts: ChatGPTAccounts,
    load: @escaping EmojiOnlineHTTP.Transport = { try await EmojiOnlineHTTP.load($0) },
    stream: @escaping ChatGPTInference.Stream = { try await ChatGPTInference.liveStream($0) }
  ) {
    self.accounts = accounts
    self.load = load
    self.stream = stream
  }

  func invalidate(_ id: UUID) {
    connections[id] = nil
  }

  func block(for id: UUID) -> EmojiSearchIssue.Kind? { connections[id]?.blocked?.kind }

  func paused(_ id: UUID) -> Bool { block(for: id) == .planLimit }

  func resume(_ id: UUID) {
    if paused(id) { connections[id]?.blocked = nil }
  }

  func models(for id: UUID, reload: Bool) async throws -> [CloudSearchModel] {
    try Task.checkCancellation()
    if reload {
      connections[id, default: Connection()].revision = UUID()
      connections[id]?.models = []
      if let kind = connections[id]?.blocked?.kind,
        kind == .planConfiguration || kind == .modelUnavailable
      {
        connections[id]?.blocked = nil
      }
    }
    let connection = try connection(for: id)
    if !connection.models.isEmpty { return connection.models }
    let token = try await accounts.accessToken(for: id)
    return try await catalog(id, token: token, revision: connection.revision)
  }

  func matches(
    query: String, locale: String, accountID: UUID, model: String?,
    speed: SearchResponseSpeed = .standard
  ) async throws -> [EmojiSearchMatch] {
    guard let input = try EmojiOnlineQuery.input(query, locale: locale) else { return [] }
    let current = try connection(for: accountID)
    let token = try await accounts.accessToken(for: accountID)
    let models = try await catalog(accountID, token: token, revision: current.revision)
    guard let slug = model ?? CloudSearchModel.preferred(in: models)?.id,
      let selected = models.first(where: { $0.id == slug })
    else { throw EmojiSearchIssue(.modelUnavailable) }
    let mapper = try EmojiCatalogMapping.apple.get()
    let request = try ChatGPTInference.request(
      input: input, model: selected, speed: speed, accessToken: token)
    try await current.gate.waitToDispatch(credential: accountID.uuidString)
    try check(accountID, revision: current.revision)
    do {
      let text = try await stream(request)
      try check(accountID, revision: current.revision)
      return try EmojiOnlineQuery.matches(text, mapper: mapper)
    } catch let issue as EmojiSearchIssue {
      record(issue, id: accountID, revision: current.revision)
      throw issue
    }
  }

  private func catalog(_ id: UUID, token: String, revision: UUID) async throws -> [CloudSearchModel]
  {
    try check(id, revision: revision)
    if let models = connections[id]?.models, !models.isEmpty { return models }
    do {
      let models = try await ChatGPTInference.models(accessToken: token, load: load)
      try check(id, revision: revision)
      connections[id]?.models = models
      return models
    } catch let issue as EmojiSearchIssue {
      record(issue, id: id, revision: revision)
      throw issue
    }
  }

  private func connection(for id: UUID) throws -> Connection {
    try Task.checkCancellation()
    if connections[id] == nil { connections[id] = Connection() }
    guard let current = connections[id] else { throw CancellationError() }
    if let blocked = current.blocked {
      guard let retry = blocked.retryAt, retry <= Date() else {
        throw blocked
      }
      connections[id]?.blocked = nil
    }
    return current
  }

  private func check(_ id: UUID, revision: UUID) throws {
    guard connections[id]?.revision == revision else { throw CancellationError() }
    _ = try connection(for: id)
  }

  private func record(_ issue: EmojiSearchIssue, id: UUID, revision: UUID) {
    guard connections[id]?.revision == revision else { return }
    switch issue.kind {
    case .planLimit, .planRestricted, .planPermission, .signIn, .rateLimited, .planConfiguration,
      .modelUnavailable:
      connections[id]?.blocked = issue
    case .unavailable:
      connections[id]?.blocked = EmojiSearchIssue(
        .unavailable, retryAt: Date().addingTimeInterval(5))
    default: break
    }
  }
}
