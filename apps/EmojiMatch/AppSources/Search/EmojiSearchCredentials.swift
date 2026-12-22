import CryptoKit
import Foundation
import Observation
import Security

nonisolated struct EmojiSearchConnection: Equatable, Sendable {
  let provider: EmojiSearchProvider
  let identifier: String

  init(chatGPTAccount: UUID) {
    provider = .chatGPT
    identifier = chatGPTAccount.uuidString
  }

  init?(apiKey: String, provider: EmojiSearchProvider) {
    guard EmojiSearchCredentials.accepts(apiKey, for: provider) else { return nil }
    self.provider = provider
    identifier = Data(SHA256.hash(data: Data(apiKey.utf8))).base64EncodedString()
  }

  static func isKeyFingerprint(_ value: String) -> Bool {
    Data(base64Encoded: value)?.count == SHA256.Digest.byteCount
  }
}

struct EmojiSearchCredentials {
  var read: @MainActor (EmojiSearchProvider) async throws -> String?
  var write: @MainActor (EmojiSearchProvider, String?) async throws -> Void

  static func keychain(service: String) -> Self {
    Self(
      read: { try await Keychain.shared.read($0, service: service) },
      write: { try await Keychain.shared.write($0, key: $1, service: service) })
  }

  // SecItem calls can wait on the security service or user authentication.
  // Serialize access across Settings and search, away from the main actor.
  private actor Keychain {
    static let shared = Keychain()

    func read(_ provider: EmojiSearchProvider, service: String) throws -> String? {
      try Task.checkCancellation()
      guard provider.usesAPIKey else { return nil }
      guard let data = try EmojiKeychain(service: service, account: provider.rawValue).read() else {
        return nil
      }
      guard let key = String(data: data, encoding: .utf8), !key.isEmpty else {
        throw EmojiSearchIssue(.unreadableCredential)
      }
      return key
    }

    func write(_ provider: EmojiSearchProvider, key: String?, service: String) throws {
      guard provider.usesAPIKey,
        key.map({ EmojiSearchCredentials.accepts($0, for: provider) }) ?? true
      else {
        throw EmojiSearchIssue(.rejectedCredential)
      }
      try EmojiKeychain(service: service, account: provider.rawValue)
        .write(key.map { Data($0.utf8) })
    }
  }

  nonisolated static func accepts(_ value: String, for provider: EmojiSearchProvider) -> Bool {
    guard accepts(value) else { return false }
    switch provider {
    case .luna: return !value.hasPrefix("sk-ant-")
    case .anthropic:
      return !["sk-proj-", "sk-svcacct-", "sk-admin-"].contains(where: value.hasPrefix)
    default: return false
    }
  }

  nonisolated static func accepts(_ value: String) -> Bool {
    !value.isEmpty && value.utf8.count <= 8192 && value.utf8.allSatisfy { (33...126).contains($0) }
  }
}

nonisolated struct EmojiKeychain: Sendable {
  let service: String
  let account: String

  private var query: [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrSynchronizable as String: false
    ]
  }

  func read() throws -> Data? {
    var request = query
    request[kSecReturnData as String] = true
    request[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: CFTypeRef?
    let status = SecItemCopyMatching(request as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = result as? Data else {
      throw CredentialError.unavailable
    }
    return data
  }

  func write(_ data: Data?) throws {
    let query = self.query
    guard let data else {
      let status = SecItemDelete(query as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else {
        throw CredentialError.unavailable
      }
      return
    }
    let status = SecItemUpdate(
      query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if status == errSecItemNotFound {
      var item = query
      item[kSecValueData as String] = data
      item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
        throw CredentialError.unavailable
      }
    } else if status != errSecSuccess {
      throw CredentialError.unavailable
    }
  }

  private enum CredentialError: Error {
    case unavailable
  }
}

@Observable
final class EmojiSearchCredentialModel {
  private(set) var isBusy = false
  private(set) var hasSavedKey = false
  private(set) var connection: EmojiSearchConnection?
  private(set) var hasError = false
  private(set) var message: String?
  private let credentials: EmojiSearchCredentials

  init(credentials: EmojiSearchCredentials) {
    self.credentials = credentials
  }

  func refresh(provider: EmojiSearchProvider) async {
    guard !isBusy else { return }
    isBusy = true
    defer { isBusy = false }
    message = nil
    hasError = false
    guard provider.usesAPIKey else {
      hasSavedKey = false
      connection = nil
      return
    }
    do {
      let key = try await credentials.read(provider)
      try Task.checkCancellation()
      hasSavedKey = key != nil
      connection = key.flatMap { EmojiSearchConnection(apiKey: $0, provider: provider) }
    } catch is CancellationError {
      return
    } catch {
      hasSavedKey = false
      connection = nil
      hasError = true
      message = "Couldn’t read the saved key from Keychain."
    }
  }

  @discardableResult
  func save(_ key: String, provider: EmojiSearchProvider) async -> Bool {
    let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !isBusy, provider.usesAPIKey, !key.isEmpty else { return false }
    guard let saved = EmojiSearchConnection(apiKey: key, provider: provider) else {
      hasError = true
      message =
        provider == .luna ? "Enter a valid OpenAI API key." : "Enter a valid Anthropic API key."
      return false
    }
    isBusy = true
    connection = nil
    defer { isBusy = false }
    do {
      try await credentials.write(provider, key)
      hasSavedKey = true
      connection = saved
      hasError = false
      message = "Key saved in Keychain."
      return true
    } catch {
      hasError = true
      message = "Couldn’t save the key in Keychain."
      return false
    }
  }

  @discardableResult
  func remove(provider: EmojiSearchProvider) async -> Bool {
    guard !isBusy, provider.usesAPIKey else { return false }
    isBusy = true
    connection = nil
    defer { isBusy = false }
    do {
      try await credentials.write(provider, nil)
      hasSavedKey = false
      hasError = false
      message = "Saved key removed."
      return true
    } catch {
      hasError = true
      message = "Couldn’t remove the saved key from Keychain."
      return false
    }
  }
}
