import AppKit
import Carbon.HIToolbox
import ImageIO
import UniformTypeIdentifiers

enum TextPasteController {
  static let session = Session()

  /// Only immutable data crosses back to AppKit. Expensive image decoding,
  /// HEIC encoding and PNG/HTML fallbacks run before touching the pasteboard.
  nonisolated struct Payload: Sendable {
    private enum Contents: Sendable {
      case text(String)
      case image(Data, type: String)
      case glyph(Data, png: Data, html: String)
    }

    private let contents: Contents

    var isRich: Bool {
      if case .text = contents { return false }
      return true
    }

    @MainActor static func prepare(_ selection: EmojiSelection, data: Data?) async -> Self? {
      guard !Task.isCancelled else { return nil }
      guard selection.asset != nil else { return Self(selection, data: nil) }
      return await prepareImage(selection, data: data)
    }

    @MainActor static func prepare(unsaved glyph: NSAdaptiveImageGlyph) async -> Self? {
      let reference = EmojiAssetReference(
        kind: .adaptiveGlyph, identifier: glyph.contentIdentifier,
        typeIdentifier: NSAdaptiveImageGlyph.contentType.identifier)
      let selection = EmojiSelection(
        id: glyph.contentIdentifier, value: glyph.contentDescription, asset: reference)
      return await prepare(selection, data: glyph.imageContent)
    }

    @concurrent private static func prepareImage(
      _ selection: EmojiSelection, data: Data?
    ) async -> Self? {
      autoreleasepool {
        guard !Task.isCancelled else { return nil }
        return Self(selection, data: data)
      }
    }

    init?(_ selection: EmojiSelection, data: Data?) {
      guard let asset = selection.asset else {
        contents = .text(selection.value)
        return
      }
      guard let data,
        let source = RichContentImport.validatedSource(data, typeIdentifier: asset.typeIdentifier)
      else { return nil }
      let glyphData: Data
      let image: CGImage
      switch asset.kind {
      case .adaptiveGlyph:
        let glyph = NSAdaptiveImageGlyph(imageContent: data)
        guard glyph.contentIdentifier == asset.identifier, glyph.imageContent == data else {
          return nil
        }
        guard
          let thumbnail = CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceCreateThumbnailWithTransform: true,
              kCGImageSourceThumbnailMaxPixelSize: 512
            ] as CFDictionary)
        else { return nil }
        glyphData = data
        image = thumbnail
      case .image:
        guard
          let sticker = try? InlineStickerImage.convert(
            source, identifier: InlineStickerImage.stableIdentifier(for: data),
            description: selection.value)
        else {
          contents = .image(data, type: asset.typeIdentifier)
          return
        }
        glyphData = sticker.glyph.imageContent
        // Both representations come from the same oriented, padded pixels.
        // Avoid decoding the lossy HEIC again to create a lossless fallback.
        image = sticker.canvas
      }
      guard let png = Self.pngRepresentation(of: image) else { return nil }
      let html = """
        <img src="data:image/png;base64,\(png.data.base64EncodedString())" \
        style="width:\(png.size.width)px;height:\(png.size.height)px;vertical-align:middle">
        """
      contents = .glyph(glyphData, png: png.data, html: html)
    }

    @MainActor fileprivate func makeItem() -> NSPasteboardItem? {
      let item = NSPasteboardItem()
      switch contents {
      case .text(let value):
        guard item.setString(value, forType: .string) else { return nil }
      case .image(let data, let type):
        guard item.setData(data, forType: NSPasteboard.PasteboardType(type)) else { return nil }
      case .glyph(let data, let png, let html):
        let glyph = NSAdaptiveImageGlyph(imageContent: data)
        let attributed = NSAttributedString(adaptiveImageGlyph: glyph, attributes: [:])
        guard
          let rtfd = try? attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]),
          item.setData(rtfd, forType: .rtfd),
          item.setData(
            data,
            forType: NSPasteboard.PasteboardType(
              NSAdaptiveImageGlyph.contentType.identifier)),
          item.setData(png, forType: .png), item.setString(html, forType: .html)
        else { return nil }
      }
      return item
    }

    private static func pngRepresentation(of image: CGImage) -> (data: Data, size: CGSize)? {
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

    final class Request {
      fileprivate var changeCount: Int
      fileprivate var startedWrite = false

      fileprivate init(changeCount: Int) { self.changeCount = changeCount }

      fileprivate func takeOwnership(of board: NSPasteboard) -> Int {
        startedWrite = true
        changeCount = board.clearContents()
        return changeCount
      }
    }

    enum PasteResult {
      case dispatched
      case awaitingFocus
      case failed
    }

    private var latestRequest: Request?

    /// Capture ownership before any asynchronous asset I/O. A newer request
    /// supersedes an older one even when conversion completes out of order.
    func beginRequest() -> Request {
      let request = Request(changeCount: dependencies.pasteboard.changeCount)
      latestRequest = request
      couldNotPreserveClipboard = false
      return request
    }

    func isLatest(_ request: Request) -> Bool {
      request === latestRequest && !Task.isCancelled
    }

    func isUninterrupted(_ request: Request) -> Bool {
      isLatest(request) && request.changeCount == dependencies.pasteboard.changeCount
    }

    func isPending(_ request: Request) -> Bool {
      !request.startedWrite && isUninterrupted(request)
    }

    func paste(
      _ payload: Payload, to destination: InsertionDestination, request: Request,
      focusRestored: Bool = false, isCurrent: () -> Bool = { true }
    ) -> PasteResult {
      func current() -> Bool {
        isCurrent() && isLatest(request)
      }
      guard !mutatingBoard, current(), isPending(request),
        focusRestored || dependencies.restoreFocus(destination)
      else { return .failed }
      guard dependencies.validate(destination) else { return .awaitingFocus }
      func validDestination() -> Bool {
        current() && dependencies.validate(destination) && current()
      }
      guard let item = payload.makeItem(), current(), isPending(request),
        let token = beginWrite(item, request: request, isCurrent: validDestination)
      else { return .failed }
      func validate() -> Bool {
        validDestination() && owns(token)
      }
      let pid = destination.application.processIdentifier
      let result: RecipientPasteCommand.Result
      if payload.isRich {
        guard validate() else { restore(token); return .failed }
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
        return .failed
      }
      // Retain the owner until the callback, but never capture the snapshot in a stale closure.
      PickerPerformance.mark("Dispatched")
      dependencies.schedule(1) { [self] in restore(token) }
      return .dispatched
    }

    func copy(
      _ payload: Payload, request: Request, isCurrent: () -> Bool = { true }
    ) -> Bool {
      guard !mutatingBoard, isPending(request), let item = payload.makeItem(), isPending(request),
        beginWrite(item, request: request, isCurrent: { isCurrent() && self.isLatest(request) })
          != nil
      else { return false }
      finish()
      return true
    }

    // Only the explicit, confirmed Copy action may replace an unsnapshotable clipboard.
    func replaceClipboard(
      _ payload: Payload, request: Request, isCurrent: () -> Bool = { true }
    ) -> Bool {
      let board = dependencies.pasteboard
      guard !mutatingBoard, couldNotPreserveClipboard, transaction == nil, isPending(request),
        let item = payload.makeItem(), isCurrent(), isPending(request)
      else { return false }
      couldNotPreserveClipboard = false
      mutatingBoard = true
      defer { mutatingBoard = false }
      let cleared = request.takeOwnership(of: board)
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
      _ item: NSPasteboardItem, request: Request, isCurrent: () -> Bool
    ) -> UUID? {
      guard !mutatingBoard else { return nil }
      mutatingBoard = true
      defer { mutatingBoard = false }
      let board = dependencies.pasteboard
      let snapshot: PasteboardSnapshot
      let originalCount = request.changeCount
      guard board.changeCount == originalCount else { return nil }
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
      // Notify recovery observers only after the replacement has taken ownership.
      // An observer can itself start another request or change the pasteboard.
      let wasRecovering = restorationFailed
      restorationFailed = false
      let token = UUID()
      let cleared = request.takeOwnership(of: board)
      transaction = Transaction(token: token, snapshot: snapshot, changeCount: cleared)
      guard dependencies.write(board, [item]) else {
        restoreOwned(token)
        if wasRecovering && !restorationFailed { recoveryChanged?(false) }
        return nil
      }
      if wasRecovering { recoveryChanged?(false) }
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
        let restored = items.isEmpty || dependencies.write(board, items)
        guard board.changeCount == cleared else { finish(); return }
        // A later image may still be preparing when the previous paste's timer
        // fires. Only our own restoration can advance that request's count.
        if latestRequest?.changeCount == current.changeCount {
          latestRequest?.changeCount = cleared
        }
        if restored {
          PickerPerformance.mark("Restored")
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
