import Darwin
import Foundation

nonisolated struct ChatGPTAccount: Identifiable, Equatable, Sendable {
  let id: UUID
  let label: String
  let isSignedIn: Bool
  let permitsInference: Bool
}

actor ChatGPTAccounts {
  typealias Browser =
    @MainActor @Sendable (ChatGPTAuthorization) async throws -> ChatGPTAuthorization.Grant

  nonisolated struct Storage: Sendable {
    let read: @Sendable () throws -> Data?
    let write: @Sendable (Data) throws -> Void
    var lockDirectory: URL?

    static func keychain(service: String, directory: URL) -> Self {
      let item = EmojiKeychain(service: service, account: "chatGPT")
      return Self(read: item.read, write: { try item.write($0) }, lockDirectory: directory)
    }
  }

  private struct Registration: Codable, Sendable {
    let id: UUID
    let number: Int
    let clientID: String
    var identity: ChatGPTIdentity?
    var session: ChatGPTSession?
    var pendingRotation: ChatGPTSession?
    var revision = UUID()

    var account: ChatGPTAccount {
      let name = "Connection \(number)"
      return ChatGPTAccount(
        id: id, label: identity?.email.map { name + " · " + $0 } ?? name,
        isSignedIn: session != nil, permitsInference: session?.permitsInference == true)
    }
  }

  private struct Vault: Codable, Sendable {
    var hostID = "urn:uuid:" + UUID().uuidString.lowercased()
    var nextNumber = 1
    var registrations: [Registration] = []
  }

  private let storage: Storage
  private let browser: Browser
  private let client: ChatGPTTokenClient
  private var busy = false

  init(
    storage: Storage,
    browser: @escaping Browser = { try await ChatGPTBrowserSignIn(attempt: $0).authorize() },
    load: @escaping EmojiOnlineHTTP.Transport = { try await EmojiOnlineHTTP.load($0) },
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.storage = storage
    self.browser = browser
    client = ChatGPTTokenClient(load: load, now: now)
  }

  func accounts() throws -> [ChatGPTAccount] {
    try read()?.registrations.map(\.account) ?? []
  }

  func signIn(id: UUID?, requestConsent: Bool = false) async throws -> ChatGPTAccount {
    let (attempt, revision) = try await prepare(id: id, requestConsent: requestConsent)
    let grant = try await browser(attempt)
    try Task.checkCancellation()
    let lock = try await acquire()
    defer { release(lock) }
    guard var vault = try read(), vault.hostID == attempt.hostID else {
      throw ChatGPTAuthError.changedAccount
    }
    let index: Int
    if let id {
      guard let existing = vault.registrations.firstIndex(where: { $0.id == id }),
        vault.registrations[existing].clientID == grant.clientID,
        vault.registrations[existing].revision == revision
      else { throw ChatGPTAuthError.changedAccount }
      index = existing
    } else {
      guard !vault.registrations.contains(where: { $0.clientID == grant.clientID }) else {
        throw ChatGPTAuthError.changedAccount
      }
      index = vault.registrations.count
      vault.registrations.append(
        Registration(id: UUID(), number: vault.nextNumber, clientID: grant.clientID))
      vault.nextNumber += 1
      try save(vault)
    }
    let session = try await client.exchange(attempt.exchangeRequest(grant))
    let identity = try await client.verify(
      session, clientID: grant.clientID, nonce: attempt.nonce,
      identity: vault.registrations[index].identity)
    try Task.checkCancellation()
    vault.registrations[index].identity = identity
    vault.registrations[index].session = session
    vault.registrations[index].pendingRotation = nil
    vault.registrations[index].revision = UUID()
    try save(vault)
    return vault.registrations[index].account
  }

  private func prepare(
    id: UUID?, requestConsent: Bool
  ) async throws -> (ChatGPTAuthorization, UUID?) {
    let lock = try await acquire()
    defer { release(lock) }
    let existing = try read()
    let vault = existing ?? Vault()
    if existing == nil { try save(vault) }
    let selected = vault.registrations.first { $0.id == id }
    if id != nil && selected == nil { throw ChatGPTAuthError.changedAccount }
    return (
      try ChatGPTAuthorization(
        hostID: vault.hostID, clientID: selected?.clientID,
        idTokenHint: selected?.session?.idToken, requestConsent: requestConsent),
      selected?.revision
    )
  }

  func accessToken(for id: UUID) async throws -> String {
    let lock = try await acquire()
    defer { release(lock) }
    guard var vault = try read(),
      let index = vault.registrations.firstIndex(where: { $0.id == id }),
      let identity = vault.registrations[index].identity,
      let session = vault.registrations[index].session
    else { throw EmojiSearchIssue(.signIn) }
    guard session.permitsInference, let access = session.accessToken else {
      throw EmojiSearchIssue(.planPermission)
    }
    let instant = client.now()
    if !session.needsRefresh(at: instant), vault.registrations[index].pendingRotation == nil {
      guard session.expiresAt > instant else {
        throw EmojiSearchIssue(.unavailable, retryAt: session.earliestRefresh)
      }
      return access
    }
    let clientID = vault.registrations[index].clientID
    do {
      let rotated: ChatGPTSession
      if let pending = vault.registrations[index].pendingRotation {
        rotated = pending
      } else {
        guard let refreshToken = session.refreshToken else { throw ChatGPTAuthError.invalidGrant }
        try Task.checkCancellation()
        rotated = try await Task { [client] in
          try await client.exchange(
            ChatGPTAuthorization.refreshRequest(clientID: clientID, refreshToken: refreshToken),
            previous: session)
        }
        .value
        if rotated.idToken != session.idToken {
          vault.registrations[index].pendingRotation = rotated
          try save(vault)
        }
      }
      if rotated.idToken != session.idToken {
        vault.registrations[index].identity = try await client.verify(
          rotated, clientID: clientID, nonce: nil, identity: identity)
      }
      vault.registrations[index].pendingRotation = nil
      vault.registrations[index].session = rotated
      try save(vault)
      try Task.checkCancellation()
      guard rotated.permitsInference, let access = rotated.accessToken else {
        throw EmojiSearchIssue(.planPermission)
      }
      guard rotated.expiresAt > client.now() else { throw EmojiSearchIssue(.unavailable) }
      return access
    } catch ChatGPTAuthError.invalidGrant {
      vault.registrations[index].session = nil
      vault.registrations[index].pendingRotation = nil
      vault.registrations[index].revision = UUID()
      try save(vault)
      throw EmojiSearchIssue(.signIn)
    }
  }

  func disconnect(id: UUID, forget: Bool) async throws -> Bool {
    let lock = try await acquire()
    defer { release(lock) }
    guard var vault = try read(), let index = vault.registrations.firstIndex(where: { $0.id == id })
    else { throw ChatGPTAuthError.changedAccount }
    let profile = vault.registrations[index]
    var confirmed = true
    if let refresh = (profile.pendingRotation ?? profile.session)?.refreshToken {
      confirmed = await client.revoke(refreshToken: refresh, clientID: profile.clientID)
    }
    if forget {
      vault.registrations.remove(at: index)
    } else {
      vault.registrations[index].session = nil
      vault.registrations[index].pendingRotation = nil
      vault.registrations[index].revision = UUID()
    }
    try save(vault)
    return confirmed
  }

  private func read() throws -> Vault? {
    do {
      guard let data = try storage.read() else { return nil }
      return try JSONDecoder().decode(Vault.self, from: data)
    } catch { throw ChatGPTAuthError.keychain }
  }

  private func save(_ vault: Vault) throws {
    do { try storage.write(JSONEncoder().encode(vault)) } catch { throw ChatGPTAuthError.keychain }
  }

  private func acquire() async throws -> Int32? {
    let deadline = ContinuousClock.now + .seconds(35)
    while true {
      try Task.checkCancellation()
      if !busy {
        guard let directory = storage.lockDirectory else {
          busy = true
          return nil
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appending(path: "chatgpt.lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw ChatGPTAuthError.keychain }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
          busy = true
          return fd
        }
        let waiting = errno == EWOULDBLOCK
        close(fd)
        if !waiting { throw ChatGPTAuthError.keychain }
      }
      if ContinuousClock.now >= deadline { throw ChatGPTAuthError.unavailable }
      try await Task.sleep(for: .milliseconds(50))
    }
  }

  private func release(_ lock: Int32?) {
    if let lock { close(lock) }
    busy = false
  }
}
