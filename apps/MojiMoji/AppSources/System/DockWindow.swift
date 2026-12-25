import AppKit

final class DockWindow: NSWindow {
  private var showsDockIcon = false

  func present() {
    showsDockIcon = true
    if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    if isMiniaturized { deminiaturize(nil) }
    makeKeyAndOrderFront(nil)
  }

  func dismiss() {
    orderOut(nil)
    releaseDockIcon()
  }

  override func close() {
    super.close()
    releaseDockIcon()
  }

  private func releaseDockIcon() {
    guard showsDockIcon else { return }
    showsDockIcon = false
    if !NSApp.windows.contains(where: { ($0 as? DockWindow)?.showsDockIcon == true }) {
      NSApp.setActivationPolicy(.accessory)
    }
  }
}
