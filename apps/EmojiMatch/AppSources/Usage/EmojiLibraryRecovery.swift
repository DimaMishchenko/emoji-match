import Darwin
import Foundation

nonisolated enum EmojiLibraryRecovery {
  enum Failure: Error, LocalizedError {
    case invalidDirectory
    case invalidDestination
    case backupInProgress

    var errorDescription: String? {
      switch self {
      case .invalidDirectory:
        "The library folder is unavailable. Check its location and permissions."
      case .invalidDestination: "Choose a folder outside the Emoji Match library."
      case .backupInProgress: "Wait for the current backup to finish."
      }
    }
  }

  static func missing(_ url: URL) -> Bool {
    url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return false }
      var info = stat()
      return lstat(path, &info) == -1 && errno == ENOENT
    }
  }

  /// Never recursively remove a path in the originals directory. Missing copies
  /// count as cleaned up. A directory or link in place of a file needs attention.
  static func removeOriginal(_ url: URL) -> Bool {
    url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return false }
      var info = stat()
      guard lstat(path, &info) == 0 else { return errno == ENOENT }
      guard info.st_mode & S_IFMT == S_IFREG else { return false }
      return unlink(path) == 0 || errno == ENOENT
    }
  }

  private static func checkDirectory(_ url: URL) throws {
    guard url.isFileURL,
      let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
      values.isDirectory == true, values.isSymbolicLink == false
    else { throw Failure.invalidDirectory }
  }

  @concurrent static func export(_ directory: URL, to parent: URL) async throws -> URL {
    try checkDirectory(directory)
    try checkDirectory(parent)
    let manager = FileManager.default
    var relationship = FileManager.URLRelationship.other
    try manager.getRelationship(
      &relationship, ofDirectoryAt: directory.resolvingSymlinksInPath(),
      toItemAt: parent.resolvingSymlinksInPath())
    guard relationship == .other else { throw Failure.invalidDestination }
    let backup = parent.appending(
      path: "Emoji Match Backup " + UUID().uuidString,
      directoryHint: .isDirectory)
    try manager.createDirectory(at: backup, withIntermediateDirectories: false)
    do {
      // Only export the manifest and original files. Never follow a substituted
      // link, descend into a foreign directory, or copy unrelated sibling files.
      let names = try manager.contentsOfDirectory(atPath: directory.path)
      for name in names where name == "library.json" || name.hasSuffix(".asset") {
        try Task.checkCancellation()
        let file = directory.appendingPathComponent(name, isDirectory: false)
        guard let before = EmojiAssetFile.Identity.read(file) else {
          throw Failure.invalidDirectory
        }
        let copy = backup.appendingPathComponent(name, isDirectory: false)
        try manager.copyItem(at: file, to: copy)
        guard EmojiAssetFile.Identity.read(file) == before,
          EmojiAssetFile.Identity.read(copy)?.size == before.size
        else { throw Failure.invalidDirectory }
      }
      return backup
    } catch {
      try? manager.removeItem(at: backup)
      throw error
    }
  }

  /// Rename in the same parent. The full previous library survives, including
  /// unreadable metadata, any unknown files, and originals no longer in the index.
  static func preserve(_ directory: URL) throws -> URL {
    try checkDirectory(directory)
    let backup = directory.deletingLastPathComponent()
      .appending(
        path: "Emoji Match Recovered " + UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.moveItem(at: directory, to: backup)
    return backup
  }
}
