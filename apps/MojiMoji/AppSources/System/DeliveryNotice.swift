import AppKit
import DesignSystem
import SwiftUI

final class DeliveryNotice {
  enum Position {
    case inPicker(CGRect, anchor: CGRect?)
    case beside(CGRect)

    var target: CGRect {
      switch self {
      case .inPicker(let frame, _), .beside(let frame): frame
      }
    }
  }

  private var position = Position.beside(.zero)
  private var recipient: NSRunningApplication?
  private var panel: NSPanel?
  private var outsideClick: Any?
  private var localClick: Any?

  func prepareForMenu() {
    prepare(
      .beside(CGRect(origin: NSEvent.mouseLocation, size: .zero)),
      recipient: NSWorkspace.shared.frontmostApplication)
  }

  func prepare(_ position: Position, recipient: NSRunningApplication?) {
    dismiss()
    self.position = position
    self.recipient = recipient
  }

  func dismiss() {
    if let outsideClick { NSEvent.removeMonitor(outsideClick) }
    if let localClick { NSEvent.removeMonitor(localClick) }
    outsideClick = nil
    localClick = nil
    panel?.orderOut(nil)
    panel?.contentView = nil
    panel?.close()
    panel = nil
  }

  private var isAtRecipient: Bool {
    guard let foreground = NSWorkspace.shared.frontmostApplication else { return false }
    return foreground == .current || foreground == recipient
  }

  func show(
    _ text: String, symbol: String, tone: PickerHintView.Tone = .warning,
    actionTitle: String = "OK", action: (() -> Void)? = nil, onLeave: (() -> Void)? = nil
  ) {
    dismiss()
    guard isAtRecipient else { onLeave?(); return }
    let panel = NoticePanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.isExcludedFromWindowsMenu = true
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.level = .popUpMenu
    panel.collectionBehavior = [.transient, .fullScreenAuxiliary]
    let finish = { [weak self, weak panel] (completion: (() -> Void)?) in
      guard let self, let panel, self.panel === panel else { return }
      self.dismiss()
      completion?()
    }
    let view = PickerHintView(
      text: text, symbol: symbol, tone: tone, actionTitle: actionTitle,
      action: { [weak self] in finish(self?.isAtRecipient == true ? action : onLeave) },
      dismiss: action == nil ? nil : { finish(nil) }
    )
    .frame(width: EmojiPickerMetrics.contentWidth - 2 * EmojiPickerMetrics.searchHorizontalInset)
    .fixedSize(horizontal: false, vertical: true)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: .ds.radius.md))
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.didActivateApplicationNotification)
    ) { [weak self] _ in
      if self?.isAtRecipient == false { finish(onLeave) }
    }
    let host = NSHostingView(rootView: view)
    panel.contentView = host
    panel.setFrame(frame(for: host.fittingSize), display: false)
    self.panel = panel
    panel.orderFrontRegardless()
    NSAccessibility.post(
      element: panel, notification: .announcementRequested,
      userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      _ in MainActor.assumeIsolated { finish(onLeave) }
    }
    localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      [weak panel] event in
      if event.window !== panel { finish(onLeave) }
      return event
    }
  }

  private func frame(for size: CGSize) -> CGRect {
    let target = position.target
    let center = CGPoint(x: target.midX, y: target.midY)
    let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
    let bounds = screen?.visibleFrame ?? target
    var x = center.x - size.width / 2
    var y = center.y - size.height / 2
    switch position {
    case .inPicker(_, let anchor):
      let anchorAbove = anchor.map { $0.minY >= target.maxY } ?? false
      let offset = target.height / 6
      y += anchorAbove ? offset : -offset
    case .beside:
      let gap = CGFloat.ds.spacing.xs
      if target.minY - gap - size.height >= bounds.minY {
        y = target.minY - gap - size.height
      } else if target.maxY + gap + size.height <= bounds.maxY {
        y = target.maxY + gap
      } else {
        x =
          target.maxX + gap + size.width <= bounds.maxX
          ? target.maxX + gap : target.minX - gap - size.width
      }
    }
    return CGRect(
      x: min(max(x, bounds.minX), bounds.maxX - size.width),
      y: min(max(y, bounds.minY), bounds.maxY - size.height),
      width: size.width, height: size.height)
  }
}

private final class NoticePanel: NSPanel {
  override var canBecomeMain: Bool { false }
  override var canBecomeKey: Bool { false }
}
