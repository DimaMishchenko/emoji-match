import ApplicationServices

public enum AccessibilityPermission {
  public static var isGranted: Bool { AXIsProcessTrusted() }
}
