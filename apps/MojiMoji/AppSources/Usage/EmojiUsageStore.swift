import AppKit
import Foundation
import Observation

struct EmojiUsageEntry: Identifiable, Equatable, Sendable {
  let selection: EmojiSelection
  let count: Int
  let lastUsedAt: Date

  var id: String {
    selection.id
  }
}

@MainActor
@Observable
final class EmojiUsageStore {
  fileprivate struct Record: Codable, Equatable, Hashable, Sendable {
    let selection: EmojiSelection
    var count: Int
    var lastUsedAt: Date
  }

  private enum Constants {
    nonisolated static let historyLimit = 64
    nonisolated static let suggestionsLimit = 12
    nonisolated static let storageKey = AppIdentity.bundleID + ".emojiUsageHistory.v1"
  }

  private let defaults: UserDefaults
  private let storageKey: String
  private let historyLimit: Int
  private let now: () -> Date
  private var historyRevision: UInt = 0
  private var records: [Record] {
    didSet { historyRevision &+= 1 }
  }
  var revision: UInt { historyRevision &+ library.revision }
  private let library: EmojiLibraryStorage
  private var historyWritable: Bool
  private var deletionFailure: (item: EmojiSelection, revision: UInt)?
  var failedDeletion: EmojiSelection? {
    get {
      guard let deletionFailure, deletionFailure.revision == library.revision,
        !needsLibraryRecovery
      else { return nil }
      return deletionFailure.item
    }
    set { deletionFailure = newValue.map { ($0, library.revision) } }
  }
  var needsHistoryRecovery: Bool { !historyWritable }
  var needsLibraryRecovery: Bool { library.needsRecovery }
  var hasPendingCleanup: Bool { library.hasPendingCleanup }
  var exporting: Bool { library.exporting }
  var importing: Bool { library.importing }

  init(
    defaults: UserDefaults = .standard,
    storageKey: String = Constants.storageKey,
    historyLimit: Int = Constants.historyLimit,
    now: @escaping () -> Date = Date.init,
    libraryDirectory: URL? = nil,
    assetCountLimit: Int = 256,
    assetByteLimit: Int = 100 * 1024 * 1024,
    preparesInBackground: Bool = false
  ) {
    self.library = EmojiLibraryStorage(
      directory: libraryDirectory ?? EmojiLibraryStorage.defaultDirectory(storageKey: storageKey),
      countLimit: assetCountLimit,
      byteLimit: assetByteLimit, preparesInBackground: preparesInBackground
    )
    self.defaults = defaults
    self.storageKey = storageKey
    self.historyLimit = max(0, historyLimit)
    self.now = now
    let loaded = Self.loadRecords(from: defaults, storageKey: storageKey)
    self.records = Self.canonicalize(
      loaded ?? [], historyLimit: self.historyLimit, maximumDate: now())
    self.historyWritable = loaded != nil
    if let loaded, loaded != records { persist(records) }
  }

  var favorites: [EmojiSelection] {
    library.favorites.filter(isAvailable)
  }

  var importedSelections: [EmojiSelection] {
    library.importedSelections
  }

  var availableImports: [EmojiSelection] {
    library.importedSelections.filter(library.isAvailable)
  }

  func matchingImports(_ term: String) -> [EmojiSelection] {
    library.matchingImports(term)
  }

  func isFavorite(_ selection: EmojiSelection) -> Bool {
    library.favorites.contains(selection) && library.isAvailable(selection)
  }

  @discardableResult
  func toggleFavorite(_ selection: EmojiSelection) -> Bool {
    guard Self.isValid(selection), isAvailable(selection) else { return false }
    return library.toggleFavorite(selection)
  }

  func removeRecent(_ selection: EmojiSelection) {
    records.removeAll { $0.selection == selection }
    normalizeAndPersist()
  }

  func clearHistory() {
    records.removeAll()
    defaults.removeObject(forKey: storageKey)
    historyWritable = true
  }

  func exportBackup(to parent: URL) async throws -> URL {
    try await library.exportBackup(to: parent)
  }

  func resetUnreadableLibrary() throws -> URL {
    let backup = try library.resetUnreadableLibrary()
    records.removeAll { $0.selection.asset != nil }
    persist(records)
    return backup
  }

  func explicitPreferredSelection(for base: EmojiSelection) -> EmojiSelection? {
    guard let selection = library.preferences[base.id], isAvailable(selection) else { return nil }
    return selection
  }

  @discardableResult
  func setPreferredSelection(_ selection: EmojiSelection, for base: EmojiSelection) -> Bool {
    guard Self.isValid(base), Self.isValid(selection), isAvailable(selection) else { return false }
    return library.setPreferredSelection(selection, for: base)
  }

  func isGenmoji(_ selection: EmojiSelection) -> Bool {
    library.isGenmoji(selection)
  }

  func importBatch(
    _ inputs: [EmojiLibraryImport.Input], asGenmoji: Bool
  ) async throws
    -> EmojiLibraryImport.Report
  {
    try await library.importBatch(inputs, asGenmoji: asGenmoji)
  }

  func importAdaptiveGlyph(
    _ glyph: NSAdaptiveImageGlyph, asGenmoji: Bool = false
  ) throws
    -> EmojiSelection
  {
    try library.importData(
      glyph.imageContent, kind: .adaptiveGlyph, identifier: glyph.contentIdentifier,
      typeIdentifier: NSAdaptiveImageGlyph.contentType.identifier,
      description: glyph.contentDescription, asGenmoji: asGenmoji
    )
  }

  func importImage(data: Data, typeIdentifier: String, description: String) throws -> EmojiSelection
  {
    try library.importData(
      data, kind: .image, identifier: nil, typeIdentifier: typeIdentifier, description: description
    )
  }

  func data(for selection: EmojiSelection) -> Data? {
    library.data(for: selection)
  }

  var isRefreshing: Bool { library.isRefreshing }

  func waitForRefresh() async {
    await library.waitForRefresh()
  }

  func refreshLibrary() {
    library.refresh()
  }

  func image(for selection: EmojiSelection) -> NSImage? {
    library.image(for: selection)
  }

  func renameImported(_ selection: EmojiSelection, to name: String) throws -> EmojiSelection {
    let renamed = try library.renameImported(selection, to: name)
    records = records.map {
      $0.selection == selection
        ? Record(selection: renamed, count: $0.count, lastUsedAt: $0.lastUsedAt) : $0
    }
    normalizeAndPersist()
    return renamed
  }

  func canDeleteImported(_ selection: EmojiSelection) -> Bool {
    library.canDeleteImported(selection)
  }

  @discardableResult
  func retryDeletion() -> Bool {
    guard let item = failedDeletion else { return false }
    return deleteImported(item)
  }

  @discardableResult
  func deleteImported(_ selection: EmojiSelection) -> Bool {
    failedDeletion = nil
    guard canDeleteImported(selection) else { return false }
    if deleteImported([selection]).succeeded { return true }
    if canDeleteImported(selection) { failedDeletion = selection }
    return false
  }

  func deleteImported(_ selections: [EmojiSelection]) -> EmojiLibraryStorage.Deletion {
    let result = library.deleteImported(selections)
    if !result.removedIDs.isEmpty {
      records.removeAll { result.removedIDs.contains($0.selection.id) }
      persist(records)
    }
    return result
  }

  func isAvailable(_ selection: EmojiSelection) -> Bool {
    library.isAvailable(selection)
  }

  struct Delivery {
    let selection: EmojiSelection
    let data: Data?

    fileprivate init(_ selection: EmojiSelection, data: Data?) {
      self.selection = selection
      self.data = data
    }
  }

  func delivery(for selection: EmojiSelection) async -> Delivery? {
    guard selection.asset != nil else { return Delivery(selection, data: nil) }
    guard let bytes = await library.dataForDelivery(selection) else { return nil }
    return Delivery(selection, data: bytes)
  }

  func containsOriginal(_ selection: EmojiSelection) -> Bool {
    library.containsOriginal(selection)
  }

  func contains(_ delivery: Delivery) -> Bool {
    containsOriginal(delivery.selection)
  }

  func record(_ selection: EmojiSelection, at date: Date? = nil) {
    let bytes = selection.asset == nil ? nil : library.data(for: selection)
    guard selection.asset == nil || bytes != nil else { return }
    record(Delivery(selection, data: bytes), at: date)
  }

  func record(_ delivery: Delivery, at date: Date? = nil) {
    let selection = delivery.selection
    guard Self.isValid(selection) else { return }
    let date = min(date ?? now(), now())

    if let index = records.firstIndex(where: { $0.selection == selection }) {
      records[index] = Record(
        selection: selection,
        count: Self.saturatingAdd(records[index].count, 1),
        lastUsedAt: date
      )
    } else {
      records.append(
        Record(
          selection: selection,
          count: 1,
          lastUsedAt: date
        )
      )
    }

    normalizeAndPersist()
  }

  func suggestions(limit: Int = Constants.suggestionsLimit) -> [EmojiUsageEntry] {
    records.filter { isAvailable($0.selection) }.prefix(max(0, limit))
      .map(EmojiUsageEntry.init(record:))
  }

}

private extension EmojiUsageStore {
  struct DecodedRecord: Decodable {
    let record: Record?

    init(from decoder: Decoder) throws {
      record = try? Record(from: decoder)
    }
  }

  static func loadRecords(from defaults: UserDefaults, storageKey: String) -> [Record]? {
    guard let value = defaults.object(forKey: storageKey) else { return [] }
    guard let data = value as? Data, data.count <= 4 * 1024 * 1024 else { return nil }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    guard let elements = try? decoder.decode([DecodedRecord].self, from: data) else { return nil }
    let records = elements.compactMap(\.record)
    return records.isEmpty && !elements.isEmpty ? nil : records
  }

  func normalizeAndPersist() {
    records = Self.canonicalize(
      records,
      historyLimit: historyLimit,
      maximumDate: now()
    )
    persist(records)
  }

  func persist(_ records: [Record]) {
    guard historyWritable else { return }
    guard !records.isEmpty else {
      defaults.removeObject(forKey: storageKey)
      return
    }

    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    if let data = try? encoder.encode(records) {
      defaults.set(data, forKey: storageKey)
    }
  }

  static func canonicalize(
    _ records: [Record],
    historyLimit: Int,
    maximumDate: Date
  ) -> [Record] {
    var merged: [EmojiSelection: Record] = [:]

    for record in records
    where isValid(record.selection) && record.count > 0 && record.lastUsedAt <= maximumDate {
      if let existing = merged[record.selection] {
        let latestSelection =
          record.lastUsedAt >= existing.lastUsedAt
          ? record.selection
          : existing.selection
        merged[record.selection] = Record(
          selection: latestSelection,
          count: saturatingAdd(existing.count, record.count),
          lastUsedAt: max(existing.lastUsedAt, record.lastUsedAt)
        )
      } else {
        merged[record.selection] = record
      }
    }

    return merged.values
      .sorted(by: Self.isHigherPriority(_:than:))
      .prefix(historyLimit)
      .map { $0 }
  }

  nonisolated static func isValid(_ selection: EmojiSelection) -> Bool {
    !selection.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !selection.value.isEmpty
  }

  nonisolated static func saturatingAdd(_ lhs: Int, _ rhs: Int) -> Int {
    let (result, overflow) = lhs.addingReportingOverflow(rhs)
    return overflow ? Int.max : result
  }

  nonisolated static func isHigherPriority(_ lhs: Record, than rhs: Record) -> Bool {
    if lhs.lastUsedAt != rhs.lastUsedAt {
      return lhs.lastUsedAt > rhs.lastUsedAt
    }

    if lhs.count != rhs.count {
      return lhs.count > rhs.count
    }

    if lhs.selection.id != rhs.selection.id {
      return lhs.selection.id < rhs.selection.id
    }

    return lhs.selection.value < rhs.selection.value
  }
}

private extension EmojiUsageEntry {
  nonisolated init(record: EmojiUsageStore.Record) {
    selection = record.selection
    count = record.count
    lastUsedAt = record.lastUsedAt
  }
}
