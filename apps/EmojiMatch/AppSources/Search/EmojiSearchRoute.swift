import Foundation

struct EmojiSearchRoute: Sendable {
  private let query: String
  let providers: Set<EmojiSearchProvider>

  init(enabled: Set<EmojiSearchProvider>, query: String) {
    self.query = EmojiSearchQuery.normalized(query) ?? ""
    if self.query.isEmpty {
      providers = []
    } else if enabled.contains(.lexical), EmojiSearchStore.literal(for: self.query) != nil {
      providers = [.lexical]
    } else {
      providers = enabled
    }
  }

  func allows(_ provider: EmojiSearchProvider, for normalizedQuery: String) -> Bool {
    normalizedQuery == query && providers.contains(provider)
  }
}
