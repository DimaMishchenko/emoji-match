import AppKit
import ApplicationServices
import ImageIO
import Testing

@testable import MojiMoji

@Suite struct TextPasteControllerTests {
  @Test func staticImageCopyAndPasteDeliverInlineGlyphWithStableIdentityAndImageFallback() throws {
    _ = NSApplication.shared
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("Fixtures/InsertionOriginalAdaptiveGlyph.heic")
    let source = try #require(
      CGImageSourceCreateWithData(try Data(contentsOf: fixture) as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let context = try #require(
      CGContext(
        data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    let largeImage = try #require(context.makeImage())
    let encoded = NSMutableData()
    let encoder = try #require(
      CGImageDestinationCreateWithData(encoded, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(encoder, largeImage, nil)
    #expect(CGImageDestinationFinalize(encoder))
    let original = encoded as Data
    let selection = EmojiSelection(
      id: "image-sticker", value: "Photo sticker",
      asset: .init(kind: .image, identifier: "original-image", typeIdentifier: "public.png"))
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    var identifiers: [String] = []
    for copying in [true, false] {
      if copying {
        #expect(harness.session.copy(selection, data: original))
      } else {
        #expect(harness.session.paste(selection, data: original, to: try destination()))
      }
      let rtfd = try #require(harness.board.data(forType: .rtfd))
      let attributed = try #require(NSAttributedString(rtfd: rtfd, documentAttributes: nil))
      let glyph = try #require(
        attributed.attribute(.adaptiveImageGlyph, at: 0, effectiveRange: nil)
          as? NSAdaptiveImageGlyph)
      #expect(glyph.contentDescription == "Photo sticker")
      #expect(glyph.contentIdentifier == InlineStickerImage.stableIdentifier(for: original))
      identifiers.append(glyph.contentIdentifier)
      #expect(attributed.attribute(.attachment, at: 0, effectiveRange: nil) == nil)
      let receiver = NSTextView()
      receiver.isRichText = true
      receiver.importsGraphics = true
      #expect(receiver.readSelection(from: harness.board))
      let inserted = try #require(
        receiver.attributedString().attribute(.adaptiveImageGlyph, at: 0, effectiveRange: nil)
          as? NSAdaptiveImageGlyph)
      #expect(inserted.contentIdentifier == glyph.contentIdentifier)
      #expect(inserted.imageContent == glyph.imageContent)
      let png = try #require(harness.board.data(forType: .png))
      let fallbackSource = try #require(CGImageSourceCreateWithData(png as CFData, nil))
      let fallback = try #require(CGImageSourceCreateImageAtIndex(fallbackSource, 0, nil))
      #expect(max(fallback.width, fallback.height) == 512)
    }
    #expect(identifiers[0] == identifiers[1])
    #expect(harness.board.string(forType: .string) == nil)
  }

  @Test func richMenuPastePerformsExactlyOnceWithoutPIDFallback() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let menu = PasteMenuFixture()
    harness.richPaste = { pid, validate in
      RecipientPasteCommand.perform(for: pid, validate: validate, dependencies: menu.dependencies)
    }
    let (selection, bytes) = try richSelection()
    #expect(harness.session.paste(selection, data: bytes, to: try destination()))
    #expect(menu.presses == 1)
    #expect(harness.events.isEmpty)
    #expect(harness.richPasteCalls == 1)
    #expect(harness.callbacks.count == 1)
    harness.callbacks[0]()
    #expect(harness.board.string(forType: .string) == "original")
  }

  @Test func failedMenuPressNeverRetriesAndRestoresClipboard() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let menu = PasteMenuFixture()
    menu.pressSucceeds = false
    harness.richPaste = { pid, validate in
      RecipientPasteCommand.perform(for: pid, validate: validate, dependencies: menu.dependencies)
    }
    let (selection, bytes) = try richSelection()
    #expect(!harness.session.paste(selection, data: bytes, to: try destination()))
    #expect(menu.presses == 1)
    #expect(harness.events.isEmpty)
    #expect(harness.callbacks.isEmpty)
    #expect(harness.board.string(forType: .string) == "original")
  }

  @Test func unavailableMenuFallsBackToPIDOnce() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let menu = PasteMenuFixture()
    menu.command = "x"
    harness.richPaste = { pid, validate in
      RecipientPasteCommand.perform(for: pid, validate: validate, dependencies: menu.dependencies)
    }
    let (selection, bytes) = try richSelection()
    #expect(harness.session.paste(selection, data: bytes, to: try destination()))
    #expect(menu.presses == 0)
    #expect(menu.itemRoleReads == 0)
    #expect(harness.events == [NSRunningApplication.current.processIdentifier])
    #expect(harness.richPasteCalls == 1)
    #expect(harness.callbacks.count == 1)
  }

  @Test func focusChangeDuringDiscoveryAbortsMenuAndUnavailableFallback() throws {
    for available in [true, false] {
      let harness = PasteHarness()
      defer { harness.board.releaseGlobally() }
      let menu = PasteMenuFixture()
      menu.command = available ? "v" : "x"
      menu.onDiscovery = { harness.destinationValid = false }
      harness.richPaste = { pid, validate in
        RecipientPasteCommand.perform(for: pid, validate: validate, dependencies: menu.dependencies)
      }
      let (selection, bytes) = try richSelection()
      #expect(!harness.session.paste(selection, data: bytes, to: try destination()))
      #expect(menu.presses == 0)
      #expect(harness.events.isEmpty)
      #expect(harness.callbacks.isEmpty)
      #expect(harness.board.string(forType: .string) == "original")
    }
  }

  @Test func clipboardChangeDuringDiscoveryPreventsEitherPasteAndPreservesCopy() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let menu = PasteMenuFixture()
    menu.onDiscovery = {
      harness.board.clearContents()
      _ = harness.board.setString("intervening copy", forType: .string)
    }
    harness.richPaste = { pid, validate in
      RecipientPasteCommand.perform(for: pid, validate: validate, dependencies: menu.dependencies)
    }
    let (selection, bytes) = try richSelection()
    #expect(!harness.session.paste(selection, data: bytes, to: try destination()))
    #expect(menu.presses == 0)
    #expect(harness.events.isEmpty)
    #expect(harness.board.string(forType: .string) == "intervening copy")
  }

  @Test func plainTextSkipsMenuDiscovery() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    harness.richPaste = { _, _ in .failed }
    #expect(harness.session.paste(emoji, to: try destination()))
    #expect(harness.richPasteCalls == 0)
    #expect(harness.events.count == 1)
  }

  @Test func menuRequiresUniqueEnabledPrimaryCommandWithPressAction() {
    for failure in ["duplicate", "disabled", "no action", "modifiers", "wrong role", "too many"] {
      let menu = PasteMenuFixture()
      switch failure {
      case "duplicate": menu.duplicate = true
      case "disabled": menu.enabled = false
      case "no action": menu.hasPress = false
      case "modifiers": menu.modifiers = 1
      case "wrong role": menu.itemRole = kAXMenuRole
      default: menu.oversized = true
      }
      var validations = 0
      #expect(
        RecipientPasteCommand.perform(
          for: 1,
          validate: {
            validations += 1; return true
          }, dependencies: menu.dependencies)
          == .unavailable)
      #expect(menu.presses == 0)
      #expect(validations == 0)
    }
  }

  @Test func menuDoesNotDescendIntoRecentOrNestedSubmenus() {
    let menu = PasteMenuFixture()
    menu.command = "x"
    #expect(
      RecipientPasteCommand.perform(for: 1, validate: { true }, dependencies: menu.dependencies)
        == .unavailable)
    #expect(menu.presses == 0)
    #expect(!menu.childrenRead.contains(5))
  }

  @Test func adaptiveGlyphOffersRichAndPNGRepresentationsForOnePasteAndCopy() throws {
    _ = NSApplication.shared
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("Fixtures/InsertionOriginalAdaptiveGlyph.heic")
    let bytes = try Data(contentsOf: fixture)
    let glyph = NSAdaptiveImageGlyph(imageContent: bytes)
    let selection = EmojiSelection(
      id: "glyph", value: "description must not become text",
      asset: EmojiAssetReference(
        kind: .adaptiveGlyph, identifier: glyph.contentIdentifier, typeIdentifier: "public.heic")
    )
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }

    for copying in [false, true] {
      if copying {
        #expect(harness.session.copy(selection, data: bytes))
      } else {
        #expect(harness.session.paste(selection, data: bytes, to: try destination()))
      }
      let item = try #require(harness.board.pasteboardItems?.first)
      #expect(harness.board.pasteboardItems?.count == 1)
      #expect(Set(item.types) == Set([.rtfd, .init("public.heic"), .png, .html]))
      #expect(item.availableType(from: [.rtfd, .png]) == .rtfd)
      #expect(item.availableType(from: [.png]) == .png)
      #expect(item.availableType(from: [.string]) == nil)
      #expect(harness.board.string(forType: .string) == nil)
      #expect(item.data(forType: .init("public.heic")) == bytes)

      let rtfd = try #require(item.data(forType: .rtfd))
      let rich = try NSAttributedString(
        data: rtfd, options: [.documentType: NSAttributedString.DocumentType.rtfd],
        documentAttributes: nil)
      #expect(rich.length == 1)
      let restoredGlyph = try #require(
        rich.attribute(.adaptiveImageGlyph, at: 0, effectiveRange: nil) as? NSAdaptiveImageGlyph)
      #expect(restoredGlyph.contentIdentifier == glyph.contentIdentifier)
      #expect(restoredGlyph.imageContent == bytes)

      let png = try #require(item.data(forType: .png))
      #expect(png.prefix(8) == Data([137, 80, 78, 71, 13, 10, 26, 10]))
      let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
      #expect(CGImageSourceGetType(source) as String? == "public.png")
      let fallback = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
      let originalSource = try #require(CGImageSourceCreateWithData(bytes as CFData, nil))
      let original = try #require(CGImageSourceCreateImageAtIndex(originalSource, 0, nil))
      #expect(original.width == 160)
      #expect(original.height == 160)
      #expect(fallback.width == 160)
      #expect(fallback.height == 160)
      let originalPixels = try pixels(of: original)
      #expect(try pixels(of: fallback) == originalPixels)
      let nativeImage = try #require(NSImage(data: png))
      #expect(abs(nativeImage.size.width - 24) < 0.01)
      #expect(abs(nativeImage.size.height - 24) < 0.01)
      #expect(Set(originalPixels).count > 16)
      #expect(try Data(contentsOf: fixture) == bytes)
      #expect(harness.events.count == 1)
      #expect(harness.callbacks.count == 1)
    }
    harness.callbacks[0]()
    #expect(harness.board.data(forType: .png) != nil)
    #expect(harness.events.count == 1)
    #expect(harness.callbacks.count == 1)
    #expect(try Data(contentsOf: fixture) == bytes)
  }

  @Test func unsavedGenmojiCanBeCopiedExplicitlyWithoutRecordingAnInsertion() async throws {
    let suite = "UnsavedGenmoji.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
    let harness = PasteHarness()
    defer {
      harness.board.releaseGlobally()
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    let store = EmojiUsageStore(
      defaults: defaults, storageKey: "test", libraryDirectory: directory, assetCountLimit: 0)
    let (_, bytes) = try richSelection()
    let glyph = NSAdaptiveImageGlyph(imageContent: bytes)
    #expect(throws: EmojiLibraryStorage.LibraryError.quotaExceeded) {
      try store.importAdaptiveGlyph(glyph, asGenmoji: true)
    }
    let payload = try #require(await TextPasteController.Payload.prepare(unsaved: glyph))
    #expect(harness.board.string(forType: .string) == "original")

    let stale = harness.session.beginRequest()
    harness.board.clearContents()
    #expect(harness.board.setString("external", forType: .string))
    #expect(!harness.session.copy(payload, request: stale))
    #expect(harness.board.string(forType: .string) == "external")

    let requested = harness.session.beginRequest()
    #expect(harness.session.copy(payload, request: requested))
    #expect(harness.board.data(forType: .init("public.heic")) == bytes)
    #expect(harness.board.data(forType: .rtfd) != nil)
    #expect(harness.board.string(forType: .string) == nil)
    #expect(harness.events.isEmpty)
    #expect(harness.callbacks.isEmpty)
    #expect(store.availableImports.isEmpty)
    #expect(store.suggestions().isEmpty)
  }

  @Test func nativeControlsNegotiateAdaptiveGlyphOrImageAttachment() throws {
    _ = NSApplication.shared
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("Fixtures/InsertionOriginalAdaptiveGlyph.heic")
    let bytes = try Data(contentsOf: fixture)
    let glyph = NSAdaptiveImageGlyph(imageContent: bytes)
    let selection = EmojiSelection(
      id: "glyph", value: "description",
      asset: EmojiAssetReference(
        kind: .adaptiveGlyph, identifier: glyph.contentIdentifier, typeIdentifier: "public.heic"))
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    #expect(harness.session.copy(selection, data: bytes))

    let rich = NSTextView(frame: .init(x: 0, y: 0, width: 300, height: 100))
    rich.isRichText = true
    rich.importsGraphics = true
    #expect(rich.readSelection(from: harness.board))
    #expect(rich.string.utf16.count == 1)
    let restored = try #require(
      rich.textStorage?.attribute(.adaptiveImageGlyph, at: 0, effectiveRange: nil)
        as? NSAdaptiveImageGlyph)
    #expect(restored.contentIdentifier == glyph.contentIdentifier)
    #expect(restored.imageContent == bytes)

    let imageOnly = PNGOnlyTextView(frame: rich.frame)
    imageOnly.isRichText = true
    imageOnly.importsGraphics = true
    #expect(!imageOnly.supportsAdaptiveImageGlyph)
    #expect(imageOnly.readSelection(from: harness.board))
    #expect(imageOnly.string.utf16.count == 1)
    #expect(
      imageOnly.textStorage?.attribute(.adaptiveImageGlyph, at: 0, effectiveRange: nil) == nil)
    #expect(
      imageOnly.textStorage?.attribute(.attachment, at: 0, effectiveRange: nil)
        is NSTextAttachment)
    #expect(harness.events.isEmpty)
  }

  @Test func invalidAdaptiveGlyphAssetsNeverMutateClipboard() throws {
    let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("Fixtures/InsertionOriginalAdaptiveGlyph.heic")
    let bytes = try Data(contentsOf: fixture)
    let identifier = NSAdaptiveImageGlyph(imageContent: bytes).contentIdentifier
    for (data, assetIdentifier, type) in [
      (Data?.none, identifier, "public.heic"),
      (Data([1, 2, 3]), identifier, "public.heic"),
      (bytes, "wrong identifier", "public.heic"),
      (bytes, identifier, "public.png")
    ] {
      let harness = PasteHarness()
      defer { harness.board.releaseGlobally() }
      let selection = EmojiSelection(
        id: "invalid", value: "description",
        asset: EmojiAssetReference(
          kind: .adaptiveGlyph, identifier: assetIdentifier, typeIdentifier: type))
      let count = harness.board.changeCount
      #expect(!harness.session.copy(selection, data: data))
      #expect(!harness.session.paste(selection, data: data, to: try destination()))
      #expect(harness.board.changeCount == count)
      #expect(harness.board.string(forType: .string) == "original")
      #expect(harness.events.isEmpty)
      #expect(harness.callbacks.isEmpty)
      #expect(harness.validationCalls == 0)
    }
  }

  @Test func preparingAnImageCannotDisplaceANewerRequestOrAnOutsideCopy() async throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let (selection, bytes) = try richSelection()
    let older = harness.session.beginRequest()
    let latest = harness.session.beginRequest()
    let payload = try #require(await TextPasteController.Payload.prepare(selection, data: bytes))
    #expect(!harness.session.isLatest(older))
    #expect(harness.session.isLatest(latest))
    #expect(!harness.session.copy(payload, request: older))
    #expect(harness.session.paste(payload, to: try destination(), request: older) == .failed)
    #expect(harness.board.string(forType: .string) == "original")
    #expect(harness.session.copy(payload, request: latest))
    #expect(
      harness.board.data(
        forType:
          NSPasteboard.PasteboardType(NSAdaptiveImageGlyph.contentType.identifier)) == bytes)
    let request = harness.session.beginRequest()
    harness.board.clearContents()
    #expect(harness.board.setString("other", forType: .string))
    #expect(harness.session.isLatest(request))
    #expect(!harness.session.isPending(request))
    #expect(!harness.session.copy(payload, request: request))
    #expect(harness.session.paste(payload, to: try destination(), request: request) == .failed)
    #expect(harness.events.isEmpty)
    #expect(harness.board.string(forType: .string) == "other")
  }

  @Test func unsettledRecipientCanRetryBeforeWritingOnly() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let payload = try #require(TextPasteController.Payload(emoji, data: nil))
    let request = harness.session.beginRequest()
    harness.failValidationOnCall = 1
    let recipient = try destination()
    #expect(harness.session.paste(payload, to: recipient, request: request) == .awaitingFocus)
    #expect(harness.board.string(forType: .string) == "original")
    #expect(harness.session.paste(payload, to: recipient, request: request) == .dispatched)
    #expect(harness.session.paste(payload, to: recipient, request: request) == .failed)
    #expect(harness.events.count == 1)
    #expect(harness.session.restorePendingClipboard())
  }

  @Test func interveningCopySurvivesDelayedRestore() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    #expect(harness.session.paste(emoji, to: try destination()))
    harness.board.clearContents()
    #expect(harness.board.setString("new user copy", forType: .string))
    harness.callbacks[0]()
    #expect(harness.board.string(forType: .string) == "new user copy")
  }

  @Test func overlappingPastesRestoreOriginalAndIgnoreStaleCallbacks() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    #expect(harness.session.paste(emoji, to: try destination()))
    #expect(harness.session.paste(EmojiSelection(id: "b", value: "second"), to: try destination()))
    harness.callbacks[0]()
    #expect(harness.board.string(forType: .string) == "second")
    harness.callbacks[1]()
    #expect(harness.board.string(forType: .string) == "original")
    #expect(harness.events.count == 2)
    #expect(harness.events.allSatisfy { $0 == NSRunningApplication.current.processIdentifier })
  }

  @Test func newRequestSurvivesOnlyOurOwnPreviousRestoration() throws {
    for outsideCopy in [false, true] {
      let harness = PasteHarness()
      defer { harness.board.releaseGlobally() }
      let payload = try #require(TextPasteController.Payload(emoji, data: nil))
      let first = harness.session.beginRequest()
      #expect(harness.session.paste(payload, to: try destination(), request: first) == .dispatched)
      let second = harness.session.beginRequest()
      harness.callbacks[0]()
      #expect(harness.board.string(forType: .string) == "original")
      #expect(!harness.session.isPending(first))
      #expect(harness.session.isPending(second))
      if outsideCopy {
        harness.board.clearContents()
        #expect(harness.board.setString("external", forType: .string))
      }
      #expect(harness.session.copy(payload, request: second) == !outsideCopy)
      #expect(harness.board.string(forType: .string) == (outsideCopy ? "external" : emoji.value))
      #expect(!harness.session.copy(payload, request: second))
    }
  }

  @Test func deliberateCopyCancelsPasteRestoration() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    #expect(harness.session.paste(emoji, to: try destination()))
    #expect(harness.session.copy(EmojiSelection(id: "copy", value: "keep")))
    harness.callbacks[0]()
    #expect(harness.board.string(forType: .string) == "keep")
    #expect(harness.events.count == 1)
  }

  @Test func externalCopyBetweenPastesBecomesNewRestorationSnapshot() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    #expect(harness.session.paste(emoji, to: try destination()))
    harness.board.clearContents()
    #expect(harness.board.setString("external", forType: .string))
    #expect(harness.session.paste(emoji, to: try destination()))
    harness.callbacks[1]()
    harness.callbacks[0]()
    #expect(harness.board.string(forType: .string) == "external")
  }

  @Test func writeAndEventFailuresRestoreOriginalWithoutScheduling() throws {
    for failure in ["write", "event"] {
      let harness = PasteHarness()
      defer { harness.board.releaseGlobally() }
      harness.failNextWrite = failure == "write"
      harness.postSucceeds = failure != "event"
      #expect(!harness.session.paste(emoji, to: try destination()))
      #expect(harness.board.string(forType: .string) == "original")
      #expect(harness.callbacks.isEmpty)
      #expect(harness.events.isEmpty)
    }
  }

  @Test func staleDestinationAfterSnapshotNeverChangesClipboard() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let changeCount = harness.board.changeCount
    harness.failValidationOnCall = 2
    #expect(!harness.session.paste(emoji, to: try destination()))
    #expect(harness.board.changeCount == changeCount)
    #expect(harness.board.string(forType: .string) == "original")
    #expect(harness.events.isEmpty)
  }

  @Test func failedCopyOwnsItsRollbackButCannotReuseTheRequest() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let payload = try #require(TextPasteController.Payload(emoji, data: nil))
    let write = harness.session.beginRequest()
    harness.failNextWrite = true
    #expect(!harness.session.copy(payload, request: write))
    #expect(harness.session.isUninterrupted(write))
    #expect(!harness.session.isPending(write))
    #expect(!harness.session.copy(payload, request: write))
    #expect(harness.board.string(forType: .string) == "original")
    harness.board.clearContents()
    #expect(harness.board.setString("other", forType: .string))
    #expect(!harness.session.isUninterrupted(write))
    #expect(harness.board.string(forType: .string) == "other")
  }

  @Test func invalidatedSelectionCannotReplaceTheClipboard() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let payload = try #require(TextPasteController.Payload(emoji, data: nil))
    let write = harness.session.beginRequest()
    let originalCount = harness.board.changeCount
    #expect(!harness.session.copy(payload, request: write, isCurrent: { false }))
    #expect(!harness.session.couldNotPreserveClipboard)
    #expect(harness.board.changeCount == originalCount)
    #expect(harness.board.string(forType: .string) == "original")
  }

  @Test func staleDestinationAfterWriteRollsBackWithoutPosting() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let changeCount = harness.board.changeCount
    harness.failValidationOnCall = 3
    #expect(!harness.session.paste(emoji, to: try destination()))
    #expect(harness.board.changeCount > changeCount)
    #expect(harness.board.string(forType: .string) == "original")
    #expect(harness.events.isEmpty)
  }

  @Test func restorationWriteFailureIsReported() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    #expect(harness.session.paste(emoji, to: try destination()))
    harness.failNextWrite = true
    harness.callbacks[0]()
    #expect(harness.session.restorationFailed)
  }

  @Test func failedRestoreRetainsSnapshotAndRetriesOnlyWhileOwner() throws {
    for competingCopy in [false, true] {
      let harness = PasteHarness()
      defer { harness.board.releaseGlobally() }
      var status: [Bool] = []
      harness.session.recoveryChanged = { status.append($0) }
      #expect(harness.session.paste(emoji, to: try destination()))
      harness.failNextWrite = true
      harness.callbacks[0]()
      #expect(harness.session.restorationFailed)
      if competingCopy {
        harness.board.clearContents()
        #expect(harness.board.setString("other", forType: .string))
      }
      harness.callbacks.last?()
      #expect(harness.board.string(forType: .string) == (competingCopy ? "other" : "original"))
      #expect(!harness.session.restorationFailed)
      #expect(status == [true, false])
    }
  }

  @Test func rollbackFailureAlsoRetainsSnapshotAndQuitDrainsIt() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    harness.writeFailuresRemaining = 2
    #expect(!harness.session.paste(emoji, to: try destination()))
    #expect(harness.session.restorationFailed)
    #expect(harness.session.restorePendingClipboard())
    #expect(harness.board.string(forType: .string) == "original")
    #expect(harness.session.paste(emoji, to: try destination()))
    #expect(harness.session.restorePendingClipboard())
    harness.board.clearContents()
    #expect(harness.board.setString("later", forType: .string))
    for action in harness.callbacks { action() }
    #expect(harness.board.string(forType: .string) == "later")
  }

  @Test func manualRestoreReportsARealFailureOnlyWhileItOwnsTheBoard() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    #expect(harness.session.paste(emoji, to: try destination()))
    harness.writeFailuresRemaining = 2
    harness.callbacks[0]()
    #expect(harness.session.restorationFailed)
    #expect(!harness.session.restorePendingClipboard())
    #expect(harness.session.restorationFailed)
    harness.board.clearContents()
    #expect(harness.board.setString("other", forType: .string))
    #expect(harness.session.restorePendingClipboard())
    #expect(!harness.session.restorationFailed)
    for callback in harness.callbacks { callback() }
    #expect(harness.board.string(forType: .string) == "other")
  }

  @Test func expirationAndOlderRetryNeverOverwriteAnotherOperation() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    #expect(harness.session.paste(emoji, to: try destination()))
    harness.writeFailuresRemaining = 100
    harness.callbacks[0]()
    #expect(harness.session.restorationFailed)
    let expire = harness.callbacks[1]
    let retry = harness.callbacks[2]
    expire()
    #expect(!harness.session.restorationFailed)
    harness.writeFailuresRemaining = 0
    #expect(harness.session.copy(emoji))
    retry()
    #expect(harness.board.string(forType: .string) == emoji.value)
  }

  @Test func oversizedOriginalIsUntouchedWithoutExplicitReplacement() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    harness.byteLimit = 3
    let before = harness.board.changeCount
    #expect(!harness.session.paste(emoji, to: try destination()))
    #expect(harness.session.couldNotPreserveClipboard)
    let first = harness.session.beginRequest()
    let payload = try #require(TextPasteController.Payload(emoji, data: nil))
    #expect(!harness.session.copy(payload, request: first))
    #expect(!harness.session.replaceClipboard(payload, request: first, isCurrent: { false }))
    #expect(harness.board.changeCount == before)
    #expect(harness.board.string(forType: .string) == "original")
    harness.board.clearContents()
    #expect(harness.board.setString("new owner", forType: .string))
    #expect(!harness.session.replaceClipboard(payload, request: first))
    #expect(harness.board.string(forType: .string) == "new owner")
    let latest = harness.session.beginRequest()
    #expect(!harness.session.copy(payload, request: latest))
    #expect(harness.session.replaceClipboard(payload, request: latest))
    #expect(harness.board.string(forType: .string) == emoji.value)
  }

  @Test func releaseDoesNotStrandTemporaryPaste() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    var session: TextPasteController.Session? = harness.session
    #expect(try session?.paste(emoji, to: destination()) == true)
    harness.session = TextPasteController.Session(dependencies: .live)
    session = nil
    harness.callbacks[0]()
    #expect(harness.board.string(forType: .string) == "original")
  }

  @Test func deniedFocusDoesNotTouchClipboard() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    harness.restoreAllowed = false
    let count = harness.board.changeCount
    #expect(!harness.session.paste(emoji, to: try destination()))
    #expect(harness.board.changeCount == count)
    #expect(harness.events.isEmpty)
  }

  @Test func missingRichBytesDoesNotFlattenOrTouchClipboard() {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let count = harness.board.changeCount
    let selection = EmojiSelection(
      id: "rich", value: "description",
      asset: EmojiAssetReference(kind: .image, identifier: "image", typeIdentifier: "public.png")
    )
    #expect(!harness.session.copy(selection))
    #expect(harness.board.changeCount == count)
  }

  @Test func restorePreservesMultipleItemsAndRepresentations() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    let first = NSPasteboardItem()
    #expect(first.setString("first", forType: .string))
    let custom = NSPasteboard.PasteboardType("com.example.original")
    #expect(first.setData(Data([0, 1, 2]), forType: custom))
    let second = NSPasteboardItem()
    #expect(second.setString("second", forType: .string))
    harness.board.clearContents()
    #expect(harness.board.writeObjects([first, second]))
    #expect(harness.session.paste(emoji, to: try destination()))
    harness.callbacks[0]()
    #expect(harness.board.pasteboardItems?.count == 2)
    #expect(harness.board.pasteboardItems?.first?.data(forType: custom) == Data([0, 1, 2]))
    #expect(harness.board.pasteboardItems?.last?.string(forType: .string) == "second")
  }

  @Test func failedOverlappingPasteRestoresOriginalAndInvalidatesOlderCallback() throws {
    let harness = PasteHarness()
    defer { harness.board.releaseGlobally() }
    #expect(harness.session.paste(emoji, to: try destination()))
    harness.postSucceeds = false
    #expect(!harness.session.paste(emoji, to: try destination()))
    #expect(harness.board.string(forType: .string) == "original")
    harness.board.clearContents()
    #expect(harness.board.setString("later", forType: .string))
    harness.callbacks[0]()
    #expect(harness.board.string(forType: .string) == "later")
  }
}

extension TextPasteController.Session {
  /// Direct fixture construction uses the same content validation and transaction
  /// as async delivery, without involving a file-backed library in board-only tests.
  func paste(
    _ selection: EmojiSelection, data: Data? = nil, to target: InsertionDestination
  ) -> Bool {
    let request = beginRequest()
    guard let payload = TextPasteController.Payload(selection, data: data) else { return false }
    return paste(payload, to: target, request: request) == .dispatched
  }

  func copy(_ selection: EmojiSelection, data: Data? = nil) -> Bool {
    let request = beginRequest()
    guard let payload = TextPasteController.Payload(selection, data: data) else { return false }
    return copy(payload, request: request)
  }
}

private let emoji = EmojiSelection(id: "smile", value: "😀")

private func pixels(of image: CGImage) throws -> Data {
  let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
  var data = Data(count: image.width * image.height * 4)
  try data.withUnsafeMutableBytes { buffer in
    let context = try #require(
      CGContext(
        data: buffer.baseAddress, width: image.width, height: image.height,
        bitsPerComponent: 8, bytesPerRow: image.width * 4, space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          | CGBitmapInfo.byteOrder32Big.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
  }
  return data
}

private func destination() throws -> InsertionDestination {
  let element = AXUIElementCreateApplication(NSRunningApplication.current.processIdentifier)
  let dependencies = InsertionDestination.Dependencies(
    frontmostApplication: { .current }, focusedElement: { _ in element },
    selectedRange: { _ in CFRange(location: 0, length: 0) }, selectedText: { _, _ in nil },
    isEditable: { _ in true }, isAlive: { _ in true }, activate: { _ in true },
    ownProcessIdentifier: -1
  )
  return try #require(InsertionDestination.capture(dependencies: dependencies))
}

private final class PasteHarness {
  let board = NSPasteboard.withUniqueName()
  var callbacks: [@MainActor () -> Void] = []
  var events: [pid_t] = []
  var failNextWrite = false
  var writeFailuresRemaining = 0
  var byteLimit = 32 * 1_024 * 1_024
  var postSucceeds = true
  var restoreAllowed = true
  var failValidationOnCall: Int?
  var validationCalls = 0
  var destinationValid = true
  var richPasteCalls = 0
  var richPaste: (pid_t, () -> Bool) -> RecipientPasteCommand.Result = { _, _ in .unavailable }
  lazy var session = TextPasteController.Session(
    dependencies: .init(
      pasteboard: board,
      write: { [unowned self] board, items in
        if writeFailuresRemaining > 0 { writeFailuresRemaining -= 1; return false }
        if failNextWrite {
          failNextWrite = false
          return false
        }
        return board.writeObjects(items)
      },
      postPaste: { [unowned self] pid in
        guard postSucceeds else { return false }
        events.append(pid)
        return true
      },
      schedule: { [unowned self] _, callback in callbacks.append(callback) },
      restoreFocus: { [unowned self] _ in restoreAllowed },
      validate: { [unowned self] _ in
        validationCalls += 1
        return destinationValid && validationCalls != failValidationOnCall
      },
      postRichPaste: { [unowned self] pid, validate in
        richPasteCalls += 1
        return richPaste(pid, validate)
      }, snapshotByteLimit: byteLimit
    )
  )

  init() {
    board.clearContents()
    _ = board.setString("original", forType: .string)
  }
}

private final class PNGOnlyTextView: NSTextView {
  override var supportsAdaptiveImageGlyph: Bool { false }
  override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.png] }
}

private func richSelection() throws -> (EmojiSelection, Data) {
  let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/InsertionOriginalAdaptiveGlyph.heic")
  let bytes = try Data(contentsOf: fixture)
  let glyph = NSAdaptiveImageGlyph(imageContent: bytes)
  return (
    EmojiSelection(
      id: "glyph", value: "description",
      asset: EmojiAssetReference(
        kind: .adaptiveGlyph, identifier: glyph.contentIdentifier, typeIdentifier: "public.heic")),
    bytes
  )
}

private final class PasteMenuFixture {
  var command = "v"
  var modifiers = 0
  var enabled = true
  var hasPress = true
  var itemRole = kAXMenuItemRole
  var itemRoleReads = 0
  var duplicate = false
  var oversized = false
  var pressSucceeds = true
  var presses = 0
  var childrenRead: [pid_t] = []
  var onDiscovery: () -> Void = {}

  var dependencies: RecipientPasteCommand.Dependencies {
    .init(
      application: { _ in AXUIElementCreateApplication(1) },
      attribute: { [unowned self] element, name in
        let id = identifier(element)
        if id == 1 && name == kAXMenuBarAttribute { return AXUIElementCreateApplication(2) }
        if name == kAXRoleAttribute {
          if id != 4 { itemRoleReads += 1 }
          return (id == 4 ? kAXMenuRole : itemRole) as CFString
        }
        if name == kAXMenuItemCmdCharAttribute { return command as CFString }
        if name == kAXMenuItemCmdModifiersAttribute { return modifiers as CFNumber }
        if name == kAXEnabledAttribute { return enabled as CFBoolean }
        return nil
      },
      children: { [unowned self] element, limit in
        let id = identifier(element)
        childrenRead.append(id)
        let ids: [pid_t]
        switch id {
        case 2: ids = [3]
        case 3: ids = [4]
        case 4:
          onDiscovery()
          ids = oversized ? Array(repeating: 5, count: 257) : (duplicate ? [5, 6] : [5])
        case 5: ids = [7]
        case 7: ids = [8]
        default: ids = []
        }
        return ids.count <= limit ? ids.map { AXUIElementCreateApplication($0) } : nil
      },
      supportsPress: { [unowned self] _ in hasPress },
      press: { [unowned self] _ in
        presses += 1
        return pressSucceeds
      }
    )
  }

  private func identifier(_ element: AXUIElement) -> pid_t {
    var id: pid_t = 0
    AXUIElementGetPid(element, &id)
    return id
  }
}
