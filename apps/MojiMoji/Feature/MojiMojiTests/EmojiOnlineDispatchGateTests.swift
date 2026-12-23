import Foundation
import Synchronization
import Testing

@testable import MojiMoji

struct EmojiOnlineDispatchGateTests {
  @Test func rejectedCredentialsStayBlockedUntilKeyActuallyChanges() async throws {
    let gate = EmojiOnlineDispatchGate(minimumSpacing: 0)
    let admission = try await gate.waitToDispatch(credential: "synthetic-a")
    await gate.record(EmojiSearchIssue(.rejectedCredential), admission: admission)
    for _ in 0..<3 {
      await #expect(throws: EmojiSearchIssue(.rejectedCredential)) {
        try await gate.waitToDispatch(credential: "synthetic-a")
      }
    }
    let changed = try await gate.waitToDispatch(credential: "synthetic-b")
    await gate.record(EmojiSearchIssue(.insufficientPermission), admission: admission)
    try await gate.waitToDispatch(credential: "synthetic-b")
    await gate.record(EmojiSearchIssue(.insufficientPermission), admission: changed)
    await gate.resumeAfterBillingReview()
    await #expect(throws: EmojiSearchIssue(.insufficientPermission)) {
      try await gate.waitToDispatch(credential: "synthetic-b")
    }
  }

  @Test(arguments: [EmojiSearchIssue.Kind.quotaExceeded, .billingProblem])
  func billingPauseNeedsExplicitResumeOrAChangedKeyAndIgnoresStaleFailures(
    _ kind: EmojiSearchIssue.Kind
  ) async throws {
    let clock = GateClock()
    let gate = EmojiOnlineDispatchGate(minimumSpacing: 0, now: { clock.now })
    let original = try await gate.waitToDispatch(credential: "original")
    let quota = EmojiSearchIssue(kind)
    await gate.record(quota, admission: original)
    clock.advance(86_400)
    #expect(await gate.isPausedForBilling)
    await #expect(throws: quota) { try await gate.waitToDispatch(credential: "original") }
    await gate.resumeAfterBillingReview()
    await gate.record(quota, admission: original)
    #expect(await gate.isPausedForBilling == false)
    let fresh = try await gate.waitToDispatch(credential: "original")
    await gate.record(quota, admission: fresh)
    try await gate.waitToDispatch(credential: "replacement")
    await gate.record(quota, admission: fresh)
    #expect(await gate.isPausedForBilling == false)
  }

  @Test func quotaResumeDoesNotOverrideATemporaryRateLimit() async throws {
    let clock = GateClock()
    let gate = EmojiOnlineDispatchGate(minimumSpacing: 0, now: { clock.now })
    let admission = try await gate.waitToDispatch(credential: "key")
    let rateLimit = EmojiSearchIssue(.rateLimited, retryAt: clock.now.addingTimeInterval(60))
    await gate.record(rateLimit, admission: admission)
    await gate.record(EmojiSearchIssue(.quotaExceeded), admission: admission)
    await gate.resumeAfterBillingReview()
    await #expect(throws: rateLimit) { try await gate.waitToDispatch(credential: "key") }
    clock.advance(60)
    try await gate.waitToDispatch(credential: "key")
  }

  @Test func rateLimitHasNoRetryAndSurvivesPickerRecreation() async throws {
    let clock = GateClock()
    let gate = EmojiOnlineDispatchGate(minimumSpacing: 0, now: { clock.now })
    let admission = try await gate.waitToDispatch(credential: "synthetic-a")
    let issue = EmojiSearchIssue(.rateLimited, retryAt: clock.now.addingTimeInterval(3600))
    await gate.record(issue, admission: admission)
    await #expect(throws: issue) { try await gate.waitToDispatch(credential: "synthetic-a") }
    clock.advance(3599)
    await #expect(throws: issue) { try await gate.waitToDispatch(credential: "synthetic-a") }
    clock.advance(1)
    let later = try await gate.waitToDispatch(credential: "synthetic-a")
    await gate.record(EmojiSearchIssue(.rateLimited), admission: later)
    await #expect(throws: EmojiSearchIssue(.rateLimited, retryAt: clock.now.addingTimeInterval(60)))
    {
      try await gate.waitToDispatch(credential: "synthetic-a")
    }
  }

  @Test func spacingWaitIsCancelableAndDoesNotBecomeARetry() async throws {
    let clock = GateClock()
    let waits = Mutex<[Duration]>([])
    let gate = EmojiOnlineDispatchGate(
      minimumSpacing: 1, now: { clock.now }, monotonicNow: { clock.instant },
      sleep: { duration in
        waits.withLock { $0.append(duration) }
        throw CancellationError()
      })
    try await gate.waitToDispatch(credential: "synthetic-a")
    await #expect(throws: CancellationError.self) {
      try await gate.waitToDispatch(credential: "synthetic-a")
    }
    #expect(waits.withLock { $0 } == [.seconds(1)])
    clock.advance(1)
    try await gate.waitToDispatch(credential: "synthetic-a")
    #expect(waits.withLock { $0.count } == 1)
  }

  @Test func spacingRechecksRejectionAfterSuspension() async throws {
    let clock = GateClock()
    let waiter = GateWaiter()
    let gate = EmojiOnlineDispatchGate(
      minimumSpacing: 1, now: { clock.now }, monotonicNow: { clock.instant },
      sleep: { _ in await waiter.wait() })
    let admission = try await gate.waitToDispatch(credential: "synthetic-a")
    let pending = Task { try await gate.waitToDispatch(credential: "synthetic-a") }
    try await waiter.waitForSuspension()
    await gate.record(EmojiSearchIssue(.rejectedCredential), admission: admission)
    await waiter.resume()
    await #expect(throws: EmojiSearchIssue(.rejectedCredential)) { try await pending.value }
  }

  @Test func cancelledRequestCannotResetRejectionOfTheCurrentKey() async throws {
    let gate = EmojiOnlineDispatchGate(minimumSpacing: 0)
    let admission = try await gate.waitToDispatch(credential: "current")
    await gate.record(EmojiSearchIssue(.rejectedCredential), admission: admission)
    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await gate.waitToDispatch(credential: "previous")
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    await #expect(throws: EmojiSearchIssue(.rejectedCredential)) {
      try await gate.waitToDispatch(credential: "current")
    }
  }

  @Test func replacingCredentialsInvalidatesWaitingRequestsEvenForTheSameKey() async throws {
    let clock = GateClock()
    let waiter = GateWaiter()
    let gate = EmojiOnlineDispatchGate(
      monotonicNow: { clock.instant }, sleep: { _ in await waiter.wait() })
    try await gate.waitToDispatch(credential: "original")
    let pending = Task { try await gate.waitToDispatch(credential: "original") }
    try await waiter.waitForSuspension()
    await gate.credentialsDidChange()
    clock.advance(1)
    await waiter.resume()
    await #expect(throws: CancellationError.self) { try await pending.value }
    clock.advance(1)
    try await gate.waitToDispatch(credential: "original")
  }

  @Test func explicitCredentialWriteClearsOnlyAuthAndIgnoresOldResponses() async throws {
    let clock = GateClock()
    let gate = EmojiOnlineDispatchGate(minimumSpacing: 0, now: { clock.now })
    let old = try await gate.waitToDispatch(credential: "synthetic-a")
    await gate.record(EmojiSearchIssue(.rejectedCredential), admission: old)
    await gate.credentialsDidChange()
    let fresh = try await gate.waitToDispatch(credential: "synthetic-a")
    await gate.record(EmojiSearchIssue(.insufficientPermission), admission: old)
    try await gate.waitToDispatch(credential: "synthetic-a")
    await gate.record(
      EmojiSearchIssue(.rateLimited, retryAt: clock.now.addingTimeInterval(3600)), admission: fresh)
    await gate.credentialsDidChange()
    await #expect(
      throws: EmojiSearchIssue(.rateLimited, retryAt: clock.now.addingTimeInterval(3600))
    ) {
      try await gate.waitToDispatch(credential: "synthetic-a")
    }
  }

  @Test func dispatchSpacingIgnoresForwardAndBackwardWallClockJumps() async throws {
    let clock = GateClock()
    let waits = Mutex<[Duration]>([])
    let gate = EmojiOnlineDispatchGate(
      minimumSpacing: 1, now: { clock.now }, monotonicNow: { clock.instant },
      sleep: { duration in
        waits.withLock { $0.append(duration) }
        throw CancellationError()
      })
    try await gate.waitToDispatch(credential: "synthetic-a")
    for adjustment in [3600.0, -7200.0] {
      clock.jumpWallClock(adjustment)
      await #expect(throws: CancellationError.self) {
        try await gate.waitToDispatch(credential: "synthetic-a")
      }
    }
    #expect(waits.withLock { $0 } == [.seconds(1), .seconds(1)])
    clock.advance(1)
    try await gate.waitToDispatch(credential: "synthetic-a")
    #expect(waits.withLock { $0.count } == 2)
  }

}

nonisolated private final class GateClock: Sendable {
  private let date = Mutex(Date(timeIntervalSince1970: 1000))
  private let monotonic = Mutex(ContinuousClock.now)
  var now: Date { date.withLock { $0 } }
  var instant: ContinuousClock.Instant { monotonic.withLock { $0 } }
  func jumpWallClock(_ seconds: TimeInterval) { date.withLock { $0.addTimeInterval(seconds) } }
  func advance(_ seconds: TimeInterval) {
    jumpWallClock(seconds)
    monotonic.withLock { $0 = $0.advanced(by: .seconds(seconds)) }
  }
}

private actor GateWaiter {
  private var continuation: CheckedContinuation<Void, Never>?
  func wait() async { await withCheckedContinuation { continuation = $0 } }
  func resume() { continuation?.resume(); continuation = nil }
  func waitForSuspension() async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while continuation == nil {
      if ContinuousClock.now > deadline { throw URLError(.timedOut) }
      try await Task.sleep(for: .milliseconds(1))
    }
  }
}
