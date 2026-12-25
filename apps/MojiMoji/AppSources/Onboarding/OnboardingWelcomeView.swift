import DesignSystem
import SwiftUI

struct OnboardingWelcomeView: View {
  let motion: OnboardingMotion.Timeline?
  let isVisible: Bool
  let onSelect: () -> Void
  let onContinue: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @State private var selectedIndex: Int?
  @State private var rotationID = 0

  private static let examples = [
    SearchExample(term: "hello", results: ["👋"]),
    SearchExample(term: "cat", results: ["🐈", "🐱", "🐈‍⬛"]),
    SearchExample(term: "trees", results: ["🌳", "🌲", "🌴"]),
    SearchExample(term: "rizz", results: ["😉", "😏"]),
    SearchExample(term: "aww", results: ["🥹"]),
    SearchExample(term: "ship it", results: ["🚀"])
  ]

  private var index: Int { selectedIndex ?? 0 }
  private var allowsAnimation: Bool { !reduceMotion && !voiceOver && OnboardingMotion.canAnimate }
  private var canRotate: Bool { isVisible && motion == nil && allowsAnimation }

  var body: some View {
    let time = motion?.elapsed ?? 3
    OnboardingPage {
      VStack(spacing: 0) {
        HStack(spacing: 6) {
          OnboardingAppIcon(size: 35)
          Text(.appName)
            .font(.system(size: 17, weight: .semibold))
        }
        .greet(at: time, start: 1.77)
        Text("Find the emoji you mean.")
          .font(.system(size: 41, weight: .bold, design: .rounded))
          .tracking(-1)
          .accessibilityAddTraits(.isHeader)
          .padding(.top, .ds.spacing.sm)
          .greet(at: time, start: 1.84)

        Spacer()
        SearchPreview(
          example: Self.examples[index], animated: selectedIndex != nil && allowsAnimation,
          motion: motion
        )
        .id(index)
        .greet(at: time, start: 1.69)
        .accessibilityHidden(true)
        .padding(.top, 6)
        exampleButtons
          .padding(.top, 41)
        Spacer()

        Button("Continue", action: onContinue)
          .buttonStyle(OnboardingPrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
          .greet(at: time, start: 2.01)
      }
      .padding(.top, 17)
      .padding(.bottom, .ds.spacing.xl)
    }
    .task(id: canRotate ? rotationID : nil) {
      guard canRotate else { return }
      while !Task.isCancelled {
        do {
          try await Task.sleep(for: .milliseconds(selectedIndex == nil ? 1000 : 1600))
        } catch { return }
        selectedIndex = (index + 1) % Self.examples.count
      }
    }
  }

  private var exampleButtons: some View {
    HStack(spacing: 10) {
      ForEach(Self.examples.indices, id: \.self) { position in
        let example = Self.examples[position]
        let selected = position == index
        Button {
          onSelect()
          selectedIndex = position
          rotationID += 1
        } label: {
          Text(verbatim: example.term)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(selected ? Color.ds.link : Color.ds.textPrimary)
            .padding(.horizontal, .ds.spacing.md)
            .frame(minWidth: 67, minHeight: 40)
            .background(selected ? Color.blue.opacity(0.13) : Color.clear, in: Capsule())
            .onboardingCard(cornerRadius: 20)
            .overlay {
              if selected {
                Capsule().strokeBorder(Color.blue.opacity(0.65), lineWidth: .ds.stroke.regular)
              }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .greet(at: motion?.elapsed ?? 3, start: 1.89 + 0.027 * Double(position))
        .accessibilityValue(Text(verbatim: example.results.joined(separator: " ")))
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Search examples")
  }
}

private extension View {
  func greet(at time: TimeInterval, start: TimeInterval) -> some View {
    opacity(MotionCurve.smooth(time, start, start + 0.25))
      .offset(y: 15 * (1 - MotionCurve.smooth(time, start, start + 0.32)))
      .allowsHitTesting(time >= start)
  }
}

private struct SearchExample {
  let term: String
  let results: [String]

  var emojiSize: CGFloat {
    switch results.count {
    case 1: 70
    case 2: 66
    default: 54
    }
  }
}

private struct SearchPreview: View {
  let example: SearchExample
  let animated: Bool
  let motion: OnboardingMotion.Timeline?
  @State private var typed = ""

  private var query: String {
    if let motion {
      let count = Int(MotionCurve.progress(motion.elapsed, 1.76, 2.12) * Double(example.term.count))
      return String(example.term.prefix(count))
    }
    return animated ? typed : example.term
  }

  private var ready: Bool { query == example.term }

  var body: some View {
    HStack(spacing: 13) {
      Image(systemName: "magnifyingglass")
        .font(.system(size: 24, weight: .semibold))
        .foregroundStyle(.secondary)
      Text(verbatim: query)
        .font(.system(size: 34, weight: .medium))
        .tracking(-0.9)
        .overlay(alignment: .trailing) {
          Capsule()
            .fill(.blue)
            .frame(width: 2, height: 34)
            .offset(x: 6)
            .opacity(ready ? 0 : 1)
            .animation(animated && ready ? .easeOut(duration: .ds.motion.quick) : nil, value: ready)
        }
      Spacer(minLength: 0)
      HStack(spacing: .ds.spacing.md) {
        ForEach(example.results.indices, id: \.self) { index in
          Text(verbatim: example.results[index])
            .font(.system(size: example.emojiSize))
            .fixedSize()
            .frame(width: example.emojiSize)
            .shadow(color: .black.opacity(0.12), radius: 8, y: 7)
            .onGeometryChange(for: CGPoint.self) { proxy in
              let frame = proxy.frame(in: .global)
              return CGPoint(x: frame.midX, y: frame.midY)
            } action: {
              motion?.handTarget = $0
            }
            .opacity(ready && motion == nil ? 1 : 0)
            .scaleEffect(ready || motion != nil ? 1 : 0.63)
            .offset(y: ready || motion != nil ? 0 : 10)
            .animation(revealAnimation(for: index), value: ready)
        }
      }
    }
    .padding(.leading, 28)
    .padding(.trailing, .ds.spacing.xl)
    .frame(width: 468, height: 90)
    .onboardingCard(cornerRadius: 45)
    .shadow(.ds.raised)
    .task(id: animated) {
      guard animated else { return }
      typed = ""
      for character in example.term {
        do {
          try await Task.sleep(for: .milliseconds(360 / example.term.count))
        } catch { return }
        typed.append(character)
      }
    }
  }

  private func revealAnimation(for index: Int) -> Animation? {
    guard animated && ready else { return nil }
    return .spring(duration: 0.54, bounce: 0.22).delay(0.065 * Double(index))
  }
}
