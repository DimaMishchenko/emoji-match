import DesignSystem
import SwiftUI

struct EmojiSearchPrivacyButton: View {
  let prefilled: Bool
  let configured: Set<EmojiSearchProvider>
  let allowed: Set<EmojiSearchProvider>
  let results: [EmojiSearchProviderResult]
  let onShowResults: (EmojiSearchProvider) -> Void
  let onOpenSettings: (() -> Void)?
  @State private var showingDetails = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var localOnly: Bool { allowed.isEmpty }
  private var searching: Bool { results.contains { $0.isPending || $0.isLoading } }

  private var summary: String {
    if localOnly {
      return "Selected text and edits stay on this Mac, even after clearing or Undo."
    }
    let providers = EmojiSearchProvider.online.filter(allowed.contains).map(\.title)
    let input = prefilled ? "your selection, edits and language" : "your search and language"
    return "Emoji Match can send \(input) to \(providers.formatted())."
  }

  private var symbol: String {
    if localOnly { return "lock.fill" }
    if results.contains(where: { $0.failure != nil }) { return "exclamationmark.icloud" }
    if searching { return "icloud" }
    return results.isEmpty ? "icloud" : "checkmark.icloud"
  }

  var body: some View {
    if prefilled || !localOnly {
      Button {
        showingDetails.toggle()
      } label: {
        HStack(spacing: .ds.spacing.xs) {
          Image(systemName: symbol)
            .symbolEffect(
              .pulse, options: .repeating,
              isActive: !reduceMotion && results.contains(where: \.isLoading)
            )
            .frame(width: 17)
          Text(localOnly ? "On Mac" : "Cloud").font(.ds.caption.weight(.medium))
        }
        .foregroundStyle(localOnly ? Color.ds.textSecondary : Color.accentColor)
        .fixedSize()
        .frame(height: EmojiPickerMetrics.actionSize)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(localOnly ? "On this Mac only" : "Cloud search")
      .accessibilityValue(searching ? "Searching" : "")
      .accessibilityHint(summary)
      .help(summary)
      .popover(isPresented: $showingDetails) {
        VStack(alignment: .leading, spacing: .ds.spacing.sm) {
          Text(localOnly ? "On This Mac Only" : "Cloud Search").fontWeight(.semibold)
          Text(summary)
          if localOnly {
            Text(
              "This picker opened with selected text. To start a new search, reopen it without a selection."
            )
          } else {
            ForEach(EmojiSearchProvider.online.filter(allowed.contains)) { provider in
              Divider()
              let result = results.first { $0.provider == provider }
              HStack {
                Text(
                  provider == .chatGPT && result?.matches.isEmpty == false
                    ? "Using ChatGPT plan" : provider.sourceName
                )
                .fontWeight(.medium)
                Spacer()
                if let result {
                  Button {
                    showingDetails = false
                    onShowResults(provider)
                  } label: {
                    Text(status(result))
                  }
                  .buttonStyle(.link)
                  .help("Show " + provider.title)
                }
              }
              Text(provider.billingDescription)
              if provider == .chatGPT, let usage = ChatGPTAuthorization.usageURL {
                Link("Manage usage", destination: usage)
              }
            }
            if prefilled {
              let blocked = EmojiSearchProvider.online.filter {
                configured.contains($0) && !allowed.contains($0)
              }
              if !blocked.isEmpty {
                Text("Sharing is off for " + blocked.map(\.sourceName).formatted() + ".")
              }
            }
          }
          if let onOpenSettings {
            Divider()
            Button("Search Settings…") {
              showingDetails = false
              onOpenSettings()
            }
          }
        }
        .font(.ds.caption)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.ds.spacing.md)
        .frame(width: 270, alignment: .leading)
      }
    }
  }

  private func status(_ result: EmojiSearchProviderResult) -> String {
    if result.isPending || result.isLoading { return "Loading…" }
    if result.failure != nil { return "Needs attention" }
    return result.matches.isEmpty ? "No results" : "Show results"
  }
}
