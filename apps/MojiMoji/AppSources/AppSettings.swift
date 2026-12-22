import Carbon.HIToolbox
import Foundation
import Observation

enum DefaultSkinTone: String, CaseIterable, Identifiable {
  case yellow, light, mediumLight, medium, mediumDark, dark

  var id: Self { self }

  var modifier: Unicode.Scalar? {
    switch self {
    case .yellow: nil
    case .light: "\u{1F3FB}"
    case .mediumLight: "\u{1F3FC}"
    case .medium: "\u{1F3FD}"
    case .mediumDark: "\u{1F3FE}"
    case .dark: "\u{1F3FF}"
    }
  }

  var hand: String { "✋" + (modifier.map(String.init) ?? "") }

  var label: String {
    switch self {
    case .yellow: String(localized: "Yellow (default)")
    case .light: String(localized: "Light skin tone")
    case .mediumLight: String(localized: "Medium-light skin tone")
    case .medium: String(localized: "Medium skin tone")
    case .mediumDark: String(localized: "Medium-dark skin tone")
    case .dark: String(localized: "Dark skin tone")
    }
  }
}

@Observable
final class AppSettings {
  struct Shortcut: Codable, Equatable {
    let keyCode: UInt32
    let carbonModifiers: UInt32
    var displayKey: String = "Space"

    static let defaultOpen = Shortcut(
      keyCode: UInt32(kVK_Space), carbonModifiers: UInt32(cmdKey | controlKey)
    )

    var label: String {
      [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        .filter { carbonModifiers & UInt32($0.0) != 0 }.map(\.1).joined() + displayKey
    }
  }

  private let defaults: UserDefaults
  private let prefix: String
  var registrationError: String?
  var openShortcut: Shortcut {
    didSet {
      if let data = try? JSONEncoder().encode(openShortcut) {
        defaults.set(data, forKey: prefix + ".shortcut")
      }
    }
  }
  var defaultSkinTone: DefaultSkinTone {
    didSet { defaults.set(defaultSkinTone.rawValue, forKey: prefix + ".defaultSkinTone") }
  }
  var prefillSelectedText: Bool {
    didSet { defaults.set(prefillSelectedText, forKey: prefix + ".prefill") }
  }
  var lexicalSearchEnabled: Bool {
    didSet { defaults.set(lexicalSearchEnabled, forKey: prefix + ".lexicalSearchEnabled") }
  }
  var miniLMSearchEnabled: Bool {
    didSet { defaults.set(miniLMSearchEnabled, forKey: prefix + ".miniLMSearchEnabled") }
  }
  var multilingualSearchEnabled: Bool {
    didSet {
      defaults.set(multilingualSearchEnabled, forKey: prefix + ".multilingualSearchEnabled")
    }
  }
  private struct Online: Codable, Equatable {
    var enabled: Set<EmojiSearchProvider> = []
    var sharing: [String: String] = [:]
    var accountID: UUID?
    var model: String?
    var fastMode = false

    static func load(_ data: Data?) -> Self {
      guard let data, let saved = try? JSONDecoder().decode(Self.self, from: data),
        saved.enabled.isSubset(of: EmojiSearchProvider.online),
        saved.model == nil || (saved.accountID != nil && saved.model?.isEmpty == false)
      else { return Self() }
      for (source, identifier) in saved.sharing {
        guard let provider = EmojiSearchProvider(rawValue: source), saved.enabled.contains(provider)
        else { return Self() }
        if provider == .chatGPT {
          guard saved.accountID?.uuidString == identifier else { return Self() }
        } else {
          guard EmojiSearchConnection.isKeyFingerprint(identifier) else { return Self() }
        }
      }
      return saved
    }
  }

  private var online: Online {
    didSet {
      guard online != oldValue else { return }
      var changed = online.enabled.symmetricDifference(oldValue.enabled)
      for provider in EmojiSearchProvider.online
      where online.sharing[provider.rawValue] != oldValue.sharing[provider.rawValue] {
        changed.insert(provider)
      }
      if online.accountID != oldValue.accountID || online.model != oldValue.model {
        changed.insert(.chatGPT)
      }
      if online.fastMode != oldValue.fastMode { changed.formUnion(oldValue.enabled) }
      for provider in changed { invalidateOnlineSearch(provider) }
      if let data = try? JSONEncoder().encode(online) {
        defaults.set(data, forKey: prefix + ".onlineSearch")
      }
    }
  }

  @ObservationIgnored private var cancellations: [EmojiSearchProvider: () -> Void] = [:]

  func bindOnlineSearch(_ provider: EmojiSearchProvider, cancel: @escaping () -> Void) {
    invalidateOnlineSearch(provider)
    cancellations[provider] = cancel
  }

  private func invalidateOnlineSearch(_ provider: EmojiSearchProvider) {
    cancellations.removeValue(forKey: provider)?()
  }

  var onlineProviders: Set<EmojiSearchProvider> {
    get { online.enabled }
    set {
      guard newValue.isSubset(of: EmojiSearchProvider.online) else { return }
      var updated = online
      updated.enabled = newValue
      for provider in online.enabled.subtracting(newValue) {
        updated.sharing.removeValue(forKey: provider.rawValue)
      }
      online = updated
    }
  }

  var fastCloudSearch: Bool {
    get { online.fastMode }
    set { online.fastMode = newValue }
  }

  func sharesPrefill(with provider: EmojiSearchProvider) -> Bool {
    online.sharing[provider.rawValue] != nil
  }

  func grantPrefill(to connection: EmojiSearchConnection) {
    guard online.enabled.contains(connection.provider),
      connection.provider != .chatGPT || online.accountID?.uuidString == connection.identifier
    else { return }
    online.sharing[connection.provider.rawValue] = connection.identifier
  }

  func revokePrefill(for provider: EmojiSearchProvider) {
    online.sharing.removeValue(forKey: provider.rawValue)
  }

  @discardableResult
  func verifyPrefill(for provider: EmojiSearchProvider, connection: EmojiSearchConnection?) -> Bool
  {
    guard let grant = online.sharing[provider.rawValue] else { return false }
    guard connection?.provider == provider, connection?.identifier == grant else {
      revokePrefill(for: provider)
      return false
    }
    return true
  }

  var chatGPTAccountID: UUID? { online.accountID }

  var chatGPTModel: String? {
    get { online.model }
    set {
      guard newValue != online.model else { return }
      var updated = online
      updated.model = newValue
      updated.sharing.removeValue(forKey: EmojiSearchProvider.chatGPT.rawValue)
      online = updated
    }
  }

  func selectChatGPTAccount(_ id: UUID?) {
    guard id != online.accountID else { return }
    var updated = online
    updated.accountID = id
    updated.model = nil
    updated.sharing.removeValue(forKey: EmojiSearchProvider.chatGPT.rawValue)
    online = updated
  }

  func credentialsWillChange(for provider: EmojiSearchProvider) {
    invalidateOnlineSearch(provider)
    revokePrefill(for: provider)
  }

  var unconfirmedChatGPTSignOut: Bool {
    didSet {
      defaults.set(unconfirmedChatGPTSignOut, forKey: prefix + ".unconfirmedChatGPTSignOut")
    }
  }

  var confirmedPlanUsage: Bool {
    get { defaults.bool(forKey: prefix + ".confirmedPlanUsage") }
    set { defaults.set(newValue, forKey: prefix + ".confirmedPlanUsage") }
  }

  var groupSearchResultsByProvider: Bool {
    didSet {
      defaults.set(groupSearchResultsByProvider, forKey: prefix + ".groupSearchResultsByProvider")
    }
  }

  var enabledSearchProviders: Set<EmojiSearchProvider> {
    var providers: Set<EmojiSearchProvider> = []
    if lexicalSearchEnabled { providers.insert(.lexical) }
    if miniLMSearchEnabled { providers.insert(.miniLM) }
    if multilingualSearchEnabled { providers.insert(.multilingual) }
    providers.formUnion(onlineProviders)
    return providers
  }

  func searchProviders(prefilled: Bool) -> Set<EmojiSearchProvider> {
    guard prefilled else { return enabledSearchProviders }
    return enabledSearchProviders.filter { !$0.isOnline || sharesPrefill(with: $0) }
  }

  let searchCredentialService: String
  let chatGPT: ChatGPTPlan

  init(
    defaults: UserDefaults = .standard, prefix: String = AppIdentity.bundleID + ".settings",
    credentialService: String? = nil, credentialDirectory: URL? = nil, chatGPT: ChatGPTPlan? = nil
  ) {
    self.defaults = defaults
    self.prefix = prefix
    unconfirmedChatGPTSignOut = defaults.bool(forKey: prefix + ".unconfirmedChatGPTSignOut")
    let service = credentialService ?? prefix + ".search"
    self.searchCredentialService = service
    self.chatGPT =
      chatGPT
      ?? ChatGPTPlan(
        accounts: ChatGPTAccounts(
          storage: .keychain(
            service: service,
            directory: credentialDirectory
              ?? URL.applicationSupportDirectory.appending(path: service))))
    online = Online.load(defaults.data(forKey: prefix + ".onlineSearch"))
    openShortcut =
      defaults.data(forKey: prefix + ".shortcut")
      .flatMap {
        try? JSONDecoder().decode(Shortcut.self, from: $0)
      } ?? .defaultOpen
    defaultSkinTone =
      defaults.string(forKey: prefix + ".defaultSkinTone")
      .flatMap(DefaultSkinTone.init(rawValue:)) ?? .yellow
    prefillSelectedText = defaults.object(forKey: prefix + ".prefill") as? Bool ?? true
    lexicalSearchEnabled =
      defaults.object(forKey: prefix + ".lexicalSearchEnabled") as? Bool ?? true
    miniLMSearchEnabled =
      defaults.object(forKey: prefix + ".miniLMSearchEnabled") as? Bool ?? true
    multilingualSearchEnabled =
      defaults.object(forKey: prefix + ".multilingualSearchEnabled") as? Bool ?? true
    groupSearchResultsByProvider =
      defaults.object(forKey: prefix + ".groupSearchResultsByProvider") as? Bool ?? false
  }
}
