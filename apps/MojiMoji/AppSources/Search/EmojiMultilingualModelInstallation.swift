import CoreML
import Foundation
import Synchronization

nonisolated enum EmojiMultilingualModelInstallation {
  private typealias Failure = EmojiMultilingualModelStore.Failure

  @concurrent static func download(
    descriptor: EmojiMultilingualDownloadDescriptor, destination: URL,
    progress: @escaping @Sendable (Double) -> Void
  ) async throws {
    try Task.checkCancellation()
    try descriptor.validate()
    let writer = try ArchiveWriter(
      descriptor: descriptor, destination: destination, progress: progress)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.timeoutIntervalForRequest = 60
    configuration.timeoutIntervalForResource = 1800
    var request = URLRequest(url: descriptor.url)
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    let active = Mutex<URLSessionDataTask?>(nil)
    do {
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation {
          (completion: CheckedContinuation<Void, Error>) in
          let delegate = Download(descriptor: descriptor, writer: writer, completion: completion)
          let session = URLSession(
            configuration: configuration, delegate: delegate, delegateQueue: nil)
          let task = session.dataTask(with: request)
          active.withLock { $0 = task }
          // Cancellation may have arrived before the task was registered.
          if Task.isCancelled { task.cancel() } else { task.resume() }
        }
      } onCancel: {
        active.withLock { $0 }?.cancel()
      }
    } catch {
      try Task.checkCancellation()
      throw error
    }
    try Task.checkCancellation()
  }

  /// File writes use the serial URLSession delegate queue. Never enqueue unbounded
  /// work on a second queue or cross an async boundary for each byte in the ZIP.
  struct ArchiveWriter {
    private let file: FileHandle
    private let expected: Int64
    private let progress: @Sendable (Double) -> Void
    private var count: Int64 = 0
    private var lastPercent = 0

    init(
      descriptor: EmojiMultilingualDownloadDescriptor, destination: URL,
      progress: @escaping @Sendable (Double) -> Void
    ) throws {
      try Task.checkCancellation()
      try Data().write(to: destination, options: .withoutOverwriting)
      file = try FileHandle(forWritingTo: destination)
      expected = descriptor.bytes
      self.progress = progress
    }

    mutating func append(_ chunk: Data) throws {
      try Task.checkCancellation()
      guard Int64(chunk.count) <= expected - count else { throw Failure.invalidDownload }
      try file.write(contentsOf: chunk)
      count += Int64(chunk.count)
      let percent = count * 100 / expected
      if percent > lastPercent, count < expected {
        lastPercent = Int(percent)
        progress(Double(count) / Double(expected))
      }
    }

    func close() throws { try file.close() }

    func finish() throws {
      try close()
      try Task.checkCancellation()
      guard count == expected else { throw Failure.invalidDownload }
      progress(1)
    }
  }

  private final class Download: NSObject, URLSessionDataDelegate, Sendable {
    private struct Transfer {
      var writer: ArchiveWriter
      var failure: Error?
    }

    private let descriptor: EmojiMultilingualDownloadDescriptor
    private let transfer: Mutex<Transfer>
    private let completion: CheckedContinuation<Void, Error>

    init(
      descriptor: EmojiMultilingualDownloadDescriptor, writer: ArchiveWriter,
      completion: CheckedContinuation<Void, Error>
    ) {
      self.descriptor = descriptor
      self.transfer = Mutex(Transfer(writer: writer))
      self.completion = completion
    }

    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
      completionHandler(
        request.url.map(EmojiMultilingualDownloadDescriptor.acceptsDownloadURL) == true
          ? request : nil)
    }

    func urlSession(
      _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
      completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
      do {
        try validateResponse(response, descriptor: descriptor)
        completionHandler(.allow)
      } catch {
        transfer.withLock { $0.failure = error }
        completionHandler(.cancel)
      }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
      let failed = transfer.withLock { state in
        guard state.failure == nil else { return true }
        do {
          try state.writer.append(data)
          return false
        } catch {
          state.failure = error
          return true
        }
      }
      if failed { dataTask.cancel() }
    }

    func urlSession(
      _ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?
    ) {
      session.finishTasksAndInvalidate()
      let result: Result<Void, Error> = transfer.withLock { state in
        if let failure = state.failure ?? error {
          try? state.writer.close()
          return .failure(failure)
        }
        return Result { try state.writer.finish() }
      }
      completion.resume(with: result)
    }
  }

  static func validateResponse(
    _ response: URLResponse, descriptor: EmojiMultilingualDownloadDescriptor
  ) throws {
    guard let response = response as? HTTPURLResponse,
      response.statusCode == 200, let url = response.url,
      EmojiMultilingualDownloadDescriptor.acceptsDownloadURL(url)
    else { throw Failure.invalidDownload }
    if let length = response.value(forHTTPHeaderField: "Content-Length") {
      guard Int64(length) == descriptor.bytes else { throw Failure.invalidDownload }
    }
  }

  static func verifyArchive(_ archive: URL, descriptor: EmojiMultilingualDownloadDescriptor) throws
  {
    _ = try verifyFile(archive, identity: .init(sha256: descriptor.sha256, bytes: descriptor.bytes))
  }

  @concurrent static func install(
    archive: URL, destination: URL, descriptor: EmojiMultilingualDownloadDescriptor
  ) async throws {
    try Task.checkCancellation()
    try EmojiMultilingualArchiveValidation.validate(archive, descriptor: descriptor)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    process.arguments = ["-x", "-k", "--noqtn", archive.path, destination.path]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try await runExtraction(process)
    try Task.checkCancellation()
    let verified = try validateInventory(
      destination, descriptor: descriptor, compiledAllowed: false)
    try EmojiModelResourceValidation.validate(
      directory: destination, profile: .multilingual, inventory: verified)
    let compiled = try await MLModel.compileModel(
      at: destination.appending(path: "Multilingual.mlpackage"))
    defer { try? FileManager.default.removeItem(at: compiled) }
    try Task.checkCancellation()
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .cpuOnly
    let model = try MLModel(contentsOf: compiled, configuration: configuration)
    guard let metadata = model.modelDescription.metadata[.creatorDefinedKey] as? [String: String],
      metadata["revision"] == descriptor.modelRevision
    else { throw Failure.invalidInstallation }
    try FileManager.default.moveItem(
      at: compiled, to: destination.appending(path: "Multilingual.mlmodelc"))
  }

  @concurrent static func runExtraction(_ process: Process) async throws {
    let extraction = Extraction(process: process)
    try await withTaskCancellationHandler {
      try extraction.start()
      process.waitUntilExit()
      try Task.checkCancellation()
      guard process.terminationStatus == 0 else { throw Failure.invalidInstallation }
    } onCancel: {
      extraction.cancel()
    }
  }

  private final class Extraction: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private var cancelled = false

    init(process: Process) { self.process = process }

    func start() throws {
      lock.lock()
      defer { lock.unlock() }
      guard !cancelled else { throw CancellationError() }
      try process.run()
    }

    func cancel() {
      lock.lock()
      defer { lock.unlock() }
      cancelled = true
      if process.isRunning { process.terminate() }
    }
  }

  @concurrent static func validate(
    _ directory: URL, descriptor: EmojiMultilingualDownloadDescriptor
  ) async throws {
    try descriptor.validate()
    let verified = try validateInventory(directory, descriptor: descriptor, compiledAllowed: true)
    try EmojiModelResourceValidation.validate(
      directory: directory, profile: .multilingual, inventory: verified)
  }

  @discardableResult
  static func validateInventory(
    _ directory: URL, descriptor: EmojiMultilingualDownloadDescriptor, compiledAllowed: Bool
  ) throws -> [String: EmojiModelResourceValidation.Digest] {
    let manager = FileManager.default
    let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
    let rootValues = try directory.resourceValues(forKeys: keys)
    guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true,
      let enumerator = manager.enumerator(atPath: directory.path)
    else { throw Failure.invalidInstallation }
    var verified: [String: EmojiModelResourceValidation.Digest] = [:]
    let expectedDirectories = Set(
      descriptor.files.keys.flatMap { path in
        let parts = path.split(separator: "/")
        return (1..<parts.count).map { parts.prefix($0).joined(separator: "/") }
      })
    for case let path as String in enumerator {
      try Task.checkCancellation()
      let file = directory.appending(path: path)
      let values = try file.resourceValues(forKeys: keys)
      guard values.isSymbolicLink != true else { throw Failure.invalidInstallation }
      let generated =
        compiledAllowed
        && (path == "Multilingual.mlmodelc" || path.hasPrefix("Multilingual.mlmodelc/"))
      if values.isDirectory == true {
        guard generated || expectedDirectories.contains(path) else {
          throw Failure.invalidInstallation
        }
      } else {
        guard values.isRegularFile == true else { throw Failure.invalidInstallation }
        if generated { continue }
        guard let identity = descriptor.files[path] else { throw Failure.invalidInstallation }
        verified[path] = try verifyFile(file, identity: identity)
      }
    }
    guard Set(verified.keys) == Set(descriptor.files.keys) else {
      throw Failure.invalidInstallation
    }
    return verified
  }

  private static func verifyFile(
    _ url: URL, identity: EmojiMultilingualDownloadDescriptor.FileIdentity
  ) throws -> EmojiModelResourceValidation.Digest {
    let size = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
    )
    guard size.isRegularFile == true, size.isSymbolicLink != true,
      size.fileSize.map(Int64.init) == identity.bytes
    else { throw Failure.invalidDownload }
    let actual: EmojiModelResourceValidation.Digest
    do {
      actual = try EmojiModelResourceValidation.digest(url, maximumBytes: identity.bytes)
    } catch EmojiModelResourceValidation.Failure.invalidResources {
      throw Failure.invalidDownload
    }
    guard actual.bytes == identity.bytes, actual.sha256 == identity.sha256 else {
      throw Failure.invalidDownload
    }
    return actual
  }
}
