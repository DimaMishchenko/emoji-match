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
    case .openAI: return !value.hasPrefix("sk-ant-")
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
  enum KeyCheck {
    case verified
    case chooseModel([CloudSearchModel])
  }

  private(set) var draftModels: [CloudSearchModel] = []

  private(set) var isBusy = false
  private(set) var isValidating = false
  private(set) var hasSavedKey = false
  private(set) var connection: EmojiSearchConnection?
  private(set) var readFailed = false
  private(set) var message: String?
  private(set) var validationIssue: EmojiSearchIssue.Kind?
  private(set) var blocked: EmojiSearchIssue.Kind?
  var requiresNewKey: Bool { blocked == .rejectedCredential }
  private let credentials: EmojiSearchCredentials
  private let gate: EmojiOnlineDispatchGate
  private let validate: (String, EmojiSearchProvider, String?) async throws -> KeyCheck

  init(
    credentials: EmojiSearchCredentials,
    gate: EmojiOnlineDispatchGate = EmojiOnlineDispatchGate(),
    validate: @escaping (String, EmojiSearchProvider, String?) async throws -> KeyCheck
  ) {
    self.credentials = credentials
    self.gate = gate
    self.validate = validate
  }

  func refresh(provider: EmojiSearchProvider) async {
    guard !isBusy else { return }
    isBusy = true
    defer { isBusy = false }
    validationIssue = nil
    message = nil
    guard provider.usesAPIKey else {
      readFailed = false
      blocked = nil
      hasSavedKey = false
      connection = nil
      return
    }
    do {
      let key = try await credentials.read(provider)
      let saved = key.flatMap { EmojiSearchConnection(apiKey: $0, provider: provider) }
      let failure: EmojiSearchIssue.Kind?
      if let saved {
        failure = await gate.block(for: saved)
      } else {
        failure = key == nil ? nil : .rejectedCredential
      }
      try Task.checkCancellation()
      readFailed = false
      hasSavedKey = key != nil
      blocked = failure
      connection = saved
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled else { return }
      readFailed = true
      hasSavedKey = false
      blocked = nil
      connection = nil
      message = "Unlock your keychain and try again."
    }
  }

  @discardableResult
  func refreshConnection(_ provider: EmojiSearchProvider, settings: AppSettings) async -> Bool {
    guard !isBusy else { return false }
    await refresh(provider: provider)
    guard !Task.isCancelled, !readFailed else { return false }
    guard hasSavedKey else {
      settings.disable(provider, userInitiated: false)
      return false
    }
    return settings.verifyPrefill(for: provider, connection: connection)
  }

  func clearDraftModels() {
    draftModels = []
    if validationIssue != nil {
      validationIssue = nil
      message = nil
    }
  }

  @discardableResult
  func save(_ key: String, provider: EmojiSearchProvider, modelID: String? = nil) async -> Bool {
    let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !isBusy, !readFailed, provider.usesAPIKey, !key.isEmpty, !Task.isCancelled else {
      return false
    }
    validationIssue = nil
    guard let saved = EmojiSearchConnection(apiKey: key, provider: provider) else {
      message =
        provider == .openAI ? "Enter a valid OpenAI API key." : "Enter a valid Anthropic API key."
      return false
    }
    message = nil
    isBusy = true
    isValidating = true
    defer {
      isBusy = false
      isValidating = false
    }
    do {
      let check = try await validate(key, provider, modelID)
      try Task.checkCancellation()
      if case .chooseModel(let choices) = check {
        draftModels = choices
        return false
      }
    } catch {
      guard !Task.isCancelled, !(error is CancellationError) else { return false }
      let issue = EmojiSearchIssue.from(error).kind
      validationIssue = issue
      message =
        issue == .modelUnavailable && !draftModels.isEmpty
        ? "Choose another model." : Self.validationMessage(for: provider, issue: issue)
      return false
    }
    isValidating = false
    connection = nil
    do {
      try await credentials.write(provider, key)
      await gate.credentialsDidChange()
      blocked = nil
      hasSavedKey = true
      connection = saved
      clearDraftModels()
      return true
    } catch {
      message = "Couldn’t save the key in Keychain."
      return false
    }
  }

  static func validationMessage(
    for provider: EmojiSearchProvider, issue: EmojiSearchIssue.Kind
  ) -> String {
    switch issue {
    case .rejectedCredential:
      "This key was rejected. Check it or try another key."
    case .insufficientPermission:
      provider == .openAI
        ? "Use a key with access to Responses and token counting."
        : "Use a key with access to Messages and token counting."
    case .quotaExceeded:
      "Check your API credits and spending limit, then try again."
    case .billingProblem:
      "Check your payment method, then try again."
    case .modelUnavailable:
      "This key can’t use the model. Try another key."
    case .offline, .timedOut:
      "Couldn’t check this key. Check your connection and try again."
    case .rateLimited:
      "Too many requests. Try again later."
    default:
      "Couldn’t verify this key. Try again later."
    }
  }

  func selectModel(_ model: CloudSearchModel, settings: AppSettings) async {
    guard !isBusy, let connection, settings.apiModel(for: connection)?.id != model.id else {
      return
    }
    settings.selectAPIModel(model, for: connection)
    guard settings.apiModel(for: connection)?.id == model.id, blocked == .insufficientPermission
    else { return }
    isBusy = true
    defer { isBusy = false }
    await gate.modelChanged(for: connection)
    blocked = await gate.block(for: connection)
    if blocked == nil { settings.pickerHints.clearRepairs(for: connection.provider) }
  }

  func resumeSearch() async {
    guard !isBusy, blocked?.requiresBillingReview == true else { return }
    isBusy = true
    defer { isBusy = false }
    await gate.resumeAfterBillingReview()
    blocked = nil
  }

  @discardableResult
  func remove(provider: EmojiSearchProvider) async -> Bool {
    guard !isBusy, provider.usesAPIKey else { return false }
    isBusy = true
    defer { isBusy = false }
    do {
      try await credentials.write(provider, nil)
      await gate.credentialsDidChange()
      blocked = nil
      hasSavedKey = false
      connection = nil
      validationIssue = nil
      readFailed = false
      message = nil
      return true
    } catch {
      message = "Couldn’t remove the saved key from Keychain."
      return false
    }
  }
}
