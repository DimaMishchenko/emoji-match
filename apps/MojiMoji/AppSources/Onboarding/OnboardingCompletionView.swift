import DesignSystem
import SwiftUI

struct OnboardingCompletionView: View {
  let emoji: String
  let shortcut: AppSettings.Shortcut
  let showsSelectionTip: Bool
  let departing: Bool
  let onDone: (OnboardingPick?) -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @State private var choiceFrame = CGRect.zero
  @State private var lensFrame: CGRect?
  @State private var appeared = false
  @State private var phase = LessonPhase.idle

  private var still: Bool { reduceMotion || voiceOver || !OnboardingMotion.canAnimate }
  private var showingLesson: Bool { showsSelectionTip && (still || phase != .idle) }

  var body: some View {
    OnboardingPage {
      VStack(spacing: 0) {
        VStack(spacing: 0) {
          chosenEmoji
          Text(showingLesson && !still ? "One last tip." : "You’re all set.")
            .font(.system(size: 38, weight: .bold, design: .rounded))
            .tracking(-1)
            .contentTransition(.opacity)
            .accessibilityAddTraits(.isHeader)
            .scaleEffect(showingLesson ? 0.86 : 1)
            .padding(.top, showingLesson ? 17 : .ds.spacing.xl)
          shortcutHint
            .padding(.top, 22)
          if showingLesson {
            SearchLesson(phase: still ? .still : phase, departing: departing, lensFrame: $lensFrame)
              .accessibilityElement(children: .ignore)
              .accessibilityLabel(
                "The picker finds a magnifying glass for the selected word search. Return replaces the word with the emoji."
              )
              .padding(.top, 28)
              .transition(.opacity.combined(with: .offset(y: 18)))
          }
        }
        .opacity(departing ? 0 : 1)
        .animation(.easeOut(duration: 0.18), value: departing)
        .padding(.top, showingLesson ? -14 : 53)
        .animation(still ? nil : .smooth(duration: 0.5), value: showingLesson)

        Spacer(minLength: 0)
        Button("Done", action: finish)
          .buttonStyle(OnboardingPrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
      }
      .padding(.bottom, 19)
    }
    .task(id: still || departing) {
      if !departing { await playLesson() }
    }
  }

  private func finish() {
    guard !departing else { return }
    guard !still, !choiceFrame.isEmpty else { onDone(nil); return }
    onDone(OnboardingPick(emoji: emoji, choice: choiceFrame, magnifier: lensFrame))
  }

  private var chosenEmoji: some View {
    Text(verbatim: emoji)
      .font(.system(size: 122))
      .fixedSize()
      .frame(width: 122, height: 122)
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .global)
      } action: {
        choiceFrame = $0
      }
      .shadow(.ds.floating)
      .background(alignment: .bottom) {
        Ellipse()
          .fill(.black.opacity(0.13))
          .frame(width: 96, height: 13)
          .blur(radius: 8)
      }
      .scaleEffect(appeared || still ? 1 : 0.45)
      .opacity(appeared || still ? 1 : 0.1)
      .offset(y: appeared || still ? 0 : .ds.spacing.md)
      .scaleEffect(showingLesson ? 0.6 : 1)
      .frame(height: showingLesson ? 75 : 130)
      .handOffToOverlay(departing)
      .accessibilityLabel("You picked \(emoji).")
  }

  private var shortcutHint: some View {
    HStack(spacing: 6) {
      if !showingLesson { Text("Use") }
      HStack(spacing: .ds.spacing.xxs) {
        ForEach(shortcut.keycaps.indices, id: \.self) { index in
          LessonKey(
            label: shortcut.keycaps[index], pressed: !still && phase == .shortcut,
            delay: Double(index) * 0.075)
        }
      }
      .font(.system(size: 15, weight: .medium))
      Text(showingLesson ? "also searches selected text." : "wherever you type.")
    }
    .font(.system(size: 17, weight: .medium))
    .foregroundStyle(.secondary)
    .lineLimit(1)
    .minimumScaleFactor(0.8)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(
      showingLesson
        ? "\(spokenShortcut) also searches selected text."
        : "Use \(spokenShortcut) wherever you type.")
  }

  private var spokenShortcut: String {
    let names = ["⌃": "Control", "⌥": "Option", "⇧": "Shift", "⌘": "Command"]
    return shortcut.keycaps.map { names[$0] ?? $0 }.joined(separator: ", ")
  }

  private func playLesson() async {
    phase = .idle
    guard !still else { return }
    withAnimation(.spring(duration: 0.7, bounce: 0.22)) { appeared = true }
    guard showsSelectionTip else { return }
    let steps: [(Duration, LessonPhase)] = [
      (.seconds(3), .prompt),
      (.milliseconds(1450), .selected),
      (.milliseconds(900), .shortcut),
      (.milliseconds(720), .picker),
      (.milliseconds(1350), .accept),
      (.milliseconds(530), .replaced)
    ]
    for (delay, next) in steps {
      do {
        try await Task.sleep(for: delay)
      } catch { return }
      phase = next
    }
  }
}

private extension View {
  func handOffToOverlay(_ departing: Bool) -> some View {
    opacity(departing ? 0 : 1)
      .animation(.linear(duration: 0.024).delay(0.036), value: departing)
  }
}

private enum LessonPhase {
  case idle, prompt, selected, shortcut, picker, accept, replaced, still
}

private struct SearchLesson: View {
  let phase: LessonPhase
  let departing: Bool
  @Binding var lensFrame: CGRect?

  private var selected: Bool { phase != .prompt && phase != .idle }
  private var showingPicker: Bool { phase == .picker || phase == .accept }
  private var replaced: Bool { phase == .replaced }

  var body: some View {
    HStack(spacing: 6) {
      Text("Let’s")
      Text("search")
        .fixedSize()
        .padding(2)
        .background {
          RoundedRectangle(cornerRadius: 4)
            .fill(.blue.opacity(0.32))
            .scaleEffect(x: selected ? 1 : 0, anchor: .leading)
            .animation(.easeInOut(duration: .ds.motion.emphasis), value: selected)
        }
        .opacity(replaced ? 0 : 1)
        .animation(.easeOut(duration: 0.12), value: replaced)
        .frame(width: replaced ? 43 : 78)

      if phase == .still {
        Text("🔍")
          .font(.system(size: 40))
          .padding(.leading, .ds.spacing.lg)
      }
    }
    .font(.system(size: phase == .still ? 22 : 25, weight: .medium))
    .tracking(-0.6)
    .padding(.horizontal, 26)
    .frame(height: 69)
    .onboardingCard()
    .animation(.spring(duration: 0.45, bounce: 0.22), value: replaced)
    .overlay(alignment: .top) {
      if showingPicker {
        picker
          .offset(x: 69, y: 85)
          .transition(.scale(scale: 0.93, anchor: .top).combined(with: .opacity))
      }
    }
    .animation(.spring(duration: 0.32, bounce: 0.18), value: showingPicker)
    .overlay {
      if showingPicker || replaced {
        Text(verbatim: "🔍")
          .font(.system(size: 40))
          .fixedSize()
          .frame(width: 40, height: 40)
          .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
          } action: {
            lensFrame = $0
          }
          .scaleEffect(replaced ? 1 : 0.7)
          .offset(x: replaced ? 29 : -2, y: replaced ? 0 : 108)
          .animation(.spring(duration: 0.38, bounce: 0.12), value: replaced)
          .handOffToOverlay(departing)
      }
    }
  }

  private var picker: some View {
    VStack(spacing: 5) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .foregroundStyle(.secondary)
        Text("search")
        Spacer()
      }
      .font(.system(size: 14))
      .padding(.horizontal, 9)
      .frame(height: 27)
      .background(.primary.opacity(0.06), in: Capsule())
      HStack {
        RoundedRectangle(cornerRadius: 10)
          .fill(.blue.opacity(0.18))
          .frame(width: 40, height: 36)
        Spacer()
        LessonKey(label: "return", pressed: phase == .accept)
          .font(.system(size: 13, weight: .medium))
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, .ds.spacing.xs)
    .frame(width: 202)
    .onboardingCard()
    .shadow(.ds.raised)
  }
}

private struct LessonKey: View {
  let label: String
  let pressed: Bool
  var delay: Double = 0

  var body: some View {
    Text(verbatim: label)
      .foregroundStyle(pressed ? Color.white : Color.ds.textPrimary)
      .padding(.horizontal, 7)
      .frame(minWidth: 27, minHeight: 24)
      .background(
        pressed ? Color.blue : Color.clear,
        in: RoundedRectangle(cornerRadius: 6)
      )
      .onboardingCard(cornerRadius: 6)
      .offset(y: pressed ? 3 : 0)
      .animation(.easeOut(duration: 0.13).delay(pressed ? delay : 0), value: pressed)
  }
}
