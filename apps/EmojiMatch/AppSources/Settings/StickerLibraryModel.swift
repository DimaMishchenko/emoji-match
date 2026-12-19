import AppKit
import Observation

@Observable
final class StickerLibraryModel {
  enum Collection {
    case stickers
    case genmoji
  }

  private var searchText = ""
  var query: String {
    get { searchText }
    set { searchText = EmojiSearchQuery.limited(newValue) }
  }
  var isRefreshing: Bool { store.isRefreshing }
  var needsRecovery: Bool { store.needsLibraryRecovery }
  var needsHistoryRecovery: Bool { store.needsHistoryRecovery }
  var hasPendingCleanup: Bool { store.hasPendingCleanup }
  var exporting: Bool { store.exporting }
  var importing: Bool { store.importing }
  private(set) var backup: URL?
  let collection: Collection
  var errorMessage: String?

  private let store: EmojiUsageStore
  private let copySelection: (EmojiSelection) async -> Bool
  private let readClipboard: () throws -> RichContentImport.ReadReport

  init(
    store: EmojiUsageStore,
    collection: Collection = .stickers,
    copy: @escaping (EmojiSelection) async -> Bool,
    readClipboard: @escaping () throws -> RichContentImport.ReadReport = {
      try RichContentImport.readReport()
    }
  ) {
    self.store = store
    self.collection = collection
    self.copySelection = copy
    self.readClipboard = readClipboard
  }

  var items: [EmojiSelection] {
    let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return store.importedSelections.filter { selection in
      let matchesCollection = store.isGenmoji(selection) == (collection == .genmoji)
      return matchesCollection
        && (search.isEmpty || selection.value.localizedStandardContains(search))
    }
  }

  func refresh() {
    store.refreshLibrary()
  }

  func image(for selection: EmojiSelection) -> NSImage? {
    store.image(for: selection)
  }

  func isFavorite(_ selection: EmojiSelection) -> Bool {
    store.isFavorite(selection)
  }

  func toggleFavorite(_ selection: EmojiSelection) {
    clearError()
    guard store.toggleFavorite(selection) else {
      errorMessage =
        "Could not update the favorite. Check that the original image is available and the local library is writable, then try again."
      return
    }
  }

  func exportBackup(to directory: URL) async {
    clearError()
    do {
      backup = try await store.exportBackup(to: directory)
    } catch {
      errorMessage = "Couldn’t back up the library. " + error.localizedDescription
    }
  }

  func resetUnreadableLibrary() {
    clearError()
    do {
      backup = try store.resetUnreadableLibrary()
      query = ""
    } catch {
      errorMessage = "Couldn’t reset the library. " + error.localizedDescription
    }
  }

  func retryCleanup() {
    clearError()
    if !store.retryCleanup() {
      errorMessage =
        "Some copies couldn’t be removed. Check the library folder’s permissions and retry."
    }
  }

  func importClipboard() async {
    clearError()
    do {
      let report = try readClipboard()
      let contents = report.contents
      guard !contents.isEmpty || !report.failures.isEmpty else {
        errorMessage = "\(clipboardInstruction), then try importing again."
        return
      }
      await importBatch(
        contents.map(EmojiLibraryImport.Input.init), decodingFailures: report.failures)
    } catch {
      errorMessage =
        "Could not import from the clipboard. \(clipboardInstruction) and try again. \(error.localizedDescription)"
    }
  }

  func importFiles(_ urls: [URL]) async {
    clearError()
    guard !urls.isEmpty else { return }
    guard collection == .stickers else {
      errorMessage =
        "Import images in Stickers. To add a Genmoji, copy it and choose Import from Clipboard."
      return
    }
    await importBatch(urls.map(EmojiLibraryImport.Input.file))
  }

  @discardableResult
  func delete(_ selections: [EmojiSelection]) -> Bool {
    clearError()
    let result = store.deleteImported(selections)
    var messages: [String] = []
    if !result.failures.isEmpty {
      messages.append(
        "Could not delete \(result.failures.sorted().joined(separator: ", ")). Check that the local library is writable, refresh, and try again."
      )
    }
    if result.cleanupPending {
      messages.append(
        "Items were removed from the library, but some files still need cleanup. Choose Retry Cleanup."
      )
    }
    if !messages.isEmpty { errorMessage = messages.joined(separator: "\n") }
    return result.succeeded
  }

  @discardableResult
  func rename(_ selection: EmojiSelection, to name: String) -> EmojiSelection? {
    clearError()
    do {
      return try store.renameImported(selection, to: name)
    } catch {
      errorMessage =
        "Could not rename \(selection.value). Enter a nonempty name, check that the local library is writable, and try again. \(error.localizedDescription)"
      return nil
    }
  }

  func copy(_ selection: EmojiSelection) async {
    clearError()
    if !(await copySelection(selection)) {
      errorMessage =
        "Could not copy this item. Check that the clipboard has not changed and the original is available, then try again."
    }
  }

  private var clipboardInstruction: String {
    collection == .genmoji ? "Copy an original Genmoji" : "Copy a supported image or Genmoji"
  }

  private func clearError() {
    errorMessage = nil
  }

  private func importBatch(
    _ inputs: [EmojiLibraryImport.Input], decodingFailures: [String] = []
  ) async {
    do {
      let report = try await store.importBatch(inputs, asGenmoji: collection == .genmoji)
      let failures = decodingFailures + report.failures
      if !failures.isEmpty {
        let imported = report.imported
        errorMessage =
          "Imported \(imported) \(imported == 1 ? "item" : "items"); \(report.duplicates) already in the library; \(failures.count) failed.\n\n"
          + failures.joined(separator: "\n")
          + "\n\(clipboardInstruction), check library space and write access, then retry the failed items."
      }
    } catch {
      errorMessage = "Couldn’t save the imported items. " + error.localizedDescription
    }
  }
}
