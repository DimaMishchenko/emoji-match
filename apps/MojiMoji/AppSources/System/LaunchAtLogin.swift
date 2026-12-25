import Foundation
import Observation
import ServiceManagement

@Observable
final class LaunchAtLogin {
  struct Service {
    let status: () -> SMAppService.Status
    let setEnabled: (Bool) throws -> Void
    let openLoginItems: () -> Void
  }

  private enum SetupAction: String {
    case enable, disable, keepCurrent
  }

  private static let configuredKey = AppIdentity.bundleID + ".settings.didConfigureLaunchAtLogin"
  private static let setupKey = "launchAtLogin.setup"
  private let defaults: UserDefaults
  private let service: Service
  private var status: SMAppService.Status
  private var updateFailed = false
  private var setupAction: SetupAction {
    didSet { defaults.set(setupAction.rawValue, forKey: Self.setupKey) }
  }

  var isEnabled: Bool { status == .enabled }
  var needsApproval: Bool { status == .requiresApproval }
  var canRegister: Bool { status == .notRegistered || status == .notFound || status == .enabled }

  var setupSelection: Bool {
    switch setupAction {
    case .enable: true
    case .disable: false
    case .keepCurrent: isEnabled
    }
  }

  var errorMessage: String? {
    if !canRegister && !needsApproval {
      return "Launch at login is unavailable for this copy of Moji Moji."
    }
    return updateFailed ? "Couldn’t change launch at login. Try again." : nil
  }

  convenience init() {
    let mainApp = SMAppService.mainApp
    self.init(
      defaults: .standard,
      service: Service(
        status: { mainApp.status },
        setEnabled: { enabled in
          if enabled { try mainApp.register() } else { try mainApp.unregister() }
        },
        openLoginItems: SMAppService.openSystemSettingsLoginItems))
  }

  #if DEBUG
    convenience init(verificationDefaults defaults: UserDefaults) {
      let key = "verification.launchAtLogin"
      self.init(
        defaults: defaults,
        service: Service(
          status: { defaults.bool(forKey: key) ? .enabled : .notRegistered },
          setEnabled: { defaults.set($0, forKey: key) },
          openLoginItems: {}))
    }
  #endif

  init(defaults: UserDefaults, service: Service) {
    self.defaults = defaults
    self.service = service
    let current = service.status()
    status = current
    let saved = defaults.string(forKey: Self.setupKey)
    let proposed: SetupAction = defaults.bool(forKey: Self.configuredKey) ? .keepCurrent : .enable
    let action = saved.map { SetupAction(rawValue: $0) ?? .keepCurrent } ?? proposed
    switch (action, current) {
    case (.enable, .notRegistered), (.enable, .notFound), (.disable, .enabled):
      setupAction = action
    default:
      setupAction = .keepCurrent
    }
  }

  func refresh() {
    let current = service.status()
    guard current != status else { return }
    status = current
    setupAction = .keepCurrent
    updateFailed = false
  }

  func setSetupSelection(_ enabled: Bool) {
    refresh()
    guard canRegister else { return }
    if enabled == isEnabled {
      setupAction = .keepCurrent
    } else {
      setupAction = enabled ? .enable : .disable
    }
  }

  @discardableResult
  func enableByDefaultIfNeeded() -> Bool {
    refresh()
    let enabled = setupSelection
    defaults.set(true, forKey: Self.configuredKey)
    setupAction = .keepCurrent
    guard canRegister, enabled != isEnabled else { return true }
    updateRegistration(enabled)
    return enabled == isEnabled && !needsApproval
  }

  func setEnabled(_ enabled: Bool) {
    refresh()
    setupAction = .keepCurrent
    if needsApproval && enabled {
      openLoginItems()
      return
    }
    guard canRegister, enabled != isEnabled else { return }
    updateRegistration(enabled)
  }

  func openLoginItems() {
    service.openLoginItems()
  }

  private func updateRegistration(_ enabled: Bool) {
    try? service.setEnabled(enabled)
    refresh()
    updateFailed = !needsApproval && isEnabled != enabled
  }
}
