import Foundation
import Testing

@testable import MojiMoji

struct EmojiSearchRouteTests {
  @Test(arguments: [
    "cat", "dog", "tea", "hi", "yes", "fire", "good morning", "hello world",
    "I need a quiet moment",
    "Ранкова кава", "кіт", "дом", "おはよう", "猫", "생일", "مرحبا", "नमस्ते",
    "buenos días", "schönen guten Morgen", "wesołych świąt", "bonjour", "hola", "123"
  ])
  func shortAndMultilingualQueriesKeepKeywordsAndEveryEnabledSource(_ query: String) {
    for enabled in [
      Set(EmojiSearchProvider.allCases), [.miniLM], [.multilingual], [.openAI, .anthropic], []
    ] {
      let route = EmojiSearchRoute(enabled: enabled, query: "  " + query + " \n")
      let expected = enabled.union([.lexical])
      #expect(route.providers == expected)
      for provider in EmojiSearchProvider.allCases {
        #expect(route.allows(provider, for: query) == expected.contains(provider))
        #expect(!route.allows(provider, for: query + "!"))
      }
    }
  }

  @Test func emptyAndInvalidQueriesRunNoProviders() {
    for query in [
      "", "  ", String(repeating: "a", count: 257), String(repeating: " ", count: 257) + "ok"
    ] {
      #expect(
        EmojiSearchRoute(enabled: Set(EmojiSearchProvider.allCases), query: query).providers.isEmpty
      )
    }
  }

  @Test func recognizedLiteralAndItsRepeatsAlwaysStayLocal() {
    for query in ["😀", " 😀😀 ", "👍🏽", "👩🏿‍💻", "🫱🏼‍🫲🏿"] {
      let route = EmojiSearchRoute(enabled: Set(EmojiSearchProvider.online), query: query)
      #expect(route.providers == [.lexical])
    }
  }
}
