import Foundation
import Security
import Synchronization
import Testing

@testable import EmojiMatch

nonisolated final class ChatGPTFixture: Sendable {
  struct State: Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var vault: Data?
    var attempts: [ChatGPTAuthorization] = []
    var requests: [URLRequest] = []
    var clientID = "oaiapp_fixture_1"
    var subject = "fixture-user"
    var grantedPlan = true
    var identityOnly = false
    var failJWKS = false
    var tokenFailure: String?
    var refreshIDToken = true
    var earliestRefreshDelay: TimeInterval = 60
    var refreshCount = 0
    var rejectRevocation = false
    var throwOnSave = false
  }

  let state = Mutex(State())
  let signer: TestSigner

  init() throws { signer = try TestSigner() }

  var storage: ChatGPTAccounts.Storage {
    .init(
      read: { self.state.withLock { $0.vault } },
      write: { data in
        try self.state.withLock { value in
          if value.throwOnSave { throw ChatGPTAuthError.keychain }
          value.vault = data
        }
      })
  }

  func store(storage: ChatGPTAccounts.Storage? = nil) -> ChatGPTAccounts {
    ChatGPTAccounts(
      storage: storage ?? self.storage,
      browser: { attempt in
        let client = self.state.withLock { value in
          value.attempts.append(attempt)
          return value.clientID
        }
        let target = "/auth/callback?state=\(attempt.state)&code=fixture-code&client_id=\(client)"
        let grant = try attempt.grant(target: target, port: 43210)
        return try #require(grant)
      },
      load: { try self.load($0) }, now: { self.state.withLock { $0.now } })
  }

  func load(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
    let path = request.url?.path
    let body = path == "/api/accounts/oauth/token" ? Self.form(request) : [:]
    let current = state.withLock { value in
      value.requests.append(request)
      if body["grant_type"] == "refresh_token" { value.refreshCount += 1 }
      return value
    }
    switch path {
    case "/api/accounts/oauth/token":
      if let code = current.tokenFailure {
        return try OnlineHTTPFixture.response(
          request, ["error": ["code": code, "message": "private"]], status: 400)
      }
      let clientID = try #require(body["client_id"])
      let refreshing = body["grant_type"] == "refresh_token"
      var result: [String: Any] = [:]
      if !refreshing || current.refreshIDToken {
        let nonce = refreshing ? nil : current.attempts.last?.nonce
        result["id_token"] = try signer.token(
          clientID: clientID, nonce: nonce, time: current.now, subject: current.subject)
      }
      if !refreshing {
        result["scope"] =
          current.identityOnly
          ? "openid profile email"
          : "openid email profile offline_access resource.invoke"
            + (current.grantedPlan ? " chatgpt.tokens.use.direct" : "")
      }
      if !current.identityOnly {
        result["token_type"] = "Bearer"
        result["access_token"] = "access-\(clientID)-\(current.refreshCount)"
        result["refresh_token"] = "refresh-\(clientID)-\(current.refreshCount)"
        result["expires_in"] = 3600
        result["earliest_refresh_at"] =
          current.now.addingTimeInterval(current.earliestRefreshDelay).ISO8601Format()
      }
      return try OnlineHTTPFixture.response(request, result)
    case "/.well-known/jwks.json":
      if current.failJWKS { throw URLError(.notConnectedToInternet) }
      return try OnlineHTTPFixture.response(request, ["keys": [signer.jwk]])
    case "/.well-known/openid-configuration":
      return try OnlineHTTPFixture.response(
        request,
        [
          "issuer": "https://auth.openai.com",
          "revocation_endpoint": current.rejectRevocation
            ? "https://example.invalid/revoke" : "https://auth.openai.com/api/accounts/oauth/revoke"
        ])
    case "/api/accounts/oauth/revoke":
      return try OnlineHTTPFixture.response(request, nil)
    case "/v1/models":
      return try OnlineHTTPFixture.response(
        request,
        [
          "models": [
            ["slug": "hidden", "display_name": "Hidden", "visibility": "hide"],
            ["slug": "fixture-fast", "display_name": "Fast", "visibility": "list"],
            ["slug": "fixture-balanced", "display_name": "Balanced", "visibility": "list"]
          ]
        ])
    default:
      Issue.record("Unexpected request destination")
      throw URLError(.badURL)
    }
  }

  static func form(_ request: URLRequest) -> [String: String] {
    var components = URLComponents()
    components.percentEncodedQuery = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    return Dictionary(
      uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
  }

}

nonisolated struct TestSigner: @unchecked Sendable {
  private let key: SecKey
  let jwk: [String: String]

  init() throws {
    let options: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
      kSecAttrKeySizeInBits as String: 2048,
      kSecAttrIsPermanent as String: false
    ]
    key = try #require(SecKeyCreateRandomKey(options as CFDictionary, nil))
    let publicKey = try #require(SecKeyCopyPublicKey(key))
    let data = try #require(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data
    try #require(data.count == 270 && data.suffix(5) == Data([2, 3, 1, 0, 1]))
    jwk = [
      "alg": "RS256", "kid": "fixture", "use": "sig", "kty": "RSA", "e": "AQAB",
      "n": ChatGPTAuthorization.base64URL(data.subdata(in: 9..<265))
    ]
  }

  func token(
    clientID: String, nonce: String?, time: Date, subject: String = "fixture-user",
    overrides: [String: Any] = [:], algorithm: String = "RS256"
  ) throws -> String {
    var claims: [String: Any] = [
      "iss": "https://auth.openai.com", "sub": subject, "aud": clientID,
      "email": "same@example.invalid", "exp": time.timeIntervalSince1970 + 3600,
      "iat": time.timeIntervalSince1970
    ]
    claims["nonce"] = nonce
    claims.merge(overrides) { _, value in value }
    func encode(_ json: [String: Any]) throws -> String {
      ChatGPTAuthorization.base64URL(try JSONSerialization.data(withJSONObject: json))
    }
    let input = try encode(["alg": algorithm, "kid": "fixture"]) + "." + encode(claims)
    let signature = try #require(
      SecKeyCreateSignature(
        key, .rsaSignatureMessagePKCS1v15SHA256, Data(input.utf8) as CFData, nil))
    return input + "." + ChatGPTAuthorization.base64URL(signature as Data)
  }
}
