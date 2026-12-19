import Foundation
import NaturalLanguage

nonisolated enum EmojiSemanticLanguageRouter {
  static func encoder(for query: String) -> EmojiSearchProvider {
    guard let normalized = EmojiSearchInput.normalized(query) else { return .multilingual }
    let sample = String(String.UnicodeScalarView(normalized.unicodeScalars.prefix(512)))
    let letters = sample.unicodeScalars.filter(\.properties.isAlphabetic)
    guard !letters.isEmpty,
      letters.allSatisfy({ $0.value <= 0x024F || (0x1E00...0x1EFF).contains($0.value) })
    else { return .multilingual }
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(sample)
    let hypotheses = recognizer.languageHypotheses(withMaximum: 2).sorted { $0.value > $1.value }
    guard let first = hypotheses.first, first.key == .english,
      first.value >= 0.3, first.value - (hypotheses.dropFirst().first?.value ?? 0) >= 0.15
    else { return .multilingual }
    return .miniLM
  }

  /// Lexical matches and online eligibility are available synchronously. Local
  /// models become eligible only after detection for this exact query completes.
  struct Route: Sendable {
    private let query: String
    private var candidates: Set<EmojiSearchProvider> = []
    private(set) var providers: Set<EmojiSearchProvider> = []

    var needsDetection: Bool { !candidates.isEmpty }

    @MainActor init(enabled: Set<EmojiSearchProvider>, query: String) {
      self.query = EmojiSearchQuery.normalized(query) ?? ""
      guard !self.query.isEmpty else { return }
      if enabled.contains(.lexical), EmojiSearchStore.literal(for: self.query) != nil {
        providers = [.lexical]
        return
      }
      candidates = enabled.intersection([.miniLM, .multilingual])
      providers = enabled.subtracting(candidates)
    }

    @concurrent nonisolated func resolved() async -> Self {
      guard needsDetection, !Task.isCancelled else { return self }
      let selected = EmojiSemanticLanguageRouter.encoder(for: query)
      guard !Task.isCancelled else { return self }
      var resolved = self
      if candidates.contains(selected) { resolved.providers.insert(selected) }
      resolved.candidates = []
      return resolved
    }

    func allows(_ provider: EmojiSearchProvider, for normalizedQuery: String) -> Bool {
      normalizedQuery == query && providers.contains(provider)
    }
  }
}
