import Foundation

nonisolated enum EmojiSearchProvider: String, CaseIterable, Identifiable, Sendable, Codable {
  case lexical, miniLM, multilingual, chatGPT, luna, anthropic

  static let local: [Self] = [.lexical, .miniLM, .multilingual]
  static let online: [Self] = [.chatGPT, .luna, .anthropic]

  var usesAPIKey: Bool { self == .luna || self == .anthropic }
  var isOnline: Bool { usesAPIKey || self == .chatGPT }

  var sourceName: String {
    switch self {
    case .luna: "OpenAI API key"
    case .anthropic: "Anthropic API key"
    default: title
    }
  }

  var billingDescription: String {
    switch self {
    case .chatGPT: "OpenAI · ChatGPT plan or credits"
    case .luna: "GPT-6 Luna · OpenAI API billing"
    case .anthropic: "Claude Haiku 5.5 · Anthropic API billing"
    default: ""
    }
  }

  var disclosure: String {
    switch self {
    case .chatGPT: "Sign in with OpenAI. Your connection is saved in Keychain on this Mac."
    case .luna:
      "OpenAI bills API searches separately from ChatGPT. Your key stays in this Mac’s Keychain."
    case .anthropic:
      "Anthropic bills API searches separately from Claude subscriptions. Your key stays in this Mac’s Keychain."
    default: ""
    }
  }

  var id: Self { self }

  var title: String {
    switch self {
    case .lexical: "Names & Keywords"
    case .miniLM: "MiniLM (English)"
    case .multilingual: "E5 (Multilingual)"
    case .chatGPT: "ChatGPT plan"
    case .luna: "OpenAI API (Luna)"
    case .anthropic: "Anthropic API (Haiku)"
    }
  }
}

nonisolated struct EmojiSearchProviderResult: Equatable, Sendable {
  let provider: EmojiSearchProvider
  let matches: [EmojiSearchMatch]
  var isLoading = false
  var failure: String?
  var isPending = false
  var issue: EmojiSearchIssue?
  var progressMessage: String?
}

struct EmojiSearchProviderModel: Identifiable {
  let provider: EmojiSearchProvider
  let model: EmojiAsyncSearchModel

  var id: EmojiSearchProvider { provider }
}
