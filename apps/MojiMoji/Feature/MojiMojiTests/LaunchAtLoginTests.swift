import Foundation
import ServiceManagement
import Testing

@testable import MojiMoji

struct LaunchAtLoginTests {
  @Test(arguments: [SMAppService.Status.notFound, .notRegistered])
  func firstLaunchRegistersAMissingLoginItemOnlyOnce(status: SMAppService.Status) throws {
    try withDefaults { defaults in
      let service = LoginItem()
      service.status = status
      let first = LaunchAtLogin(service: service)
      first.applyDefault(in: defaults)
      #expect(first.isEnabled)
      #expect(service.requests == [true])

      first.isEnabled = false
      first.applyDefault(in: defaults)
      let reopened = LaunchAtLogin(service: service)
      reopened.applyDefault(in: defaults)
      #expect(!reopened.isEnabled)
      #expect(service.requests == [true, false])

      reopened.isEnabled = true
      let restarted = LaunchAtLogin(service: service)
      restarted.applyDefault(in: defaults)
      #expect(restarted.isEnabled)
      #expect(service.requests == [true, false, true])
    }
  }

  @Test(arguments: [SMAppService.Status.enabled, .requiresApproval])
  func preservesExistingStatusAndLaterSystemRemoval(status: SMAppService.Status) throws {
    try withDefaults { defaults in
      let service = LoginItem()
      service.status = status
      let model = LaunchAtLogin(service: service)
      model.applyDefault(in: defaults)
      #expect(model.status == status)
      #expect(model.isEnabled == (status == .enabled))
      service.status = .notFound
      model.refresh()
      #expect(model.status == .notFound)
      #expect(!model.isEnabled)
      let reopened = LaunchAtLogin(service: service)
      reopened.applyDefault(in: defaults)
      #expect(!reopened.isEnabled)
      #expect(service.requests.isEmpty)
    }
  }

  @Test func reflectsApprovalAndRevocationWithoutRegisteringAgain() throws {
    try withDefaults { defaults in
      let service = LoginItem()
      service.requiresApproval = true
      let model = LaunchAtLogin(service: service)
      model.applyDefault(in: defaults)
      #expect(model.status == .requiresApproval)
      #expect(!model.isEnabled)
      #expect(!model.changeFailed)
      service.status = .enabled
      model.refresh()
      #expect(model.isEnabled)
      service.status = .requiresApproval
      model.refresh()
      #expect(!model.isEnabled)
      #expect(service.requests == [true])
    }
  }

  @Test func failuresKeepSystemStateAndAllowAnExplicitRetry() throws {
    try withDefaults { defaults in
      let service = LoginItem()
      service.fails = true
      let model = LaunchAtLogin(service: service)
      model.applyDefault(in: defaults)
      model.refresh()
      #expect(model.changeFailed)
      #expect(!model.isEnabled)
      LaunchAtLogin(service: service).applyDefault(in: defaults)
      #expect(service.requests == [true])

      service.fails = false
      model.isEnabled = true
      #expect(model.isEnabled)
      #expect(!model.changeFailed)
      service.fails = true
      model.isEnabled = false
      #expect(model.isEnabled)
      #expect(model.changeFailed)
      service.status = .notRegistered
      model.refresh()
      #expect(!model.isEnabled)
      #expect(!model.changeFailed)
    }
  }

  private func withDefaults(_ body: (UserDefaults) -> Void) throws {
    let suite = "MojiMoji.LaunchAtLoginTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    body(defaults)
  }

  private final class LoginItem: LoginItemService {
    var status = SMAppService.Status.notRegistered
    var requests: [Bool] = []
    var requiresApproval = false
    var fails = false

    func register() throws {
      requests.append(true)
      if fails { throw CocoaError(.featureUnsupported) }
      status = requiresApproval ? .requiresApproval : .enabled
    }

    func unregister() throws {
      requests.append(false)
      if fails { throw CocoaError(.featureUnsupported) }
      status = .notRegistered
    }
  }
}
