import AppKit
import DesignSystem
import SwiftUI
import Synchronization

/// SwiftUI scrolls by row. One bridge per visible row keeps search edits
/// independent of the number of gestures, menus and actions on each item.
struct EmojiMatchRow: NSViewRepresentable {
  let items: ArraySlice<EmojiMatchItem>
  let horizontalInset: CGFloat
  let selectedItemID: String?
  let usageStore: EmojiUsageStore
  let onSelect: (EmojiSelection) -> Void
  let onCopy: ((EmojiSelection) -> Void)?
  @Binding var variantRequestID: String?

  func makeNSView(context: Context) -> EmojiMatchRowView {
    EmojiMatchRowView()
  }

  func updateNSView(_ row: EmojiMatchRowView, context: Context) {
    row.configure(
      self, rightToLeft: context.environment.layoutDirection == .rightToLeft,
      animates: !context.environment.accessibilityReduceMotion)
    if let request = variantRequestID, let cell = row.cell(for: request) {
      DispatchQueue.main.async { [weak cell] in
        guard variantRequestID == request, let cell, cell.item?.id == request,
          cell.window?.isVisible == true
        else { return }
        variantRequestID = nil
        cell.presentVariants()
      }
    }
  }

  static func dismantleNSView(_ view: EmojiMatchRowView, coordinator: ()) {
    view.reset()
  }
}

final class EmojiMatchRowView: NSView {
  override var isFlipped: Bool { true }
  private var cells: [EmojiMatchCell] = []
  private var inset: CGFloat = 0
  private var rightToLeft = false
  private var selectedColumn: Int?
  fileprivate var usageStore: EmojiUsageStore?
  fileprivate var onSelect: ((EmojiSelection) -> Void)?
  fileprivate var onCopy: ((EmojiSelection) -> Void)?

  func configure(_ row: EmojiMatchRow, rightToLeft: Bool, animates: Bool) {
    usageStore = row.usageStore
    onSelect = row.onSelect
    onCopy = row.onCopy
    if inset != row.horizontalInset || self.rightToLeft != rightToLeft {
      inset = row.horizontalInset
      self.rightToLeft = rightToLeft
      needsLayout = true
      needsDisplay = true
    }
    while cells.count > row.items.count {
      needsDisplay = true
      let cell = cells.removeLast()
      cell.reset()
      cell.removeFromSuperview()
    }
    var selected: Int?
    for (column, item) in row.items.enumerated() {
      if column == cells.count {
        let cell = EmojiMatchCell()
        cells.append(cell)
        addSubview(cell)
        needsLayout = true
      }
      if cells[column].item != item { needsDisplay = true }
      let isSelected = row.selectedItemID == item.id
      if isSelected { selected = column }
      cells[column]
        .configure(
          item, isSelected: isSelected, usageStore: row.usageStore, animates: animates)
    }
    if selected != selectedColumn {
      selectedColumn = selected
      needsDisplay = true
    }
  }

  func cell(for id: String) -> EmojiMatchCell? {
    cells.first { $0.item?.id == id }
  }

  private func centerX(_ column: Int) -> CGFloat {
    let count = EmojiPickerMetrics.columnCount
    let index = rightToLeft ? count - 1 - column : column
    return inset + (CGFloat(index) + 0.5) * (bounds.width - 2 * inset) / CGFloat(count)
  }

  override func layout() {
    super.layout()
    let side = EmojiPickerMetrics.emojiCellSize
    for (column, cell) in cells.enumerated() {
      cell.frame = backingAlignedRect(
        NSRect(
          x: centerX(column) - side / 2, y: bounds.midY - side / 2,
          width: side, height: side), options: .alignAllEdgesNearest)
    }
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    if let selectedColumn {
      let size = EmojiPickerMetrics.selectionSize
      let rect = NSRect(
        x: centerX(selectedColumn) - size.width / 2, y: bounds.midY - size.height / 2,
        width: size.width, height: size.height)
      NSColor.labelColor.withAlphaComponent(EmojiPickerMetrics.selectionOpacity).setFill()
      NSBezierPath(roundedRect: rect, xRadius: size.height / 2, yRadius: size.height / 2).fill()
    }
    // A Core Animation display list can have a 1:1 transform on a Retina
    // window. Use the actual backing size for a pixel-aligned cached image.
    let scale = window?.backingScaleFactor ?? convertToBacking(NSSize(width: 1, height: 1)).width
    for cell in cells where cell.frame.intersects(dirtyRect) {
      guard let selection = cell.item?.selection, selection.asset == nil else { continue }
      EmojiGlyph.draw(selection, in: cell.frame, scale: scale)
    }
  }

  func reset() {
    for cell in cells { cell.reset() }
    onSelect = nil
    onCopy = nil
    usageStore = nil
  }
}

final class EmojiMatchCell: NSView {
  private(set) var item: EmojiMatchItem?
  private var row: EmojiMatchRowView? { superview as? EmojiMatchRowView }
  private var anchor: EmojiVariantAnchor?
  private var artwork: NSImageView?
  private var press: NSPoint?
  private var selected = false
  private var hasVariants = false

  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }

  func configure(
    _ item: EmojiMatchItem, isSelected: Bool, usageStore: EmojiUsageStore, animates: Bool
  ) {
    if selected != isSelected {
      selected = isSelected
      setAccessibilitySelected(selected)
    }
    if self.item != item {
      if self.item == nil {
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
      }
      reset()
      self.item = item
      setAccessibilityLabel(item.accessibilityLabel)
      if EmojiBrowserCatalog.shared.hasVariants(for: item.selection) {
        hasVariants = true
        setAccessibilityCustomActions([
          NSAccessibilityCustomAction(name: String(localized: "Variants")) { [weak self] in
            guard let self, self.item == item else { return false }
            self.presentVariants()
            return true
          }
        ])
      }
    }
    guard let asset = item.selection.asset else { return }
    let image = usageStore.image(for: item.selection)
    let view: NSImageView
    if let artwork {
      view = artwork
    } else {
      view = NSImageView()
      view.imageScaling = .scaleProportionallyUpOrDown
      view.setAccessibilityElement(false)
      artwork = view
      addSubview(view)
      needsLayout = true
    }
    if let image {
      if view.image !== image { view.image = image }
      view.animates = animates && asset.kind == .image
      toolTip = nil
    } else {
      view.image = NSImage(
        systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
      view.animates = false
      toolTip = String(
        localized: "Unavailable item. Reimport it to repair or choose Delete from Custom.")
    }
  }

  func reset() {
    press = nil
    item = nil
    if let anchor {
      anchor.cancel()
      anchor.removeFromSuperview()
      self.anchor = nil
    }
    if hasVariants {
      hasVariants = false
      setAccessibilityCustomActions(nil)
    }
    if let artwork {
      artwork.animates = false
      artwork.removeFromSuperview()
      self.artwork = nil
      toolTip = nil
    }
  }

  override func layout() {
    super.layout()
    let side = EmojiPickerMetrics.emojiFontSize
    artwork?.frame = NSRect(
      x: bounds.midX - side / 2, y: bounds.midY - side / 2 + 1, width: side, height: side)
  }

  private func variantAnchor() -> EmojiVariantAnchor? {
    guard hasVariants, let item else { return nil }
    if let anchor { return anchor }
    let anchor = EmojiVariantAnchor(frame: bounds)
    anchor.autoresizingMask = [.width, .height]
    anchor.identity = item.id
    anchor.selection = item.selection
    anchor.onSelect = { [weak self] variant in
      guard let self, self.item == item, let row = self.row,
        let base = EmojiBrowserCatalog.shared.base(for: item.selection)
      else { return }
      if row.usageStore?.setPreferredSelection(variant, for: base) == false { NSSound.beep() }
      row.onSelect?(variant)
    }
    self.anchor = anchor
    addSubview(anchor)
    return anchor
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    super.hitTest(point) == nil ? nil : self
  }

  override func mouseDown(with event: NSEvent) {
    press = event.locationInWindow
    if let window {
      variantAnchor()?.beginPress(at: window.convertPoint(toScreen: event.locationInWindow))
    }
  }

  override func mouseDragged(with event: NSEvent) {
    if let press, hypot(press.x - event.locationInWindow.x, press.y - event.locationInWindow.y) > 6
    {
      self.press = nil
    }
  }

  override func mouseUp(with event: NSEvent) {
    defer { press = nil }
    guard press != nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    _ = accessibilityPerformPress()
  }

  override func accessibilityPerformPress() -> Bool {
    guard let item, let select = row?.onSelect, window?.isVisible == true else { return false }
    select(item.selection)
    return true
  }

  func presentVariants() {
    press = nil
    variantAnchor()?.present(tracking: false)
  }

  override func accessibilityPerformShowMenu() -> Bool {
    guard let menu = contextMenu() else { return false }
    return menu.popUp(positioning: nil, at: NSPoint(x: bounds.midX, y: bounds.midY), in: self)
  }

  override func menu(for event: NSEvent) -> NSMenu? { contextMenu() }

  private enum Command: Int { case variants, favorite, recent, copy, delete }

  private func contextMenu() -> NSMenu? {
    guard let item, let row, let usageStore = row.usageStore else { return nil }
    let menu = NSMenu()
    func add(_ title: String, _ command: Command) {
      let entry = menu.addItem(
        withTitle: title, action: #selector(performCommand(_:)), keyEquivalent: "")
      entry.target = self
      entry.tag = command.rawValue
      entry.representedObject = item
    }
    if hasVariants { add(String(localized: .emVariantsMenuTitle), .variants) }
    add(
      usageStore.isFavorite(item.selection)
        ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites"),
      .favorite)
    if item.id.hasPrefix("recent:") { add(String(localized: "Remove from Recents"), .recent) }
    if row.onCopy != nil { add(String(localized: "Copy"), .copy) }
    if item.selection.asset != nil {
      menu.addItem(.separator())
      add(String(localized: "Delete from Custom"), .delete)
    }
    return menu
  }

  @objc private func performCommand(_ sender: NSMenuItem) {
    guard let expected = sender.representedObject as? EmojiMatchItem, expected == item,
      let row, let usageStore = row.usageStore, let command = Command(rawValue: sender.tag)
    else { return }
    let selection = expected.selection
    switch command {
    case .variants: presentVariants()
    case .favorite: if !usageStore.toggleFavorite(selection) { NSSound.beep() }
    case .recent: usageStore.removeRecent(selection)
    case .copy: row.onCopy?(selection)
    case .delete: usageStore.deleteImported(selection)
    }
  }
}

/// Core Text decodes a color bitmap on every draw, even for an existing line.
/// Cache just the catalog artwork at the destination display scale. Neither
/// user text nor library images pass through this renderer.
enum EmojiGlyph {
  private static let renderer = Renderer(
    side: EmojiPickerMetrics.emojiCellSize, fontSize: EmojiPickerMetrics.emojiFontSize)

  static func prepareFirstPage() async {
    guard let section = EmojiBrowserCatalog.shared.sections.first,
      let scale = NSScreen.main?.backingScaleFactor
    else { return }
    let count =
      EmojiPickerMetrics.columnCount
      * Int(
        ceil(
          EmojiPickerMetrics.scrollHeight
            / (EmojiPickerMetrics.emojiCellSize + EmojiPickerMetrics.rowSpacing)))
    let values = section.items.prefix(count).map(\.selection.value)
    await renderer.prepare(values, scale: scale)
  }

  static func draw(_ selection: EmojiSelection, in frame: NSRect, scale: CGFloat) {
    if !selection.id.hasPrefix("symbol:"),
      let context = NSGraphicsContext.current?.cgContext,
      let image = renderer.image(for: selection.value, scale: scale)
    {
      context.saveGState()
      context.translateBy(x: frame.minX, y: frame.maxY)
      context.scaleBy(x: 1, y: -1)
      context.draw(image, in: CGRect(origin: .zero, size: frame.size))
      context.restoreGState()
      return
    }
    let value = selection.value as NSString
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: EmojiPickerMetrics.emojiFontSize),
      .foregroundColor: NSColor.textColor
    ]
    let size = value.size(withAttributes: attributes)
    value.draw(
      at: NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2 + 1),
      withAttributes: attributes)
  }

  private nonisolated final class Renderer: Sendable {
    private let side: CGFloat
    private let fontSize: CGFloat
    private let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
    private let images: Mutex<NSCache<NSString, CGImage>>

    init(side: CGFloat, fontSize: CGFloat) {
      self.side = side
      self.fontSize = fontSize
      let cache = NSCache<NSString, CGImage>()
      cache.countLimit = 512
      cache.totalCostLimit = 12 * 1_048_576
      images = Mutex(cache)
    }

    @concurrent func prepare(_ values: [String], scale: CGFloat) async {
      for value in values {
        guard !Task.isCancelled else { return }
        autoreleasepool { _ = image(for: value, scale: scale) }
      }
    }

    func image(for value: String, scale: CGFloat) -> CGImage? {
      guard scale > 0, scale <= 4 else { return nil }
      let pixels = Int((side * scale).rounded(.up))
      let key = "\(pixels):\(value)" as NSString
      if let image = images.withLock({ $0.object(forKey: key) }) { return image }

      // Never hold the cache lock while decoding or drawing a miss.
      let flags =
        CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
      guard
        let bitmap = CGContext(
          data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
          space: space, bitmapInfo: flags)
      else { return nil }
      let factor = CGFloat(pixels) / side
      let font = CTFontCreateWithName("AppleColorEmoji" as CFString, fontSize * factor, nil)
      let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: value, attributes: [.font: font]))
      var ascent: CGFloat = 0
      var descent: CGFloat = 0
      let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
      bitmap.interpolationQuality = .high
      bitmap.textPosition = CGPoint(
        x: (CGFloat(pixels) - width) / 2,
        y: (CGFloat(pixels) - ascent + descent) / 2 - factor)
      CTLineDraw(line, bitmap)
      guard let image = bitmap.makeImage() else { return nil }
      images.withLock { $0.setObject(image, forKey: key, cost: image.bytesPerRow * pixels) }
      return image
    }
  }
}

struct EmojiAssetArtwork: NSViewRepresentable {
  let image: NSImage
  let animates: Bool
  var size: CGFloat = EmojiPickerMetrics.emojiFontSize

  func makeNSView(context: Context) -> NSImageView {
    let view = NSImageView()
    view.imageScaling = .scaleProportionallyUpOrDown
    view.setAccessibilityElement(false)
    return view
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize, nsView: NSImageView, context: Context
  ) -> CGSize? {
    CGSize(width: size, height: size)
  }

  func updateNSView(_ view: NSImageView, context: Context) {
    if view.image !== image { view.image = image }
    view.animates = animates
  }
}
