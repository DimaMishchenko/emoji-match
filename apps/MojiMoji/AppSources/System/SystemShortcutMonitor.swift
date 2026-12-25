import AppKit
import Carbon.HIToolbox
import Foundation

extension AppSettings.Shortcut {
  static let modifiers: [(NSEvent.ModifierFlags, Int, String)] = [
    (.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"),
    (.command, cmdKey, "⌘")
  ]

  var isCloseOrQuitCommand: Bool {
    carbonModifiers == UInt32(cmdKey) && (displayKey == "W" || displayKey == "Q")
  }

  static func recorded(from event: NSEvent) -> Self? {
    let flags = event.modifierFlags
    guard !flags.intersection([.command, .control, .option]).isEmpty else { return nil }
    let keys = modifiers.filter { flags.contains($0.0) }
    let name: String
    switch Int(event.keyCode) {
    case kVK_Space: name = "Space"
    case kVK_Return, kVK_ANSI_KeypadEnter: name = "Return"
    case kVK_Tab: name = "Tab"
    case kVK_Delete: name = "⌫"
    case kVK_ForwardDelete: name = "⌦"
    case kVK_LeftArrow: name = "←"
    case kVK_RightArrow: name = "→"
    case kVK_DownArrow: name = "↓"
    case kVK_UpArrow: name = "↑"
    default:
      guard let character = event.charactersIgnoringModifiers?.first else { return nil }
      if let value = character.unicodeScalars.first?.value,
        (UInt32(NSF1FunctionKey)...UInt32(NSF35FunctionKey)).contains(value)
      {
        name = "F\(value - UInt32(NSF1FunctionKey) + 1)"
      } else {
        guard !character.isWhitespace,
          character.unicodeScalars.allSatisfy({
            ![.control, .format, .privateUse].contains($0.properties.generalCategory)
          })
        else { return nil }
        name = character.uppercased()
      }
    }
    return Self(
      keyCode: UInt32(event.keyCode), carbonModifiers: keys.reduce(0) { $0 | UInt32($1.1) },
      displayKey: name)
  }
}

final class SystemShortcutMonitor {
  var onRegistrationChanged: ((String?) -> Void)?
  var onShortcutRestored: ((AppSettings.Shortcut) -> Void)?
  private var lastWorking: AppSettings.Shortcut?
  var isSuspended = false {
    didSet {
      guard isSuspended != oldValue else { return }
      if isSuspended { unregisterHotKey() } else { registerHotKey() }
    }
  }
  private var eventHandler: EventHandlerRef?
  private var hotKey: EventHotKeyRef?
  var isRegistered: Bool { hotKey != nil }
  private var isStarted = false
  private var onKeyDown: (() -> Void)?
  private var requested = AppSettings.Shortcut.defaultOpen
  var shortcut: AppSettings.Shortcut {
    get { requested }
    set {
      guard requested != newValue else { return }
      requested = newValue
      guard isStarted else { return }

      unregisterHotKey()
      registerHotKey()
    }
  }

  func start(onKeyDown: @escaping () -> Void) {
    guard !isStarted else {
      self.onKeyDown = onKeyDown
      return
    }

    self.onKeyDown = onKeyDown

    var eventSpec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard),
      eventKind: UInt32(kEventHotKeyPressed)
    )

    let userData = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

    let status = InstallEventHandler(
      GetApplicationEventTarget(),
      systemShortcutEventHandler,
      1,
      &eventSpec,
      userData,
      &eventHandler
    )

    guard status == noErr, eventHandler != nil else {
      onRegistrationChanged?(
        "Couldn’t listen for shortcuts (\(status)). Open Moji Moji from the menu bar.")
      return
    }
    isStarted = true
    registerHotKey()
  }

  fileprivate func handleHotKey() {
    onKeyDown?()
  }

  private func registerHotKey() {
    guard isStarted, !isSuspended, hotKey == nil else { return }
    let outcome = Self.bind(requested, restoring: lastWorking) { candidate in
      var ref: EventHotKeyRef?
      let status = RegisterEventHotKey(
        candidate.keyCode, candidate.carbonModifiers,
        EventHotKeyID(signature: mojiMojiShortcutSignature, id: systemShortcutIdentifier),
        GetApplicationEventTarget(), 0, &ref)
      guard status == noErr, let ref else { return false }
      hotKey = ref
      return true
    }
    if let registered = outcome.registered {
      lastWorking = registered
      if registered != requested {
        requested = registered
        onShortcutRestored?(registered)
      }
    }
    onRegistrationChanged?(outcome.error)
  }

  static func bind(
    _ requested: AppSettings.Shortcut, restoring previous: AppSettings.Shortcut?,
    register: (AppSettings.Shortcut) -> Bool
  ) -> (registered: AppSettings.Shortcut?, error: String?) {
    if register(requested) { return (requested, nil) }
    if let previous, previous != requested, register(previous) {
      return (previous, "\(requested.label) is unavailable. Restored \(previous.label).")
    }
    return (nil, "Couldn’t register \(requested.label). Choose another shortcut in Settings.")
  }

  private func unregisterHotKey() {
    guard let hotKey else {
      return
    }

    UnregisterEventHotKey(hotKey)
    self.hotKey = nil
  }

  deinit {
    if let hotKey {
      UnregisterEventHotKey(hotKey)
    }

    if let eventHandler {
      RemoveEventHandler(eventHandler)
    }
  }
}

private let systemShortcutIdentifier: UInt32 = 1
private let mojiMojiShortcutSignature = fourCharCode("MOJI")

private let systemShortcutEventHandler: EventHandlerUPP = { _, event, userData in
  guard let event else {
    return noErr
  }

  var hotKeyID = EventHotKeyID()
  let status = GetEventParameter(
    event,
    EventParamName(kEventParamDirectObject),
    EventParamType(typeEventHotKeyID),
    nil,
    MemoryLayout<EventHotKeyID>.size,
    nil,
    &hotKeyID
  )

  guard status == noErr,
    hotKeyID.signature == mojiMojiShortcutSignature,
    hotKeyID.id == systemShortcutIdentifier
  else {
    return noErr
  }

  guard let userData else {
    return noErr
  }

  let monitor = Unmanaged<SystemShortcutMonitor>.fromOpaque(userData).takeUnretainedValue()
  Task { @MainActor in
    monitor.handleHotKey()
  }

  return noErr
}

private func fourCharCode(_ string: StaticString) -> OSType {
  string.withUTF8Buffer { buffer in
    buffer.reduce(into: OSType(0)) { result, byte in
      result = (result << 8) | OSType(byte)
    }
  }
}
