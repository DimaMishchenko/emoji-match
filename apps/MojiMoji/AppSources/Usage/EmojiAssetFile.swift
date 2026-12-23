import AppKit
import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// File metadata can reuse a preview. Only verified bytes can authorize a delivery.
nonisolated struct EmojiAssetFile: Sendable {
  struct Identity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modified: Int
    let modifiedNanos: Int
    let changed: Int
    let changedNanos: Int

    init?(_ info: stat) {
      guard info.st_mode & S_IFMT == S_IFREG else { return nil }
      device = info.st_dev
      inode = info.st_ino
      size = info.st_size
      modified = info.st_mtimespec.tv_sec
      modifiedNanos = info.st_mtimespec.tv_nsec
      changed = info.st_ctimespec.tv_sec
      changedNanos = info.st_ctimespec.tv_nsec
    }

    static func read(_ url: URL) -> Self? {
      var info = stat()
      guard
        url.withUnsafeFileSystemRepresentation({ path in
          guard let path else { return false }
          return lstat(path, &info) == 0
        })
      else { return nil }
      return Self(info)
    }
  }

  struct Preview: Sendable {
    let thumbnail: CGImage
    let animation: Data?

    init?(_ data: Data, type: String, kind: EmojiAssetReference.Kind) {
      guard let expected = UTType(type), expected.conforms(to: .image),
        let source = CGImageSourceCreateWithData(data as CFData, nil),
        let sourceType = CGImageSourceGetType(source),
        UTType(sourceType as String)?.conforms(to: expected) == true,
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(
          source, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true
          ] as CFDictionary)
      else { return nil }
      self.thumbnail = thumbnail
      // Keep ordinary animations intact. Very long or high-resolution animations
      // get a still thumbnail without changing the original bytes sent to recipients.
      let count = CGImageSourceGetCount(source)
      if kind == .image, (2...256).contains(count), data.count <= 16 * 1024 * 1024,
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
          as? [CFString: Any],
        let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
        let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0,
        width <= 16_777_216 / height / count
      {
        animation = data
      } else {
        animation = nil
      }
    }

    @MainActor func image() -> NSImage {
      if let animation, let representation = NSBitmapImageRep(data: animation) {
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
      }
      return NSImage(cgImage: thumbnail, size: .zero)
    }
  }

  let url: URL
  let digest: String
  let byteCount: Int
  let reference: EmojiAssetReference

  init?(directory: URL, digest: String, byteCount: Int, byteLimit: Int, selection: EmojiSelection) {
    guard Self.isDigest(digest), byteCount > 0, byteCount <= byteLimit,
      let reference = selection.asset, selection.id == reference.kind.rawValue + ":" + digest
    else { return nil }
    self.url = directory.appendingPathComponent(digest + ".asset", isDirectory: false)
    self.digest = digest
    self.byteCount = byteCount
    self.reference = reference
  }

  var identity: Identity? {
    guard let current = Identity.read(url), current.size == byteCount else { return nil }
    return current
  }

  func data(matching expected: Identity? = nil) -> Data? {
    Self.data(at: url, digest: digest, byteCount: byteCount, matching: expected)
  }

  @concurrent static func verifiedOriginals(
    _ files: [String: URL], byteLimit: Int
  ) async
    -> [String: Identity]
  {
    var originals: [String: Identity] = [:]
    for (digest, url) in files {
      guard !Task.isCancelled else { break }
      guard let identity = Identity.read(url), identity.size > 0, identity.size <= byteLimit,
        data(at: url, digest: digest, byteCount: Int(identity.size), matching: identity) != nil
      else { continue }
      originals[digest] = identity
    }
    return originals
  }

  private static func data(
    at url: URL, digest: String, byteCount: Int, matching expected: Identity?
  )
    -> Data?
  {
    let fd = url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return Int32(-1) }
      return open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    }
    guard fd >= 0 else { return nil }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, let before = Identity(info),
      before.size == byteCount, expected == nil || before == expected,
      let bytes = try? file.read(upToCount: byteCount + 1),
      bytes.count == byteCount, Self.digest(bytes) == digest, Identity.read(url) == before
    else { return nil }
    return bytes
  }

  @concurrent func readForDelivery() async -> Data? {
    guard !Task.isCancelled else { return nil }
    return autoreleasepool { data() }
  }

  static func isDigest(_ digest: String) -> Bool {
    digest.utf8.count == 64
      && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }

  static func digest(_ bytes: Data) -> String {
    let alphabet = Array("0123456789abcdef".utf8)
    var output: [UInt8] = []
    output.reserveCapacity(64)
    for byte in SHA256.hash(data: bytes) {
      output.append(alphabet[Int(byte >> 4)])
      output.append(alphabet[Int(byte & 15)])
    }
    return String(decoding: output, as: UTF8.self)
  }
}
