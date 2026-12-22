import CryptoKit
import Foundation
import Testing

@testable import EmojiMatch

struct ChatGPTAuthorizationTests {
  @Test func firstRegistrationUsesFreshPKCEAndExchangesOnlyAnIssuedClient() throws {
    let host = "urn:uuid:\(UUID().uuidString)"
    let attempt = try ChatGPTAuthorization(hostID: host)
    let other = try ChatGPTAuthorization(hostID: host)
    #expect(attempt.state != other.state)
    #expect(attempt.nonce != other.nonce)
    #expect(attempt.verifier != other.verifier)
    let url = try attempt.authorizationURL(port: 54321)
    #expect(url.scheme == "https")
    #expect(url.host == "auth.openai.com")
    #expect(url.path == "/api/accounts/authorize")
    let query = try parameters(url)
    #expect(query["client_id"] == "dynamic_agent_client")
    #expect(query["agent_name_hint"] == "Emoji Match")
    #expect(query["ext_agent_host_id"] == host)
    #expect(query["resource"] == "https://api.openai.com/v1")
    #expect(query["redirect_uri"] == "http://127.0.0.1:54321/auth/callback")
    #expect(
      query["scope"]
        == "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct")
    #expect(query["response_type"] == "code")
    #expect(query["state"] == attempt.state)
    #expect(query["nonce"] == attempt.nonce)
    #expect(query["code_challenge_method"] == "S256")
    #expect(
      query["code_challenge"]
        == ChatGPTAuthorization.base64URL(Data(SHA256.hash(data: Data(attempt.verifier.utf8)))))
    #expect(!url.absoluteString.contains(attempt.verifier))
    let parsed = try attempt.grant(
      target: "/auth/callback?code=a%2Bb%26c%3Dd&state=\(attempt.state)&client_id=oaiapp_issued",
      port: 54321)
    let grant = try #require(parsed)
    let exchange = try attempt.exchangeRequest(grant)
    #expect(exchange.url?.absoluteString == "https://auth.openai.com/api/accounts/oauth/token")
    #expect(exchange.httpMethod == "POST")
    #expect(
      exchange.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
    #expect(
      ChatGPTFixture.form(exchange) == [
        "grant_type": "authorization_code", "client_id": "oaiapp_issued", "code": "a+b&c=d",
        "code_verifier": attempt.verifier, "redirect_uri": "http://127.0.0.1:54321/auth/callback",
        "resource": "https://api.openai.com/v1"
      ])
    let refresh = try ChatGPTAuthorization.refreshRequest(
      clientID: grant.clientID, refreshToken: "a+b&c=d")
    #expect(
      ChatGPTFixture.form(refresh) == [
        "grant_type": "refresh_token", "client_id": "oaiapp_issued", "refresh_token": "a+b&c=d",
        "resource": "https://api.openai.com/v1"
      ])
  }

  @Test func statePathAndRegistrationAreBoundToOneAttempt() throws {
    let attempt = try ChatGPTAuthorization(hostID: "host")
    let base = "/auth/callback?state=\(attempt.state)"
    for target in [
      "/favicon.ico", "/callback?state=\(attempt.state)&code=c",
      "/auth/callback?state=wrong&error=access_denied", base + "&state=other&code=c"
    ] {
      #expect(try attempt.grant(target: target, port: 45678) == nil)
    }
    #expect(throws: ChatGPTAuthError.declined) {
      try attempt.grant(target: base + "&error=access_denied&code=c&client_id=client", port: 45678)
    }
    for suffix in [
      "&code=c", "&client_id=client", "&code=c&client_id=dynamic_agent_client",
      "&code=c&code=d&client_id=client", "&code=c&client_id=client&client_id=other"
    ] {
      #expect(throws: ChatGPTAuthError.callback) {
        try attempt.grant(target: base + suffix, port: 45678)
      }
    }
    let returning = try ChatGPTAuthorization(
      hostID: "host", clientID: "issued", idTokenHint: "fixture")
    let target = "/auth/callback?state=\(returning.state)&code=code"
    #expect(try returning.grant(target: target, port: 45678)?.clientID == "issued")
    #expect(throws: ChatGPTAuthError.callback) {
      try returning.grant(target: target + "&client_id=other", port: 45678)
    }
    let fields = try parameters(returning.authorizationURL(port: 45678))
    #expect(fields["client_id"] == "issued")
    #expect(fields["agent_name_hint"] == nil)
    #expect(fields["id_token_hint"] == "fixture")
    #expect(fields["prompt"] == nil)
    let consent = try ChatGPTAuthorization(hostID: "host", clientID: "issued", requestConsent: true)
    #expect(try parameters(consent.authorizationURL(port: 45678))["prompt"] == "consent")
  }

  @Test func actualLoopbackListenerIgnoresUnrelatedRequestsAndReturnsTheGrant() async throws {
    let attempt = try ChatGPTAuthorization(hostID: "host")
    var sender: Task<Void, Error>?
    let listener = try ChatGPTBrowserSignIn(attempt: attempt) { url in
      guard let query = try? parameters(url), let uri = query["redirect_uri"],
        uri.hasPrefix("http://127.0.0.1:"), let state = query["state"]
      else { return false }
      sender = Task {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        for (value, status) in [("unrelated", 400), (state, 200)] {
          let callback = try #require(
            URL(string: uri + "?state=\(value)&code=synthetic-code&client_id=issued"))
          let (body, response) = try await session.data(from: callback)
          #expect((response as? HTTPURLResponse)?.statusCode == status)
          #expect(!String(decoding: body, as: UTF8.self).contains("synthetic-code"))
        }
      }
      return true
    }
    let operation = Task { try await listener.authorize() }
    let timeout = Task {
      try await Task.sleep(for: .seconds(5))
      operation.cancel()
    }
    defer { timeout.cancel(); sender?.cancel() }
    let grant = try await operation.value
    try await sender?.value
    #expect(grant.clientID == "issued")
    #expect(grant.code == "synthetic-code")
    #expect(grant.redirectURI.hasSuffix("/auth/callback"))
  }

  @Test func loopbackHostAndMethodAreCheckedAndCancellationStopsListening() async throws {
    let valid = "GET /auth/callback?code=fake HTTP/1.1\r\nHost: 127.0.0.1:65432"
    #expect(
      ChatGPTBrowserSignIn.target(in: Data(valid.utf8), port: 65432) == "/auth/callback?code=fake")
    for invalid in [
      valid.replacingOccurrences(of: "127.0.0.1", with: "localhost"),
      valid.replacingOccurrences(of: "GET", with: "POST"),
      valid + "\r\nHost: another.invalid", valid + "0"
    ] {
      #expect(ChatGPTBrowserSignIn.target(in: Data(invalid.utf8), port: 65432) == nil)
    }
    let attempt = try ChatGPTAuthorization(hostID: "host")
    let listener = try ChatGPTBrowserSignIn(attempt: attempt) { _ in true }
    let task = Task { try await listener.authorize() }
    try await Task.sleep(for: .milliseconds(50))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test func verifiesSignaturesIssuerAudienceNonceAndLifetime() throws {
    let signer = try TestSigner()
    let time = Date(timeIntervalSince1970: 1_800_000_000)
    let keys = try JSONSerialization.data(withJSONObject: ["keys": [signer.jwk]])
    func verify(_ token: String, jwks: Data? = nil) throws -> ChatGPTIdentity {
      try ChatGPTIdentity.verify(
        token, jwks: jwks ?? keys, clientID: "client", nonce: "nonce", now: time)
    }
    let token = try signer.token(clientID: "client", nonce: "nonce", time: time)
    #expect(try verify(token).subject == "fixture-user")
    let multi = try signer.token(
      clientID: "client", nonce: "nonce", time: time,
      overrides: ["aud": ["client", "other"], "azp": "client"])
    #expect(try verify(multi).email == "same@example.invalid")
    for overrides: [String: Any] in [
      ["iss": "https://example.invalid"], ["aud": "another"], ["sub": ""],
      ["aud": ["client", "other"]], ["azp": "another"], ["nonce": "different"],
      ["exp": time.timeIntervalSince1970], ["iat": time.timeIntervalSince1970 + 100],
      ["nbf": time.timeIntervalSince1970 + 100]
    ] {
      let invalid = try signer.token(
        clientID: "client", nonce: "nonce", time: time, overrides: overrides)
      #expect(throws: ChatGPTAuthError.invalidIdentity) { try verify(invalid) }
    }
    let duplicate = try JSONSerialization.data(withJSONObject: ["keys": [signer.jwk, signer.jwk]])
    #expect(throws: ChatGPTAuthError.invalidIdentity) { try verify(token, jwks: duplicate) }
    let wrong = try TestSigner().token(clientID: "client", nonce: "nonce", time: time)
    let unsigned = try signer.token(
      clientID: "client", nonce: "nonce", time: time, algorithm: "none")
    for invalid in [wrong, unsigned, "bad.payload.signature", token + "a"] {
      #expect(throws: ChatGPTAuthError.invalidIdentity) { try verify(invalid) }
    }
  }

  private func parameters(_ url: URL) throws -> [String: String] {
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
  }
}
