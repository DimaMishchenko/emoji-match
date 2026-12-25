import AccessibilitySupport
import AppKit
import Carbon.HIToolbox
import DesignSystem
import SwiftUI

struct MojiMojiSettingsView: View {
  static let windowIdentifier = NSUserInterfaceItemIdentifier("MojiMoji.Settings")
  @Bindable var settings: AppSettings
  let launchAtLogin: LaunchAtLogin
  let restoreAccess: (() -> Void)?
  let replayOnboarding: () -> Void
  let clearHistory: () -> Void
  let setShortcutRecording: (Bool) -> Void
  @State private var recording = false
  @State private var keyboardMonitor: Any?
  @State private var shortcutError: String?
  @State private var recordingWindowNumber: Int?
  @State private var accessibilityStatus = AccessibilityPermission.status
  @State private var failedToOpenAccessibility = false

  enum Page: String, CaseIterable, Identifiable {
    case general = "General"
    case search = "Search"
    case stickers = "Stickers"
    case genmoji = "Genmoji"

    var id: Self { self }
    var symbol: String {
      switch self {
      case .general: "gearshape"
      case .search: "magnifyingglass"
      case .stickers: "square.grid.2x2"
      case .genmoji: "apple.intelligence"
      }
    }
  }

  @Binding var page: Page?
  @Binding var searchDestination: EmojiSearchSettingsDestination?
  @State private var confirmsClearHistory = false
  let library: StickerLibraryModel
  let genmojiLibrary: StickerLibraryModel
  let onCreateGenmoji: ((CGRect) -> Void)?
  let searchServices: EmojiSearchServices
  let onRemoveMultilingualModel: () async throws -> Void

  var body: some View {
    NavigationSplitView(columnVisibility: .constant(.all)) {
      List(Page.allCases, selection: $page) { page in
        NavigationLink(value: page) {
          Label(page.rawValue, systemImage: page.symbol)
        }
      }
      .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 220)
      .toolbar(removing: .sidebarToggle)
      .accessibilityLabel(Text(.appName))
    } detail: {
      Group {
        switch page ?? .general {
        case .general: generalSettings
        case .search:
          EmojiSearchSettingsView(
            settings: settings, destination: $searchDestination,
            searchServices: searchServices,
            onRemoveMultilingualModel: onRemoveMultilingualModel)
        case .stickers: StickerLibrarySettingsView(model: library)
        case .genmoji:
          StickerLibrarySettingsView(model: genmojiLibrary, onCreateGenmoji: onCreateGenmoji)
        }
      }
      .id(page)
      .navigationTitle((page ?? .general).rawValue)
    }
    .frame(minWidth: 740, minHeight: 520)
    .onChange(of: page) { _, _ in stopRecording() }
    .onDisappear { stopRecording() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) {
      notification in
      if (notification.object as? NSWindow)?.windowNumber == recordingWindowNumber {
        stopRecording()
      }
    }
    .onReceive(
      NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)
    ) { _ in stopRecording() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in refreshSystemSettings() }
  }

  private var generalSettings: some View {
    Form {
      Section("Picker") {
        LabeledContent("Keyboard shortcut") {
          Button(recording ? "Press a shortcut…" : settings.openShortcut.label) { startRecording() }
            .accessibilityLabel("Record opening shortcut")
            .accessibilityValue(recording ? "Press a shortcut" : settings.openShortcut.label)
            .help("Change the keyboard shortcut")
          if recording {
            Button("Cancel", action: stopRecording)
          } else if settings.openShortcut != .defaultOpen {
            Button("Reset") { settings.openShortcut = .defaultOpen }
              .help("Restore \(AppSettings.Shortcut.defaultOpen.label)")
          }
        }
        if let error = shortcutError ?? settings.registrationError {
          Label(error, systemImage: "exclamationmark.triangle")
            .foregroundStyle(Color.ds.danger)
        }
        Toggle("Search selected text", isOn: $settings.prefillSelectedText)
          .help(
            "Open the picker with your selection. Cloud providers can receive the text and edits."
          )
        Picker("Default skin tone", selection: $settings.defaultSkinTone) {
          ForEach(DefaultSkinTone.allCases) { tone in
            Text(tone.hand).tag(tone).accessibilityLabel(tone.label)
          }
        }
        .pickerStyle(.segmented)
      }
      Section {
        Toggle(
          "Launch at login",
          isOn: Binding(get: { launchAtLogin.isEnabled }, set: launchAtLogin.setEnabled)
        )
        .disabled(!launchAtLogin.canRegister)
        .help("Start Moji Moji when you log in to your Mac.")
        if launchAtLogin.needsApproval {
          LabeledContent("Approval required") {
            Button("Open Login Items…", action: launchAtLogin.openLoginItems)
          }
        } else if let error = launchAtLogin.errorMessage {
          Label(error, systemImage: "exclamationmark.triangle")
            .foregroundStyle(Color.ds.danger)
        }
        LabeledContent("Accessibility") {
          Image(
            systemName: accessibilityStatus == .granted
              ? "checkmark.circle.fill" : "exclamationmark.circle"
          )
          .foregroundStyle(
            accessibilityStatus == .granted ? Color.ds.success : Color.ds.textPrimary
          )
          .accessibilityHidden(true)
          Text(accessibilityStatusText)
            .foregroundStyle(Color.ds.textPrimary)
          if #available(macOS 27.3, *), accessibilityStatus != .granted, let restoreAccess {
            Button("Restore Access…", action: restoreAccess)
          } else {
            Button("System Settings…") {
              failedToOpenAccessibility = !AccessibilitySettings.open()
            }
            .accessibilityLabel("Open Accessibility Settings")
          }
        }
        .help("Accessibility lets Moji Moji open at the cursor and insert emoji in other apps.")
        if failedToOpenAccessibility {
          Label(
            "Open Privacy & Security in System Settings.", systemImage: "exclamationmark.triangle"
          )
          .foregroundStyle(Color.ds.danger)
        }
        if library.needsHistoryRecovery {
          Label(
            "Clear unreadable history to save recents again.",
            systemImage: "exclamationmark.triangle")
        }
        LabeledContent("Recents") {
          Button("Clear…") { confirmsClearHistory = true }
            .accessibilityLabel("Clear Recents")
        }
        LabeledContent("Onboarding") {
          Button("Replay…") {
            stopRecording()
            replayOnboarding()
          }
          .accessibilityLabel("Replay onboarding")
          .help("Run setup again with your current settings.")
        }
      }
    }
    .formStyle(.grouped)
    .onAppear(perform: refreshSystemSettings)
    .confirmationDialog(
      "Clear recents?", isPresented: $confirmsClearHistory, titleVisibility: .visible
    ) {
      Button("Clear Recents", role: .destructive, action: clearHistory)
    } message: {
      Text("Saved items and favorites will stay.")
    }
  }

  private var accessibilityStatusText: String {
    switch accessibilityStatus {
    case .granted: "Allowed"
    case .limited: "Limited"
    case .notGranted: "Not allowed"
    }
  }

  private func refreshSystemSettings() {
    accessibilityStatus = AccessibilityPermission.status
    if accessibilityStatus == .granted { failedToOpenAccessibility = false }
    launchAtLogin.refresh()
  }

  private func startRecording() {
    stopRecording()
    recording = true
    recordingWindowNumber = NSApp.keyWindow?.windowNumber
    setShortcutRecording(true)
    keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      if event.keyCode == UInt16(kVK_Escape) { stopRecording(); return nil }
      guard let shortcut = AppSettings.Shortcut.recorded(from: event) else {
        shortcutError = "Include Command, Control or Option."
        return nil
      }
      if shortcut.isCloseOrQuitCommand {
        stopRecording()
        return event
      }
      settings.openShortcut = shortcut
      stopRecording()
      return nil
    }
  }

  private func stopRecording() {
    shortcutError = nil
    if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
    keyboardMonitor = nil
    recording = false
    recordingWindowNumber = nil
    setShortcutRecording(false)
  }
}
