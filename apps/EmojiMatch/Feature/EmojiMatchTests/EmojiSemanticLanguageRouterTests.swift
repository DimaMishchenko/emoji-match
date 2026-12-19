import Foundation
import Testing

@testable import EmojiMatch

struct EmojiSemanticLanguageRouterTests {
  @Test(arguments: ["coffee", "birthday", "good morning", "hello world", "I need a quiet moment"])
  func englishQueriesUseMiniLM(_ query: String) {
    #expect(EmojiSemanticLanguageRouter.encoder(for: query) == .miniLM)
  }

  @Test(arguments: [
    "Ранкова кава", "кіт", "дом", "おはよう", "猫", "생일", "مرحبا", "नमस्ते",
    "buenos días", "schönen guten Morgen", "wesołych świąt", "bonjour", "hola",
    "", "123", "📱"
  ])
  func otherOrUncertainQueriesUseE5(_ query: String) {
    #expect(EmojiSemanticLanguageRouter.encoder(for: query) == .multilingual)
  }

  @Test func onlyEligibleModelsBecomeActiveAfterDetection() async {
    typealias Route = EmojiSemanticLanguageRouter.Route
    let enabled = Set(EmojiSearchProvider.allCases)
    let pending = Route(enabled: enabled, query: "good morning")
    #expect(pending.needsDetection)
    #expect(pending.providers == [.lexical, .luna])
    #expect(!pending.allows(.miniLM, for: "good morning"))
    let english = await pending.resolved()
    let ukrainian = await Route(enabled: enabled, query: "Ранкова кава").resolved()
    #expect(english.providers == [.lexical, .miniLM, .luna])
    #expect(!english.needsDetection)
    #expect(!english.allows(.miniLM, for: "good evening"))
    #expect(ukrainian.providers == [.lexical, .multilingual, .luna])
    let disabledEnglish = await Route(enabled: [.multilingual], query: "good morning").resolved()
    let disabledUkrainian = await Route(enabled: [.miniLM], query: "Ранкова кава").resolved()
    #expect(disabledEnglish.providers.isEmpty)
    #expect(disabledUkrainian.providers.isEmpty)
    #expect(!Route(enabled: [], query: "coffee").needsDetection)
    #expect(!Route(enabled: [.lexical, .luna], query: "coffee").needsDetection)
    for query in ["", "   ", String(repeating: "a", count: 257)] {
      let route = Route(enabled: enabled, query: query)
      #expect(!route.needsDetection)
      #expect(route.providers.isEmpty)
    }
  }

  @Test func cancelledLanguageDetectionNeverAuthorizesAnEncoder() async {
    let pending = EmojiSemanticLanguageRouter.Route(
      enabled: [.lexical, .miniLM, .multilingual], query: "coffee")
    let cancelled = await Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await pending.resolved()
    }
    .value
    #expect(cancelled.providers == [.lexical])
  }

  @Test func surroundingWhitespaceCannotChangeRoutingAtTheDispatchBoundary() async {
    let enabled: Set<EmojiSearchProvider> = [.miniLM, .multilingual]
    for query in ["good morning", "Ранкова кава"] {
      let padded = String(repeating: " ", count: 123) + query + " \n\t"
      let raw = await EmojiSemanticLanguageRouter.Route(enabled: enabled, query: query).resolved()
      let trimmed = await EmojiSemanticLanguageRouter.Route(enabled: enabled, query: padded)
        .resolved()
      #expect(trimmed.providers == raw.providers)
      #expect(trimmed.allows(EmojiSemanticLanguageRouter.encoder(for: query), for: query))
      let standalone = String(repeating: " ", count: 512) + query
      #expect(
        EmojiSemanticLanguageRouter.encoder(for: standalone)
          == EmojiSemanticLanguageRouter.encoder(for: query))
    }
  }

  @Test func languageSamplingIsBounded() {
    let prefix = String(repeating: "good morning ", count: 50)
    #expect(
      EmojiSemanticLanguageRouter.encoder(for: prefix + String(repeating: "a", count: 1_000))
        == EmojiSemanticLanguageRouter.encoder(for: prefix))
  }
}
