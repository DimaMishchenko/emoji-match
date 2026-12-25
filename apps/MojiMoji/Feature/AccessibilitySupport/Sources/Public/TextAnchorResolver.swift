import AppKit
import ApplicationServices

/// Resolves the best available accessibility anchor for the currently focused text input.
public enum TextAnchorResolver {
  private static var warmup = ManualAccessibilityWarmup()

  /// Read an available caret immediately. Only retry misses while the original app owns focus.
  public static func anchorRect() async -> CGRect? {
    guard AccessibilityPermission.isGranted, let target = NSWorkspace.shared.frontmostApplication
    else {
      return nil
    }
    let fresh = warmup.prepare(target)
    let locator = TextAnchorLocator()
    return await resolve(
      fresh: fresh,
      isCurrent: { !target.isTerminated && NSWorkspace.shared.frontmostApplication == target },
      read: { locator.anchorRect() },
      pause: { try await Task.sleep(for: $0) })
  }

  static func resolve(
    fresh: Bool, isCurrent: () -> Bool, read: () -> CGRect?, pause: (Duration) async throws -> Void
  ) async -> CGRect? {
    guard !Task.isCancelled, isCurrent() else { return nil }
    if let rect = read() { return isCurrent() ? rect : nil }
    // Never pump the main run loop inside an AX read. Chromium may publish its tree asynchronously.
    let waits: [Duration] = fresh ? [.milliseconds(35), .milliseconds(90)] : [.milliseconds(25)]
    for delay in waits {
      do { try await pause(delay) } catch { return nil }
      guard !Task.isCancelled, isCurrent() else { return nil }
      if let rect = read() { return isCurrent() ? rect : nil }
    }
    return nil
  }
}
