import Foundation
import ServiceManagement
import Testing

@testable import MojiMoji

struct LaunchAtLoginTests {
  @Test(arguments: [SMAppService.Status.notFound, .notRegistered])
  func firstChecklistSuggestsLaunchUntilContinueAndRespectsLaterOptOut(
    status: SMAppService.Status
  ) throws {
    try withDefaults { defaults in
      let items = LoginItems()
      items.status = status
      let login = LaunchAtLogin(defaults: defaults, service: items.service)
      #expect(login.canRegister)
      #expect(login.setupSelection)
      #expect(!login.isEnabled)
      #expect(items.changes.isEmpty)
      #expect(login.enableByDefaultIfNeeded())
      #expect(login.enableByDefaultIfNeeded())
      #expect(login.isEnabled)
      login.setEnabled(false)
      let restored = LaunchAtLogin(defaults: defaults, service: items.service)
      #expect(!restored.setupSelection)
      restored.enableByDefaultIfNeeded()
      #expect(!restored.isEnabled)
      #expect(items.changes == [true, false])
    }
  }

  @Test func turningOffTheProposedDefaultSurvivesQuittingBeforeContinue() throws {
    try withDefaults { defaults in
      let items = LoginItems()
      let login = LaunchAtLogin(defaults: defaults, service: items.service)
      login.setSetupSelection(false)
      #expect(!login.setupSelection)
      let restored = LaunchAtLogin(defaults: defaults, service: items.service)
      #expect(!restored.setupSelection)
      #expect(restored.enableByDefaultIfNeeded())
      #expect(items.changes.isEmpty)
      #expect(!restored.isEnabled)
    }
  }

  @Test func setupEditsWaitForConfirmationEvenWithAnExistingRegistration() throws {
    try withDefaults { defaults in
      let items = LoginItems()
      items.status = .enabled
      let login = LaunchAtLogin(defaults: defaults, service: items.service)
      login.setSetupSelection(false)
      #expect(!login.setupSelection)
      #expect(login.isEnabled)
      let restored = LaunchAtLogin(defaults: defaults, service: items.service)
      #expect(!restored.setupSelection)
      #expect(items.changes.isEmpty)
      #expect(restored.enableByDefaultIfNeeded())
      #expect(items.changes == [false])
      restored.setSetupSelection(true)
      let optedIn = LaunchAtLogin(defaults: defaults, service: items.service)
      #expect(optedIn.setupSelection)
      #expect(!optedIn.isEnabled)
      #expect(optedIn.enableByDefaultIfNeeded())
      #expect(items.changes == [false, true])
    }
  }

  @Test func aSystemDenialOverridesTheProposalWhileTheChecklistIsOpen() throws {
    try withDefaults { defaults in
      let items = LoginItems()
      let login = LaunchAtLogin(defaults: defaults, service: items.service)
      #expect(login.setupSelection)
      items.status = .requiresApproval
      #expect(login.enableByDefaultIfNeeded())
      #expect(!login.setupSelection)
      #expect(!login.canRegister)
      #expect(items.changes.isEmpty)
      #expect(items.visits == 0)
    }
  }

  @Test func systemChangesTakePrecedenceOnReturn() throws {
    try withDefaults { defaults in
      let items = LoginItems()
      items.status = .enabled
      let login = LaunchAtLogin(defaults: defaults, service: items.service)
      login.enableByDefaultIfNeeded()
      #expect(login.isEnabled)
      items.status = .requiresApproval
      login.refresh()
      #expect(!login.isEnabled)
      #expect(login.needsApproval)
      #expect(items.visits == 0)
      login.setEnabled(true)
      #expect(items.visits == 1)
      #expect(!login.isEnabled)
      items.status = .enabled
      login.refresh()
      #expect(login.isEnabled)
      #expect(!login.needsApproval)
      items.status = .notRegistered
      launchAfterReopening(defaults, items)
      #expect(items.changes.isEmpty)
    }
  }

  @Test func approvalRequiredOnFirstLaunchDoesNotTriggerRegistration() throws {
    try withDefaults { defaults in
      let items = LoginItems()
      items.status = .requiresApproval
      let login = LaunchAtLogin(defaults: defaults, service: items.service)
      #expect(!login.canRegister)
      login.setSetupSelection(true)
      #expect(!login.setupSelection)
      login.enableByDefaultIfNeeded()
      #expect(!login.isEnabled)
      #expect(login.needsApproval)
      #expect(login.errorMessage == nil)
      #expect(items.visits == 0)
      #expect(items.changes.isEmpty)
    }
  }

  @Test(arguments: [SMAppService.Status.notFound, .notRegistered, .enabled, .requiresApproval])
  func existingLoginPreferenceSurvivesFirstSetup(status: SMAppService.Status) throws {
    try withDefaults { defaults in
      defaults.set(true, forKey: AppIdentity.bundleID + ".settings.didConfigureLaunchAtLogin")
      let items = LoginItems()
      items.status = status
      let login = LaunchAtLogin(defaults: defaults, service: items.service)
      #expect(login.setupSelection == (status == .enabled))
      #expect(login.enableByDefaultIfNeeded())
      #expect(items.changes.isEmpty)
      if status == .notRegistered {
        login.setSetupSelection(true)
        #expect(login.enableByDefaultIfNeeded())
        #expect(items.changes == [true])
      }
    }
  }

  @Test func registrationThatRequiresApprovalTracksTheSystemDecision() throws {
    try withDefaults { defaults in
      let items = LoginItems()
      items.requiresApproval = true
      let login = LaunchAtLogin(defaults: defaults, service: items.service)
      #expect(!login.enableByDefaultIfNeeded())
      #expect(!login.isEnabled)
      #expect(login.needsApproval)
      #expect(login.errorMessage == nil)
      items.status = .enabled
      login.refresh()
      #expect(login.isEnabled)
      items.status = .requiresApproval
      login.refresh()
      #expect(!login.isEnabled)
      #expect(items.changes == [true])
    }
  }

  @Test func failedRegistrationRequiresDeliberateRetryAndNeverInventsAChange() throws {
    try withDefaults { defaults in
      let items = LoginItems()
      items.fails = true
      let login = LaunchAtLogin(defaults: defaults, service: items.service)
      #expect(!login.enableByDefaultIfNeeded())
      #expect(!login.isEnabled)
      #expect(login.errorMessage != nil)
      #expect(login.enableByDefaultIfNeeded())
      launchAfterReopening(defaults, items)
      #expect(items.changes == [true])
      items.fails = false
      login.setEnabled(true)
      #expect(login.isEnabled)
      #expect(login.errorMessage == nil)
      items.fails = true
      login.setEnabled(false)
      #expect(login.isEnabled)
      #expect(login.errorMessage != nil)
      items.status = .notRegistered
      login.refresh()
      #expect(!login.isEnabled)
      #expect(login.errorMessage == nil)
    }
  }

  #if DEBUG
    @Test func verificationLoginPreferenceStaysInItsOwnSuite() throws {
      try withDefaults { defaults in
        let login = LaunchAtLogin(verificationDefaults: defaults)
        login.enableByDefaultIfNeeded()
        #expect(LaunchAtLogin(verificationDefaults: defaults).isEnabled)
        try withDefaults { other in
          #expect(!LaunchAtLogin(verificationDefaults: other).isEnabled)
        }
        login.setEnabled(false)
        let restored = LaunchAtLogin(verificationDefaults: defaults)
        restored.enableByDefaultIfNeeded()
        #expect(!restored.isEnabled)
      }
    }
  #endif

  private func launchAfterReopening(_ defaults: UserDefaults, _ items: LoginItems) {
    let restored = LaunchAtLogin(defaults: defaults, service: items.service)
    restored.enableByDefaultIfNeeded()
    #expect(!restored.isEnabled)
  }

  private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    let suite = "MojiMoji.LaunchAtLoginTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(defaults)
  }

  private final class LoginItems {
    var status = SMAppService.Status.notRegistered
    var changes: [Bool] = []
    var visits = 0
    var fails = false
    var requiresApproval = false

    var service: LaunchAtLogin.Service {
      .init(
        status: { self.status },
        setEnabled: { enabled in
          self.changes.append(enabled)
          if self.fails { throw CocoaError(.fileWriteNoPermission) }
          self.status =
            enabled ? (self.requiresApproval ? .requiresApproval : .enabled) : .notRegistered
        },
        openLoginItems: { self.visits += 1 })
    }
  }
}
