import AppKit
import Network

final class ChatGPTBrowserSignIn {
  typealias OpenBrowser = @MainActor (URL) -> Bool
  private let openBrowser: OpenBrowser
  private let attempt: ChatGPTAuthorization
  private let listener: NWListener
  private var result: CheckedContinuation<ChatGPTAuthorization.Grant, Error>?
  private var connections: [ObjectIdentifier: NWConnection] = [:]
  private var timeout: Task<Void, Never>?

  init(
    attempt: ChatGPTAuthorization,
    openBrowser: @escaping OpenBrowser = { NSWorkspace.shared.open($0) }
  ) throws {
    self.openBrowser = openBrowser
    self.attempt = attempt
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    listener = try NWListener(using: parameters)
  }

  func authorize() async throws -> ChatGPTAuthorization.Grant {
    try Task.checkCancellation()
    defer { withExtendedLifetime(self) {} }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        result = continuation
        listener.stateUpdateHandler = { [weak self] state in
          Task { @MainActor [weak self] in
            guard let self, result != nil else { return }
            switch state {
            case .ready:
              guard let port = listener.port?.rawValue,
                let url = try? attempt.authorizationURL(port: port), openBrowser(url)
              else {
                finish(.failure(ChatGPTAuthError.browser))
                return
              }
            case .failed, .cancelled: finish(.failure(ChatGPTAuthError.callback))
            default: break
            }
          }
        }
        listener.newConnectionHandler = { [weak self] connection in
          Task { @MainActor [weak self] in
            guard let self, result != nil, connections.count < 8 else {
              connection.cancel()
              return
            }
            connections[ObjectIdentifier(connection)] = connection
            connection.start(queue: .main)
            receive(connection, buffer: Data())
          }
        }
        listener.start(queue: .main)
        timeout = Task { [weak self] in
          do { try await Task.sleep(for: .seconds(300)) } catch { return }
          self?.finish(.failure(ChatGPTAuthError.timedOut))
        }
      }
    } onCancel: {
      Task { @MainActor [weak self] in self?.finish(.failure(CancellationError())) }
    }
  }

  private func receive(_ connection: NWConnection, buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) {
      [weak self] data, _, complete, error in
      Task { @MainActor [weak self] in
        guard let self, result != nil else {
          connection.cancel()
          return
        }
        var bytes = buffer
        if let data { bytes.append(data) }
        guard error == nil, bytes.count <= 32_768 else {
          respond(connection, accepted: false)
          return
        }
        guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
          if complete {
            respond(connection, accepted: false)
          } else {
            receive(connection, buffer: bytes)
          }
          return
        }
        guard let port = listener.port?.rawValue,
          let target = Self.target(in: bytes[..<end.lowerBound], port: port)
        else {
          respond(connection, accepted: false)
          return
        }
        do {
          guard let grant = try attempt.grant(target: target, port: port) else {
            respond(connection, accepted: false)
            return
          }
          respond(connection, accepted: true)
          finish(.success(grant))
        } catch {
          respond(connection, accepted: false)
          finish(.failure(error))
        }
      }
    }
  }

  nonisolated static func target(in data: Data, port: UInt16) -> String? {
    guard let request = String(data: data, encoding: .utf8) else { return nil }
    let headers = request.components(separatedBy: "\r\n")
    let hosts = headers.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
    guard let parts = headers.first?.split(separator: " "), parts.count == 3, parts[0] == "GET",
      parts[2] == "HTTP/1.1", hosts.count == 1,
      hosts.first?.dropFirst(5).trimmingCharacters(in: .whitespaces) == "127.0.0.1:\(port)"
    else { return nil }
    return String(parts[1])
  }

  private func respond(_ connection: NWConnection, accepted: Bool) {
    connections.removeValue(forKey: ObjectIdentifier(connection))
    let status = accepted ? "200 OK" : "400 Bad Request"
    let text =
      accepted
      ? "Return to Emoji Match to finish connecting. You can close this tab."
      : "Sign-in did not finish. Return to Emoji Match to try again."
    let response =
      "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\n"
      + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n"
      + "Content-Security-Policy: default-src 'none'\r\nConnection: close\r\n"
      + "Content-Length: \(text.utf8.count)\r\n\r\n" + text
    connection.send(
      content: Data(response.utf8), isComplete: true,
      completion: .contentProcessed { _ in connection.cancel() })
  }

  private func finish(_ outcome: Result<ChatGPTAuthorization.Grant, Error>) {
    guard let result else { return }
    self.result = nil
    timeout?.cancel()
    timeout = nil
    listener.cancel()
    for connection in connections.values { connection.cancel() }
    connections.removeAll()
    result.resume(with: outcome)
  }
}
