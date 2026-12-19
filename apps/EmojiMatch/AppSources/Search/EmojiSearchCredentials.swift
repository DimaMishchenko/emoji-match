import Foundation
import Observation
import Security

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
      guard provider == .luna else { return nil }
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: provider.rawValue,
        kSecReturnData as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne
      ]
      var result: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &result)
      if status == errSecItemNotFound { return nil }
      guard status == errSecSuccess, let data = result as? Data,
        let key = String(data: data, encoding: .utf8), !key.isEmpty
      else { throw CredentialError.unavailable }
      return key
    }

    func write(_ provider: EmojiSearchProvider, key: String?, service: String) throws {
      guard provider == .luna else { throw CredentialError.unavailable }
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: provider.rawValue
      ]
      guard let key else {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
          throw CredentialError.unavailable
        }
        return
      }
      let data = Data(key.utf8)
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
  }

  private enum CredentialError: Error {
    case unavailable
  }
}

@Observable
final class EmojiSearchCredentialModel {
  private(set) var isBusy = false
  private(set) var hasSavedKey = false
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
    guard provider == .luna else {
      hasSavedKey = false
      return
    }
    do {
      hasSavedKey = try await credentials.read(provider) != nil
    } catch is CancellationError {
      return
    } catch {
      hasSavedKey = false
      message = "Couldn’t read the saved key from Keychain."
    }
  }

  @discardableResult
  func save(_ key: String, provider: EmojiSearchProvider) async -> Bool {
    let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !isBusy, !key.isEmpty, provider == .luna else { return false }
    isBusy = true
    defer { isBusy = false }
    do {
      try await credentials.write(provider, key)
      hasSavedKey = true
      message = "Key saved in Keychain."
      return true
    } catch {
      message = "Couldn’t save the key in Keychain."
      return false
    }
  }

  @discardableResult
  func remove(provider: EmojiSearchProvider) async -> Bool {
    guard !isBusy, provider == .luna else { return false }
    isBusy = true
    defer { isBusy = false }
    do {
      try await credentials.write(provider, nil)
      hasSavedKey = false
      message = "Saved key removed."
      return true
    } catch {
      message = "Couldn’t remove the saved key from Keychain."
      return false
    }
  }
}
