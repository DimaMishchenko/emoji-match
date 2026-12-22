import Foundation
import Security

nonisolated struct ChatGPTIdentity: Codable, Equatable, Sendable {
  let subject: String
  let email: String?

  private struct Header: Decodable {
    let alg: String
    let kid: String
    let crit: [String]?
  }

  private struct KeySet: Decodable {
    struct Key: Decodable {
      let kid: String?
      let kty: String
      let alg: String?
      let use: String?
      let n: String?
      let e: String?
    }
    let keys: [Key]
  }

  private struct Claims: Decodable {
    let iss: String
    let sub: String
    let email: String?
    let aud: Audience
    let azp: String?
    let nonce: String?
    let exp: TimeInterval
    let iat: TimeInterval
    let nbf: TimeInterval?
  }

  private struct Audience: Decodable {
    let clients: [String]

    init(from decoder: Decoder) throws {
      let container = try decoder.singleValueContainer()
      if let single = try? container.decode(String.self) {
        clients = [single]
      } else {
        clients = try container.decode([String].self)
      }
    }
  }

  static func verify(
    _ token: String, jwks: Data, clientID: String, nonce: String?, now: Date
  ) throws -> Self {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    let decoder = JSONDecoder()
    guard parts.count == 3, let headerData = decode(String(parts[0])),
      let header = try? decoder.decode(Header.self, from: headerData),
      header.alg == "RS256", !header.kid.isEmpty, header.crit == nil,
      let signature = decode(String(parts[2])),
      let set = try? decoder.decode(KeySet.self, from: jwks)
    else { throw ChatGPTAuthError.invalidIdentity }
    let matching = set.keys.filter { $0.kid == header.kid }
    guard matching.count == 1, let jwk = matching.first, jwk.kty == "RSA",
      jwk.use == nil || jwk.use == "sig", jwk.alg == nil || jwk.alg == "RS256",
      let modulus = jwk.n.flatMap(decode), let exponent = jwk.e.flatMap(decode),
      (256...1024).contains(modulus.count), (1...8).contains(exponent.count),
      let key = rsaKey(modulus: modulus, exponent: exponent),
      SecKeyVerifySignature(
        key, .rsaSignatureMessagePKCS1v15SHA256,
        Data(parts[0...1].joined(separator: ".").utf8) as CFData,
        signature as CFData, nil),
      let payload = decode(String(parts[1])),
      let claims = try? decoder.decode(Claims.self, from: payload)
    else { throw ChatGPTAuthError.invalidIdentity }
    let timestamp = now.timeIntervalSince1970
    guard claims.iss == ChatGPTAuthorization.issuer, !claims.sub.isEmpty,
      claims.aud.clients.contains(clientID), claims.azp == nil || claims.azp == clientID,
      claims.aud.clients.count == 1 || claims.azp == clientID,
      claims.exp > timestamp, claims.iat <= timestamp + 5, claims.iat < claims.exp,
      (claims.nbf ?? 0) <= timestamp + 5,
      nonce == nil || claims.nonce == nonce
    else { throw ChatGPTAuthError.invalidIdentity }
    return Self(subject: claims.sub, email: claims.email)
  }

  private static func decode(_ value: String) -> Data? {
    guard !value.isEmpty, value.utf8.count % 4 != 1 else { return nil }
    let base64 = value.replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let padding = String(repeating: "=", count: (4 - base64.utf8.count % 4) % 4)
    guard let decoded = Data(base64Encoded: base64 + padding),
      ChatGPTAuthorization.base64URL(decoded) == value
    else { return nil }
    return decoded
  }

  private static func rsaKey(modulus: Data, exponent: Data) -> SecKey? {
    func element(_ tag: UInt8, _ bytes: Data) -> Data {
      let length = bytes.count
      if length < 128 { return Data([tag, UInt8(length)]) + bytes }
      if length < 256 { return Data([tag, 0x81, UInt8(length)]) + bytes }
      return Data([tag, 0x82, UInt8(length >> 8), UInt8(length & 255)]) + bytes
    }
    func integer(_ value: Data) -> Data {
      element(0x02, (value.first ?? 0) >= 128 ? Data([0]) + value : value)
    }
    let attributes = [
      kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
      kSecAttrKeyClass as String: kSecAttrKeyClassPublic
    ]
    let representation = element(0x30, integer(modulus) + integer(exponent))
    return SecKeyCreateWithData(representation as CFData, attributes as CFDictionary, nil)
  }
}
