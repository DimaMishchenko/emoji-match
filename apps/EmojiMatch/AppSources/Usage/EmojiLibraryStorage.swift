import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class EmojiLibraryStorage {
  enum LibraryError: Error, LocalizedError, Equatable {
    case invalidContent
    case invalidName
    case quotaExceeded
    case unreadableManifest

    var errorDescription: String? {
      switch self {
      case .invalidContent: "This item does not contain a supported image and description."
      case .invalidName: "Enter a short, single-line name."
      case .quotaExceeded:
        "The local library is full. Delete an imported item before importing more."
      case .unreadableManifest:
        "The local library metadata cannot be read. Restore it before making changes."
      }
    }
  }

  private struct Asset: Codable {
    let selection: EmojiSelection
    let digest: String
    let byteCount: Int
  }

  private struct Manifest: Codable {
    var version = 1
    var assets: [Asset] = []
    var favorites: [EmojiSelection] = []
    var preferences: [String: EmojiSelection] = [:]
    var genmojiIDs: Set<String> = []
    var hasUnreadableEntries = false

    private enum CodingKeys: String, CodingKey {
      case version, assets, favorites, preferences, genmojiIDs
    }

    init() {}

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      version = try container.decode(Int.self, forKey: .version)
      let decodedAssets = try container.decode([Decoded<Asset>].self, forKey: .assets)
      let decodedFavorites = try container.decode(
        [Decoded<EmojiSelection>].self, forKey: .favorites)
      let decodedPreferences = try container.decode(
        [String: Decoded<EmojiSelection>].self, forKey: .preferences)
      assets = decodedAssets.compactMap(\.value)
      favorites = decodedFavorites.compactMap(\.value)
      preferences = decodedPreferences.compactMapValues(\.value)
      genmojiIDs = try container.decodeIfPresent(Set<String>.self, forKey: .genmojiIDs) ?? []
      hasUnreadableEntries =
        assets.count != decodedAssets.count
        || favorites.count != decodedFavorites.count
        || preferences.count != decodedPreferences.count
    }
  }

  private struct Decoded<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
      value = try? Value(from: decoder)
    }
  }

  private let directory: URL
  private let countLimit: Int
  private let byteLimit: Int
  private(set) var revision: UInt = 0
  private var manifest = Manifest() {
    didSet { revision &+= 1 }
  }
  private var writable = true
  private let preparesInBackground: Bool
  private(set) var isRefreshing = false
  private var thumbnails: [String: NSImage] = [:]
  @ObservationIgnored private var files: [String: EmojiAssetFile] = [:]
  @ObservationIgnored private var titles: [String: String] = [:]
  @ObservationIgnored private var stamps: [String: EmojiAssetFile.Identity] = [:]
  @ObservationIgnored private var pending: [String: EmojiAssetFile.Identity] = [:]
  @ObservationIgnored private var preparation: Task<Void, Never>?
  @ObservationIgnored private var generation: UInt = 0

  init(directory: URL, countLimit: Int, byteLimit: Int, preparesInBackground: Bool) {
    self.preparesInBackground = preparesInBackground
    self.directory = directory
    self.countLimit = max(0, countLimit)
    self.byteLimit = max(0, byteLimit)
    let url = directory.appendingPathComponent("library.json")
    if FileManager.default.fileExists(atPath: url.path) {
      do {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = attributes[.size] as? NSNumber, size.intValue <= 4 * 1024 * 1024 else {
          throw LibraryError.unreadableManifest
        }
        let data = try Data(contentsOf: url)
        let decoded = try JSONDecoder().decode(Manifest.self, from: data)
        guard decoded.version == 1 else { throw LibraryError.unreadableManifest }
        manifest = decoded
        writable = !decoded.hasUnreadableEntries
      } catch {
        writable = false
      }
    }
    indexAssets()
    refresh()
  }

  static func defaultDirectory(storageKey: String) -> URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("com.dimasike.EmojiMatch/Library", isDirectory: true)
      .appendingPathComponent(EmojiAssetFile.digest(Data(storageKey.utf8)), isDirectory: true)
  }

  var favorites: [EmojiSelection] { manifest.favorites }
  var preferences: [String: EmojiSelection] { manifest.preferences }
  var importedSelections: [EmojiSelection] { manifest.assets.map(\.selection) }

  func isGenmoji(_ selection: EmojiSelection) -> Bool {
    selection.asset?.kind == .adaptiveGlyph && manifest.genmojiIDs.contains(selection.id)
  }

  @discardableResult
  func toggleFavorite(_ selection: EmojiSelection) -> Bool {
    var next = manifest
    if next.favorites.contains(selection) {
      next.favorites.removeAll { $0 == selection }
    } else {
      next.favorites.append(selection)
    }
    do { try save(next); return true } catch { return false }
  }

  @discardableResult
  func setPreferredSelection(_ selection: EmojiSelection, for base: EmojiSelection) -> Bool {
    var next = manifest
    next.preferences[base.id] = selection
    do { try save(next); return true } catch { return false }
  }

  func importData(
    _ data: Data, kind: EmojiAssetReference.Kind, identifier: String?,
    typeIdentifier: String, description: String, asGenmoji: Bool = false
  ) throws -> EmojiSelection {
    guard writable else { throw LibraryError.unreadableManifest }
    guard !data.isEmpty, data.count <= byteLimit,
      !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      !description.contains("\u{FFFC}"),
      let preview = EmojiAssetFile.Preview(data, type: typeIdentifier, kind: kind)
    else { throw LibraryError.invalidContent }
    let hash = EmojiAssetFile.digest(data)
    if let existing = manifest.assets.first(where: {
      $0.digest == hash && $0.selection.asset?.kind == kind
    }) {
      if self.data(for: existing.selection) == nil {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: assetURL(hash), options: .atomic)
      }
      if asGenmoji, kind == .adaptiveGlyph, !manifest.genmojiIDs.contains(existing.selection.id) {
        var next = manifest
        next.genmojiIDs.insert(existing.selection.id)
        try save(next)
      }
      updatePreview(for: existing.selection, preview: preview)
      return existing.selection
    }
    guard manifest.assets.count < countLimit,
      manifest.assets.reduce(0, { $0 + max(0, min(byteLimit - $0, $1.byteCount)) })
        <= byteLimit - data.count
    else { throw LibraryError.quotaExceeded }
    let selection = EmojiSelection(
      id: "\(kind.rawValue):\(hash)", value: description,
      asset: EmojiAssetReference(
        kind: kind, identifier: identifier ?? hash, typeIdentifier: typeIdentifier
      )
    )
    let url = assetURL(hash)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let existed = FileManager.default.fileExists(atPath: url.path)
    try data.write(to: url, options: .atomic)
    var next = manifest
    next.assets.append(Asset(selection: selection, digest: hash, byteCount: data.count))
    if asGenmoji, kind == .adaptiveGlyph { next.genmojiIDs.insert(selection.id) }
    do {
      try save(next)
    } catch {
      if !existed { try? FileManager.default.removeItem(at: url) }
      throw error
    }
    files[selection.id] = EmojiAssetFile(
      directory: directory, digest: hash, byteCount: data.count,
      byteLimit: byteLimit, selection: selection)
    titles[selection.id] = EmojiSearchNormalization.normalize(selection.value)
    updatePreview(for: selection, preview: preview)
    return selection
  }

  func isAvailable(_ selection: EmojiSelection) -> Bool {
    guard let reference = selection.asset else { return true }
    return thumbnails[selection.id] != nil && files[selection.id]?.reference == reference
  }

  func image(for selection: EmojiSelection) -> NSImage? {
    thumbnails[selection.id]
  }

  func matchingImports(_ term: String) -> [EmojiSelection] {
    guard !term.isEmpty else { return [] }
    return manifest.assets.compactMap { asset in
      let item = asset.selection
      guard thumbnails[item.id] != nil, titles[item.id]?.contains(term) == true else { return nil }
      return item
    }
  }

  private func indexAssets() {
    var files: [String: EmojiAssetFile] = [:]
    var titles: [String: String] = [:]
    for asset in manifest.assets {
      let selection = asset.selection
      guard
        let file = EmojiAssetFile(
          directory: directory, digest: asset.digest, byteCount: asset.byteCount,
          byteLimit: byteLimit, selection: selection)
      else { continue }
      files[selection.id] = file
      titles[selection.id] = EmojiSearchNormalization.normalize(selection.value)
    }
    self.files = files
    self.titles = titles
  }

  /// Invalidate changed entries before the next picker can select them. Unchanged
  /// files need one metadata read each, with no decoding, hashing or UI publication.
  func refresh() {
    var jobs: [PreviewJob] = []
    var removed = false
    for (id, file) in files {
      let identity = file.identity
      if stamps[id] == identity { continue }
      stamps[id] = nil
      if thumbnails.removeValue(forKey: id) != nil { removed = true }
      if let identity {
        jobs.append(PreviewJob(id: id, file: file, identity: identity))
      }
    }
    if removed { revision &+= 1 }
    guard !jobs.isEmpty || !pending.isEmpty else { return }
    let changes = Dictionary(uniqueKeysWithValues: jobs.map { ($0.id, $0.identity) })
    guard pending != changes else { return }
    preparation?.cancel()
    pending = changes
    generation &+= 1
    let token = generation
    guard !jobs.isEmpty else {
      preparation = nil
      isRefreshing = false
      return
    }
    if preparesInBackground {
      isRefreshing = true
      preparation = Task { [weak self] in
        let results = await Self.prepare(jobs)
        guard !Task.isCancelled, let self, self.generation == token else { return }
        self.publish(results)
      }
    } else {
      publish(Self.load(jobs))
    }
  }

  func waitForRefresh() async {
    while let preparation { await preparation.value }
  }

  private nonisolated struct PreviewJob: Sendable {
    let id: String
    let file: EmojiAssetFile
    let identity: EmojiAssetFile.Identity
  }

  private nonisolated struct Result: Sendable {
    let job: PreviewJob
    let preview: EmojiAssetFile.Preview?
  }

  @concurrent private static func prepare(_ jobs: [PreviewJob]) async -> [Result] {
    load(jobs)
  }

  private nonisolated static func load(_ jobs: [PreviewJob]) -> [Result] {
    var results: [Result] = []
    results.reserveCapacity(jobs.count)
    for job in jobs {
      if Task.isCancelled { break }
      let preview = autoreleasepool {
        job.file.data(matching: job.identity)
          .flatMap {
            EmojiAssetFile.Preview(
              $0, type: job.file.reference.typeIdentifier, kind: job.file.reference.kind)
          }
      }
      results.append(Result(job: job, preview: preview))
    }
    return results
  }

  private func publish(_ results: [Result]) {
    defer {
      pending.removeAll()
      preparation = nil
      isRefreshing = false
    }
    var additions: [String: NSImage] = [:]
    for result in results {
      let job = result.job
      guard files[job.id]?.reference == job.file.reference,
        job.file.identity == job.identity
      else { continue }
      stamps[job.id] = job.identity
      additions[job.id] = result.preview?.image()
    }
    if !additions.isEmpty {
      thumbnails.merge(additions) { _, latest in latest }
      revision &+= 1
    }
  }

  private func updatePreview(for selection: EmojiSelection, preview: EmojiAssetFile.Preview) {
    guard let current = files[selection.id]?.identity else { return }
    stamps[selection.id] = current
    thumbnails[selection.id] = preview.image()
    revision &+= 1
  }

  func data(for selection: EmojiSelection) -> Data? {
    guard let file = files[selection.id], file.reference == selection.asset else { return nil }
    return file.data()
  }

  func dataForDelivery(_ selection: EmojiSelection) async -> Data? {
    guard let file = files[selection.id], file.reference == selection.asset else { return nil }
    let bytes = await file.readForDelivery()
    guard !Task.isCancelled, files[selection.id]?.reference == file.reference else { return nil }
    return bytes
  }

  func renameImported(_ selection: EmojiSelection, to name: String) throws -> EmojiSelection {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, name.utf16.count <= 256,
      name.rangeOfCharacter(from: .newlines) == nil, !name.contains("\u{FFFC}")
    else { throw LibraryError.invalidName }
    guard let index = manifest.assets.firstIndex(where: { $0.selection == selection }) else {
      throw LibraryError.invalidContent
    }
    let asset = manifest.assets[index]
    let renamed = EmojiSelection(id: asset.selection.id, value: name, asset: asset.selection.asset)
    var next = manifest
    next.assets[index] = Asset(selection: renamed, digest: asset.digest, byteCount: asset.byteCount)
    next.favorites = next.favorites.map { $0 == selection ? renamed : $0 }
    next.preferences = next.preferences.mapValues { $0 == selection ? renamed : $0 }
    try save(next)
    titles[renamed.id] = EmojiSearchNormalization.normalize(renamed.value)
    return renamed
  }

  func deleteImported(_ selection: EmojiSelection) -> Bool {
    guard let asset = manifest.assets.first(where: { $0.selection == selection }) else {
      return false
    }
    var next = manifest
    next.assets.removeAll { $0.selection == selection }
    next.favorites.removeAll { $0 == selection }
    next.preferences = next.preferences.filter { $0.value != selection }
    next.genmojiIDs.remove(selection.id)
    do { try save(next) } catch { return false }
    files[selection.id] = nil
    titles[selection.id] = nil
    stamps[selection.id] = nil
    thumbnails.removeValue(forKey: selection.id)
    if !next.assets.contains(where: { $0.digest == asset.digest }),
      EmojiAssetFile.isDigest(asset.digest)
    {
      try? FileManager.default.removeItem(at: assetURL(asset.digest))
    }
    return true
  }

  private func save(_ next: Manifest) throws {
    guard writable else { throw LibraryError.unreadableManifest }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try JSONEncoder().encode(next)
      .write(
        to: directory.appendingPathComponent("library.json"), options: .atomic
      )
    manifest = next
  }

  private func assetURL(_ digest: String) -> URL {
    directory.appendingPathComponent(digest + ".asset")
  }
}
