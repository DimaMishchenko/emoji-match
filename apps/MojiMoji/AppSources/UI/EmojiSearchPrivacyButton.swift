import DesignSystem
import SwiftUI

struct EmojiSearchPrivacy {
  let prefilled: Bool
  let configured: Set<EmojiSearchProvider>
  let allowed: Set<EmojiSearchProvider>

  var destinations: [EmojiSearchProvider] {
    EmojiSearchProvider.online.filter(allowed.contains)
  }

  var excluded: [EmojiSearchProvider] {
    EmojiSearchProvider.online.filter { configured.contains($0) && !allowed.contains($0) }
  }

  var summary: String {
    if allowed.isEmpty {
      return "Your selection and edits stay on this Mac."
    }
    let input = prefilled ? "selection, edits and language" : "search and language"
    return "Your \(input) can be sent to \(destinations.map(\.sourceName).formatted())."
  }
}

struct EmojiSearchPrivacyButton: View {
  @Binding var isPresented: Bool
  let search: EmojiSearchPrivacy
  let results: [EmojiSearchProviderResult]
  let onShowResults: (EmojiSearchProvider) -> Void
  let onOpenSettings: ((EmojiSearchProvider?) -> Void)?

  var body: some View {
    Button {
      isPresented.toggle()
    } label: {
      Image(systemName: search.allowed.isEmpty ? "lock.fill" : "icloud")
        .font(.ds.body.weight(.medium))
        .foregroundStyle(Color.ds.textSecondary)
        .frame(width: EmojiPickerMetrics.actionSize, height: EmojiPickerMetrics.actionSize)
        .background(Color.primary.opacity(0.1), in: Circle())
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(search.allowed.isEmpty ? "Local search only" : "Selected text sharing")
    .accessibilityHint(search.summary)
    .help(search.summary)
    .popover(isPresented: $isPresented) {
      details
    }
  }

  private var details: some View {
    VStack(alignment: .leading, spacing: .ds.spacing.sm) {
      if search.allowed.isEmpty {
        Text(search.summary)
        Text("Reopen without a selection to use cloud search.")
      } else {
        Text("These providers can receive your selection, edits and language.")
        ForEach(search.destinations) { provider in
          providerRow(provider)
        }
        if !search.excluded.isEmpty {
          Label(
            "Not shared with " + search.excluded.map(\.sourceName).formatted(),
            systemImage: "lock.fill")
        }
      }
      if onOpenSettings != nil || search.allowed.contains(.chatGPT) {
        Divider()
        HStack {
          if search.allowed.contains(.chatGPT), let usage = ChatGPTAuthorization.usageURL {
            Link(destination: usage) {
              HStack(spacing: .ds.spacing.xxs) {
                Text("Manage usage")
                Image(systemName: "arrow.up.right")
                  .font(.ds.caption)
                  .accessibilityHidden(true)
              }
            }
          }
          Spacer()
          if let onOpenSettings {
            Button("Search Settings…") {
              isPresented = false
              onOpenSettings(nil)
            }
            .controlSize(.small)
          }
        }
      }
    }
    .font(.ds.callout)
    .foregroundStyle(Color.ds.textPrimary)
    .frame(width: 255, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.ds.spacing.md)
  }

  @ViewBuilder
  private func providerRow(_ provider: EmojiSearchProvider) -> some View {
    if let result = results.first(where: { $0.provider == provider }) {
      Button {
        isPresented = false
        onShowResults(provider)
      } label: {
        HStack {
          Text(
            provider == .chatGPT && !result.matches.isEmpty
              ? "Using ChatGPT plan" : provider.sourceName)
          Spacer()
          if result.matches.isEmpty {
            Text(status(result)).font(.ds.caption)
          }
          Image(systemName: "chevron.forward")
            .font(.ds.caption.weight(.semibold))
            .foregroundStyle(Color.ds.textSecondary)
        }
        .frame(minHeight: EmojiPickerMetrics.actionSize)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(provider.disclosure)
      .accessibilityLabel("Show " + provider.title)
      .accessibilityValue(status(result))
    } else {
      Text(provider.sourceName).help(provider.disclosure)
    }
  }

  private func status(_ result: EmojiSearchProviderResult) -> String {
    if result.isPending || result.isLoading { return "Searching…" }
    if result.failure != nil { return "View issue" }
    return result.matches.isEmpty ? "No results" : "Show results"
  }
}
