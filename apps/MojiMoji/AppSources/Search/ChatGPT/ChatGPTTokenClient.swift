import Foundation

nonisolated struct ChatGPTSession: Codable, Sendable {
  let accessToken: String?
  let receivedAt: Date
  let refreshToken: String?
  let idToken: String
  let scopes: Set<String>
  let expiresAt: Date
  let earliestRefresh: Date?

  var permitsInference: Bool {
    accessToken != nil && scopes.contains(ChatGPTAuthorization.permission)
      && scopes.contains("resource.invoke")
  }

  func needsRefresh(at now: Date) -> Bool {
    expiresAt.timeIntervalSince(now) <= 90 && (earliestRefresh ?? now) <= now
  }
}

nonisolated struct ChatGPTTokenClient: Sendable {
  private struct TokenResponse: Decodable {
    let access_token: String?
    let refresh_token: String?
    let id_token: String?
    let token_type: String?
    let expires_in: TimeInterval?
    let scope: String?
    let earliest_refresh_at: RefreshDate?
  }

  private struct RefreshDate: Decodable {
    let date: Date?
    init(from decoder: Decoder) throws {
      let value = try decoder.singleValueContainer()
      let text = try? value.decode(String.self)
      if let seconds = (try? value.decode(Double.self)) ?? text.flatMap(Double.init),
        seconds.isFinite
      {
        date = Date(timeIntervalSince1970: seconds > 1e12 ? seconds / 1000 : seconds)
      } else {
        date = text.flatMap {
          (try? Date($0, strategy: .iso8601))
            ?? (try? Date(
              $0,
              strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)
                .timeZone(separator: .colon)))
        }
      }
    }
  }

  let load: EmojiOnlineHTTP.Transport
  let now: @Sendable () -> Date

  func exchange(
    _ request: URLRequest, previous: ChatGPTSession? = nil
  ) async throws -> ChatGPTSession {
    let (data, response) = try await load(request)
    try EmojiOnlineHTTP.checkSize(data.count, response)
    guard response.statusCode == 200 else {
      throw Self.failure(data: data, refreshing: previous != nil)
    }
    let savedAt = now()
    guard let tokens = try? JSONDecoder().decode(TokenResponse.self, from: data),
      let idToken = tokens.id_token ?? previous?.idToken, !idToken.isEmpty,
      let scopes = tokens.scope.map({ Set($0.split(separator: " ").map(String.init)) })
        ?? previous?.scopes, tokens.refresh_token?.isEmpty != true,
      (!scopes.contains("offline_access") && previous == nil) || tokens.refresh_token != nil
    else { throw ChatGPTAuthError.invalidIdentity }
    if let access = tokens.access_token {
      guard tokens.token_type?.lowercased() == "bearer", let lifetime = tokens.expires_in,
        lifetime > 0, lifetime <= 86_400, EmojiSearchCredentials.accepts(access)
      else { throw ChatGPTAuthError.invalidIdentity }
    } else if previous != nil || scopes.contains("offline_access")
      || scopes.contains(ChatGPTAuthorization.permission)
    {
      throw ChatGPTAuthError.invalidIdentity
    }
    return ChatGPTSession(
      accessToken: tokens.access_token, receivedAt: savedAt, refreshToken: tokens.refresh_token,
      idToken: idToken, scopes: scopes,
      expiresAt: savedAt.addingTimeInterval(tokens.expires_in ?? 0),
      earliestRefresh: tokens.earliest_refresh_at?.date)
  }

  func verify(
    _ session: ChatGPTSession, clientID: String, nonce: String?, identity: ChatGPTIdentity?
  ) async throws -> ChatGPTIdentity {
    let keys = try EmojiOnlineHTTP.request(ChatGPTAuthorization.issuer + "/.well-known/jwks.json")
    let (jwks, http) = try await load(keys)
    guard http.statusCode == 200 else { throw ChatGPTAuthError.unavailable }
    try EmojiOnlineHTTP.checkSize(jwks.count, http)
    let verified = try ChatGPTIdentity.verify(
      session.idToken, jwks: jwks, clientID: clientID, nonce: nonce, now: session.receivedAt)
    if let identity, identity.subject != verified.subject { throw ChatGPTAuthError.invalidIdentity }
    return verified
  }

  private static func failure(data: Data, refreshing: Bool) -> ChatGPTAuthError {
    let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    let code =
      (body?["error"] as? [String: Any])?["code"] as? String
      ?? body?["error"] as? String ?? body?["code"] as? String
    switch code {
    case "invalid_grant": return refreshing ? .invalidGrant : .expiredCode
    case "invalid_client": return .invalidClient
    case "invalid_refresh_token", "token_expired", "refresh_token_expired",
      "refresh_token_invalidated", "refresh_token_reused":
      return .invalidGrant
    default: return .unavailable
    }
  }

  func revoke(refreshToken: String, clientID: String) async -> Bool {
    for attempt in 0...1 {
      do {
        if attempt > 0 { try await Task.sleep(for: .milliseconds(500)) }
        let discovery = try EmojiOnlineHTTP.request(
          ChatGPTAuthorization.issuer + "/.well-known/openid-configuration", timeout: 5)
        let (data, http) = try await load(discovery)
        if http.statusCode >= 500 { continue }
        guard http.statusCode == 200,
          let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          info["issuer"] as? String == ChatGPTAuthorization.issuer,
          let endpoint = info["revocation_endpoint"] as? String,
          endpoint == ChatGPTAuthorization.issuer + "/api/accounts/oauth/revoke"
        else { return false }
        let request = try ChatGPTAuthorization.tokenRequest(
          ["token": refreshToken, "client_id": clientID, "token_type_hint": "refresh_token"],
          endpoint: endpoint)
        let (_, response) = try await load(request)
        if response.statusCode < 500 { return response.statusCode == 200 }
      } catch {
        if Task.isCancelled { return false }
      }
    }
    return false
  }
}
