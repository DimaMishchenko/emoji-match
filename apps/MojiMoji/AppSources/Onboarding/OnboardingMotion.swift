import AppKit
import Observation
import QuartzCore
import SwiftUI

final class OnboardingMotion: NSObject {
  @Observable final class Timeline {
    var elapsed: TimeInterval = 0
    var handTarget: CGPoint?
  }

  enum Scene {
    case welcome
    case done(OnboardingPick)
  }

  let timeline = Timeline()
  private let destination: CGPoint?
  private let scene: Scene
  private let panel: NSPanel
  private let ownerFrame: CGRect
  private let displayID: CGDirectDisplayID?
  private let screenFrame: CGRect
  private let screenScale: CGFloat
  let finish: () -> Void
  private weak var owner: NSWindow?
  private var start: CFTimeInterval?
  private var displayLink: CADisplayLink?
  private var backdrop: NSVisualEffectView?

  static var canAnimate: Bool {
    !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      && !NSWorkspace.shared.isVoiceOverEnabled
  }

  init?(in window: NSWindow, scene: Scene, finish: @escaping () -> Void) {
    guard Self.canAnimate, let screen = window.screen else { return nil }
    self.scene = scene
    self.finish = finish
    owner = window
    ownerFrame = window.frame
    displayID = screen.cgDirectDisplayID
    screenFrame = screen.frame
    screenScale = screen.backingScaleFactor
    let bounds: CGRect
    switch scene {
    case .welcome:
      destination = nil
      bounds = screen.frame
    case .done:
      destination = Self.menuBarTarget(on: screen)
      let target = destination.map { CGRect(origin: $0, size: .zero) } ?? ownerFrame
      bounds =
        ownerFrame.union(target).insetBy(dx: -72, dy: -72).intersection(screen.frame).integral
    }
    let panel = NSPanel(
      contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    self.panel = panel
    super.init()
    panel.isReleasedWhenClosed = false
    panel.isRestorable = false
    panel.animationBehavior = .none
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.setAccessibilityElement(false)
    panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
    let stage = NSView(frame: CGRect(origin: .zero, size: bounds.size))
    panel.contentView = stage
    window.animationBehavior = .none
    switch scene {
    case .welcome:
      panel.level = .floating
      window.alphaValue = 0
      if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
        let blur = NSVisualEffectView(frame: stage.bounds)
        blur.material = .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.appearance = NSAppearance(named: .vibrantDark)
        blur.alphaValue = 0
        stage.addSubview(blur)
        backdrop = blur
      }
    case .done:
      panel.level = .init(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    }
    panel.setFrame(bounds, display: false)
    let frame = CGRect(
      x: ownerFrame.minX - panel.frame.minX, y: panel.frame.maxY - ownerFrame.maxY,
      width: ownerFrame.width, height: ownerFrame.height)
    let host = NSHostingView(rootView: artwork(in: frame))
    host.sizingOptions = []
    host.safeAreaRegions = []
    host.frame = stage.bounds
    host.setAccessibilityElement(false)
    stage.addSubview(host)
  }

  @ViewBuilder private func artwork(in frame: CGRect) -> some View {
    switch scene {
    case .welcome:
      OnboardingHighFive(motion: timeline, window: frame)
    case .done(let pick):
      OnboardingFarewell(
        motion: timeline, pick: pick, origin: frame.origin,
        destination: destination.map {
          CGPoint(x: $0.x - panel.frame.minX, y: panel.frame.maxY - $0.y)
        })
    }
  }

  func play() {
    guard let screen = owner?.screen else { finish(); return }
    panel.orderFront(nil)
    let link = screen.displayLink(target: self, selector: #selector(advance))
    displayLink = link
    link.add(to: .main, forMode: .common)
  }

  func screenDidChange() {
    let screen = owner?.screen
    if screen?.cgDirectDisplayID != displayID || screen?.frame != screenFrame
      || screen?.backingScaleFactor != screenScale
    {
      finish()
    }
  }

  func stop() {
    displayLink?.invalidate()
    displayLink = nil
    panel.orderOut(nil)
    panel.contentView = nil
    panel.close()
  }

  @objc private func advance(_ link: CADisplayLink) {
    guard let owner, owner.isVisible, !owner.isMiniaturized, owner.frame == ownerFrame,
      Self.canAnimate
    else { finish(); return }
    let origin = start ?? link.targetTimestamp
    start = origin
    let time = link.targetTimestamp - origin
    timeline.elapsed = time
    switch scene {
    case .welcome:
      let reveal = MotionCurve.smooth(time, 1.34, 1.77)
      if let backdrop {
        backdrop.alphaValue = MotionCurve.smooth(time, 0, 0.37) * (1 - reveal) * 0.88
        if reveal == 1 {
          backdrop.removeFromSuperview()
          self.backdrop = nil
        }
      }
      if time >= 1.48 && owner.alphaValue < 1 {
        owner.alphaValue = MotionCurve.smooth(time, 1.48, 1.72)
      }
      if time >= 2.37 { finish() }
    case .done:
      if time >= 0.1 && owner.alphaValue > 0 {
        owner.alphaValue = 1 - MotionCurve.smooth(time, 0.1, 0.51)
      }
      if time >= (destination == nil ? 1.32 : 1.82) { finish() }
    }
  }

  private static func menuBarTarget(on screen: NSScreen) -> CGPoint? {
    func statusButton(in view: NSView) -> NSStatusBarButton? {
      if let button = view as? NSStatusBarButton { return button }
      for child in view.subviews {
        if let button = statusButton(in: child) { return button }
      }
      return nil
    }
    for window in NSApp.windows where window.level == .statusBar && window.screen == screen {
      guard window.isVisible, window.occlusionState.contains(.visible),
        let content = window.contentView, let button = statusButton(in: content),
        !button.isHiddenOrHasHiddenAncestor
      else { continue }
      let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
      let center = CGPoint(x: rect.midX, y: rect.midY)
      guard screen.frame.contains(center), center.y >= screen.visibleFrame.maxY else { continue }
      return center
    }
    return nil
  }
}

enum MotionCurve {
  static func progress(_ value: Double, _ start: Double, _ end: Double) -> Double {
    min(1, max(0, (value - start) / (end - start)))
  }

  static func glide(_ value: Double, _ start: Double, _ end: Double) -> Double {
    let fraction = progress(value, start, end)
    return fraction * fraction * fraction * (fraction * (fraction * 6 - 15) + 10)
  }

  static func smooth(_ value: Double, _ start: Double, _ end: Double) -> Double {
    let fraction = progress(value, start, end)
    return fraction * fraction * (3 - 2 * fraction)
  }

  static func mix(_ start: Double, _ end: Double, _ fraction: Double) -> Double {
    start + (end - start) * fraction
  }

  static func cubic(
    _ start: Double, _ first: Double, _ second: Double, _ end: Double, _ fraction: Double
  ) -> Double {
    let left = mix(start, first, fraction)
    let middle = mix(first, second, fraction)
    let right = mix(second, end, fraction)
    return mix(mix(left, middle, fraction), mix(middle, right, fraction), fraction)
  }
}
