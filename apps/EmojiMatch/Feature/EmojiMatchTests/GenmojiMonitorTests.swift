import Testing

@testable import EmojiMatch

struct GenmojiMonitorTests {
  @Test func startupRetriesOnceAndUsesElapsedTime() {
    var monitor = GenmojiMonitor(canPrefill: true)
    #expect(monitor.delay == .milliseconds(100))
    #expect(monitor.observe(visible: false, elapsed: .milliseconds(499)) == .wait)
    #expect(monitor.observe(visible: false, elapsed: .milliseconds(540)) == .retry)
    #expect(monitor.observe(visible: false, elapsed: .seconds(4)) == .wait)
    #expect(monitor.observe(visible: false, elapsed: .seconds(5)) == .timeout)
  }

  @Test func stablePresentationSlowsDownAndConfirmsDisappearance() {
    for canPrefill in [true, false] {
      var monitor = GenmojiMonitor(canPrefill: canPrefill)
      let action = monitor.observe(visible: true, elapsed: .milliseconds(150))
      #expect(action == (canPrefill ? .advance : .wait))
      monitor.stopPrefilling()
      #expect(monitor.delay == .milliseconds(500))
      #expect(monitor.observe(visible: false, elapsed: .seconds(8)) == .wait)
      #expect(monitor.delay == .milliseconds(100))
      #expect(monitor.observe(visible: true, elapsed: .seconds(9)) == .wait)
      #expect(monitor.delay == .milliseconds(500))
      #expect(monitor.observe(visible: false, elapsed: .seconds(10)) == .wait)
      #expect(monitor.observe(visible: false, elapsed: .milliseconds(10_100)) == .wait)
      #expect(monitor.observe(visible: false, elapsed: .milliseconds(10_200)) == .cancel)
    }
  }

  @Test func promptAttemptsAreBoundedByCountAndAge() {
    var busy = GenmojiMonitor(canPrefill: true)
    for check in 1...8 {
      #expect(busy.observe(visible: true, elapsed: .milliseconds(check * 100)) == .advance)
    }
    #expect(busy.observe(visible: true, elapsed: .seconds(1)) == .wait)
    #expect(busy.delay == .milliseconds(500))
    var delayed = GenmojiMonitor(canPrefill: true)
    #expect(delayed.observe(visible: true, elapsed: .milliseconds(300)) == .advance)
    #expect(delayed.observe(visible: true, elapsed: .seconds(3)) == .wait)
    #expect(delayed.delay == .milliseconds(500))
  }
}
