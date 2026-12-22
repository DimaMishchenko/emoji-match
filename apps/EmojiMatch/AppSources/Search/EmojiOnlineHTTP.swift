import Foundation

nonisolated enum EmojiOnlineHTTP {
  typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

  static let maximumResponseBytes = 1_048_576

  static func request(
    _ endpoint: String, method: String = "GET", timeout: TimeInterval = 10
  ) throws -> URLRequest {
    guard let url = URL(string: endpoint) else { throw EmojiOnlineSearchError.invalidInput }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
    request.httpMethod = method
    request.timeoutInterval = timeout
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    return request
  }

  static func load(
    _ request: URLRequest, configuration: URLSessionConfiguration = .ephemeral
  ) async throws -> (Data, HTTPURLResponse) {
    try await withResponse(request, configuration: configuration) { bytes, response in
      (try await read(bytes), response)
    }
  }

  static func withResponse<Value: Sendable>(
    _ request: URLRequest, configuration: URLSessionConfiguration,
    consume: (URLSession.AsyncBytes, HTTPURLResponse) async throws -> Value
  ) async throws -> Value {
    configuration.timeoutIntervalForRequest = request.timeoutInterval
    configuration.timeoutIntervalForResource = request.timeoutInterval
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCredentialStorage = nil
    configuration.urlCache = nil
    let session = URLSession(
      configuration: configuration, delegate: RedirectBlocker(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    try Task.checkCancellation()
    return try await withTaskCancellationHandler {
      let (bytes, response) = try await session.bytes(for: request)
      guard let response = response as? HTTPURLResponse else {
        throw EmojiOnlineSearchError.malformedResponse
      }
      try checkSize(0, response)
      let value = try await consume(bytes, response)
      try Task.checkCancellation()
      return value
    } onCancel: {
      session.invalidateAndCancel()
    }
  }

  static func checkSize(_ count: Int, _ response: HTTPURLResponse) throws {
    guard count <= maximumResponseBytes,
      response.expectedContentLength <= Int64(maximumResponseBytes)
    else { throw EmojiOnlineSearchError.responseTooLarge }
  }

  static func read(_ bytes: URLSession.AsyncBytes) async throws -> Data {
    var data = Data()
    for try await byte in bytes {
      try Task.checkCancellation()
      guard data.count < maximumResponseBytes else { throw EmojiOnlineSearchError.responseTooLarge }
      data.append(byte)
    }
    return data
  }

  private final class RedirectBlocker: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
      completionHandler(nil)
    }
  }
}
