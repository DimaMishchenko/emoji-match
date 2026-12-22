import Foundation
import Network
import Synchronization
import Testing

@testable import EmojiMatch

struct EmojiOnlineHTTPTests {
  @Test func credentialedTransportRejectsRedirectsAndDoesNotUseSharedState() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    let server = try RedirectServer()
    defer { server.listener.cancel() }
    let endpoint = try await server.start()
    var request = try EmojiOnlineHTTP.request(endpoint, method: "POST", timeout: 3)
    request.setValue("Bearer fixture", forHTTPHeaderField: "Authorization")
    request.httpBody = Data("private input".utf8)
    let (_, http) = try await EmojiOnlineHTTP.load(request, configuration: configuration)
    #expect(http.statusCode == 307)
    #expect(server.count.withLock { $0 } == 1)
    #expect(configuration.httpCookieStorage == nil)
    #expect(!configuration.httpShouldSetCookies)
    #expect(configuration.urlCache == nil)
    #expect(configuration.urlCredentialStorage == nil)
    #expect(configuration.timeoutIntervalForResource == request.timeoutInterval)
  }

  @Test func cancellationInterruptsAnOpenResponseBeforeMoreBytesArrive() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [HangingStreamProtocol.self]
    let request = try EmojiOnlineHTTP.request("https://example.invalid/stream")
    let task = Task {
      try await ChatGPTInference.liveStream(request, configuration: configuration)
    }
    defer { task.cancel() }
    let deadline = ContinuousClock.now + .seconds(3)
    while !HangingStreamProtocol.started.withLock({ $0 }) && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(HangingStreamProtocol.started.withLock { $0 })
    task.cancel()
    do {
      _ = try await task.value
      Issue.record("An unterminated stream produced a result")
    } catch {
      #expect(error is CancellationError || (error as? URLError)?.code == .cancelled)
    }
    while !HangingStreamProtocol.stopped.withLock({ $0 }) && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(HangingStreamProtocol.stopped.withLock { $0 })
  }
}

nonisolated private final class RedirectServer: Sendable {
  let listener: NWListener
  let count = Mutex(0)

  init() throws {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    listener = try NWListener(using: parameters)
  }

  func start() async throws -> String {
    let events = AsyncThrowingStream<String, Error>.makeStream()
    listener.stateUpdateHandler = { [weak self] state in
      switch state {
      case .ready:
        guard let port = self?.listener.port else {
          events.continuation.finish(throwing: URLError(.cannotConnectToHost))
          return
        }
        events.continuation.yield("http://127.0.0.1:\(port.rawValue)/start")
        events.continuation.finish()
      case .failed(let reason): events.continuation.finish(throwing: reason)
      case .cancelled: events.continuation.finish()
      default: break
      }
    }
    listener.newConnectionHandler = { [weak self] connection in
      guard let self else { connection.cancel(); return }
      let number = count.withLock { value in
        value += 1; return value
      }
      connection.start(queue: .main)
      connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, _ in
        let header =
          number == 1
          ? "307 Temporary Redirect\r\nLocation: /rejected"
          : "200 OK"
        let message = "HTTP/1.1 \(header)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(
          content: Data(message.utf8), completion: .contentProcessed { _ in connection.cancel() })
      }
    }
    listener.start(queue: .main)
    for try await endpoint in events.stream { return endpoint }
    throw CancellationError()
  }
}

nonisolated private final class HangingStreamProtocol: URLProtocol, @unchecked Sendable {
  static let started = Mutex(false)
  static let stopped = Mutex(false)

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let url = request.url,
      let response = HTTPURLResponse(
        url: url, statusCode: 200, httpVersion: nil,
        headerFields: ["Content-Type": "text/event-stream"])
    else { return }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data("data: {\"type\":\"response.created\"}\n\n".utf8))
    Self.started.withLock { $0 = true }
  }

  override func stopLoading() {
    Self.stopped.withLock { $0 = true }
  }
}
