import Foundation

nonisolated enum EmojiSearchProvider: String, CaseIterable, Identifiable, Sendable, Codable {
  case lexical, miniLM, multilingual, chatGPT, luna, anthropic

  static let local: [Self] = [.lexical, .miniLM, .multilingual]
  static let online: [Self] = [.chatGPT, .luna, .anthropic]

  var usesAPIKey: Bool { self == .luna || self == .anthropic }
  var isOnline: Bool { usesAPIKey || self == .chatGPT }

  var sourceName: String {
    switch self {
    case .lexical: "Names & keywords"
    case .miniLM: "English suggestions"
    case .multilingual: "Multilingual suggestions"
    case .chatGPT: "ChatGPT plan"
    case .luna: "OpenAI API"
    case .anthropic: "Anthropic API"
    }
  }

  var disclosure: String {
    switch self {
    case .chatGPT:
      "OpenAI receives your search and language. Searches use your ChatGPT plan or credits."
    case .luna:
      "OpenAI receives your search and language. GPT-6 Luna is billed separately from ChatGPT."
    case .anthropic:
      "Anthropic receives your search and language. Claude Haiku 5.5 is billed separately from your Claude plan."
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
