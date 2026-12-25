import DesignSystem
import SwiftUI

extension NSWindow {
  func showOnboardingContent<Content: View>(_ rootView: Content, size: CGSize) {
    let container = NSView(frame: .init(origin: .zero, size: size))
    let host = NSHostingView(rootView: rootView)
    host.sizingOptions = []
    host.safeAreaRegions = []
    host.frame = container.bounds
    host.autoresizingMask = [.width, .height]
    container.addSubview(host)
    contentView = container
    setFrame(.init(origin: frame.origin, size: size), display: false)
  }
}

struct OnboardingPage<Content: View>: View {
  let onBack: (() -> Void)?
  private let content: Content

  init(onBack: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
    self.onBack = onBack
    self.content = content()
  }

  var body: some View {
    content
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(.horizontal, 48)
      .padding(.top, 51)
      .padding(.bottom, 29)
      .overlay(alignment: .topLeading) {
        if let onBack {
          Button(action: onBack) {
            Image(systemName: "chevron.backward")
              .font(.system(size: 14, weight: .semibold))
              .frame(width: 28, height: 28)
              .onboardingCard(cornerRadius: 14)
              .contentShape(.circle)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Back")
          .keyboardShortcut("[", modifiers: .command)
          .help("Back")
          .padding(.leading, 82)
          .padding(.top, 3)
        }
      }
  }
}

struct OnboardingHeading: View {
  let title: String
  let subtitle: String?

  init(_ title: String, subtitle: String? = nil) {
    self.title = title
    self.subtitle = subtitle
  }

  var body: some View {
    VStack(spacing: .ds.spacing.sm) {
      Text(title)
        .font(.system(size: 34, weight: .bold, design: .rounded))
        .tracking(-0.75)
        .accessibilityAddTraits(.isHeader)
      if let subtitle {
        Text(subtitle)
          .font(.system(size: 17))
          .foregroundStyle(.secondary)
          .lineSpacing(2)
          .frame(maxWidth: 416)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .multilineTextAlignment(.center)
  }
}

struct OnboardingAppIcon: View {
  let size: CGFloat

  var body: some View {
    Image(nsImage: NSApp.applicationIconImage)
      .resizable()
      .interpolation(.high)
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

struct OnboardingPrimaryButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    OnboardingButton(configuration: configuration, primary: true)
  }
}

struct OnboardingSecondaryButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    OnboardingButton(configuration: configuration, primary: false)
  }
}

private struct OnboardingButton: View {
  let configuration: ButtonStyleConfiguration
  let primary: Bool
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hovered = false

  var body: some View {
    let light = primary == (colorScheme == .dark)
    let ink = Color(red: 0.065, green: 0.125, blue: 0.24)
    configuration.label
      .font(.system(size: 15, weight: .semibold))
      .foregroundStyle(light ? ink : Color.white)
      .padding(.horizontal, primary ? 25 : 21)
      .frame(minWidth: primary ? 139 : nil, minHeight: 44)
      .background((light ? Color.white : ink).opacity(primary ? 1 : 0.82), in: .capsule)
      .overlay {
        if !primary {
          Capsule().strokeBorder(.white.opacity(light ? 0.8 : 0.25), lineWidth: 1)
        }
      }
      .contentShape(.capsule)
      .shadow(color: .black.opacity(primary ? 0.12 : 0.065), radius: 8, y: 4)
      .opacity(isEnabled ? 1 : 0.46)
      .brightness(hovered && isEnabled ? (light ? -0.035 : 0.08) : 0)
      .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
      .onHover { hovered = $0 }
  }
}

extension View {
  func onboardingCard(cornerRadius: CGFloat = 18) -> some View {
    modifier(OnboardingCard(cornerRadius: cornerRadius))
  }
}

private struct OnboardingCard: ViewModifier {
  let cornerRadius: CGFloat
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceTransparency) private var opaque

  func body(content: Content) -> some View {
    let dark = scheme == .dark
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    content.background {
      shape
        .fill(
          (dark ? Color(red: 0.09, green: 0.14, blue: 0.25) : .white).opacity(opaque ? 1 : 0.78)
        )
        .overlay(shape.strokeBorder(.white.opacity(dark ? 0.18 : 0.82)))
        .shadow(.ds.raised)
    }
  }
}

struct OnboardingBackground: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let dark = scheme == .dark
    let sky =
      dark
      ? [Color(red: 0.07, green: 0.22, blue: 0.46), Color(red: 0.075, green: 0.11, blue: 0.26)]
      : [Color(red: 0.55, green: 0.79, blue: 0.99), Color(red: 0.89, green: 0.9, blue: 1)]
    let light = dark ? Color(red: 0.33, green: 0.43, blue: 0.82).opacity(0.7) : .white.opacity(0.83)
    let peach = dark ? Color.pink.opacity(0.18) : Color(red: 1, green: 0.9, blue: 0.81)
    let violet = dark ? Color.purple.opacity(0.5) : Color(red: 0.88, green: 0.72, blue: 0.96)

    GeometryReader { proxy in
      let width = proxy.size.width
      let height = proxy.size.height
      ZStack {
        LinearGradient(colors: sky, startPoint: .topLeading, endPoint: .bottomTrailing)
        RadialGradient(
          colors: [light, .clear], center: .init(x: 0.53, y: 0.08),
          startRadius: 0, endRadius: width * 0.62)
        RadialGradient(
          colors: [peach, .clear], center: .init(x: 0, y: 1.04),
          startRadius: 0, endRadius: width * 0.72)
        RadialGradient(
          colors: [violet, .clear], center: .init(x: 1.03, y: 1.04),
          startRadius: 0, endRadius: width * 0.68)
        ForEach([false, true], id: \.self) { right in
          Ellipse()
            .fill(.white.opacity(0.035))
            .stroke(.white.opacity(dark ? 0.2 : 0.55), lineWidth: 1)
            .frame(width: width * 1.7, height: height * 1.39)
            .rotationEffect(.degrees(right ? -25 : 26))
            .position(x: width * (right ? 0.92 : -0.03), y: height * (right ? 1.36 : 1.29))
        }
      }
      .frame(width: width, height: height)
      .clipped()
    }
    .ignoresSafeArea()
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
