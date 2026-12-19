import Darwin
import Foundation

/// A download holds an exclusive advisory lock on its own directory until cleanup.
/// Process exit releases the lock, so a later launch can reclaim interrupted installs.
nonisolated enum EmojiMultilingualStaging {
  private static let marker = ".emoji-match-install-v1"

  struct Lease {
    let directory: URL
    private let handle: FileHandle

    fileprivate init?(directory: URL) {
      let fd = directory.withUnsafeFileSystemRepresentation { path in
        guard let path else { return Int32(-1) }
        return open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
      }
      guard fd >= 0 else { return nil }
      guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
        Darwin.close(fd)
        return nil
      }
      self.directory = directory
      handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    func close() { try? handle.close() }
  }

  static func create(in root: URL) throws -> Lease {
    let fileManager = FileManager.default
    let directory = root.appending(
      path: ".install-" + UUID().uuidString, directoryHint: .isDirectory)
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
    do {
      guard let lease = Lease(directory: directory) else {
        throw EmojiMultilingualModelStore.Failure.invalidInstallation
      }
      try Data().write(to: directory.appending(path: marker), options: .withoutOverwriting)
      return lease
    } catch {
      try? fileManager.removeItem(at: directory)
      throw error
    }
  }

  static func reclaim(in root: URL, now: Date = Date()) {
    let fileManager = FileManager.default
    let keys: Set<URLResourceKey> = [
      .isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey
    ]
    guard let rootInfo = try? root.resourceValues(forKeys: keys),
      rootInfo.isDirectory == true, rootInfo.isSymbolicLink == false,
      let entries = try? fileManager.contentsOfDirectory(
        at: root, includingPropertiesForKeys: Array(keys))
    else { return }
    for entry in entries {
      if Task.isCancelled { return }
      let name = entry.lastPathComponent
      guard name.hasPrefix(".install-"),
        UUID(uuidString: String(name.dropFirst(".install-".count))) != nil,
        let info = try? entry.resourceValues(forKeys: keys),
        info.isDirectory == true, info.isSymbolicLink == false,
        let lease = Lease(directory: entry)
      else { continue }
      defer { lease.close() }
      guard let names = try? fileManager.contentsOfDirectory(atPath: entry.path),
        Set(names).isSubset(of: [marker, "model.zip", "resources"])
      else { continue }

      // Older versions had no lease or marker. Limit legacy recovery to known,
      // inactive-looking layouts well beyond the 30-minute transfer timeout.
      if !names.contains(marker) {
        guard let modified = info.contentModificationDate,
          now.timeIntervalSince(modified) >= 172_800,
          names.contains("model.zip")
        else { continue }
      }
      try? fileManager.removeItem(at: entry)
    }
  }
}
