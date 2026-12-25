import Carbon.HIToolbox
import Foundation
import Testing

@testable import MojiMoji

struct AppSettingsTests {
  @Test func settingsCredentialsAndLibraryUseTheAppIdentity() throws {
    let identifier = "com.dimasike.mojimoji"
    #expect(Bundle.main.bundleIdentifier == identifier)
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults)
      settings.prefillSelectedText = false
      #expect(defaults.object(forKey: identifier + ".settings.prefill") as? Bool == false)
      #expect(settings.searchCredentialService == identifier + ".settings.search")
    }
    let directory = EmojiLibraryStorage.defaultDirectory(storageKey: "test")
    let library = directory.deletingLastPathComponent()
    #expect(library.lastPathComponent == "Library")
    #expect(library.deletingLastPathComponent().lastPathComponent == identifier)
  }

  @Test func recordingPreservesCloseAndQuitWithoutBlockingOtherShortcuts() {
    func command(_ key: Int, _ displayKey: String, with extra: Int = 0) -> AppSettings.Shortcut {
      .init(keyCode: UInt32(key), carbonModifiers: UInt32(cmdKey | extra), displayKey: displayKey)
    }
    #expect(command(kVK_ANSI_W, "W").isCloseOrQuitCommand)
    #expect(command(kVK_ANSI_Q, "Q").isCloseOrQuitCommand)
    #expect(!command(kVK_ANSI_W, "W", with: optionKey).isCloseOrQuitCommand)
    #expect(!command(kVK_ANSI_Q, "Q", with: controlKey).isCloseOrQuitCommand)
    #expect(!command(kVK_ANSI_U, "U").isCloseOrQuitCommand)
    #expect(!AppSettings.Shortcut.defaultOpen.isCloseOrQuitCommand)
  }

  @Test func shortcutConflictRollsBackOnlyToAnAvailablePreviousBinding() {
    let candidate = AppSettings.Shortcut(keyCode: 0, carbonModifiers: 1, displayKey: "A")
    let previous = AppSettings.Shortcut.defaultOpen
    var attempts: [AppSettings.Shortcut] = []
    let conflict = SystemShortcutMonitor.bind(candidate, restoring: previous) { key in
      attempts.append(key)
      return key == previous
    }
    #expect(conflict.registered == previous)
    #expect(conflict.error != nil)
    #expect(attempts == [candidate, previous])
    let unavailable = SystemShortcutMonitor.bind(candidate, restoring: previous) { _ in false }
    #expect(unavailable.registered == nil)
    #expect(unavailable.error != nil)
    let accepted = SystemShortcutMonitor.bind(candidate, restoring: previous) { _ in true }
    #expect(accepted.registered == candidate)
    #expect(accepted.error == nil)
  }

  @Test func onlyBundledSourcesDefaultOn() throws {
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      #expect(!settings.multilingualSearchEnabled)
      #expect(settings.onlineProviders.isEmpty)
      #expect(settings.canRecommendCloud)
      #expect(!settings.canRecommendMultilingual)
      #expect(
        settings.searchProviders(prefilled: true).isDisjoint(with: EmojiSearchProvider.online))
      #expect(settings.enabledSearchProviders == [.lexical, .miniLM])
      #expect(settings.searchCredentialService == "settings.search")
      #expect(defaults.dictionaryRepresentation().keys.allSatisfy { !$0.hasPrefix("settings.") })
    }
  }

  @Test func olderDisabledPreferencesCannotTurnOffBundledSearch() throws {
    try withDefaults { defaults in
      defaults.set(false, forKey: "settings.lexicalSearchEnabled")
      defaults.set(false, forKey: "settings.miniLMSearchEnabled")
      defaults.set(false, forKey: "settings.multilingualSearchEnabled")
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      #expect(settings.enabledSearchProviders == [.lexical, .miniLM])
      #expect(settings.searchProviders(prefilled: true) == [.lexical, .miniLM])
      #expect(settings.canRecommendCloud)
      #expect(!settings.canRecommendMultilingual)
    }
  }

  @Test(arguments: EmojiSearchProvider.online)
  func turningOffCloudSearchSuppressesSetupAcrossLaunches(provider: EmojiSearchProvider) throws {
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      #expect(settings.canRecommendCloud)
      settings.configureTestConnections([provider])
      #expect(!settings.canRecommendCloud)
      settings.disable(provider)
      #expect(!settings.canRecommendCloud)
      let restored = AppSettings(defaults: defaults, prefix: "settings")
      #expect(restored.onlineProviders.isEmpty)
      #expect(!restored.canRecommendCloud)
      #expect(!restored.canRecommendMultilingual)
    }
  }

  @Test(arguments: EmojiSearchProvider.online)
  func enablingAConnectionIncludesSelectedTextForThatIdentity(provider: EmojiSearchProvider) throws
  {
    try withDefaults { defaults in
      let initial = AppSettings(defaults: defaults, prefix: "settings")
      let id = UUID()
      let connection = try #require(
        provider == .chatGPT
          ? EmojiSearchConnection(chatGPTAccount: id)
          : EmojiSearchConnection(apiKey: "fixture-key", provider: provider))
      if provider == .chatGPT { initial.selectChatGPTAccount(id) }
      #expect(!initial.sharesPrefill(with: provider))
      initial.enable(connection)
      let restored = AppSettings(defaults: defaults, prefix: "settings")
      #expect(restored.verifyPrefill(for: provider, connection: connection))
      #expect(restored.searchProviders(prefilled: true) == [.lexical, .miniLM, provider])
      #expect(
        restored.searchProviders(prefilled: false) == restored.searchProviders(prefilled: true))
      let saved = try #require(defaults.data(forKey: "settings.onlineSearch"))
      #expect(!String(decoding: saved, as: UTF8.self).contains("fixture-key"))
      let other = try #require(EmojiSearchProvider.online.first { $0 != provider })
      restored.credentialsWillChange(for: other)
      #expect(restored.sharesPrefill(with: provider))
      restored.credentialsWillChange(for: provider)
      #expect(!restored.sharesPrefill(with: provider))
      restored.enable(connection)
      #expect(restored.sharesPrefill(with: provider))
      restored.disable(provider)
      #expect(!restored.sharesPrefill(with: provider))
      #expect(restored.onlineProviders.isEmpty)
      restored.enable(connection)
      #expect(restored.verifyPrefill(for: provider, connection: connection))
    }
  }

  @Test func existingSearchPermissionsSurviveUntilTheUserEnablesTheConnectionAgain() throws {
    try withDefaults { defaults in
      let id = UUID()
      let approved = try #require(EmojiSearchConnection(apiKey: "saved-key", provider: .openAI))
      let data = try JSONSerialization.data(withJSONObject: [
        "enabled": ["chatGPT", "luna", "anthropic"], "accountID": id.uuidString,
        "sharing": ["luna": approved.identifier]
      ])
      defaults.set(data, forKey: "settings.onlineSearch")
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      #expect(settings.onlineProviders == Set(EmojiSearchProvider.online))
      #expect(settings.searchProviders(prefilled: true) == [.lexical, .miniLM, .openAI])
      #expect(settings.verifyPrefill(for: .openAI, connection: approved))
      let saved = try #require(EmojiSearchConnection(apiKey: "saved-key", provider: .anthropic))
      #expect(!settings.verifyPrefill(for: .anthropic, connection: saved))
      settings.chatGPTModel = "fixture-model"
      let restored = AppSettings(defaults: defaults, prefix: "settings")
      #expect(restored.searchProviders(prefilled: true) == [.lexical, .miniLM, .openAI])
      restored.disable(.anthropic)
      restored.enable(saved)
      #expect(restored.searchProviders(prefilled: true) == [.lexical, .miniLM, .openAI, .anthropic])
      restored.enable(EmojiSearchConnection(chatGPTAccount: id))
      #expect(restored.searchProviders(prefilled: true) == restored.enabledSearchProviders)
    }
  }

  @Test func chatGPTModelChangesInvalidateResultsButKeepTheAccountBinding() throws {
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      let id = UUID()
      settings.selectChatGPTAccount(id)
      let original = EmojiSearchConnection(chatGPTAccount: id)
      settings.enable(original)
      var cancelled = false
      settings.bindOnlineSearch(.chatGPT) { cancelled = true }
      settings.chatGPTModel = "another-model"
      #expect(cancelled)
      let restored = AppSettings(defaults: defaults, prefix: "settings")
      #expect(restored.chatGPTModel == "another-model")
      #expect(restored.verifyPrefill(for: .chatGPT, connection: original))
      restored.selectChatGPTAccount(UUID())
      #expect(restored.chatGPTModel == nil)
      restored.enable(original)
      #expect(!restored.sharesPrefill(with: .chatGPT))
    }
  }

  @Test func previousSingleSourceCannotEnableCloudSearch() throws {
    try withDefaults { defaults in
      let id = UUID()
      let data = try JSONSerialization.data(withJSONObject: [
        "accountID": id.uuidString, "model": "chosen-model", "provider": "chatGPT",
        "sharePrefilled": true
      ])
      defaults.set(data, forKey: "settings.onlineSearch")
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      #expect(settings.onlineProviders.isEmpty)
      #expect(settings.chatGPTAccountID == nil)
      #expect(settings.chatGPTModel == nil)
      #expect(!settings.sharesPrefill(with: .chatGPT))
    }
  }

  @Test func firstUseAndUnconfirmedSignOutNoticesHaveIndependentLifetimes() throws {
    try withDefaults { defaults in
      let initial = AppSettings(defaults: defaults, prefix: "settings")
      #expect(!initial.confirmedPlanUsage)
      #expect(!initial.unconfirmedChatGPTSignOut)
      let first = UUID()
      initial.selectChatGPTAccount(first)
      initial.confirmedPlanUsage = true
      initial.unconfirmedChatGPTSignOut = true
      let reopened = AppSettings(defaults: defaults, prefix: "settings")
      #expect(reopened.confirmedPlanUsage)
      #expect(reopened.unconfirmedChatGPTSignOut)
      reopened.selectChatGPTAccount(UUID())
      #expect(!reopened.confirmedPlanUsage)
      reopened.selectChatGPTAccount(first)
      reopened.unconfirmedChatGPTSignOut = false
      let dismissed = AppSettings(defaults: defaults, prefix: "settings")
      #expect(!dismissed.unconfirmedChatGPTSignOut)
      #expect(dismissed.confirmedPlanUsage)
      #expect(dismissed.onlineProviders.isEmpty)
    }
  }

  @Test func corruptedSettingsNeverOptInOrSelectAnEncoderAsAnOnlineProvider() throws {
    try withDefaults { defaults in
      for raw in [
        "broken", #"{"provider":"other","sharePrefilled":true}"#,
        #"{"provider":"miniLM","sharePrefilled":true}"#,
        #"{"enabled":["lexical"],"sharing":{}}"#,
        #"{"enabled":["luna"],"sharing":["luna"]}"#,
        #"{"enabled":["chatGPT"],"sharing":["chatGPT"]}"#,
        #"{"enabled":["luna"],"sharing":{"luna":"unverified"}}"#,
        #"{"enabled":["luna"],"sharing":{"anthropic":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="}}"#,
        #"{"enabled":["chatGPT"],"sharing":{"chatGPT":"11111111-1111-1111-1111-111111111111"},"accountID":"22222222-2222-2222-2222-222222222222"}"#
      ] {
        defaults.set(Data(raw.utf8), forKey: "settings.onlineSearch")
        let settings = AppSettings(defaults: defaults, prefix: "settings")
        #expect(settings.onlineProviders.isEmpty)
        #expect(
          settings.searchProviders(prefilled: true).isDisjoint(with: EmojiSearchProvider.online))
      }
    }
  }

  @Test func incompleteChatGPTSetupDoesNotEnableSearchOrLoseOtherProviders() throws {
    try withDefaults { defaults in
      defaults.set(
        Data(#"{"enabled":["chatGPT","luna"],"sharing":{}}"#.utf8),
        forKey: "settings.onlineSearch")
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      #expect(settings.onlineProviders == [.openAI])
      let connection = EmojiSearchConnection(chatGPTAccount: UUID())
      settings.enable(connection)
      #expect(settings.onlineProviders == [.openAI])
      settings.selectChatGPTAccount(UUID())
      settings.enable(connection)
      #expect(settings.onlineProviders == [.openAI])
      settings.disable(.openAI, userInitiated: false)
      #expect(settings.canRecommendCloud)
    }
  }

  @Test func optionalLocalAndCloudSourcesPersistTogether() async throws {
    let fixture = EmojiMultilingualModelStoreTests.Fixture()
    defer { fixture.clean() }
    let model = try await fixture.verifiedStore()
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults, prefix: "settings", multilingualModel: model)
      settings.multilingualSearchEnabled = true
      settings.configureTestConnections([.openAI])
      let restored = AppSettings(defaults: defaults, prefix: "settings", multilingualModel: model)
      #expect(restored.multilingualSearchEnabled)
      #expect(restored.onlineProviders == [.openAI])
      #expect(restored.enabledSearchProviders == [.lexical, .miniLM, .multilingual, .openAI])
    }
  }

  @Test(arguments: ["fastMode", "earlyStarts"])
  func obsoleteTimingPreferencesDoNotAffectConnectionsOrSpeeds(_ field: String) throws {
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      let providers = Set(EmojiSearchProvider.online)
      settings.configureTestConnections(providers)
      let model = CloudSearchModel(id: "first", name: "First", serviceTiers: ["fast"])
      settings.setChatGPTSpeed(.fast, for: model)
      let data = try #require(defaults.data(forKey: "settings.onlineSearch"))
      var saved = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
      if field == "fastMode" {
        saved[field] = true
      } else {
        saved[field] = providers.map(\.rawValue)
      }
      defaults.set(
        try JSONSerialization.data(withJSONObject: saved), forKey: "settings.onlineSearch")

      let restored = AppSettings(defaults: defaults, prefix: "settings")
      #expect(restored.onlineProviders == providers)
      #expect(restored.chatGPTAccountID == settings.chatGPTAccountID)
      #expect(restored.chatGPTModel == model.id)
      #expect(restored.chatGPTSpeed == .fast)
      let key = try #require(EmojiSearchConnection(apiKey: "fixture-key", provider: .openAI))
      #expect(restored.apiSpeed(for: key) == .standard)
      let sources = EmojiSearchServices().models(settings: restored, prefilled: true)
        .filter { $0.provider.isOnline }
      #expect(Set(sources.map(\.provider)) == providers)
      #expect(sources.allSatisfy { $0.model.delay(hasLocalResults: true) == .milliseconds(300) })
      restored.setChatGPTSpeed(.standard, for: model)
      let updated = try #require(defaults.data(forKey: "settings.onlineSearch"))
      let stored = try #require(JSONSerialization.jsonObject(with: updated) as? [String: Any])
      #expect(stored[field] == nil)
    }
  }

  @Test(arguments: ["claude-fable-5-2", "claude-mythos-5-2", "claude-opus-5-5"])
  func savedAnthropicFastRestoresAtStandardWithoutLosingTheModelOrGrant(modelID: String) throws {
    try withDefaults { defaults in
      let key = try #require(EmojiSearchConnection(apiKey: "fixture", provider: .anthropic))
      let choice: [String: Any] = [
        "keyID": key.identifier, "modelID": modelID, "name": modelID,
        "lowEffort": true, "speed": "fast", "unavailable": false
      ]
      let saved: [String: Any] = [
        "enabled": ["anthropic"], "sharing": ["anthropic": key.identifier],
        "apiChoices": ["anthropic": choice]
      ]
      defaults.set(
        try JSONSerialization.data(withJSONObject: saved), forKey: "settings.onlineSearch")
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      let model = try #require(settings.apiModel(for: key))
      #expect(model.id == modelID)
      #expect(model.supportsLowEffort)
      #expect(model.speeds == [.standard])
      #expect(settings.apiSpeed(for: key) == .standard)
      #expect(settings.verifyPrefill(for: .anthropic, connection: key))
      settings.setAPISpeed(.fast, for: key)
      #expect(settings.apiSpeed(for: key) == .standard)
    }
  }

  @Test func responseSpeedChangesCancelOnlyTheirOwnSearch() throws {
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      settings.configureTestConnections(Set(EmojiSearchProvider.online))
      var cancelled: [EmojiSearchProvider] = []
      for provider in EmojiSearchProvider.online {
        settings.bindOnlineSearch(provider) { cancelled.append(provider) }
      }
      let key = try #require(EmojiSearchConnection(apiKey: "fixture-key", provider: .openAI))
      settings.setAPISpeed(.fast, for: key)
      #expect(cancelled == [.openAI])
      let model = CloudSearchModel(id: "first", name: "First", serviceTiers: ["priority"])
      settings.setChatGPTSpeed(.ultrafast, for: model)
      #expect(settings.chatGPTSpeed == .standard)
      #expect(cancelled == [.openAI])
      settings.setChatGPTSpeed(.fast, for: model)
      #expect(cancelled == [.openAI, .chatGPT])
      #expect(settings.chatGPTModel == model.id)
      #expect(settings.sharesPrefill(with: .chatGPT))
    }
  }

  @Test func fasterProcessingStaysWithTheApprovedAccountModelAndKey() throws {
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      settings.configureTestConnections(Set(EmojiSearchProvider.online))
      let key = try #require(EmojiSearchConnection(apiKey: "fixture-key", provider: .openAI))
      let other = try #require(EmojiSearchConnection(apiKey: "second-key", provider: .openAI))
      let model = CloudSearchModel(id: "first", name: "First", serviceTiers: ["ultrafast"])
      settings.setAPISpeed(.fast, for: key)
      settings.setChatGPTSpeed(.ultrafast, for: model)
      let restored = AppSettings(defaults: defaults, prefix: "settings")
      #expect(restored.apiSpeed(for: key) == .fast)
      #expect(restored.apiSpeed(for: other) == .standard)
      #expect(restored.chatGPTSpeed == .ultrafast)
      #expect(restored.chatGPTModel == model.id)
      restored.chatGPTModel = "second"
      #expect(restored.chatGPTSpeed == .standard)
      restored.setChatGPTSpeed(.ultrafast, for: model)
      #expect(restored.chatGPTSpeed == .standard)
      restored.chatGPTModel = model.id
      restored.setChatGPTSpeed(.ultrafast, for: model)
      restored.selectChatGPTAccount(UUID())
      #expect(restored.chatGPTSpeed == .standard)
      #expect(restored.apiSpeed(for: key) == .fast)
      restored.enable(other)
      #expect(restored.apiSpeed(for: key) == .standard)
      #expect(restored.apiSpeed(for: other) == .standard)
      restored.setAPISpeed(.fast, for: key)
      #expect(restored.apiSpeed(for: key) == .standard)
      restored.setAPISpeed(.fast, for: other)
      restored.setAPISpeed(.standard, for: key)
      #expect(restored.apiSpeed(for: other) == .fast)
      restored.disable(.openAI)
      restored.enable(other)
      #expect(restored.apiSpeed(for: other) == .standard)
      let saved = try #require(defaults.data(forKey: "settings.onlineSearch"))
      #expect(!String(decoding: saved, as: UTF8.self).contains("second-key"))
    }
  }

  @Test func allLocalAndCloudCombinationsAreIndependent() async throws {
    let fixture = EmojiMultilingualModelStoreTests.Fixture()
    defer { fixture.clean() }
    let model = try await fixture.verifiedStore()
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults, prefix: "settings", multilingualModel: model)
      let providers = [EmojiSearchProvider.multilingual] + EmojiSearchProvider.online
      for mask in 0..<(1 << providers.count) {
        let expected = Set(
          providers.enumerated()
            .compactMap { position, provider in
              mask & (1 << position) == 0 ? nil : provider
            }
        )
        .union([.lexical, .miniLM])
        settings.multilingualSearchEnabled = expected.contains(.multilingual)
        settings.configureTestConnections(expected.intersection(EmojiSearchProvider.online))
        #expect(settings.enabledSearchProviders == expected)
        #expect(settings.searchProviders(prefilled: true) == expected)
        #expect(
          AppSettings(defaults: defaults, prefix: "settings", multilingualModel: model)
            .enabledSearchProviders == expected)
      }
    }
  }

  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let suite = "MojiMoji.SearchSettingsTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(defaults)
  }

  @Test func persistsShortcutAndPrefill() throws {
    let suite = "MojiMoji.SettingsTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    #expect(settings.prefillSelectedText)
    let shortcut = AppSettings.Shortcut(keyCode: 14, carbonModifiers: 768, displayKey: "E")
    settings.openShortcut = shortcut
    settings.prefillSelectedText = false
    let restored = AppSettings(defaults: defaults, prefix: "settings")
    #expect(restored.openShortcut == shortcut)
    #expect(!restored.prefillSelectedText)
  }

  @Test func corruptShortcutUsesDefaultWithoutChangingHistory() throws {
    let suite = "MojiMoji.SettingsTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(Data([1, 2, 3]), forKey: "settings.shortcut")
    defaults.set("kept", forKey: "other.history")
    let settings = AppSettings(defaults: defaults, prefix: "settings")
    #expect(settings.openShortcut == .defaultOpen)
    #expect(defaults.string(forKey: "other.history") == "kept")
  }
}

extension AppSettings {
  func configureTestConnections(_ providers: Set<EmojiSearchProvider>) {
    for provider in onlineProviders.subtracting(providers) { disable(provider) }
    for provider in providers {
      if provider == .chatGPT {
        let id = chatGPTAccountID ?? UUID()
        selectChatGPTAccount(id)
        enable(EmojiSearchConnection(chatGPTAccount: id))
      } else if let connection = EmojiSearchConnection(apiKey: "fixture-key", provider: provider) {
        enable(connection)
      }
    }
  }
}
