import ApplicationServices

public enum AccessibilityPermission {
  public enum Status: Equatable {
    case granted
    case limited
    case notGranted

    static func scoped(allApplications: Bool, anyApplication: @autoclosure () -> Bool) -> Self {
      if allApplications { return .granted }
      return anyApplication() ? .limited : .notGranted
    }
  }

  public static var status: Status {
    if #available(macOS 27.3, *) {
      return .scoped(
        allApplications: AXIsProcessTrustedWithOptions(options(prompt: false)),
        anyApplication: AXIsProcessTrusted())
    }
    return AXIsProcessTrusted() ? .granted : .notGranted
  }

  public static var isGranted: Bool {
    status == .granted
  }

  @discardableResult
  public static func requestIfNeeded() -> Status {
    guard !isGranted else {
      return .granted
    }

    AXIsProcessTrustedWithOptions(options(prompt: true))
    return status
  }

  static func options(prompt: Bool) -> CFDictionary {
    var options: [String: Any] = [
      kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt
    ]
    if #available(macOS 27.3, *) {
      options[kAXTrustedCheckOptionTargetBundleIdentifier as String] =
        kAXTrustedCheckTargetAllApplications as String
    }
    return options as CFDictionary
  }
}
