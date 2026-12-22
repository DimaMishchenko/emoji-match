import Foundation
import Observation
import ServiceManagement

protocol LoginItemService {
  var status: SMAppService.Status { get }
  func register() throws
  func unregister() throws
}

extension SMAppService: LoginItemService {}

@Observable
final class LaunchAtLogin {
  private let service: any LoginItemService
  private(set) var status: SMAppService.Status = .notRegistered
  private(set) var changeFailed = false

  init(service: any LoginItemService = SMAppService.mainApp) {
    self.service = service
  }

  func applyDefault(in defaults: UserDefaults) {
    let key = AppIdentity.bundleID + ".settings.didConfigureLaunchAtLogin"
    guard !defaults.bool(forKey: key) else {
      refresh()
      return
    }
    defaults.set(true, forKey: key)
    isEnabled = true
  }

  func refresh() {
    let current = service.status
    guard status != current else { return }
    status = current
    changeFailed = false
  }

  var isEnabled: Bool {
    get { status == .enabled }
    set {
      refresh()
      guard isEnabled != newValue else { return }
      switch status {
      case .notRegistered, .notFound: try? service.register()
      case .enabled: try? service.unregister()
      default: return
      }
      refresh()
      changeFailed = status != .requiresApproval && isEnabled != newValue
    }
  }
}
