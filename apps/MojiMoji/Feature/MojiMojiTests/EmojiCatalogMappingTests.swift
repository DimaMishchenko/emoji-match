import Emojis
import Foundation
import Testing

@testable import MojiMoji

@Suite struct EmojiCatalogMappingTests {
  @Test func allSupportedSequencesHaveAnExactLiteralAndSkipInference() throws {
    let store = EmojiSearchStore()
    let catalog = EmojiBrowserCatalog.shared
    let enabled = Set(EmojiSearchProvider.allCases)
    let emojis = try Emojis.fetch(filter: .apple).filter { $0.group != .component }
    var missing: [String] = []
    for emoji in emojis {
      let base = EmojiSelection(id: emoji.id.rawValue, value: emoji.value)
      for choice in catalog.variants(for: base) {
        let found = store.exactResults(for: choice.value).first
        let route = EmojiSearchRoute(enabled: enabled, query: choice.value)
        let providers = route.providers
        if found?.id != choice.id || found?.value != choice.value || providers != [.lexical] {
          missing.append(choice.id)
        }
      }
    }
    #expect(missing.isEmpty)
    #expect(store.exactResults(for: " ☕️ ").first?.value == "☕")
    #expect(store.exactResults(for: "❤︎").first?.value == "❤️")
    #expect(EmojiSearchStore.literal(for: "😀😃") == nil)
    #expect(EmojiSearchStore.literal(for: "🏿") == nil)
    #expect(EmojiSearchStore.literal(for: "👩‍🦄") == nil)
    #expect(EmojiSearchRoute(enabled: [.openAI], query: "☕").providers == [.lexical])
  }

  @Test func completeSequencesPreserveFamiliesAndOrder() throws {
    let emojis = try Emojis.fetch(locale: Locale(identifier: "en"), filter: .none)
    let mapper = EmojiCatalogMapping(emojis: emojis)
    let matches = mapper.matches(for: [
      "invalid", "👩🏿‍🔬", "👩‍🔬", "🇺🇦", "👨‍👩‍👧‍👦", "❤︎", "❤️", "👨‍🔬"
    ])
    #expect(matches.map(\.value) == ["👩‍🔬", "🇺🇦", "👨‍👩‍👧‍👦", "❤️", "👨‍🔬"])
    #expect(matches.map(\.score) == [0.5, 0.25, 0.2, 1.0 / 6, 0.125])
    #expect(
      matches.allSatisfy { match in
        emojis.contains { $0.id.rawValue == match.id && $0.value == match.value }
      })
    #expect(mapper.match(for: "❤")?.value == "❤️")
  }

  @Test func rejectsComponentsCompositionsAndUnknownSequences() throws {
    let mapper = EmojiCatalogMapping(
      emojis: try Emojis.fetch(locale: Locale(identifier: "en"), filter: .none))
    let inventedFlag =
      "🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E0062}\u{E0063}\u{E006E}\u{E0077}\u{E007F}"
    for sequence in [
      "", "🏻", "🏿", "🦰", "🦱", "🇺", "😀😃", " 👩‍🔬", "👩‍🦄", "😀\u{FE0F}\u{FE0F}",
      "A\u{FE0F}", "🏿\u{FE0F}", inventedFlag, ":heart:", "heart"
    ] {
      #expect(mapper.match(for: sequence) == nil)
    }
    #expect(mapper.matches(for: ["😀", "😃"], limit: 1).map(\.value) == ["😀"])
    #expect(mapper.matches(for: ["😀"], limit: 0).isEmpty)
    #expect(mapper.matches(for: ["😀"], limit: -1).isEmpty)
  }

  @Test func singlePictographsIgnoreOneExtraPresentationSelector() throws {
    let mapper = try EmojiCatalogMapping.apple.get()
    let values = ["😀", "👽", "🚑", "☕"]
    for glyph in values {
      for selector in ["\u{FE0E}", "\u{FE0F}"] {
        #expect(mapper.match(for: glyph + selector)?.value == glyph)
        #expect(mapper.literal(for: glyph + selector)?.value == glyph)
      }
    }
    let matches = mapper.matches(for: ["👽\u{FE0F}", "👽", "🚑\u{FE0F}"])
    #expect(matches.map(\.value) == ["👽", "🚑"])
    #expect(matches.map(\.score) == [1, 1.0 / 3])
  }

  @Test func onlineLimitCountsDistinctCatalogFamiliesInProviderOrder() throws {
    let mapper = try EmojiCatalogMapping.apple.get()
    let values = "👍😀😃😄😁😆😅😂🤣😊😇🙂🙃".map(String.init)
    let matches = mapper.matches(for: ["unknown", "👍🏿", "👍🏽"] + values)
    #expect(matches.map(\.value) == Array(values.prefix(12)))
  }
}
