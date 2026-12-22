import Foundation
import Testing

@testable import EmojiMatch

@Suite struct EmojiSearchFusionTests {
  @Test(arguments: ["exact-name", "exact-shortcode", "exact-glyph"])
  func exactProtection(_ id: String) {
    let result = EmojiSearchFusion.rankedIDs(
      exactIDs: [id, id], lexicalIDs: ["local", id],
      providers: [
        .init(provider: .miniLM, matches: [match("local")]),
        .init(provider: .multilingual, matches: [match("local"), match(id)])
      ])
    #expect(result == [id, "local"])
  }

  @Test func semanticCorroborationPrecedesUnsupportedSingleton() {
    let result = EmojiSearchFusion.rankedIDs(
      exactIDs: [], lexicalIDs: ["weak", "supported", "tail"],
      providers: [
        .init(provider: .miniLM, matches: [match("supported", score: -10), match("semantic-only")]),
        .init(provider: .multilingual, matches: [match("distraction", score: 1_000_000)])
      ])
    #expect(result.first == "supported")
    #expect(Set(result) == ["weak", "supported", "tail", "semantic-only", "distraction"])
  }

  @Test func aProtectedLocalHitRequiresAgreementForAdditionalSuggestions() {
    let miniLM = EmojiSearchProviderResult(
      provider: .miniLM, matches: [match("bear"), match("bee"), match("honey")])
    let e5 = EmojiSearchProviderResult(
      provider: .multilingual, matches: [match("bee"), match("honey"), match("sheep")])
    let online = EmojiSearchProviderResult(provider: .chatGPT, matches: [match("bear")])
    func ranked(_ providers: [EmojiSearchProviderResult]) -> [String] {
      EmojiSearchFusion.rankedIDs(
        exactIDs: ["bee"], lexicalIDs: ["bee", "hive"], providers: providers)
    }
    #expect(ranked([miniLM, miniLM, online]) == ["bee", "hive"])
    #expect(ranked([miniLM, e5, online]) == ["bee", "honey", "hive"])
  }

  @Test func duplicatesCannotCreateConsensusOrConsumeRanks() {
    let result = EmojiSearchFusion.rankedIDs(
      exactIDs: [], lexicalIDs: ["a", "a", "b"],
      providers: [
        .init(provider: .miniLM, matches: [match("c")]),
        .init(provider: .multilingual, matches: [match("d"), match("d")]),
        .init(provider: .multilingual, matches: [match("d")])
      ])
    #expect(result == ["a", "c", "d", "b"])
  }

  @Test func familyIDsDeduplicateToneVariantsAcrossSources() {
    let result = EmojiSearchFusion.rankedIDs(
      exactIDs: [], lexicalIDs: ["scientist"],
      providers: [
        .init(
          provider: .miniLM,
          matches: [.init(id: "scientist", value: "👩‍🔬", score: 0.7, sourceURLs: [])]),
        .init(
          provider: .multilingual,
          matches: [.init(id: "scientist", value: "👩🏿‍🔬", score: 2, sourceURLs: [])])
      ])
    #expect(result == ["scientist"])
  }

  @Test func scoresAreNotProbabilitiesOrCrossSourceThresholds() {
    func order(_ scores: [Double]) -> [String] {
      EmojiSearchFusion.rankedIDs(
        exactIDs: [], lexicalIDs: ["a", "b"],
        providers: [
          .init(
            provider: .miniLM, matches: [match("b", score: scores[0]), match("c", score: scores[1])]
          ), .init(provider: .multilingual, matches: [match("c", score: scores[2])])
        ])
    }
    #expect(order([0.2, 0.1, 1]) == ["b", "c", "a"])
    #expect(order([-.infinity, .nan, .infinity]) == order([0.2, 0.1, 1]))
  }

  @Test func absentOrFailedSourcesRetainLocalOrderAndNeverForceNoMatch() {
    #expect(
      EmojiSearchFusion.rankedIDs(
        exactIDs: [], lexicalIDs: ["a", "b"], providers: []) == ["a", "b"])
    #expect(
      EmojiSearchFusion.rankedIDs(
        exactIDs: [], lexicalIDs: ["a", "b"],
        providers: [
          .init(provider: .multilingual, matches: []), .init(provider: .multilingual, matches: [])
        ])
        == ["a", "b"]
    )
    #expect(
      EmojiSearchFusion.rankedIDs(
        exactIDs: [], lexicalIDs: [],
        providers: [.init(provider: .multilingual, matches: [match("only")])])
        == ["only"])
    #expect(
      EmojiSearchFusion.rankedIDs(exactIDs: [], lexicalIDs: [], providers: []).isEmpty)
  }

  @Test func bothLocalModelsContributeDistinctEvidenceButRepeatedProvidersDoNot() {
    let miniLM = EmojiSearchProviderResult(
      provider: .miniLM, matches: [match("a"), match("shared")])
    let e5 = EmojiSearchProviderResult(provider: .multilingual, matches: [match("shared")])
    #expect(
      EmojiSearchFusion.rankedIDs(
        exactIDs: [], lexicalIDs: [], providers: [miniLM, e5]) == ["shared", "a"])
    #expect(
      EmojiSearchFusion.rankedIDs(
        exactIDs: [], lexicalIDs: ["lexical"], providers: [e5, e5]) == ["lexical", "shared"])
    let fakeLexical = EmojiSearchProviderResult(provider: .lexical, matches: [match("fake")])
    #expect(
      EmojiSearchFusion.rankedIDs(
        exactIDs: [], lexicalIDs: [], providers: [fakeLexical]
      )
      .isEmpty)
  }

  @Test func onlineMatchesCannotVoteInTheLocalRanking() {
    let suggestions = EmojiSearchProvider.online.map {
      EmojiSearchProviderResult(provider: $0, matches: [match("b"), match("cloud-only")])
    }
    #expect(
      EmojiSearchFusion.rankedIDs(
        exactIDs: [], lexicalIDs: ["a", "b"], providers: suggestions) == ["a", "b"])
  }

  @Test func sourceGroupOrderDoesNotChangeRanking() {
    let miniLM = EmojiSearchProviderResult(provider: .miniLM, matches: [match("a"), match("b")])
    let e5 = EmojiSearchProviderResult(provider: .multilingual, matches: [match("b"), match("a")])
    #expect(
      EmojiSearchFusion.rankedIDs(
        exactIDs: [], lexicalIDs: [], providers: [miniLM, e5])
        == EmojiSearchFusion.rankedIDs(
          exactIDs: [], lexicalIDs: [], providers: [e5, miniLM]))
  }
}

nonisolated private func match(
  _ id: String, score: Double = 1, urls: [URL] = []
) -> EmojiSearchMatch {
  EmojiSearchMatch(id: id, value: id, score: score, sourceURLs: urls)
}
