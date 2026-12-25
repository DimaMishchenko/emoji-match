import DesignSystem
import SwiftUI

struct OnboardingCloudView: View {
  let settings: AppSettings
  @Binding var checkpoint: OnboardingCloudCheckpoint
  let services: EmojiSearchServices
  let onBack: () -> Void
  let onFinish: () -> Void

  var body: some View {
    switch checkpoint {
    case .intro:
      OnboardingPage(onBack: onBack) {
        CloudIntro(
          onLocal: {
            settings.keepSearchLocal()
            onFinish()
          },
          onChatGPT: { checkpoint = .chatGPT(.luna) },
          onAPI: { checkpoint = .api($0, from: nil) })
      }
    case .chatGPT(let model), .review(_, let model), .notice(_, let model):
      OnboardingChatGPTView(
        plan: OnboardingPlan(settings: settings), preferred: model, checkpoint: $checkpoint,
        onFinish: onFinish)
    case .api(let api, let origin):
      OnboardingAPIKeyView(
        settings: settings, api: api, services: services,
        onBack: { checkpoint = origin.map(OnboardingCloudCheckpoint.chatGPT) ?? .intro },
        onFinish: onFinish
      )
      .id(api)
    }
  }
}

private struct CloudIntro: View {
  let onLocal: () -> Void
  let onChatGPT: () -> Void
  let onAPI: (OnboardingAPI) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.appearsActive) private var active
  @State private var secondPair = false

  private var rotating: Bool { active && !reduceMotion && !voiceOver }

  var body: some View {
    VStack(spacing: .ds.spacing.xs) {
      OnboardingHeading("Cloud search", subtitle: "For the oddly specific stuff.")
      VStack(spacing: .ds.spacing.md) {
        if secondPair {
          example("nah bro is straight up cappin", emoji: "🤥")
          example("o7 in the squad chat", emoji: "🫡", outgoing: true)
        } else {
          example("just here for the drama, give me the spectator snack", emoji: "🍿")
          example("matched, texted for a week, then completely ghosted", emoji: "👻", outgoing: true)
        }
      }
      .frame(width: 446, height: 207)
      .task(id: rotating) {
        while rotating {
          do { try await Task.sleep(for: .seconds(4)) } catch { return }
          guard rotating else { return }
          withAnimation(.easeInOut(duration: .ds.motion.emphasis)) { secondPair.toggle() }
        }
      }
      Text("Use a plan or API key you already have.")
        .foregroundStyle(.secondary)
      HStack(spacing: .ds.spacing.xs) {
        Button(action: onChatGPT) {
          HStack(spacing: 6) {
            Image("ChatGPTMark")
            Text("ChatGPT")
          }
        }
        ForEach(OnboardingAPI.allCases, id: \.self) { api in
          Button {
            onAPI(api)
          } label: {
            HStack(spacing: 6) {
              ProviderMark(api: api, size: 23)
              Text(api.provider.sourceName)
            }
          }
        }
      }
      .buttonStyle(.borderless)
      .tint(.primary)
      .font(.system(size: 16, weight: .semibold))
      HStack(spacing: .ds.spacing.sm) {
        Button("Keep it local", action: onLocal)
          .buttonStyle(OnboardingSecondaryButtonStyle())
        Button("Set up cloud search", action: onChatGPT)
          .buttonStyle(OnboardingPrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
      }
      .padding(.top, .ds.spacing.xl)
    }
    .padding(.bottom, .ds.spacing.xs)
  }

  private func example(_ query: String, emoji: String, outgoing: Bool = false) -> some View {
    let shape = UnevenRoundedRectangle(
      topLeadingRadius: 22, bottomLeadingRadius: outgoing ? 22 : 7,
      bottomTrailingRadius: outgoing ? 7 : 22, topTrailingRadius: 22)
    let reply = Text(verbatim: emoji).font(.system(size: 58)).frame(width: 75, height: 75)
    return HStack(spacing: 14) {
      if outgoing { reply }
      Text(verbatim: query)
        .font(.system(size: 17))
        .multilineTextAlignment(.leading)
        .foregroundStyle(outgoing ? Color.white : .primary)
        .padding(.vertical, .ds.spacing.sm)
        .padding(.horizontal, 18)
        .frame(maxWidth: 278)
        .background {
          if outgoing {
            shape.fill(.blue.gradient)
          } else {
            shape.fill(.regularMaterial)
          }
        }
        .shadow(.ds.raised)
      if !outgoing { reply }
    }
    .frame(maxWidth: .infinity, alignment: outgoing ? .trailing : .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: "\(query)  \(emoji)"))
    .transition(.opacity.combined(with: .offset(y: 6)))
  }
}

struct ProviderMark: View {
  let api: OnboardingAPI
  let size: CGFloat

  var body: some View {
    Group {
      if api == .openAI {
        Image("ChatGPTMark").resizable().scaledToFit()
      } else {
        Path { path in
          let scale = size / 24
          func polygon(_ points: [(CGFloat, CGFloat)]) {
            path.addLines(points.map { CGPoint(x: $0.0 * scale, y: $0.1 * scale) })
            path.closeSubpath()
          }
          polygon([(17.304, 3.541), (13.632, 3.541), (20.328, 20.459), (24, 20.459)])
          polygon([
            (6.696, 3.541), (0, 20.459), (3.744, 20.459), (5.114, 16.906), (12.119, 16.906),
            (13.488, 20.459), (17.232, 20.459), (10.536, 3.541)
          ])
          polygon([(6.325, 13.764), (8.616, 7.819), (10.908, 13.764)])
        }
        .fill(style: FillStyle(eoFill: true))
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

struct CloudPrivacyButton: View {
  var api: OnboardingAPI?
  @State private var isPresented = false

  private var provider: EmojiSearchProvider { api?.provider ?? .chatGPT }

  var body: some View {
    Button("Cloud privacy", systemImage: "info.circle") { isPresented.toggle() }
      .font(.system(size: 18))
      .buttonStyle(.plain)
      .foregroundStyle(.secondary)
      .labelStyle(.iconOnly)
      .help("What gets sent?")
      .popover(isPresented: $isPresented, arrowEdge: .bottom) {
        VStack(alignment: .leading, spacing: .ds.spacing.md) {
          Text("What goes to \(provider.shortName)?").font(.ds.title3.bold())
          Text(
            "After a short pause, Moji Moji sends your search and language. This includes selected text in the picker and your edits."
          )
          Text("Moji Moji excludes your clipboard, surrounding text and history.")
          if let api, let url = api.billingURL {
            Link("Review \(api.name) API billing", destination: url)
          }
        }
        .font(.ds.body)
        .multilineTextAlignment(.leading)
        .frame(width: 285, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.ds.spacing.lg)
      }
      .padding(.top, .ds.spacing.md)
      .padding(.trailing, .ds.spacing.lg)
  }
}
