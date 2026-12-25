import CryptoKit
import Foundation
import Security

nonisolated enum ChatGPTAuthError: Error, Equatable {
  case browser, callback, declined, expiredCode, invalidIdentity, invalidGrant, invalidClient
  case keychain, unavailable, timedOut, changedAccount

  var message: String {
    switch self {
    case .browser: "Couldn’t open sign-in. Try again in your default browser."
    case .callback: "Couldn’t verify the sign-in response. Try again."
    case .declined: "Access wasn’t granted. You can continue searching on this Mac."
    case .expiredCode:
      "The sign-in code expired. Continue with the saved registration to try again."
    case .invalidIdentity: "Couldn’t verify the ChatGPT account. Sign in again."
    case .invalidGrant: "Your session ended. Sign in again to use your ChatGPT plan."
    case .invalidClient: "This registration is no longer valid. Remove it and connect again."
    case .keychain: "Couldn’t access the ChatGPT connection in Keychain."
    case .unavailable: "Couldn’t reach ChatGPT. Check your connection and try again."
    case .timedOut: "Sign-in timed out. Try again."
    case .changedAccount: "This connection changed. Select your account again."
    }
  }
}

nonisolated struct ChatGPTAuthorization: Sendable {
  struct Grant: Sendable {
    let code: String
    let clientID: String
    let redirectURI: String
  }

  static let issuer = "https://auth.openai.com"
  static let resource = "https://api.openai.com/v1"
  static let permission = "chatgpt.tokens.use.direct"
  static let dynamicClient = "dynamic_agent_client"
  static let path = "/auth/callback"
  static let usageURL = URL(string: "https://chatgpt.com/settings/usage")
  static let usageGuidance =
    "In ChatGPT Usage, turn on plan usage for Moji Moji or check your limits."

  let hostID: String
  let clientID: String?
  let idTokenHint: String?
  let requestConsent: Bool
  let state: String
  let nonce: String
  let verifier: String

  init(
    hostID: String, clientID: String? = nil, idTokenHint: String? = nil,
    requestConsent: Bool = false
  ) throws {
    self.hostID = hostID
    self.clientID = clientID
    self.idTokenHint = idTokenHint
    self.requestConsent = requestConsent
    state = try Self.randomValue()
    nonce = try Self.randomValue()
    verifier = try Self.randomValue()
  }

  private static func randomValue() throws -> String {
    var bytes = [UInt8](repeating: 0, count: 32)
    guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
      throw ChatGPTAuthError.unavailable
    }
    return base64URL(Data(bytes))
  }

  static func base64URL(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }

  static func redirectURI(port: UInt16) -> String {
    "http://127.0.0.1:\(port)" + path
  }

  func authorizationURL(port: UInt16) throws -> URL {
    var parameters = [
      "client_id": clientID ?? Self.dynamicClient,
      "ext_agent_host_id": hostID,
      "response_type": "code", "redirect_uri": Self.redirectURI(port: port),
      "scope": "openid profile email offline_access resource.invoke " + Self.permission,
      "resource": Self.resource, "state": state, "nonce": nonce,
      "code_challenge_method": "S256",
      "code_challenge": Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    ]
    if clientID == nil {
      parameters["agent_name_hint"] = "Moji Moji"
    } else {
      parameters["id_token_hint"] = idTokenHint
      if requestConsent { parameters["prompt"] = "consent" }
    }
    guard let url = URL(string: Self.issuer + "/api/accounts/authorize?" + Self.form(parameters))
    else { throw ChatGPTAuthError.browser }
    return url
  }

  func grant(target: String, port: UInt16) throws -> Grant? {
    guard target.hasPrefix(Self.path + "?"), !target.contains("#"),
      let query = URLComponents(string: target)?.queryItems
    else { return nil }
    let states = query.filter { $0.name == "state" }
    guard states.count == 1, states.first?.value == state else { return nil }
    func parameter(_ name: String) throws -> String? {
      let items = query.filter { $0.name == name }
      guard !items.isEmpty else { return nil }
      guard items.count == 1, let value = items.first?.value, !value.isEmpty else {
        throw ChatGPTAuthError.callback
      }
      return value
    }
    if let error = try parameter("error") {
      throw error == "access_denied" ? ChatGPTAuthError.declined : ChatGPTAuthError.callback
    }
    guard let code = try parameter("code"),
      let issued = try parameter("client_id") ?? clientID, issued != Self.dynamicClient,
      issued.utf8.count <= 256, EmojiSearchCredentials.accepts(issued),
      clientID == nil || issued == clientID
    else { throw ChatGPTAuthError.callback }
    return Grant(code: code, clientID: issued, redirectURI: Self.redirectURI(port: port))
  }

  func exchangeRequest(_ grant: Grant) throws -> URLRequest {
    try Self.tokenRequest([
      "grant_type": "authorization_code", "client_id": grant.clientID, "code": grant.code,
      "code_verifier": verifier, "redirect_uri": grant.redirectURI, "resource": Self.resource
    ])
  }

  static func refreshRequest(clientID: String, refreshToken: String) throws -> URLRequest {
    try tokenRequest([
      "grant_type": "refresh_token", "client_id": clientID, "refresh_token": refreshToken,
      "resource": resource
    ])
  }

  static func tokenRequest(
    _ parameters: [String: String], endpoint: String = issuer + "/api/accounts/oauth/token"
  ) throws -> URLRequest {
    var request = try EmojiOnlineHTTP.request(endpoint, method: "POST")
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(form(parameters).utf8)
    return request
  }

  private static func form(_ fields: [String: String]) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    return fields.sorted { $0.key < $1.key }
      .map { name, value in
        name + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
      }
      .joined(separator: "&")
  }
}
