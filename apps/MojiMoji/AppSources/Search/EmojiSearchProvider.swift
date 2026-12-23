import Foundation

nonisolated enum SearchResponseSpeed: String, Codable, Sendable {
  case standard, fast, ultrafast
}

nonisolated enum EmojiSearchProvider: String, CaseIterable, Identifiable, Sendable, Codable {
  case lexical, miniLM, multilingual, chatGPT
  case openAI = "luna"
  case anthropic

  static let local: [Self] = [.lexical, .miniLM, .multilingual]
  static let online: [Self] = [.chatGPT, .openAI, .anthropic]

  var usesAPIKey: Bool { self == .openAI || self == .anthropic }
  var isOnline: Bool { usesAPIKey || self == .chatGPT }

  var shortName: String {
    switch self {
    case .chatGPT: "ChatGPT"
    case .openAI: "OpenAI"
    case .anthropic: "Anthropic"
    default: sourceName
    }
  }

  var sourceName: String {
    switch self {
    case .lexical, .miniLM: "Local"
    case .multilingual: "Multilingual search"
    case .chatGPT: "ChatGPT plan"
    case .openAI: "OpenAI API"
    case .anthropic: "Anthropic API"
    }
  }

  var apiBillingURL: URL? {
    switch self {
    case .openAI: URL(string: "https://platform.openai.com/account/billing/overview")
    case .anthropic: URL(string: "https://platform.claude.com/spending/billing")
    default: nil
    }
  }

  var disclosure: String {
    switch self {
    case .chatGPT:
      "ChatGPT receives your searches, selected text and edits."
    case .openAI:
      "OpenAI receives your searches, selected text and edits."
    case .anthropic:
      "Anthropic receives your searches, selected text and edits."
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
    case .openAI, .anthropic: sourceName
    }
  }
}

nonisolated struct EmojiSearchProviderResult: Equatable, Sendable {
  let provider: EmojiSearchProvider
  let matches: [EmojiSearchMatch]
  var isLoading = false
  var isPending = false
  var issue: EmojiSearchIssue?
}

struct EmojiSearchProviderModel: Identifiable {
  let provider: EmojiSearchProvider
  let model: EmojiAsyncSearchModel

  var id: EmojiSearchProvider { provider }
}
