import Carbon.HIToolbox
import Foundation
import Testing

@testable import MojiMoji

struct OnboardingProgressTests {
  @Test func replayIsTemporaryAndKeepsTheCompletedProfile() throws {
    let suite = "MojiMoji.OnboardingReplay.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    func reopen() -> AppSettings { AppSettings(defaults: defaults, prefix: "setup") }
    let settings = reopen()
    settings.onboarding.step = .languages
    settings.beginOnboardingReplay()
    #expect(!settings.isReplayingOnboarding)
    #expect(settings.onboarding.step == .languages)

    let id = UUID()
    settings.selectChatGPTAccount(id)
    settings.enable(EmojiSearchConnection(chatGPTAccount: id))
    settings.openShortcut = .init(
      keyCode: UInt32(kVK_ANSI_U), carbonModifiers: UInt32(cmdKey | optionKey), displayKey: "U")
    settings.prefillSelectedText = false
    settings.onboarding.finish()
    let saved = defaults.data(forKey: "setup.onboarding.v1")
    for step in [OnboardingProgress.Step.welcome, .mac, .languages, .cloud, .practice, .finished] {
      settings.beginOnboardingReplay()
      #expect(settings.isReplayingOnboarding)
      #expect(settings.onboarding == OnboardingProgress())
      settings.onboarding.step = step
      #expect(defaults.data(forKey: "setup.onboarding.v1") == saved)
      let restored = reopen()
      #expect(restored.onboarding.isFinished)
      #expect(!restored.isReplayingOnboarding)
      #expect(restored.openShortcut == settings.openShortcut)
      #expect(!restored.prefillSelectedText)
      #expect(restored.chatGPTAccountID == id)
      #expect(restored.onlineProviders == [.chatGPT])
      settings.endOnboardingReplay()
      #expect(!settings.isReplayingOnboarding)
      #expect(settings.onboarding.isFinished)
    }
  }

  @Test func reopeningRestoresOnlyTheSavedCheckpoint() throws {
    let suite = "MojiMoji.OnboardingProgress.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    func reopen() -> AppSettings { AppSettings(defaults: defaults, prefix: "setup") }
    let initial = reopen()
    #expect(initial.onboarding == OnboardingProgress())
    #expect(initial.prefillSelectedText)
    #expect(initial.openShortcut == .defaultOpen)

    initial.onboarding.step = .mac
    #expect(reopen().onboarding.step == .mac)
    initial.onboarding.continueAfterMac(offerLanguages: true, hasCloud: false)
    #expect(reopen().onboarding.step == .languages)
    initial.onboarding.languages = .downloading
    #expect(reopen().onboarding.languages == .downloading)
    initial.onboarding.languages = .skipped
    initial.onboarding.continueToCloud(hasCloud: false)
    #expect(reopen().onboarding.step == .cloud)
    let id = UUID()
    let paths: [OnboardingCloudCheckpoint] = [
      .intro, .chatGPT(.sol), .api(.openAI, from: .sol), .api(.anthropic, from: nil),
      .review(account: id, preferred: .sol), .notice(account: id, model: .luna)
    ]
    for path in paths {
      initial.onboarding.cloud = path
      let restored = reopen()
      #expect(restored.onboarding == initial.onboarding)
      #expect(restored.onlineProviders.isEmpty)
      #expect(restored.chatGPTAccountID == nil)
    }

    initial.onboarding.startPractice()
    initial.openShortcut = .init(
      keyCode: UInt32(kVK_ANSI_U), carbonModifiers: UInt32(controlKey | optionKey | cmdKey),
      displayKey: "U")
    let practice = reopen()
    #expect(practice.onboarding.step == .practice)
    #expect(practice.onboarding.cloud == .intro)
    #expect(practice.openShortcut == initial.openShortcut)
    practice.onboarding.finish()
    let completed = reopen()
    #expect(completed.onboarding == OnboardingProgress(step: .finished))
    #expect(completed.openShortcut == initial.openShortcut)
    #expect(completed.prefillSelectedText)
    #expect(completed.onlineProviders.isEmpty)
  }

  @Test func missingOrUnknownStateNeverSkipsSetup() {
    #expect(OnboardingProgress.load(nil).step == .welcome)
    #expect(OnboardingProgress.load(Data([0xFF])).step == .welcome)
    let changed = Data(#"{"step":"future","languages":"accepted","cloud":{"intro":{}}}"#.utf8)
    #expect(OnboardingProgress.load(changed) == OnboardingProgress())
  }

  @Test(arguments: [true, false])
  func onlyRelevantOffersInterruptSetup(hasCloud: Bool) {
    var progress = OnboardingProgress(step: .mac)
    let next: OnboardingProgress.Step = hasCloud ? .practice : .cloud
    progress.continueAfterMac(offerLanguages: false, hasCloud: hasCloud)
    #expect(progress.step == next)
    for choice in [OnboardingProgress.Languages.undecided, .downloading, .skipped, .accepted] {
      progress = OnboardingProgress(step: .mac, languages: choice)
      progress.continueAfterMac(offerLanguages: true, hasCloud: hasCloud)
      #expect(progress.step == (choice == .undecided || choice == .downloading ? .languages : next))
      progress.continueToCloud(hasCloud: hasCloud)
      #expect(progress.step == next)
    }
  }

  @Test func languageExamplesFollowPreferredLanguagesAndSkipEnglishOnly() throws {
    #expect(OnboardingLanguages(identifiers: []) == nil)
    #expect(OnboardingLanguages(identifiers: ["en-US", "en-GB"]) == nil)
    let japanese = try #require(OnboardingLanguages(identifiers: ["ja-JP", "ja", "en"]))
    #expect(japanese.title.contains("Japanese"))
    #expect(japanese.examples.map(\.query) == ["おやすみ", "猫", "おはよう"])
    let mixed = try #require(OnboardingLanguages(identifiers: ["en", "es-MX", "es-ES", "ru-RU"]))
    #expect(mixed.examples.map(\.query).prefix(2) == ["fiesta", "я в шоке"])
    #expect(mixed.examples.count == 3)
    let fallback = try #require(OnboardingLanguages(identifiers: ["en", "is-IS"]))
    #expect(fallback.examples.contains { $0.query == "fiesta" })
    #expect(fallback.examples.contains { $0.query == "おやすみ" })
  }

  @Test func keepingSearchLocalSurvivesRelaunchAndAllowsALaterOptIn() throws {
    let suite = "MojiMoji.LocalChoice.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    func reopen() -> AppSettings { AppSettings(defaults: defaults, prefix: "setup") }
    let settings = reopen()
    #expect(settings.canRecommendCloud)
    settings.keepSearchLocal()
    let restored = reopen()
    #expect(!restored.canRecommendCloud)
    #expect(restored.onlineProviders.isEmpty)
    restored.enable(try #require(EmojiSearchConnection(apiKey: "fixture-key", provider: .openAI)))
    #expect(reopen().onlineProviders == [.openAI])
    restored.disable(.openAI, userInitiated: false)
    #expect(reopen().canRecommendCloud)
  }

  @Test func practiceDoesNotConstructCloudModelsEvenWithEveryProviderEnabled() throws {
    let suite = "MojiMoji.Practice.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults, prefix: "practice")
    let id = UUID()
    settings.selectChatGPTAccount(id)
    settings.enable(EmojiSearchConnection(chatGPTAccount: id))
    for provider in [EmojiSearchProvider.openAI, .anthropic] {
      settings.enable(
        try #require(EmojiSearchConnection(apiKey: "fixture-key", provider: provider)))
    }
    let services = EmojiSearchServices()
    let practice = services.models(settings: settings, localOnly: true)
    #expect(Set(practice.map(\.provider)) == [.miniLM])
    #expect(settings.onlineProviders == Set(EmojiSearchProvider.online))
    let everyday = services.models(settings: settings)
    #expect(Set(everyday.map(\.provider).filter(\.isOnline)) == settings.onlineProviders)
  }
}
