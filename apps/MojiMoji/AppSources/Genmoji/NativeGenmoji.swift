import AppKit
import ApplicationServices
import FoundationModels
import ImagePlayground

enum NativeGenmoji {
  enum Availability {
    case available, needsAppleIntelligence, unavailable
  }

  static var availability: Availability {
    guard NativePickerSupport.enabled, GenmojiCaptureSession.creatorAvailable else {
      return .unavailable
    }
    if SystemLanguageModel.default.availability == .unavailable(.appleIntelligenceNotEnabled) {
      return .needsAppleIntelligence
    }
    return ImagePlaygroundViewController.isAvailable ? .available : .unavailable
  }

  static func openIntelligenceSettings() {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")
    else {
      return
    }
    NSWorkspace.shared.open(url)
  }

  static func advanceCreator(prompt: String, owner: pid_t, isCurrent: () -> Bool) -> Bool {
    guard !prompt.isEmpty, isCurrent() else { return true }
    let app = AXUIElementCreateApplication(owner)
    let deadline = ContinuousClock.now.advanced(by: .milliseconds(24))
    var remaining = 128
    func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
      guard remaining > 0, ContinuousClock.now < deadline else { return nil }
      remaining -= 1
      AXUIElementSetMessagingTimeout(element, 0.02)
      var value: CFTypeRef?
      guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
        return nil
      }
      return value
    }
    func children(of element: AXUIElement) -> [AXUIElement] {
      guard let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement],
        children.count <= 96
      else { return [] }
      return children
    }
    func field(in element: AXUIElement, depth: Int) -> AXUIElement? {
      guard depth < 10 else { return nil }
      if attribute(element, kAXRoleAttribute) as? String == kAXTextFieldRole { return element }
      for child in children(of: element) {
        if let field = field(in: child, depth: depth + 1) { return field }
      }
      return nil
    }
    func frame(of element: AXUIElement) -> CGRect? {
      guard let position = attribute(element, kAXPositionAttribute),
        let size = attribute(element, kAXSizeAttribute),
        CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
      else { return nil }
      var origin = CGPoint.zero
      var dimensions = CGSize.zero
      guard AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &origin),
        AXValueGetValue(unsafeBitCast(size, to: AXValue.self), .cgSize, &dimensions)
      else { return nil }
      return CGRect(origin: origin, size: dimensions)
    }
    guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement],
      windows.count <= 16
    else { return false }
    for window in windows {
      for popover in children(of: window)
      where attribute(popover, kAXRoleAttribute) as? String == kAXPopoverRole {
        for content in children(of: popover) {
          let children = children(of: content)
          if let search = children.first(where: {
            attribute($0, kAXRoleAttribute) as? String == kAXTextFieldRole
          }), let searchFrame = frame(of: search) {
            guard
              let button = children.first(where: {
                guard attribute($0, kAXRoleAttribute) as? String == kAXButtonRole,
                  let buttonFrame = frame(of: $0)
                else { return false }
                return buttonFrame.minX >= searchFrame.maxX
                  && abs(buttonFrame.midY - searchFrame.midY) < 2
              })
            else { continue }
            guard let text = attribute(search, kAXValueAttribute) as? String else { return false }
            guard text.isEmpty, isCurrent() else { return true }
            AXUIElementPerformAction(button, kAXPressAction as CFString)
            return false
          }
          guard let contentFrame = frame(of: content), contentFrame.height >= 480 else { continue }
          guard let field = field(in: content, depth: 0) else { continue }
          guard let value = attribute(field, kAXValueAttribute) as? String else { return false }
          guard value.isEmpty, isCurrent() else { return true }
          guard
            AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
              == .success, let latest = attribute(field, kAXValueAttribute) as? String
          else { return false }
          guard latest.isEmpty, isCurrent() else { return true }
          return AXUIElementSetAttributeValue(
            field, kAXValueAttribute as CFString, prompt as CFString)
            == .success
        }
      }
    }
    return false
  }
}
