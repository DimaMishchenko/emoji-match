#if canImport(CoreText)
  import CoreText
  import Foundation
  import Synchronization

  internal protocol AppleEmojiSupportBackend: Sendable {
    func makeCheck() -> (String) throws -> Bool
  }

  internal protocol AppleEmojiOSVersionProviding: Sendable {
    var cacheKey: String { get }
  }

  internal struct ProcessAppleEmojiOSVersionProvider: AppleEmojiOSVersionProviding {
    private static let current: String = {
      let version = ProcessInfo.processInfo.operatingSystemVersion
      return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }()

    internal var cacheKey: String { Self.current }
  }

  internal struct CoreTextAppleEmojiSupportBackend: AppleEmojiSupportBackend {
    internal func makeCheck() -> (String) throws -> Bool {
      // Keep the font and attribute dictionary local to one synchronous catalog walk.
      let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 16, nil)
      let attributes: [NSAttributedString.Key: Any] = [
        kCTFontAttributeName as NSAttributedString.Key: font
      ]
      return { emoji in try Self.supports(emoji, attributes: attributes) }
    }

    private static func supports(
      _ emoji: String, attributes: [NSAttributedString.Key: Any]
    ) throws -> Bool {
      let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: emoji, attributes: attributes)
      )
      let runs = CTLineGetGlyphRuns(line) as NSArray

      guard runs.count > 0 else {
        throw EmojisError.appleVerificationUnavailable
      }

      var sawDrawableGlyph = false

      for case let run as CTRun in runs {
        let glyphCount = CTRunGetGlyphCount(run)
        guard glyphCount > 0 else {
          continue
        }

        sawDrawableGlyph = true

        let attributes = CTRunGetAttributes(run) as NSDictionary
        if let runFontValue = attributes[kCTFontAttributeName] {
          let runFont = unsafeDowncast(runFontValue as AnyObject, to: CTFont.self)
          let postScriptName = CTFontCopyPostScriptName(runFont) as String
          if postScriptName.contains("LastResort") {
            return false
          }
        }
      }

      return sawDrawableGlyph
    }
  }

  /// Heuristic support filter used by `Filter.apple` on Apple platforms.
  internal final class AppleEmojiSupportVerifier: Sendable {
    internal static let shared = AppleEmojiSupportVerifier()

    private let backend: any AppleEmojiSupportBackend
    private let osVersionProvider: any AppleEmojiOSVersionProviding
    private let cacheVersion = "1"
    private let cache = Mutex<[String: Bool]>([:])

    internal init(
      backend: any AppleEmojiSupportBackend = CoreTextAppleEmojiSupportBackend(),
      osVersionProvider: any AppleEmojiOSVersionProviding =
        ProcessAppleEmojiOSVersionProvider()
    ) {
      self.backend = backend
      self.osVersionProvider = osVersionProvider
    }

    internal func filter(_ emojis: [Emoji], metadata: Metadata) throws -> [Emoji] {
      guard !emojis.isEmpty else { return [] }
      let prefix = [
        metadata.unicodeEmojiVersion, metadata.cldrVersion, osVersionProvider.cacheKey,
        cacheVersion, ""
      ]
      .joined(separator: "|")
      lazy var check = backend.makeCheck()
      return try emojis.filter { emoji in
        let key = prefix + emoji.value
        if let cached = cache.withLock({ $0[key] }) { return cached }
        let supported = try check(emoji.value)
        cache.withLock { $0[key] = supported }
        return supported
      }
    }
  }
#endif
