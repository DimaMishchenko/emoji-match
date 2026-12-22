import Foundation
import Testing

@testable import EmojiMatch

struct EmojiSearchRouteTests {
  @Test(arguments: [
    "cat", "dog", "tea", "hi", "yes", "fire", "good morning", "hello world",
    "I need a quiet moment",
    "Ранкова кава", "кіт", "дом", "おはよう", "猫", "생일", "مرحبا", "नमस्ते",
    "buenos días", "schönen guten Morgen", "wesołych świąt", "bonjour", "hola", "123"
  ])
  func shortAndMultilingualQueriesKeepEveryEnabledSource(_ query: String) {
    for enabled in [
      Set(EmojiSearchProvider.allCases), [.miniLM], [.multilingual], [.luna, .anthropic], []
    ] {
      let route = EmojiSearchRoute(enabled: enabled, query: "  " + query + " \n")
      #expect(route.providers == enabled)
      for provider in EmojiSearchProvider.allCases {
        #expect(route.allows(provider, for: query) == enabled.contains(provider))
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

  @Test func recognizedLiteralAndItsRepeatsStayLocalWhenNamesAreEnabled() {
    for query in ["😀", " 😀😀 ", "👍🏽", "👩🏿‍💻", "🫱🏼‍🫲🏿"] {
      let route = EmojiSearchRoute(enabled: Set(EmojiSearchProvider.allCases), query: query)
      #expect(route.providers == [.lexical])
    }
  }
}
