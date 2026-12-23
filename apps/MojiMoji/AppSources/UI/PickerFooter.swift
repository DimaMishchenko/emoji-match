import DesignSystem
import SwiftUI

enum PickerHint: Hashable {
  case recommendation(PickerRecommendation)
  case repair(PickerRepair)
  case reviewConnections([PickerRepair])
  case genmoji
  case retryDeletion
  case reload

  static func connectionHints(_ repairs: [PickerRepair]) -> [Self] {
    if repairs.count > 2 { return [.reviewConnections(repairs)] }
    return repairs.map(Self.repair)
  }

  var dismissalHelp: String? {
    switch self {
    case .reload: nil
    case .recommendation: "Hide this suggestion for 30 days"
    case .repair, .reviewConnections: "Hide for 24 hours"
    case .genmoji, .retryDeletion: "Dismiss"
    }
  }

  fileprivate var content: (text: String, symbol: String, tone: PickerHintView.Tone, action: String)
  {
    switch self {
    case .recommendation(.cloud):
      return (
        "Try ChatGPT, OpenAI or Anthropic for more matches.", "sparkles", .suggestion, "Set Up…"
      )
    case .recommendation(.multilingual):
      return ("Search in more languages, even offline.", "globe", .language, "Set Up…")
    case .reviewConnections(let repairs):
      return (
        "\(repairs.count) cloud connections paused", "pause.circle",
        .warning, "Review…"
      )
    case .genmoji:
      return (
        "Turn on Apple Intelligence to create Genmoji.", "apple.intelligence", .suggestion,
        "Settings…"
      )
    case .retryDeletion:
      return ("Couldn’t remove item", "trash", .error, "Retry")
    case .reload:
      return ("Couldn’t load emoji", "exclamationmark.triangle", .error, "Retry")
    case .repair(let repair):
      let name = repair.provider == .chatGPT ? "ChatGPT" : repair.provider.sourceName
      switch repair.action {
      case .signIn:
        return (
          "ChatGPT disconnected", "person.crop.circle.badge.exclamationmark", .warning,
          repair.action.title
        )
      case .updateKey:
        return ("\(name) key rejected", "key.fill", .warning, repair.action.title)
      case .keyAccess:
        return ("\(name) access denied", "key.fill", .warning, repair.action.title)
      case .allowPlan:
        return ("Allow ChatGPT plan access", "person.badge.key.fill", .warning, repair.action.title)
      case .quota:
        return ("\(name) limit reached", "creditcard", .warning, repair.action.title)
      case .billing:
        return ("Check Anthropic billing", "creditcard", .warning, repair.action.title)
      case .usage:
        return (
          "ChatGPT limit reached", "gauge.with.dots.needle.67percent", .warning, repair.action.title
        )
      case .retry:
        return ("\(name) timed out", "clock.arrow.circlepath", .warning, repair.action.title)
      }
    }
  }
}

struct PickerFooter: View {
  let hints: [PickerHint]
  let onAction: (PickerHint) -> Void
  let onDismiss: (PickerHint) -> Void

  var body: some View {
    if !hints.isEmpty {
      VStack(spacing: .ds.spacing.xxs) {
        ForEach(hints, id: \.self) { hint in
          let content = hint.content
          let help = hint.dismissalHelp
          PickerHintView(
            text: content.text, symbol: content.symbol, tone: content.tone,
            actionTitle: content.action, action: { onAction(hint) },
            dismiss: help == nil ? nil : { onDismiss(hint) },
            dismissalHelp: help ?? "Dismiss")
        }
      }
      .padding(.horizontal, EmojiPickerMetrics.searchHorizontalInset)
      .padding(.top, .ds.spacing.xs)
      .padding(.bottom, .ds.spacing.xxs)
      .fixedSize(horizontal: false, vertical: true)
    }
  }
}
