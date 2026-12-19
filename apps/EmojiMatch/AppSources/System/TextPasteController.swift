import AppKit
import Carbon.HIToolbox
import ImageIO
import UniformTypeIdentifiers

enum TextPasteController {
  static let session = Session()

  @discardableResult
  static func copy(_ selection: EmojiSelection, data: Data? = nil) -> Bool {
    session.copy(selection, data: data)
  }

  final class Session {
    struct Dependencies {
      var pasteboard: NSPasteboard
      var write: (NSPasteboard, [NSPasteboardItem]) -> Bool
      var postPaste: (pid_t) -> Bool
      var schedule: (TimeInterval, @escaping @MainActor () -> Void) -> Void
      var restoreFocus: (InsertionDestination) -> Bool
      var validate: (InsertionDestination) -> Bool
      var postRichPaste: (pid_t, () -> Bool) -> RecipientPasteCommand.Result = { _, _ in
        .unavailable
      }

      var snapshotByteLimit = 32 * 1_024 * 1_024

      static var live: Self {
        Self(
          pasteboard: .general,
          write: { $0.writeObjects($1) },
          postPaste: { pid in
            let source = CGEventSource(stateID: .combinedSessionState)
            guard
              let down = CGEvent(
                keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true
              ),
              let up = CGEvent(
                keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false
              )
            else { return false }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(pid)
            up.postToPid(pid)
            return true
          },
          schedule: { delay, action in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: action)
          },
          restoreFocus: { $0.restoreFocus() },
          validate: { $0.isValidForDelivery() },
          postRichPaste: { RecipientPasteCommand.perform(for: $0, validate: $1) }
        )
      }
    }

    private struct Transaction {
      let token: UUID
      let snapshot: PasteboardSnapshot
      var changeCount: Int
      var failedAttempts = 0
    }

    private let dependencies: Dependencies
    private var transaction: Transaction?
    private var mutatingBoard = false
    private(set) var restorationFailed = false
    private(set) var couldNotPreserveClipboard = false
    var recoveryChanged: ((Bool) -> Void)?

    init(dependencies: Dependencies = .live) {
      self.dependencies = dependencies
    }

    @discardableResult
    func paste(
      _ selection: EmojiSelection, data: Data? = nil, to destination: InsertionDestination,
      focusRestored: Bool = false, isCurrent: () -> Bool = { true }
    ) -> Bool {
      couldNotPreserveClipboard = false
      guard !mutatingBoard, let item = Self.payload(selection, data: data),
        isCurrent(), focusRestored || dependencies.restoreFocus(destination),
        dependencies.validate(destination), isCurrent(),
        let token = beginWrite(item, isCurrent: isCurrent)
      else { return false }
      func validate() -> Bool {
        isCurrent() && dependencies.validate(destination) && isCurrent() && owns(token)
      }
      let pid = destination.application.processIdentifier
      let result: RecipientPasteCommand.Result
      if selection.asset != nil {
        guard validate() else { restore(token); return false }
        result = dependencies.postRichPaste(pid, validate)
      } else {
        result = .unavailable
      }
      let performed: Bool
      switch result {
      case .performed: performed = true
      case .failed: performed = false
      case .unavailable: performed = validate() && dependencies.postPaste(pid)
      }
      guard performed else {
        restore(token)
        return false
      }
      // Retain the owner until the callback, but never capture the snapshot in a stale closure.
      dependencies.schedule(1) { [self] in restore(token) }
      return true
    }

    @discardableResult
    func copy(_ selection: EmojiSelection, data: Data? = nil) -> Bool {
      couldNotPreserveClipboard = false
      guard !mutatingBoard, let item = Self.payload(selection, data: data),
        beginWrite(item) != nil
      else { return false }
      finish()
      return true
    }

    // Only the explicit, confirmed Copy action may replace an unsnapshotable clipboard.
    func replaceClipboard(
      _ selection: EmojiSelection, data: Data?, expectedChangeCount: Int
    ) -> Bool {
      let board = dependencies.pasteboard
      guard !mutatingBoard, couldNotPreserveClipboard, transaction == nil,
        let item = Self.payload(selection, data: data), board.changeCount == expectedChangeCount
      else { return false }
      couldNotPreserveClipboard = false
      mutatingBoard = true
      defer { mutatingBoard = false }
      let cleared = board.clearContents()
      return dependencies.write(board, [item]) && board.changeCount == cleared
    }

    private func owns(_ token: UUID) -> Bool {
      guard let transaction, transaction.token == token else { return false }
      return dependencies.pasteboard.changeCount == transaction.changeCount
    }

    private func finish() {
      transaction = nil
      if restorationFailed {
        restorationFailed = false
        recoveryChanged?(false)
      }
    }

    private func beginWrite(
      _ item: NSPasteboardItem, isCurrent: () -> Bool = { true }
    ) -> UUID? {
      guard !mutatingBoard else { return nil }
      mutatingBoard = true
      defer { mutatingBoard = false }
      let board = dependencies.pasteboard
      let snapshot: PasteboardSnapshot
      let originalCount = board.changeCount
      if let transaction, originalCount == transaction.changeCount {
        snapshot = transaction.snapshot
      } else {
        finish()
        guard
          let captured = PasteboardSnapshot.capture(
            from: board, byteLimit: dependencies.snapshotByteLimit)
        else {
          couldNotPreserveClipboard = board.changeCount == originalCount
          return nil
        }
        snapshot = captured
      }
      guard isCurrent(), board.changeCount == originalCount else { return nil }
      finish()
      let token = UUID()
      let cleared = board.clearContents()
      transaction = Transaction(token: token, snapshot: snapshot, changeCount: cleared)
      guard dependencies.write(board, [item]) else {
        restoreOwned(token)
        return nil
      }
      guard owns(token) else { finish(); return nil }
      return token
    }

    /// Synchronously drains an owned transaction for explicit recovery and orderly quit.
    @discardableResult
    func restorePendingClipboard() -> Bool {
      guard !mutatingBoard else { return false }
      if let token = transaction?.token { restore(token) }
      return transaction == nil
    }

    private func restore(_ token: UUID) {
      guard !mutatingBoard else { return }
      mutatingBoard = true
      defer { mutatingBoard = false }
      restoreOwned(token)
    }

    private func restoreOwned(_ token: UUID) {
      guard var current = transaction, current.token == token else { return }
      guard owns(token) else { finish(); return }
      let board = dependencies.pasteboard
      // An unsuccessful write can consume its items. Recreate them for each retry.
      if let items = current.snapshot.makeItems() {
        guard owns(token) else { finish(); return }
        let cleared = board.clearContents()
        if items.isEmpty || dependencies.write(board, items) || board.changeCount != cleared {
          finish()
          return
        }
        current.changeCount = cleared
      }
      current.failedAttempts += 1
      transaction = current
      if !restorationFailed {
        restorationFailed = true
        recoveryChanged?(true)
        dependencies.schedule(60) { [weak self] in
          guard let self, self.transaction?.token == token else { return }
          self.restore(token)
          if self.transaction?.token == token { self.finish() }
        }
      }
      let delays: [TimeInterval] = [0.1, 0.5, 2]
      if current.failedAttempts <= delays.count {
        dependencies.schedule(delays[current.failedAttempts - 1]) { [self] in restore(token) }
      }
    }

    private static func payload(_ selection: EmojiSelection, data: Data?) -> NSPasteboardItem? {
      let item = NSPasteboardItem()
      guard let asset = selection.asset else {
        return item.setString(selection.value, forType: .string) ? item : nil
      }
      guard let data else { return nil }
      switch asset.kind {
      case .adaptiveGlyph:
        guard RichContentImport.isValidImage(data, typeIdentifier: asset.typeIdentifier) else {
          return nil
        }
        let glyph = NSAdaptiveImageGlyph(imageContent: data)
        guard glyph.contentIdentifier == asset.identifier, glyph.imageContent == data else {
          return nil
        }
        guard write(glyph, to: item) else { return nil }
      case .image:
        guard RichContentImport.isValidImage(data, typeIdentifier: asset.typeIdentifier) else {
          return nil
        }
        if let glyph = try? InlineStickerImage.convert(
          data, identifier: InlineStickerImage.stableIdentifier(for: data),
          description: selection.value)
        {
          guard write(glyph, to: item) else { return nil }
        } else {
          guard item.setData(data, forType: NSPasteboard.PasteboardType(asset.typeIdentifier))
          else {
            return nil
          }
        }
      }
      return item
    }

    private static func write(_ glyph: NSAdaptiveImageGlyph, to item: NSPasteboardItem) -> Bool {
      guard let png = pngRepresentation(of: glyph.imageContent) else { return false }
      let html = """
        <img src="data:image/png;base64,\(png.data.base64EncodedString())" \
        style="width:\(png.size.width)px;height:\(png.size.height)px;vertical-align:middle">
        """
      let attributed = NSAttributedString(adaptiveImageGlyph: glyph, attributes: [:])
      guard
        let rtfd = try? attributed.data(
          from: NSRange(location: 0, length: attributed.length),
          documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
      else { return false }
      return item.setData(rtfd, forType: .rtfd)
        && item.setData(
          glyph.imageContent,
          forType: NSPasteboard.PasteboardType(NSAdaptiveImageGlyph.contentType.identifier))
        && item.setData(png.data, forType: .png)
        && item.setString(html, forType: .html)
    }

    private static func pngRepresentation(of data: Data) -> (data: Data, size: CGSize)? {
      guard let source = CGImageSourceCreateWithData(data as CFData, nil),
        let image = CGImageSourceCreateThumbnailAtIndex(
          source, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512
          ] as CFDictionary)
      else { return nil }
      let result = NSMutableData()
      guard
        let destination = CGImageDestinationCreateWithData(
          result, UTType.png.identifier as CFString, 1, nil)
      else { return nil }
      let scale = 24.0 / Double(max(image.width, image.height))
      let size = CGSize(width: Double(image.width) * scale, height: Double(image.height) * scale)
      CGImageDestinationAddImage(
        destination, image,
        [
          kCGImagePropertyDPIWidth: 72 / scale,
          kCGImagePropertyDPIHeight: 72 / scale
        ] as CFDictionary)
      guard CGImageDestinationFinalize(destination) else { return nil }
      return (result as Data, size)
    }
  }
}

private struct PasteboardSnapshot {
  private typealias Representation = (type: NSPasteboard.PasteboardType, data: Data)
  private var items: [[Representation]] = []

  static func capture(from pasteboard: NSPasteboard, byteLimit: Int) -> Self? {
    let count = pasteboard.changeCount
    guard let originals = pasteboard.pasteboardItems, originals.count <= 512 else { return nil }
    var remaining = byteLimit
    var typesRemaining = 2_048
    var snapshot = Self()
    for item in originals {
      let types = item.types
      guard !types.isEmpty, types.count <= typesRemaining else { return nil }
      typesRemaining -= types.count
      var representations: [Representation] = []
      for type in types {
        guard let data = item.data(forType: type), data.count <= remaining,
          pasteboard.changeCount == count
        else { return nil }
        remaining -= data.count
        representations.append((type, data))
      }
      snapshot.items.append(representations)
    }
    guard pasteboard.changeCount == count else { return nil }
    return snapshot
  }

  func makeItems() -> [NSPasteboardItem]? {
    var copies: [NSPasteboardItem] = []
    for representations in items {
      let item = NSPasteboardItem()
      for representation in representations {
        guard item.setData(representation.data, forType: representation.type) else { return nil }
      }
      copies.append(item)
    }
    return copies
  }
}
