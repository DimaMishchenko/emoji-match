import AppKit
import Carbon.HIToolbox
import Foundation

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
        "Couldn’t listen for shortcuts (\(status)). Open Emoji Match from the menu bar.")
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
        EventHotKeyID(signature: emojiMatchShortcutSignature, id: systemShortcutIdentifier),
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
private let emojiMatchShortcutSignature = fourCharCode("EMAT")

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
    hotKeyID.signature == emojiMatchShortcutSignature,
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
