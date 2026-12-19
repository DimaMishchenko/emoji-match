import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prepare a batch sequentially, keeping only previews and metadata between
/// files. The storage owner publishes successful items in a single manifest.
nonisolated struct EmojiLibraryImport: Sendable {
  enum Input: Sendable {
    case file(URL)
    case bytes(
      Data, kind: EmojiAssetReference.Kind, identifier: String?, type: String, title: String)

    @MainActor init(_ value: ImportedContent) {
      switch value {
      case .adaptiveGlyph(let glyph):
        self = .bytes(
          glyph.imageContent, kind: .adaptiveGlyph, identifier: glyph.contentIdentifier,
          type: NSAdaptiveImageGlyph.contentType.identifier, title: glyph.contentDescription)
      case .image(let bytes, let type, let title):
        self = .bytes(bytes, kind: .image, identifier: nil, type: type, title: title)
      }
    }
  }

  struct Report: Sendable {
    var imported = 0
    var duplicates = 0
    var failures: [String] = []
  }

  struct Prepared: Sendable {
    let file: EmojiAssetFile
    let preview: EmojiAssetFile.Preview
    let identity: EmojiAssetFile.Identity
  }

  typealias Asset = EmojiLibraryStorage.Asset
  private typealias Failure = EmojiLibraryStorage.LibraryError
  private let directory: URL
  private let countLimit: Int
  private let byteLimit: Int
  private var remaining: Int
  private let validated: [String: EmojiAssetFile.Identity]
  private(set) var reused: Set<String> = []
  private var known: [String: Asset] = [:]
  private var created: [URL: EmojiAssetFile.Identity] = [:]
  private(set) var additions: [Asset] = []
  private(set) var titles: [String: String] = [:]
  private(set) var previews: [String: Prepared] = [:]
  private(set) var report = Report()

  init(
    directory: URL, assets: [Asset], countLimit: Int, byteLimit: Int,
    validated: [String: EmojiAssetFile.Identity]
  ) {
    self.validated = validated
    self.directory = directory
    self.countLimit = countLimit
    self.byteLimit = byteLimit
    remaining = byteLimit
    for asset in assets {
      known[asset.selection.id] = asset
      remaining = max(0, remaining - asset.byteCount)
    }
  }

  @concurrent func preparing(_ inputs: [Input], asGenmoji: Bool) async -> Self {
    var batch = self
    for (index, input) in inputs.enumerated() {
      if Task.isCancelled { break }
      do {
        try autoreleasepool {
          _ = try batch.add(input, asGenmoji: asGenmoji)
        }
      } catch {
        let name: String
        if case .file(let url) = input { name = url.lastPathComponent + " — " } else { name = "" }
        batch.report.failures.append("Item \(index + 1): \(name)\(error.localizedDescription)")
      }
    }
    return batch
  }

  mutating func add(_ input: Input, asGenmoji: Bool) throws -> EmojiSelection {
    switch input {
    case .file(let url):
      let scoped = url.startAccessingSecurityScopedResource()
      defer { if scoped { url.stopAccessingSecurityScopedResource() } }
      let maximum = 100 * 1024 * 1024
      guard url.isFileURL, let identity = EmojiAssetFile.Identity.read(url) else {
        throw Failure.invalidContent
      }
      guard identity.size <= maximum else { throw Failure.fileTooLarge }
      let file = try FileHandle(forReadingFrom: url)
      defer { try? file.close() }
      guard let bytes = try file.read(upToCount: maximum + 1), bytes.count == identity.size,
        let source = CGImageSourceCreateWithData(bytes as CFData, nil),
        let type = CGImageSourceGetType(source) as String?
      else { throw Failure.invalidContent }
      return try add(
        .bytes(
          bytes, kind: .image, identifier: nil, type: type,
          title: url.deletingPathExtension().lastPathComponent), asGenmoji: asGenmoji)
    case .bytes(let data, let kind, let identifier, let type, let title):
      guard !asGenmoji || kind == .adaptiveGlyph else { throw Failure.imageInGenmoji }
      guard !data.isEmpty, data.count <= byteLimit,
        kind == .adaptiveGlyph || RichContentImport.isSupportedImageType(type),
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        !title.contains("\u{FFFC}")
      else { throw Failure.invalidContent }
      let hash = EmojiAssetFile.digest(data)
      let id = kind.rawValue + ":" + hash
      let existing = known[id]
      if existing == nil, known.count >= countLimit || remaining < data.count {
        throw Failure.quotaExceeded
      }
      let selection =
        existing?.selection
        ?? EmojiSelection(
          id: id, value: title,
          asset: EmojiAssetReference(
            kind: kind, identifier: identifier ?? hash, typeIdentifier: type))
      guard
        let file = EmojiAssetFile(
          directory: directory, digest: hash, byteCount: data.count,
          byteLimit: byteLimit, selection: selection)
      else { throw Failure.invalidContent }
      if let existing, type == file.reference.typeIdentifier,
        let identity = previews[id]?.identity ?? validated[id], file.identity == identity
      {
        reused.insert(id)
        report.duplicates += 1
        return existing.selection
      }
      guard let preview = EmojiAssetFile.Preview(data, type: type, kind: kind) else {
        throw Failure.invalidContent
      }
      let missing = EmojiLibraryRecovery.missing(file.url)
      guard missing || EmojiAssetFile.Identity.read(file.url) != nil else {
        throw Failure.invalidContent
      }
      if missing || file.data() == nil {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: file.url, options: .atomic)
      }
      guard let identity = file.identity else { throw Failure.invalidContent }
      if missing, existing == nil { created[file.url] = identity }
      if existing == nil {
        let asset = Asset(selection: selection, digest: hash, byteCount: data.count)
        additions.append(asset)
        titles[id] = EmojiSearchNormalization.normalize(selection.value)
        known[id] = asset
        remaining -= data.count
        report.imported += 1
      } else {
        report.duplicates += 1
      }
      previews[id] = Prepared(file: file, preview: preview, identity: identity)
      return selection
    }
  }

  func rollback() {
    for (url, identity) in created where EmojiAssetFile.Identity.read(url) == identity {
      _ = EmojiLibraryRecovery.removeOriginal(url)
    }
  }
}
