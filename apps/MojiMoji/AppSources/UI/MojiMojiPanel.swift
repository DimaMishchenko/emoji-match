import AppKit
import DesignSystem
import ObjectiveC.runtime
import Observation
import QuartzCore
import SwiftUI

extension EnvironmentValues {
  @Entry var mojiMojiPresentation: MojiMojiPanelPresentation?
}

@Observable
final class MojiMojiPanelPresentation {
  private(set) var showsHeaderClose = false
  @ObservationIgnored var onDetach: (() -> Void)?
  @ObservationIgnored var resolveCloseButton: ((NSWindow) -> NSButton?)?
  @ObservationIgnored weak var closeButtonHost: MojiMojiCloseButtonHost?
  @ObservationIgnored weak var searchField: NSSearchField?
  @ObservationIgnored private var isReconciling = false

  func beginDrag() { onDetach?() }

  func restoreSearchFocus() {
    NativeEmojiSearchField.restoreFocus(to: searchField)
  }

  func attach(_ host: MojiMojiCloseButtonHost) {
    closeButtonHost = host
    host.presentation = self
    reconcile()
  }

  func didDetach() {
    showsHeaderClose = true
    reconcile()
  }

  func suppressUnplaced(_ button: NSButton?) {
    guard let button, closeButtonHost?.contains(button) != true else { return }
    button.alphaValue = 0
  }

  func reconcile() {
    guard !isReconciling, let host = closeButtonHost, let window = host.window else { return }
    isReconciling = true
    defer { isReconciling = false }
    guard let button = resolveCloseButton?(window), button.window === window else { return }
    if host.contains(button) { return }
    button.alphaValue = 0
    showsHeaderClose = true
    host.install(button)
  }
}

struct MojiMojiNativeCloseButton: NSViewRepresentable {
  let presentation: MojiMojiPanelPresentation?

  func makeNSView(context: Context) -> MojiMojiCloseButtonHost {
    let view = MojiMojiCloseButtonHost()
    presentation?.attach(view)
    return view
  }

  func updateNSView(_ nsView: MojiMojiCloseButtonHost, context: Context) {
    presentation?.attach(nsView)
  }

  static func dismantleNSView(_ nsView: MojiMojiCloseButtonHost, coordinator: ()) {
    nsView.stopReveal()
  }
}

final class MojiMojiCloseButtonHost: NSView {
  weak var presentation: MojiMojiPanelPresentation?
  private var closeButton: NSButton?
  private var nativeSize = NSSize.zero
  private weak var searchField: NSTextField?
  private var revealTimer: Timer?

  func contains(_ button: NSButton) -> Bool {
    closeButton === button && button.superview === self
  }

  func install(_ button: NSButton) {
    guard !contains(button) else { return }
    stopReveal()
    closeButton?.removeFromSuperview()
    button.alphaValue = 0
    button.sizeToFit()
    nativeSize = button.frame.size
    button.removeFromSuperview()
    button.translatesAutoresizingMaskIntoConstraints = true
    button.autoresizingMask = []
    closeButton = button
    addSubview(button)
    searchField = window?.contentView?.mojiMojiSearchField
    layoutCloseButton()
    scheduleReveal()
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if newWindow !== window {
      stopReveal()
      closeButton?.alphaValue = 0
    }
    super.viewWillMove(toWindow: newWindow)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    searchField = window?.contentView?.mojiMojiSearchField
    presentation?.reconcile()
    if let closeButton, contains(closeButton), closeButton.alphaValue < 1 { scheduleReveal() }
  }

  override func layout() {
    super.layout()
    presentation?.reconcile()
    layoutCloseButton()
  }

  private func scheduleReveal() {
    stopReveal()
    guard let button = closeButton, let window else { return }
    let delay =
      NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Double.ds.motion.quick
    let timer = Timer(timeInterval: delay, repeats: false) {
      [weak self, weak button, weak window] _ in
      MainActor.assumeIsolated {
        guard let self, let button, let window, self.window === window,
          button.window === window, self.contains(button),
          self.presentation?.closeButtonHost === self, window.isVisible
        else { return }
        self.revealTimer = nil
        self.layoutSubtreeIfNeeded()
        self.layoutCloseButton()
        NSAnimationContext.runAnimationGroup { context in
          context.duration =
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : .ds.motion.quick
          context.timingFunction = CAMediaTimingFunction(name: .easeOut)
          button.animator().alphaValue = 1
        }
      }
    }
    revealTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  func stopReveal() {
    revealTimer?.invalidate()
    revealTimer = nil
  }

  private func layoutCloseButton() {
    let centerY = searchField.map { convert($0.bounds, from: $0).midY } ?? bounds.midY
    closeButton?.frame = NSRect(
      x: bounds.midX - nativeSize.width / 2, y: centerY - nativeSize.height / 2,
      width: nativeSize.width, height: nativeSize.height)
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    let view = super.hitTest(point)
    return view === self ? nil : view
  }
}

@MainActor
final class MojiMojiPanel<Content: View>: NSPanel, NSPopoverDelegate {
  private let picker = NSPopover()
  private let presentation = MojiMojiPanelPresentation()
  private let onClose: (CGRect) -> Void
  private var isClosing = false
  private var nativeDetachmentRequested = false
  private var outsideClickMonitor: Any?
  private var localClickMonitor: Any?

  init(
    contentSize: CGSize,
    onClose: @escaping (CGRect) -> Void,
    @ViewBuilder content:
      @escaping (
        _ close: @escaping () -> Void
      ) -> Content
  ) {
    self.onClose = onClose
    super
      .init(
        contentRect: .zero,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
      )
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    ignoresMouseEvents = true
    hidesOnDeactivate = false
    level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)))
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    contentView = NSView()
    picker.behavior = .transient
    picker.animates = false
    picker.delegate = self
    presentation.onDetach = { [weak self] in self?.detachPicker() }
    presentation.resolveCloseButton = { [weak self] window in
      guard let self, !self.isClosing,
        self.nativeDetachmentRequested || self.picker.isDetached,
        self.picker.contentViewController?.view.window === window,
        let button = self.nativeCloseButton(in: window),
        self.picker.isDetached
          || (self.nativeDetachmentRequested && !button.isHiddenOrHasHiddenAncestor)
      else { return nil }
      return button
    }
    let controller = NSHostingController(
      rootView: content({ [weak self] in self?.close() })
        .environment(\.mojiMojiPresentation, presentation)
    )
    controller.sizingOptions = []
    picker.contentViewController = controller
    picker.contentSize = contentSize
  }

  func show(appKitAnchor: CGRect?) {
    let rect: CGRect
    if let appKitAnchor {
      rect = appKitAnchor
    } else {
      let screen =
        NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
      let visibleFrame = screen?.visibleFrame ?? .zero
      rect = CGRect(x: visibleFrame.midX, y: visibleFrame.midY, width: 1, height: 1)
    }
    setFrame(
      CGRect(x: rect.minX, y: rect.minY, width: max(rect.width, 3), height: max(rect.height, 1)),
      display: false
    )
    guard let contentView else { return }
    orderFrontRegardless()
    picker.show(relativeTo: contentView.bounds, of: contentView, preferredEdge: .minY)
    picker.contentViewController?.view.window?.makeKey()
    if let window = picker.contentViewController?.view.window {
      presentation.suppressUnplaced(nativeCloseButton(in: window, includingHidden: true))
    }
    installDismissalMonitors()
    // AppKit usually has an editor immediately. Avoid dropping the first keys
    // while waiting for the next run-loop turn on a busy machine.
    if !focusSearchField() {
      DispatchQueue.main.async { [weak self] in _ = self?.focusSearchField() }
    }
  }

  private func installDismissalMonitors() {
    outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
      .leftMouseDown, .rightMouseDown
    ]) {
      [weak self] _ in
      MainActor.assumeIsolated { self?.close() }
    }
    localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [
      .leftMouseDown, .rightMouseDown, .leftMouseDragged
    ]
    ) {
      [weak self] event in
      guard let self, let window = self.picker.contentViewController?.view.window else {
        return event
      }
      if event.type == .leftMouseDragged {
        self.presentation.reconcile()
        return event
      }
      let point = NSEvent.mouseLocation
      let auxiliary = NSApp.windows
        .filter {
          $0 !== window && $0.isVisible
            && ($0.parent === window || $0.level.rawValue >= NSWindow.Level.popUpMenu.rawValue)
        }
        .map(\.frame)
      if MojiMojiPanelGeometry.shouldDismissClick(
        at: point, picker: window.frame, auxiliary: auxiliary)
      {
        self.close()
      }
      return event
    }
  }

  private func focusSearchField() -> Bool {
    guard !isClosing, let view = picker.contentViewController?.view,
      let window = view.window, let field = view.mojiMojiSearchField,
      window.makeFirstResponder(field), let editor = field.currentEditor(),
      window.firstResponder === editor
    else { return false }
    PickerPerformance.mark("Focused")
    return true
  }

  func popoverShouldDetach(_ popover: NSPopover) -> Bool {
    nativeDetachmentRequested = true
    if let window = popover.contentViewController?.view.window {
      presentation.suppressUnplaced(nativeCloseButton(in: window, includingHidden: true))
    }
    presentation.reconcile()
    return true
  }

  private func detachPicker() {
    guard !isClosing, picker.isShown else { return }
    if !picker.isDetached {
      guard NativePickerSupport.enabled else { return }
      let selector = NSSelectorFromString("detach")
      guard let method = class_getInstanceMethod(type(of: picker), selector),
        let encoding = method_getTypeEncoding(method), String(cString: encoding) == "v16@0:8"
      else { return }
      typealias Detach = @convention(c) (AnyObject, Selector) -> Void
      let detach = unsafeBitCast(method_getImplementation(method), to: Detach.self)
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      defer { CATransaction.commit() }
      if let window = picker.contentViewController?.view.window {
        nativeCloseButton(in: window)?.alphaValue = 0
      }
      detach(picker, selector)
    }
    if picker.isDetached { popoverDidDetach(picker) }
  }

  func popoverDidDetach(_ popover: NSPopover) {
    guard popover === picker, popover.isDetached, !isClosing else { return }
    if let window = popover.contentViewController?.view.window {
      window.isMovable = true
      window.isMovableByWindowBackground = true
      presentation.suppressUnplaced(nativeCloseButton(in: window))
    }
    presentation.didDetach()
  }

  private func nativeCloseButton(in window: NSWindow, includingHidden: Bool = false) -> NSButton? {
    if let button = window.standardWindowButton(.closeButton) { return button }
    var candidates: [NSButton] = []
    var inspected = 0
    var complete = true
    func visit(_ view: NSView, depth: Int) {
      inspected += 1
      guard depth < 12, inspected <= 256 else { complete = false; return }
      if let button = view as? NSButton, button.accessibilitySubrole() == .closeButton,
        includingHidden || !button.isHiddenOrHasHiddenAncestor
      {
        candidates.append(button)
      }
      for child in view.subviews { visit(child, depth: depth + 1) }
    }
    if let root = window.contentView?.superview ?? window.contentView { visit(root, depth: 0) }
    return complete && candidates.count == 1 ? candidates.first : nil
  }

  func popoverDidClose(_ notification: Notification) {
    close()
  }

  var pickerFrame: CGRect {
    guard let view = picker.contentViewController?.view, let window = view.window else {
      return frame
    }
    return window.convertToScreen(view.convert(view.bounds, to: nil))
  }

  override func close() {
    guard !isClosing else { return }
    isClosing = true
    let closingFrame = pickerFrame
    presentation.resolveCloseButton = nil
    presentation.closeButtonHost?.stopReveal()
    if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
    if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
    outsideClickMonitor = nil
    localClickMonitor = nil
    picker.close()
    // Release the hosting hierarchy before clearing observed provider state.
    // The closed grid must not lay itself out again while focus is returning.
    picker.contentViewController = nil
    super.close()
    onClose(closingFrame)
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

enum MojiMojiPanelGeometry {
  nonisolated static func shouldDismissClick(
    at point: CGPoint, picker: CGRect, auxiliary: [CGRect]
  ) -> Bool {
    !picker.contains(point) && !auxiliary.contains { $0.contains(point) }
  }

  nonisolated static func appKitRect(
    fromTopLeftRect rect: CGRect, primaryScreenHeight: CGFloat
  ) -> CGRect {
    CGRect(x: rect.minX, y: primaryScreenHeight - rect.maxY, width: rect.width, height: rect.height)
  }

}

private extension NSView {
  var mojiMojiSearchField: NSSearchField? {
    if let field = self as? NSSearchField { return field }
    return subviews.lazy.compactMap(\.mojiMojiSearchField).first
  }
}
