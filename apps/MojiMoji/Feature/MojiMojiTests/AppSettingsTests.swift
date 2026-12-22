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

  @Test func localSourcesDefaultOnAndOnlineSourcesDefaultOff() throws {
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      #expect(settings.lexicalSearchEnabled)
      #expect(settings.miniLMSearchEnabled)
      #expect(settings.multilingualSearchEnabled)
      #expect(settings.onlineProviders.isEmpty)
      #expect(
        settings.searchProviders(prefilled: true).isDisjoint(with: EmojiSearchProvider.online))
      #expect(!settings.groupSearchResultsByProvider)
      #expect(!settings.fastCloudSearch)
      #expect(settings.enabledSearchProviders == [.lexical, .miniLM, .multilingual])
      #expect(settings.searchCredentialService == "settings.search")
      #expect(defaults.dictionaryRepresentation().keys.allSatisfy { !$0.hasPrefix("settings.") })
    }
  }

  @Test(arguments: EmojiSearchProvider.online)
  func prefillConsentIsBoundToOneSourceAndAccount(provider: EmojiSearchProvider) throws {
    try withDefaults { defaults in
      let initial = AppSettings(defaults: defaults, prefix: "settings")
      let id = UUID()
      var connection = try #require(
        provider == .chatGPT
          ? EmojiSearchConnection(chatGPTAccount: id)
          : EmojiSearchConnection(apiKey: "fixture-key", provider: provider))
      initial.grantPrefill(to: connection)
      #expect(!initial.sharesPrefill(with: provider))
      initial.onlineProviders = Set(EmojiSearchProvider.online)
      if provider == .chatGPT {
        initial.grantPrefill(to: connection)
        #expect(!initial.sharesPrefill(with: provider))
        initial.selectChatGPTAccount(id)
        initial.chatGPTModel = "fixture-model"
      }
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      #expect(settings.searchProviders(prefilled: false) == Set(EmojiSearchProvider.allCases))
      #expect(settings.searchProviders(prefilled: true) == Set(EmojiSearchProvider.local))
      settings.grantPrefill(to: connection)
      let restored = AppSettings(defaults: defaults, prefix: "settings")
      #expect(restored.verifyPrefill(for: provider, connection: connection))
      #expect(
        restored.searchProviders(prefilled: true) == Set(EmojiSearchProvider.local + [provider]))
      if provider == .chatGPT {
        #expect(restored.chatGPTAccountID == id)
        #expect(restored.chatGPTModel == "fixture-model")
        restored.chatGPTModel = "another-model"
        #expect(!restored.sharesPrefill(with: provider))
        restored.grantPrefill(to: connection)
        let nextID = UUID()
        restored.selectChatGPTAccount(nextID)
        #expect(!restored.sharesPrefill(with: provider))
        #expect(restored.chatGPTModel == nil)
        restored.grantPrefill(to: connection)
        #expect(!restored.sharesPrefill(with: provider))
        connection = EmojiSearchConnection(chatGPTAccount: nextID)
        restored.grantPrefill(to: connection)
      }
      let other = try #require(EmojiSearchProvider.online.first { $0 != provider })
      restored.credentialsWillChange(for: other)
      #expect(restored.sharesPrefill(with: provider))
      restored.credentialsWillChange(for: provider)
      #expect(!restored.sharesPrefill(with: provider))
      restored.grantPrefill(to: connection)
      restored.onlineProviders.remove(other)
      #expect(restored.sharesPrefill(with: provider))
      restored.onlineProviders.remove(provider)
      restored.onlineProviders.insert(provider)
      #expect(!restored.sharesPrefill(with: provider))
      restored.onlineProviders = []
      restored.grantPrefill(to: connection)
      #expect(!restored.sharesPrefill(with: provider))
      #expect(
        restored.searchProviders(prefilled: false).isDisjoint(with: EmojiSearchProvider.online))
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
      #expect(!settings.fastCloudSearch)
    }
  }

  @Test func firstUseAndUnconfirmedSignOutNoticesHaveIndependentLifetimes() throws {
    try withDefaults { defaults in
      let initial = AppSettings(defaults: defaults, prefix: "settings")
      #expect(!initial.confirmedPlanUsage)
      #expect(!initial.unconfirmedChatGPTSignOut)
      initial.confirmedPlanUsage = true
      initial.unconfirmedChatGPTSignOut = true
      let reopened = AppSettings(defaults: defaults, prefix: "settings")
      #expect(reopened.confirmedPlanUsage)
      #expect(reopened.unconfirmedChatGPTSignOut)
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
        #"{"enabled":["lexical"],"sharing":{},"fastMode":true}"#,
        #"{"enabled":["luna"],"sharing":["luna"],"fastMode":true}"#,
        #"{"enabled":["chatGPT"],"sharing":["chatGPT"],"fastMode":true}"#,
        #"{"enabled":["luna"],"sharing":{"luna":"unverified"},"fastMode":true}"#,
        #"{"enabled":["luna"],"sharing":{"anthropic":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="},"fastMode":true}"#,
        #"{"enabled":["chatGPT"],"sharing":{"chatGPT":"11111111-1111-1111-1111-111111111111"},"accountID":"22222222-2222-2222-2222-222222222222","fastMode":true}"#
      ] {
        defaults.set(Data(raw.utf8), forKey: "settings.onlineSearch")
        let settings = AppSettings(defaults: defaults, prefix: "settings")
        #expect(settings.onlineProviders.isEmpty)
        settings.onlineProviders = [.lexical]
        #expect(settings.onlineProviders.isEmpty)
        #expect(
          settings.searchProviders(prefilled: true).isDisjoint(with: EmojiSearchProvider.online))
      }
    }
  }

  @Test func allSourcesPersistIndependentlyFromLayout() throws {
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      settings.lexicalSearchEnabled = false
      settings.miniLMSearchEnabled = false
      settings.multilingualSearchEnabled = true
      settings.onlineProviders = [.luna]
      settings.groupSearchResultsByProvider = true
      settings.fastCloudSearch = true
      let restored = AppSettings(defaults: defaults, prefix: "settings")
      #expect(!restored.lexicalSearchEnabled)
      #expect(!restored.miniLMSearchEnabled)
      #expect(restored.multilingualSearchEnabled)
      #expect(restored.onlineProviders == [.luna])
      #expect(restored.groupSearchResultsByProvider)
      #expect(restored.fastCloudSearch)
      #expect(restored.enabledSearchProviders == [.multilingual, .luna])
      restored.groupSearchResultsByProvider = false
      #expect(restored.enabledSearchProviders == settings.enabledSearchProviders)
      #expect(!AppSettings(defaults: defaults, prefix: "settings").groupSearchResultsByProvider)
    }
  }

  @Test func allLocalAndCloudCombinationsAreIndependent() throws {
    try withDefaults { defaults in
      let settings = AppSettings(defaults: defaults, prefix: "settings")
      let providers = EmojiSearchProvider.allCases
      for mask in 0..<(1 << providers.count) {
        let expected = Set(
          providers.enumerated()
            .compactMap { position, provider in
              mask & (1 << position) == 0 ? nil : provider
            })
        settings.lexicalSearchEnabled = expected.contains(.lexical)
        settings.miniLMSearchEnabled = expected.contains(.miniLM)
        settings.multilingualSearchEnabled = expected.contains(.multilingual)
        settings.onlineProviders = expected.intersection(EmojiSearchProvider.online)
        #expect(settings.enabledSearchProviders == expected)
        #expect(
          settings.searchProviders(prefilled: true)
            == expected.intersection(EmojiSearchProvider.local))
        #expect(
          AppSettings(defaults: defaults, prefix: "settings").enabledSearchProviders == expected)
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
