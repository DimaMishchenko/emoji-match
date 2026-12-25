import AppKit
import Carbon.HIToolbox
import DesignSystem
import SwiftUI

struct OnboardingShortcutView: View {
  let controller: OnboardingController
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var keysDown: Set<String> = []
  @State private var toggled: Set<String> = []
  @State private var matched = false
  @State private var anotherCopyIsRunning = false
  @State private var monitor: Any?

  private var shortcut: AppSettings.Shortcut { controller.settings.openShortcut }

  private var shortcutConflict: Bool {
    !controller.shortcut.isRegistered || (shortcut == .defaultOpen && anotherCopyIsRunning)
  }

  private var hint: String {
    if shortcut == .defaultOpen && anotherCopyIsRunning {
      return "Quit the other copy of Moji Moji to use this shortcut."
    }
    if !controller.shortcut.isRegistered {
      return "This shortcut is unavailable. Choose another in Settings."
    }
    return "You can change this shortcut later in Settings."
  }

  var body: some View {
    OnboardingPage {
      VStack(spacing: 0) {
        OnboardingHeading(
          controller.settings.isReplayingOnboarding ? "Pick an emoji." : "Pick your first emoji.",
          subtitle: shortcutConflict
            ? "Click the keys below to try the picker."
            : "Press these keys together on your keyboard.")
        HStack(spacing: 11) {
          ForEach(shortcut.keycaps.indices, id: \.self) { index in
            let key = shortcut.keycaps[index]
            ShortcutKey(
              key: key, active: matched || keysDown.contains(key) || toggled.contains(key),
              compact: shortcut.keycaps.count > 4
            ) {
              if !toggled.insert(key).inserted { toggled.remove(key) }
              if Set(shortcut.keycaps).isSubset(of: toggled.union(keysDown)) { matched = true }
            }
          }
        }
        .rotation3DEffect(.degrees(9), axis: (x: 1, y: 0, z: 0), perspective: 0.26)
        .padding(.top, 51)
        .padding(.bottom, 56)
        Text(hint)
          .foregroundStyle(.secondary)
          .frame(width: 428)
      }
    }
    .opacity(matched && !reduceMotion ? 0 : 1)
    .animation(matched ? .easeOut(duration: 0.14).delay(0.24) : nil, value: matched)
    .allowsHitTesting(!matched)
    .onAppear {
      monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) {
        event in
        handle(event)
      }
    }
    .onDisappear {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
      if !controller.isKey && !controller.isPracticePickerOpen { clear() }
    }
    .onReceive(NSWorkspace.shared.publisher(for: \.runningApplications)) { applications in
      anotherCopyIsRunning = applications.contains {
        $0.bundleIdentifier == AppIdentity.bundleID && $0 != .current && !$0.isTerminated
      }
    }
    .onChange(of: controller.shortcutPresses) { _, _ in matched = true }
    .task(id: matched) {
      guard matched else { return }
      do { try await Task.sleep(for: .milliseconds(reduceMotion ? 140 : 400)) } catch { return }
      controller.openPracticePicker()
      if !controller.isPracticePickerOpen { clear() }
    }
  }

  private func handle(_ event: NSEvent) -> NSEvent? {
    guard controller.isKey, controller.settings.onboarding.step == .practice else { return event }
    if event.type == .keyDown && event.keyCode == UInt16(kVK_Escape) {
      clear()
      return nil
    }
    guard !matched else { return event }
    let modifiers = AppSettings.Shortcut.modifiers.filter { event.modifierFlags.contains($0.0) }
    keysDown = Set(modifiers.map(\.2))
    guard event.type == .keyDown, UInt32(event.keyCode) == shortcut.keyCode else { return event }
    keysDown.insert(shortcut.displayKey)
    if modifiers.reduce(UInt32.zero, { $0 | UInt32($1.1) }) == shortcut.carbonModifiers {
      matched = true
      return nil
    }
    return event
  }

  private func clear() {
    keysDown = []
    toggled = []
    matched = false
  }
}

private struct ShortcutKey: View {
  let key: String
  let active: Bool
  let compact: Bool
  let action: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hovered = false

  private var modifier: String? {
    switch key {
    case "⌃": "control"
    case "⌘": "command"
    case "⌥": "option"
    case "⇧": "shift"
    default: nil
    }
  }

  var body: some View {
    let width: CGFloat = key == "Space" ? (compact ? 144 : 185) : (compact ? 89 : 102)
    let upper = active ? Color(red: 0.18, green: 0.64, blue: 1) : Color.white
    let lower = active ? Color(red: 0, green: 0.4, blue: 0.91) : Color(white: 0.95)
    let edge = active ? Color.blue : Color(red: 0.67, green: 0.73, blue: 0.83)
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    Button(action: action) {
      ZStack(alignment: .bottom) {
        shape.fill(edge.gradient).frame(height: active ? 83 : 90)
        ZStack {
          shape.fill(LinearGradient(colors: [upper, lower], startPoint: .top, endPoint: .bottom))
          if let modifier {
            VStack(alignment: .trailing) {
              Text(key).font(.system(size: 28, weight: .medium))
              Spacer()
              Text(modifier)
                .font(.system(size: compact ? 13 : 15))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, .ds.spacing.sm)
            .padding(.vertical, 9)
          } else {
            Text(key).font(.system(size: key == "Space" ? 16 : 24, weight: .medium))
              .minimumScaleFactor(0.65)
              .lineLimit(1)
              .padding(.horizontal, .ds.spacing.xs)
              .padding(.top, key == "Space" ? 36 : 0)
          }
        }
        .frame(width: width - 3, height: 79)
        .foregroundStyle(active ? Color.white : Color(red: 0.065, green: 0.125, blue: 0.24))
        .overlay(shape.strokeBorder(.white.opacity(0.68)))
        .padding(.bottom, active ? 3 : 10)
      }
      .frame(width: width, height: 90, alignment: .bottom)
      .overlay {
        if hovered && !active { shape.stroke(Color.blue.opacity(0.65), lineWidth: 2) }
      }
      .shadow(color: .black.opacity(active ? 0.1 : 0.17), radius: active ? 3 : 8, y: active ? 1 : 7)
      .animation(reduceMotion ? nil : .spring(duration: 0.18), value: active)
    }
    .buttonStyle(.plain)
    .onHover { hovered = $0 }
    .accessibilityLabel(modifier ?? key)
    .accessibilityValue(active ? "Pressed" : "Released")
  }
}
