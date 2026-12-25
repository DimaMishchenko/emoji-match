import AccessibilitySupport
import AppKit

enum AccessibilitySettings {
  @discardableResult
  static func open() -> Bool {
    if #available(macOS 27.3, *) {
      AccessibilityPermission.requestIfNeeded()
    } else {
      _ = AccessibilityPermission.status
    }
    guard
      let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    else { return false }
    return NSWorkspace.shared.open(url)
  }
}
