import AppKit
import ApplicationServices

struct ManualAccessibilityWarmup {
  private var warmed: [pid_t: NSRunningApplication] = [:]

  mutating func prepare(_ target: NSRunningApplication) -> Bool {
    let pid = target.processIdentifier
    if let previous = warmed[pid], previous == target, !previous.isTerminated { return false }
    warmed = warmed.filter { !$0.value.isTerminated }
    warmed[pid] = target
    let element = AXUIElementCreateApplication(pid)
    for attribute in ["AXManualAccessibility", "AXEnhancedUserInterface"] {
      AXUIElementSetAttributeValue(element, attribute as CFString, kCFBooleanTrue)
    }
    return true
  }
}
