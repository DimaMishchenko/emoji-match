import CoreGraphics
import Foundation

/// Wait briefly for the native window to appear. Once it is stable, check only
/// that window and use a slower cadence. Disappearance still needs confirmation.
nonisolated struct GenmojiMonitor {
  enum Action: Equatable {
    case wait, retry, advance, cancel, timeout
  }

  private var retried = false
  private var appearedAt: Duration?
  private var missing = 0
  private var remainingAttempts: Int

  init(canPrefill: Bool) {
    remainingAttempts = canPrefill ? 8 : 0
  }

  var delay: Duration {
    if appearedAt == nil || missing > 0 || remainingAttempts > 0 { return .milliseconds(100) }
    return .milliseconds(500)
  }

  mutating func stopPrefilling() { remainingAttempts = 0 }

  mutating func observe(visible: Bool, elapsed: Duration) -> Action {
    if visible {
      let start = appearedAt ?? elapsed
      appearedAt = start
      missing = 0
      if elapsed - start > .seconds(2) { stopPrefilling() }
      guard remainingAttempts > 0 else { return .wait }
      remainingAttempts -= 1
      return .advance
    }
    if appearedAt != nil {
      missing += 1
      return missing >= 3 ? .cancel : .wait
    }
    if elapsed >= .seconds(5) { return .timeout }
    if !retried, elapsed >= .milliseconds(500) {
      retried = true
      return .retry
    }
    return .wait
  }

  struct Window: Equatable {
    let owner: pid_t
    let id: CGWindowID
  }

  /// WindowServer metadata can be slow. Nothing in this scan needs AppKit or
  /// access to the user's window contents.
  @concurrent static func visibleWindow(owners: Set<pid_t>, previous: Window?) async -> Window? {
    guard !owners.isEmpty, !Task.isCancelled else { return nil }
    return autoreleasepool {
      if let previous, owners.contains(previous.owner),
        let row =
          (CGWindowListCopyWindowInfo(.optionIncludingWindow, previous.id)
          as? [[String: Any]])?
          .first,
        row[kCGWindowIsOnscreen as String] as? Bool == true,
        window(row, owners: owners) == previous
      {
        return previous
      }
      let rows =
        CGWindowListCopyWindowInfo(
          [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
      for row in rows {
        if let match = window(row, owners: owners) { return match }
      }
      return nil
    }
  }

  private static func window(_ row: [String: Any], owners: Set<pid_t>) -> Window? {
    guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, owners.contains(pid),
      let id = row[kCGWindowNumber as String] as? CGWindowID,
      let bounds = row[kCGWindowBounds as String] as? [String: CGFloat],
      (bounds["Width"] ?? 0) >= 250, (bounds["Height"] ?? 0) >= 200
    else { return nil }
    return Window(owner: pid, id: id)
  }
}
