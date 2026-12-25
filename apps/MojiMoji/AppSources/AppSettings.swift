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

    var keycaps: [String] {
      Self.modifiers.filter { carbonModifiers & UInt32($0.1) != 0 }.map(\.2) + [displayKey]
    }

    var label: String { keycaps.joined() }
  }

  private let defaults: UserDefaults
  private let prefix: String
  private(set) var isReplayingOnboarding = false
  var onboarding: OnboardingProgress {
    didSet {
      guard !isReplayingOnboarding, onboarding != oldValue,
        let data = try? JSONEncoder().encode(onboarding)
      else { return }
      defaults.set(data, forKey: prefix + ".onboarding.v1")
    }
  }

  func beginOnboardingReplay() {
    guard onboarding.isFinished else { return }
    isReplayingOnboarding = true
    onboarding = OnboardingProgress()
  }

  func endOnboardingReplay() {
    guard isReplayingOnboarding else { return }
    onboarding.finish()
    isReplayingOnboarding = false
  }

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
  let multilingualModel: EmojiMultilingualModelStore?
  private var prefersMultilingualSearch: Bool {
    didSet {
      defaults.set(prefersMultilingualSearch, forKey: prefix + ".multilingualSearchEnabled")
    }
  }

  var multilingualSearchEnabled: Bool {
    get { multilingualModel?.state == .ready && prefersMultilingualSearch }
    set {
      guard multilingualModel?.state == .ready else { return }
      prefersMultilingualSearch = newValue
    }
  }

  var awaitsMultilingualValidation: Bool {
    guard prefersMultilingualSearch, let multilingualModel else { return false }
    return multilingualModel.state == .checking
      || (multilingualModel.state == .notInstalled && !multilingualModel.confirmedAbsent)
  }

  func downloadMultilingualModel() {
    multilingualModel?.startDownload { [weak self] in self?.multilingualSearchEnabled = true }
  }

  private struct APIChoice: Codable, Equatable {
    let keyID: String
    let modelID: String
    let name: String
    let lowEffort: Bool
    var speed: SearchResponseSpeed
    var unavailable: Bool

    init(
      keyID: String, model: CloudSearchModel, speed: SearchResponseSpeed = .standard,
      unavailable: Bool = false
    ) {
      self.keyID = keyID
      self.modelID = model.id
      self.name = model.name
      self.lowEffort = model.supportsLowEffort
      self.speed = speed
      self.unavailable = unavailable
    }

    var model: CloudSearchModel {
      CloudSearchModel(apiID: modelID, name: name, lowEffort: lowEffort)
    }
  }

  private struct Online: Codable, Equatable {
    var enabled: Set<EmojiSearchProvider> = []
    var disabledByUser: Bool?
    var sharing: [String: String] = [:]
    var accountID: UUID?
    var model: String?
    var apiChoices: [String: APIChoice]?
    var chatGPTSpeed: SearchResponseSpeed?

    static func load(_ data: Data?) -> Self {
      guard let data, var saved = try? JSONDecoder().decode(Self.self, from: data),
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
      if saved.accountID == nil { saved.enabled.remove(.chatGPT) }
      if !saved.enabled.contains(.chatGPT) || saved.model == nil { saved.chatGPTSpeed = nil }
      for provider in EmojiSearchProvider.online where provider.usesAPIKey {
        let key = provider.rawValue
        guard let choice = saved.apiChoices?[key] else { continue }
        guard EmojiSearchConnection.isKeyFingerprint(choice.keyID),
          EmojiAPIKeySearchProvider.API(provider: provider)?.accepts(choice.model.id) == true
        else {
          saved.apiChoices?[key] = nil
          continue
        }
        if choice.unavailable || !saved.enabled.contains(provider)
          || !choice.model.speeds.contains(choice.speed)
        {
          saved.apiChoices?[key]?.speed = .standard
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
      where online.sharing[provider.rawValue] != oldValue.sharing[provider.rawValue]
        || online.apiChoices?[provider.rawValue] != oldValue.apiChoices?[provider.rawValue]
      {
        changed.insert(provider)
      }
      if online.accountID != oldValue.accountID || online.model != oldValue.model {
        changed.insert(.chatGPT)
      }
      if online.chatGPTSpeed != oldValue.chatGPTSpeed { changed.insert(.chatGPT) }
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

  var onlineProviders: Set<EmojiSearchProvider> { online.enabled }

  func enable(_ connection: EmojiSearchConnection) {
    guard connection.provider != .chatGPT || online.accountID?.uuidString == connection.identifier
    else { return }
    var updated = online
    updated.disabledByUser = nil
    updated.enabled.insert(connection.provider)
    if updated.apiChoices?[connection.provider.rawValue]?.keyID != connection.identifier {
      updated.apiChoices?[connection.provider.rawValue] = nil
    }
    updated.sharing[connection.provider.rawValue] = connection.identifier
    online = updated
  }

  func disable(_ provider: EmojiSearchProvider, userInitiated: Bool = true) {
    guard online.enabled.contains(provider) else { return }
    var updated = online
    updated.enabled.remove(provider)
    updated.apiChoices?[provider.rawValue]?.speed = .standard
    if provider == .chatGPT { updated.chatGPTSpeed = nil }
    updated.sharing.removeValue(forKey: provider.rawValue)
    updated.disabledByUser = updated.enabled.isEmpty && userInitiated ? true : nil
    online = updated
  }

  func keepSearchLocal() {
    guard onlineProviders.isEmpty else { return }
    online.disabledByUser = true
  }

  var canRecommendCloud: Bool {
    onlineProviders.isEmpty && online.disabledByUser != true
  }

  var canRecommendMultilingual: Bool {
    multilingualModel?.confirmedAbsent == true && multilingualModel?.state == .notInstalled
  }

  private func apiChoice(for connection: EmojiSearchConnection) -> APIChoice? {
    guard let choice = online.apiChoices?[connection.provider.rawValue],
      choice.keyID == connection.identifier
    else { return nil }
    return choice
  }

  func apiModel(for connection: EmojiSearchConnection) -> CloudSearchModel? {
    if let choice = apiChoice(for: connection) {
      return choice.unavailable ? nil : choice.model
    }
    return EmojiAPIKeySearchProvider.API(provider: connection.provider)?.defaultModel
  }

  func reconcileAPIModels(_ models: [CloudSearchModel], for connection: EmojiSearchConnection) {
    let key = connection.provider.rawValue
    guard online.sharing[key] == nil || online.sharing[key] == connection.identifier,
      let current = apiChoice(for: connection)?.model ?? apiModel(for: connection)
    else { return }
    if let listed = models.first(where: { $0.id == current.id }) {
      if apiModel(for: connection) == nil || listed.name != current.name
        || listed.supportsLowEffort != current.supportsLowEffort
      {
        selectAPIModel(listed, for: connection)
      }
    } else {
      var choices = online.apiChoices ?? [:]
      choices[key] = APIChoice(keyID: connection.identifier, model: current, unavailable: true)
      online.apiChoices = choices
    }
  }

  func apiSpeed(for connection: EmojiSearchConnection) -> SearchResponseSpeed {
    apiChoice(for: connection)?.speed ?? .standard
  }

  func selectAPIModel(_ model: CloudSearchModel, for connection: EmojiSearchConnection) {
    let key = connection.provider.rawValue
    guard let api = EmojiAPIKeySearchProvider.API(provider: connection.provider),
      api.accepts(model.id),
      online.sharing[key] == nil || online.sharing[key] == connection.identifier
    else { return }
    let previous = apiChoice(for: connection)
    var choice = APIChoice(keyID: connection.identifier, model: model)
    if let previous, previous.modelID == model.id, choice.model.speeds.contains(previous.speed) {
      choice.speed = previous.speed
    }
    var choices = online.apiChoices ?? [:]
    choices[key] = choice
    online.apiChoices = choices
  }

  func setAPISpeed(_ speed: SearchResponseSpeed, for connection: EmojiSearchConnection) {
    let key = connection.provider.rawValue
    guard online.enabled.contains(connection.provider),
      online.sharing[key] == nil || online.sharing[key] == connection.identifier,
      let model = apiModel(for: connection), model.speeds.contains(speed)
    else { return }
    var choices = online.apiChoices ?? [:]
    choices[key] = APIChoice(keyID: connection.identifier, model: model, speed: speed)
    online.apiChoices = choices
  }

  var chatGPTSpeed: SearchResponseSpeed { online.chatGPTSpeed ?? .standard }

  func setChatGPTSpeed(_ speed: SearchResponseSpeed, for model: CloudSearchModel) {
    guard online.enabled.contains(.chatGPT), online.model == nil || online.model == model.id,
      model.speeds.contains(speed)
    else { return }
    var updated = online
    if speed != .standard { updated.model = model.id }
    updated.chatGPTSpeed = speed == .standard ? nil : speed
    online = updated
  }

  func sharesPrefill(with provider: EmojiSearchProvider) -> Bool {
    online.sharing[provider.rawValue] != nil
  }

  @discardableResult
  func verifyPrefill(for provider: EmojiSearchProvider, connection: EmojiSearchConnection?) -> Bool
  {
    if let choice = online.apiChoices?[provider.rawValue],
      connection?.provider != provider || choice.keyID != connection?.identifier
    {
      online.apiChoices?[provider.rawValue] = nil
    }
    guard let grant = online.sharing[provider.rawValue] else { return false }
    guard connection?.provider == provider, connection?.identifier == grant else {
      online.sharing.removeValue(forKey: provider.rawValue)
      return false
    }
    return true
  }

  var chatGPTAccountID: UUID? { online.accountID }

  var chatGPTModel: String? {
    get { online.model }
    set {
      guard online.model != newValue else { return }
      var updated = online
      updated.model = newValue
      updated.chatGPTSpeed = nil
      online = updated
    }
  }

  func selectChatGPTAccount(_ id: UUID?) {
    guard id != online.accountID else { return }
    pickerHints.clearRepairs(for: .chatGPT)
    var updated = online
    if id == nil { updated.enabled.remove(.chatGPT) }
    updated.accountID = id
    updated.model = nil
    updated.chatGPTSpeed = nil
    updated.sharing.removeValue(forKey: EmojiSearchProvider.chatGPT.rawValue)
    online = updated
  }

  func credentialsWillChange(for provider: EmojiSearchProvider) {
    pickerHints.clearRepairs(for: provider)
    invalidateOnlineSearch(provider)
    online.apiChoices?[provider.rawValue] = nil
    if provider == .chatGPT { online.chatGPTSpeed = nil }
    online.sharing.removeValue(forKey: provider.rawValue)
  }

  var unconfirmedChatGPTSignOut: Bool {
    didSet {
      defaults.set(unconfirmedChatGPTSignOut, forKey: prefix + ".unconfirmedChatGPTSignOut")
    }
  }

  var confirmedPlanUsage: Bool {
    get {
      guard let id = chatGPTAccountID else { return false }
      return defaults.bool(forKey: prefix + ".confirmedPlanUsage." + id.uuidString)
    }
    set {
      guard let id = chatGPTAccountID else { return }
      defaults.set(newValue, forKey: prefix + ".confirmedPlanUsage." + id.uuidString)
    }
  }

  var enabledSearchProviders: Set<EmojiSearchProvider> {
    var providers: Set<EmojiSearchProvider> = [.lexical, .miniLM]
    if multilingualSearchEnabled { providers.insert(.multilingual) }
    providers.formUnion(onlineProviders)
    return providers
  }

  func searchProviders(prefilled: Bool) -> Set<EmojiSearchProvider> {
    var providers = enabledSearchProviders
    if awaitsMultilingualValidation { providers.insert(.multilingual) }
    guard prefilled else { return providers }
    return providers.filter { !$0.isOnline || sharesPrefill(with: $0) }
  }

  let searchCredentialService: String
  let chatGPT: ChatGPTPlan
  let pickerHints: PickerHintHistory

  init(
    defaults: UserDefaults = .standard, prefix: String = AppIdentity.bundleID + ".settings",
    credentialService: String? = nil, credentialDirectory: URL? = nil, chatGPT: ChatGPTPlan? = nil,
    multilingualModel: EmojiMultilingualModelStore? = nil
  ) {
    self.defaults = defaults
    self.prefix = prefix
    pickerHints = PickerHintHistory(defaults: defaults, key: prefix + ".pickerHints")
    onboarding = .load(defaults.data(forKey: prefix + ".onboarding.v1"))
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
    self.multilingualModel = multilingualModel
    prefersMultilingualSearch =
      defaults.object(forKey: prefix + ".multilingualSearchEnabled") as? Bool ?? true
  }
}
