import ApplicationServices
import Foundation
import Testing

@testable import AccessibilitySupport

struct AccessibilityPermissionTests {
  @Test func genericTrustCannotSubstituteForFullAccess() {
    typealias Status = AccessibilityPermission.Status
    #expect(Status.scoped(allApplications: false, anyApplication: false) == .notGranted)
    #expect(Status.scoped(allApplications: false, anyApplication: true) == .limited)
    #expect(Status.scoped(allApplications: true, anyApplication: true) == .granted)
    #expect(Status.scoped(allApplications: true, anyApplication: false) == .granted)
  }

  @Test func onlyExplicitRequestsPromptAndEveryScopedCheckRequiresAllApplications() {
    for prompt in [false, true] {
      let options = AccessibilityPermission.options(prompt: prompt) as NSDictionary
      let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
      #expect(options[promptKey] as? Bool == prompt)
      if #available(macOS 27.3, *) {
        let target = options[kAXTrustedCheckOptionTargetBundleIdentifier as String] as? String
        #expect(target == (kAXTrustedCheckTargetAllApplications as String))
      } else {
        #expect(options.count == 1)
      }
    }
  }
}
