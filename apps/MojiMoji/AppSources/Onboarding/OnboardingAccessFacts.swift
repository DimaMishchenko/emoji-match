import DesignSystem
import SwiftUI

struct PermissionExplanation: View {
  let searchesSelection: Bool
  let onDone: () -> Void

  static var title: String {
    if #available(macOS 27.3, *) { return "Why full access?" }
    return "Why this permission?"
  }

  var body: some View {
    OnboardingPage(onBack: onDone) {
      VStack(spacing: .ds.spacing.xl) {
        OnboardingHeading(Self.title, subtitle: "So you can insert emoji wherever you type.")
        AccessFacts(searchesSelection: searchesSelection, compact: false)
          .frame(width: 532)
        if #available(macOS 27.3, *) {
          Text(AccessFacts.scope)
            .foregroundStyle(.primary.opacity(0.82))
            .frame(width: 370)
            .fixedSize(horizontal: false, vertical: true)
        } else {
          Text("Selected text stays on your Mac by default.")
            .foregroundStyle(.secondary)
        }
        Button("Got it", action: onDone)
          .buttonStyle(OnboardingPrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
      }
    }
  }
}

struct AccessFacts: View {
  static let scope =
    "All five warnings cover one permission. It lets us read and change data across your Mac."

  let searchesSelection: Bool
  let compact: Bool
  @Environment(\.colorScheme) private var scheme

  private var badgeSize: CGFloat { compact ? 28 : 40 }

  private var privacyTint: Color {
    scheme == .dark ? .teal : .teal.mix(with: .black, by: 0.32)
  }

  var body: some View {
    let layout =
      compact
      ? AnyLayout(VStackLayout(spacing: .ds.spacing.sm))
      : AnyLayout(HStackLayout(spacing: .ds.spacing.md))
    layout {
      group("What we do", tint: Color.ds.primary) {
        OnboardingAppIcon(size: badgeSize)
      } rows: {
        fact("cursorarrow.rays", "Find your cursor")
        fact("doc.on.clipboard", "Paste using the clipboard")
        fact(
          "text.magnifyingglass",
          searchesSelection ? "Search selected text" : "Selection search is off"
        )
        .help(
          searchesSelection
            ? "When you open the picker, your selection becomes the search."
            : "Search selected text is off in Settings.")
      }
      group("What we never do", tint: privacyTint) {
        Image(systemName: "hand.raised.fill")
          .font(.system(size: compact ? 13 : 19, weight: .medium))
          .foregroundStyle(.white)
          .frame(width: compact ? 23 : 33, height: compact ? 23 : 33)
          .background(
            Color.teal.mix(with: .black, by: 0.25).gradient,
            in: .rect(cornerRadius: compact ? 6 : 9)
          )
          .frame(width: badgeSize, height: badgeSize)
      } rows: {
        fact("photo", "Scan your photos")
        fact("safari", "Read browsing history")
        fact("keyboard", "Log your keystrokes")
      }
    }
    .multilineTextAlignment(.leading)
    .fixedSize(horizontal: false, vertical: true)
  }

  private func group<Icon: View, Rows: View>(
    _ title: String, tint: Color, @ViewBuilder icon: () -> Icon, @ViewBuilder rows: () -> Rows
  ) -> some View {
    VStack(alignment: .leading, spacing: compact ? .ds.spacing.xs : .ds.spacing.md) {
      HStack(spacing: .ds.spacing.xs) {
        icon().accessibilityHidden(true)
        Text(title)
          .font(.system(size: compact ? 16 : 19, weight: .bold, design: .rounded))
          .accessibilityAddTraits(.isHeader)
      }
      rows()
        .foregroundStyle(tint)
        .padding(.leading, .ds.spacing.xxs)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, compact ? .ds.spacing.md : .ds.spacing.lg)
    .padding(.vertical, compact ? .ds.spacing.sm : .ds.spacing.lg)
    .onboardingCard(cornerRadius: compact ? .ds.radius.lg : 20)
    .accessibilityElement(children: .contain)
  }

  private func fact(_ symbol: String, _ text: String) -> some View {
    HStack(spacing: .ds.spacing.sm) {
      Image(systemName: symbol)
        .font(.system(size: compact ? 14 : 16, weight: .medium))
        .frame(width: 21, height: compact ? 19 : 21)
        .accessibilityHidden(true)
      Text(text)
        .font(.system(size: compact ? 14 : 15))
        .foregroundStyle(Color.ds.textPrimary)
    }
  }
}
