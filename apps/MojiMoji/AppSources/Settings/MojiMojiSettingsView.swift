import AccessibilitySupport
import AppKit
import Carbon.HIToolbox
import DesignSystem
import ServiceManagement
import SwiftUI

struct MojiMojiSettingsView: View {
  static let windowIdentifier = NSUserInterfaceItemIdentifier("MojiMoji.Settings")
  @Bindable var settings: AppSettings
  @Bindable var launchAtLogin: LaunchAtLogin
  let clearHistory: () -> Void
  let setShortcutRecording: (Bool) -> Void
  @State private var recording = false
  @State private var keyboardMonitor: Any?
  @State private var shortcutError: String?
  @State private var recordingWindowNumber: Int?
  @State private var hasAccessibility = AccessibilityPermission.isGranted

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
  @Binding var searchConnection: EmojiSearchProvider?
  @State private var confirmsClearHistory = false
  let library: StickerLibraryModel
  let genmojiLibrary: StickerLibraryModel
  let onCreateGenmoji: ((CGRect) -> Void)?
  let onSearchCredentialsChanged: (EmojiSearchProvider) async -> Void
  var multilingualModel: EmojiMultilingualModelStore? = nil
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
            settings: settings, connection: $searchConnection,
            onCredentialsChanged: onSearchCredentialsChanged,
            multilingualModel: multilingualModel,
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
    { _ in
      hasAccessibility = AccessibilityPermission.isGranted
      launchAtLogin.refresh()
    }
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
          .help("Start a search with the text selected when you open the picker.")
        Picker("Default skin tone", selection: $settings.defaultSkinTone) {
          ForEach(DefaultSkinTone.allCases) { tone in
            Text(tone.hand).tag(tone).accessibilityLabel(tone.label)
          }
        }
        .pickerStyle(.segmented)
      }
      Section {
        launchAtLoginRow
        LabeledContent("Accessibility") {
          Image(systemName: hasAccessibility ? "checkmark.circle.fill" : "exclamationmark.circle")
            .foregroundStyle(hasAccessibility ? Color.ds.success : Color.ds.textPrimary)
            .accessibilityHidden(true)
          Text(hasAccessibility ? "Allowed" : "Not allowed")
            .foregroundStyle(Color.ds.textPrimary)
          Button("System Settings…", action: openAccessibilitySettings)
            .accessibilityLabel("Open Accessibility Settings")
        }
        .help("Accessibility lets Moji Moji open at the cursor and insert emoji in other apps.")
        if library.needsHistoryRecovery {
          Label(
            "Clear unreadable history to save recents again.",
            systemImage: "exclamationmark.triangle")
        }
        LabeledContent("Recents") {
          Button("Clear…") { confirmsClearHistory = true }
            .accessibilityLabel("Clear Recents")
        }
      }
    }
    .formStyle(.grouped)
    .confirmationDialog(
      "Clear recents?", isPresented: $confirmsClearHistory, titleVisibility: .visible
    ) {
      Button("Clear Recents", role: .destructive, action: clearHistory)
    } message: {
      Text("Saved items and favorites will stay.")
    }
  }

  private var launchAtLoginRow: some View {
    Group {
      switch launchAtLogin.status {
      case .enabled, .notRegistered, .notFound:
        Toggle("Launch at login", isOn: $launchAtLogin.isEnabled)
          .help("Open Moji Moji in the menu bar when you log in to your Mac.")
        if launchAtLogin.changeFailed {
          LabeledContent("Couldn’t update the login item.") { loginItemsButton }
        }
      default:
        LabeledContent {
          loginItemsButton
        } label: {
          Text("Launch at login")
          if launchAtLogin.status == .requiresApproval {
            Text("Allow Moji Moji to run in the background in System Settings.")
          } else {
            Text("Unavailable")
          }
        }
      }
    }
    .onAppear { launchAtLogin.refresh() }
  }

  private var loginItemsButton: some View {
    Button("Login Items…", action: SMAppService.openSystemSettingsLoginItems)
      .accessibilityLabel("Open Login Items Settings")
  }

  private func openAccessibilitySettings() {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    {
      NSWorkspace.shared.open(url)
    }
  }

  private func startRecording() {
    stopRecording()
    recording = true
    recordingWindowNumber = NSApp.keyWindow?.windowNumber
    setShortcutRecording(true)
    keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      if event.keyCode == UInt16(kVK_Escape) { stopRecording(); return nil }
      let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      guard !flags.intersection([.command, .control, .option]).isEmpty else {
        shortcutError = "Include Command, Control or Option."
        return nil
      }
      var modifiers: UInt32 = 0
      for (flag, carbon) in [
        (NSEvent.ModifierFlags.command, cmdKey), (.control, controlKey), (.option, optionKey),
        (.shift, shiftKey)
      ] where flags.contains(flag) {
        modifiers |= UInt32(carbon)
      }
      let key =
        event.keyCode == UInt16(kVK_Space)
        ? "Space" : (event.charactersIgnoringModifiers?.uppercased() ?? "Key \(event.keyCode)")
      settings.openShortcut = .init(
        keyCode: UInt32(event.keyCode), carbonModifiers: modifiers, displayKey: key)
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
