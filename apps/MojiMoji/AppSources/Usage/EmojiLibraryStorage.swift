import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class EmojiLibraryStorage {
  nonisolated enum LibraryError: Error, LocalizedError, Equatable {
    case invalidContent
    case fileTooLarge
    case imageInGenmoji
    case importInProgress
    case invalidName
    case quotaExceeded
    case unreadableManifest

    var errorDescription: String? {
      switch self {
      case .fileTooLarge: "Choose an image no larger than 100 MB."
      case .imageInGenmoji:
        "This is an image. Add it in Stickers, or copy an original Genmoji and import again."
      case .importInProgress: "Wait for the current import to finish."
      case .invalidContent: "This item does not contain a supported image and description."
      case .invalidName: "Enter a short, single-line name."
      case .quotaExceeded:
        "The local library is full. Delete an imported item before importing more."
      case .unreadableManifest:
        "The local library metadata cannot be read. Restore it before making changes."
      }
    }
  }

  nonisolated struct Asset: Codable, Sendable {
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
    var pendingDeletions: Set<String> = []
    var hasUnreadableEntries = false

    private enum CodingKeys: String, CodingKey {
      case version, assets, favorites, preferences, genmojiIDs, pendingDeletions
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
      var seen: Set<String> = []
      assets = decodedAssets.compactMap(\.value)
        .filter { asset in
          guard let reference = asset.selection.asset, EmojiAssetFile.isDigest(asset.digest),
            asset.selection.id == reference.kind.rawValue + ":" + asset.digest,
            asset.byteCount > 0, !asset.selection.value.isEmpty
          else { return false }
          return seen.insert(asset.selection.id).inserted
        }
      favorites = decodedFavorites.compactMap(\.value)
      preferences = decodedPreferences.compactMapValues(\.value)
      genmojiIDs = try container.decodeIfPresent(Set<String>.self, forKey: .genmojiIDs) ?? []
      let pending = try container.decodeIfPresent(Set<String>.self, forKey: .pendingDeletions) ?? []
      pendingDeletions = pending.filter(EmojiAssetFile.isDigest).subtracting(assets.map(\.digest))
      hasUnreadableEntries =
        pendingDeletions != pending || assets.count != decodedAssets.count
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
  private(set) var exporting = false
  private(set) var importing = false
  @ObservationIgnored private var manifestIdentity: EmojiAssetFile.Identity?
  var needsRecovery: Bool { !writable }
  var hasPendingCleanup: Bool { !manifest.pendingDeletions.isEmpty }
  private var manifestURL: URL {
    directory.appendingPathComponent("library.json", isDirectory: false)
  }
  private let preparesInBackground: Bool
  private(set) var isRefreshing = false
  /// ImageIO has already decoded the bounded thumbnail off the main actor.
  /// Create the AppKit wrapper only when a visible cell needs it.
  private final class Thumbnail {
    private var prepared: EmojiAssetFile.Preview?
    private var rendered: NSImage?

    init(_ preview: EmojiAssetFile.Preview) { prepared = preview }

    var image: NSImage? {
      if let prepared {
        rendered = prepared.image()
        self.prepared = nil
      }
      return rendered
    }
  }

  private var thumbnails: [String: Thumbnail] = [:]
  @ObservationIgnored private var files: [String: EmojiAssetFile] = [:]
  @ObservationIgnored private var titles: [String: String] = [:]
  @ObservationIgnored private var stamps: [String: EmojiAssetFile.Identity] = [:]
  @ObservationIgnored private var pending: [String: EmojiAssetFile.Identity] = [:]
  @ObservationIgnored private var preparation: Task<Void, Never>?
  @ObservationIgnored private var cleanup: Task<Void, Never>?
  @ObservationIgnored private var generation: UInt = 0

  init(directory: URL, countLimit: Int, byteLimit: Int, preparesInBackground: Bool) {
    self.preparesInBackground = preparesInBackground
    self.directory = directory
    self.countLimit = max(0, countLimit)
    self.byteLimit = max(0, byteLimit)
    let url = directory.appendingPathComponent("library.json", isDirectory: false)
    manifestIdentity = EmojiAssetFile.Identity.read(url)
    if !EmojiLibraryRecovery.missing(url) {
      do {
        guard let manifestIdentity, manifestIdentity.size <= 4 * 1024 * 1024 else {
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
    AppIdentity.applicationSupport
      .appendingPathComponent("Library", isDirectory: true)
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
    try requireWritableManifest()
    var batch = makeBatch()
    let selection = try batch.add(
      .bytes(data, kind: kind, identifier: identifier, type: typeIdentifier, title: description),
      asGenmoji: asGenmoji)
    try commit(batch, asGenmoji: asGenmoji)
    return selection
  }

  func importBatch(
    _ inputs: [EmojiLibraryImport.Input], asGenmoji: Bool
  ) async throws
    -> EmojiLibraryImport.Report
  {
    try requireWritableManifest()
    importing = true
    let batch = await makeBatch().preparing(inputs, asGenmoji: asGenmoji)
    importing = false
    try commit(batch, asGenmoji: asGenmoji)
    return batch.report
  }

  private func makeBatch() -> EmojiLibraryImport {
    EmojiLibraryImport(
      directory: directory, assets: manifest.assets, countLimit: countLimit, byteLimit: byteLimit,
      validated: stamps.count == thumbnails.count
        ? stamps : stamps.filter { thumbnails[$0.key] != nil })
  }

  private func commit(_ batch: EmojiLibraryImport, asGenmoji: Bool) throws {
    do {
      try Task.checkCancellation()
      try requireWritableManifest()
      var next = manifest
      next.assets.append(contentsOf: batch.additions)
      next.pendingDeletions.subtract(batch.additions.map(\.digest))
      if asGenmoji {
        next.genmojiIDs.formUnion(batch.previews.keys)
        next.genmojiIDs.formUnion(batch.reused)
      }
      if !batch.additions.isEmpty || next.genmojiIDs != manifest.genmojiIDs { try save(next) }
    } catch {
      // A new manifest written by another process may already reference these files.
      if writable { batch.rollback() }
      throw error
    }
    titles.merge(batch.titles) { _, latest in latest }
    var additions: [String: Thumbnail] = [:]
    for (id, result) in batch.previews {
      files[id] = result.file
      guard result.file.identity == result.identity else {
        stamps[id] = nil
        thumbnails[id] = nil
        revision &+= 1
        continue
      }
      if stamps[id] != result.identity || thumbnails[id] == nil {
        stamps[id] = result.identity
        additions[id] = Thumbnail(result.preview)
      }
    }
    if !additions.isEmpty {
      thumbnails.merge(additions) { _, latest in latest }
      revision &+= 1
    }
  }

  func isAvailable(_ selection: EmojiSelection) -> Bool {
    guard let reference = selection.asset else { return true }
    return thumbnails[selection.id] != nil && files[selection.id]?.reference == reference
  }

  func image(for selection: EmojiSelection) -> NSImage? {
    thumbnails[selection.id]?.image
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
    resumeCleanup()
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
    while let task = preparation ?? cleanup { await task.value }
  }

  private nonisolated struct PreviewJob: Sendable {
    let id: String
    let file: EmojiAssetFile
    let identity: EmojiAssetFile.Identity
  }

  private nonisolated struct PreparedPreview: Sendable {
    let job: PreviewJob
    let preview: EmojiAssetFile.Preview?
  }

  @concurrent private static func prepare(_ jobs: [PreviewJob]) async -> [PreparedPreview] {
    load(jobs)
  }

  private nonisolated static func load(_ jobs: [PreviewJob]) -> [PreparedPreview] {
    var results: [PreparedPreview] = []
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
      results.append(PreparedPreview(job: job, preview: preview))
    }
    return results
  }

  private func publish(_ results: [PreparedPreview]) {
    defer {
      pending.removeAll()
      preparation = nil
      isRefreshing = false
    }
    var additions: [String: Thumbnail] = [:]
    for result in results {
      let job = result.job
      guard files[job.id]?.reference == job.file.reference,
        job.file.identity == job.identity
      else { continue }
      stamps[job.id] = job.identity
      additions[job.id] = result.preview.map(Thumbnail.init)
    }
    if !additions.isEmpty {
      thumbnails.merge(additions) { _, latest in latest }
      revision &+= 1
    }
  }

  func data(for selection: EmojiSelection) -> Data? {
    guard let file = files[selection.id], file.reference == selection.asset else { return nil }
    return file.data()
  }

  func containsOriginal(_ selection: EmojiSelection) -> Bool {
    guard selection.asset != nil else { return true }
    return manifest.assets.contains {
      let item = $0.selection
      return item.id == selection.id && item.asset == selection.asset
        && item.value.utf8.elementsEqual(selection.value.utf8)
    }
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

  struct Deletion {
    var removedIDs: Set<String> = []
    var failures: [String] = []

    var succeeded: Bool { failures.isEmpty }
  }

  func canDeleteImported(_ selection: EmojiSelection) -> Bool {
    guard selection.asset != nil, containsOriginal(selection) else { return false }
    do {
      try requireWritableManifest()
      return true
    } catch { return false }
  }

  func deleteImported(_ selections: [EmojiSelection]) -> Deletion {
    let requested = Set(selections)
    let ids = Set(requested.filter { $0.asset != nil && containsOriginal($0) }.map(\.id))
    guard !ids.isEmpty else { return Deletion(failures: requested.map(\.value)) }
    let assets = manifest.assets.filter { ids.contains($0.selection.id) }
    var next = manifest
    next.assets.removeAll { ids.contains($0.selection.id) }
    next.favorites.removeAll { ids.contains($0.id) }
    next.preferences = next.preferences.filter { !ids.contains($0.value.id) }
    next.genmojiIDs.subtract(ids)
    let lastCopies = Set(assets.map(\.digest)).subtracting(next.assets.map(\.digest))
    next.pendingDeletions.formUnion(lastCopies)
    do { try save(next) } catch { return Deletion(failures: requested.map(\.value)) }
    var originals: [String: EmojiAssetFile.Identity] = [:]
    for asset in assets where thumbnails[asset.selection.id] != nil {
      originals[asset.digest] = stamps[asset.selection.id]
    }
    for id in ids {
      files[id] = nil
      titles[id] = nil
      stamps[id] = nil
      thumbnails[id] = nil
    }
    try? finishDeletion(lastCopies, originals: originals)
    resumeCleanup()
    let failures = requested.filter { !ids.contains($0.id) }.map(\.value)
    return Deletion(removedIDs: ids, failures: failures)
  }

  private func resumeCleanup() {
    guard cleanup == nil, hasPendingCleanup, writable, !importing, !exporting else { return }
    let digests = manifest.pendingDeletions
    let files = Dictionary(uniqueKeysWithValues: digests.map { ($0, assetURL($0)) })
    cleanup = Task { [weak self, byteLimit] in
      let originals = await EmojiAssetFile.verifiedOriginals(files, byteLimit: byteLimit)
      guard let self, !Task.isCancelled else { return }
      self.cleanup = nil
      try? self.finishDeletion(digests, originals: originals)
    }
  }

  private func finishDeletion(
    _ digests: Set<String>, originals: [String: EmojiAssetFile.Identity]
  )
    throws
  {
    let pending = digests.intersection(manifest.pendingDeletions)
    guard !pending.isEmpty else { return }
    try requireWritableManifest()
    var next = manifest
    for digest in pending.subtracting(next.assets.map(\.digest))
    where EmojiLibraryRecovery.removeOriginal(assetURL(digest), matching: originals[digest]) {
      next.pendingDeletions.remove(digest)
    }
    if next.pendingDeletions != manifest.pendingDeletions { try save(next) }
  }

  func exportBackup(to parent: URL) async throws -> URL {
    guard !importing else { throw LibraryError.importInProgress }
    guard !exporting else { throw EmojiLibraryRecovery.Failure.backupInProgress }
    exporting = true
    defer { exporting = false }
    return try await EmojiLibraryRecovery.export(directory, to: parent)
  }

  func resetUnreadableLibrary() throws -> URL {
    guard needsRecovery else { throw LibraryError.invalidContent }
    guard !importing else { throw LibraryError.importInProgress }
    guard !exporting else { throw EmojiLibraryRecovery.Failure.backupInProgress }
    let backup = try EmojiLibraryRecovery.preserve(directory)
    cleanup?.cancel()
    cleanup = nil
    generation &+= 1
    preparation?.cancel()
    preparation = nil
    isRefreshing = false
    pending.removeAll()
    stamps.removeAll()
    thumbnails.removeAll()
    manifest = Manifest()
    manifestIdentity = nil
    indexAssets()
    writable = true
    return backup
  }

  private func requireWritableManifest() throws {
    guard !importing else { throw LibraryError.importInProgress }
    guard !exporting else { throw EmojiLibraryRecovery.Failure.backupInProgress }
    guard writable else { throw LibraryError.unreadableManifest }
    let current = EmojiAssetFile.Identity.read(manifestURL)
    guard current == manifestIdentity, current != nil || EmojiLibraryRecovery.missing(manifestURL)
    else {
      writable = false
      throw LibraryError.unreadableManifest
    }
  }

  private func save(_ next: Manifest) throws {
    try requireWritableManifest()
    let data = try JSONEncoder().encode(next)
    guard data.count <= 4 * 1024 * 1024 else { throw LibraryError.quotaExceeded }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try data.write(to: manifestURL, options: .atomic)
    manifestIdentity = EmojiAssetFile.Identity.read(manifestURL)
    manifest = next
  }

  private func assetURL(_ digest: String) -> URL {
    directory.appendingPathComponent(digest + ".asset", isDirectory: false)
  }
}
