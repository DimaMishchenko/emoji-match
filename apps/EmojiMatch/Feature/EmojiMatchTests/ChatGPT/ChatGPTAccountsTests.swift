import Foundation
import Synchronization
import Testing

@testable import EmojiMatch

struct ChatGPTAccountsTests {
  @Test func separateWorkspacesSurviveRestartAndDoNotTrustEmailAsIdentity() async throws {
    let fixture = try ChatGPTFixture()
    let store = fixture.store()
    let first = try await store.signIn(id: nil)
    #expect(first.permitsInference)
    fixture.state.withLock { $0.clientID = "oaiapp_fixture_2" }
    let second = try await store.signIn(id: nil)
    #expect(first.id != second.id)
    #expect(first.label != second.label)
    let restarted = fixture.store()
    #expect(try await restarted.accounts() == [first, second])
    #expect(try await restarted.accessToken(for: first.id) == "access-oaiapp_fixture_1-0")
    #expect(try await restarted.accessToken(for: second.id) == "access-oaiapp_fixture_2-0")
    fixture.state.withLock { $0.subject = "different-account" }
    await #expect(throws: ChatGPTAuthError.invalidIdentity) {
      try await restarted.signIn(id: second.id)
    }
    #expect(try await restarted.accounts() == [first, second])
    let attempts = fixture.state.withLock { $0.attempts }
    #expect(Set(attempts.map(\.hostID)).count == 1)
    #expect(attempts.first?.hostID.hasPrefix("urn:uuid:") == true)
    #expect(attempts.last?.clientID == "oaiapp_fixture_2")
    #expect(attempts.last?.idTokenHint != nil)
    await #expect(throws: ChatGPTAuthError.changedAccount) { try await restarted.signIn(id: nil) }
  }

  @Test func failedExchangeSavesRegistrationAndReusesClientWithoutGrantingAccess() async throws {
    let fixture = try ChatGPTFixture()
    fixture.state.withLock { $0.tokenFailure = "invalid_grant" }
    let store = fixture.store()
    await #expect(throws: ChatGPTAuthError.expiredCode) { try await store.signIn(id: nil) }
    let saved = try await store.accounts()
    let registered = try #require(saved.first)
    #expect(!registered.isSignedIn)
    await #expect(throws: EmojiSearchIssue(.signIn)) {
      try await store.accessToken(for: registered.id)
    }
    fixture.state.withLock { $0.tokenFailure = nil }
    let verified = try await fixture.store().signIn(id: registered.id)
    #expect(verified.id == registered.id)
    #expect(verified.permitsInference)
    #expect(fixture.state.withLock { $0.attempts.last?.clientID } == "oaiapp_fixture_1")
  }

  @Test(arguments: [true, false])
  func declinedPermissionRetainsIdentityAndRequiresExplicitConsent(identityOnly: Bool) async throws
  {
    let fixture = try ChatGPTFixture()
    fixture.state.withLock {
      $0.grantedPlan = false
      $0.identityOnly = identityOnly
    }
    let store = fixture.store()
    let profile = try await store.signIn(id: nil)
    #expect(profile.isSignedIn)
    #expect(!profile.permitsInference)
    await #expect(throws: EmojiSearchIssue(.planPermission)) {
      try await store.accessToken(for: profile.id)
    }
    fixture.state.withLock {
      $0.grantedPlan = true
      $0.identityOnly = false
    }
    let verified = try await store.signIn(id: profile.id, requestConsent: true)
    #expect(verified.permitsInference)
    #expect(fixture.state.withLock { $0.attempts.last?.requestConsent } == true)
    #expect(fixture.state.withLock { $0.requests.count } == 4)
  }

  @Test(arguments: [true, false])
  func twoInstancesRotateOnlyOnceAndPersistLatestGrant(freshIdentity: Bool) async throws {
    let fixture = try ChatGPTFixture()
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    var shared = fixture.storage
    shared.lockDirectory = directory
    let a = fixture.store(storage: shared)
    let b = fixture.store(storage: shared)
    let profile = try await a.signIn(id: nil)
    fixture.state.withLock {
      $0.now.addTimeInterval(3550)
      $0.refreshIDToken = freshIdentity
    }
    async let left = a.accessToken(for: profile.id)
    async let right = b.accessToken(for: profile.id)
    let both = try await [left, right]
    #expect(both == ["access-oaiapp_fixture_1-1", "access-oaiapp_fixture_1-1"])
    #expect(fixture.state.withLock { $0.refreshCount } == 1)
    fixture.state.withLock { $0.now.addTimeInterval(3600) }
    #expect(try await b.accessToken(for: profile.id) == "access-oaiapp_fixture_1-2")
    let grants = fixture.state.withLock { $0.requests }
      .filter { $0.url?.path == "/api/accounts/oauth/token" }
    #expect(grants.count == 3)
    let fields = ChatGPTFixture.form(try #require(grants.last))
    #expect(fields["refresh_token"] == "refresh-oaiapp_fixture_1-1")
    #expect(fields["client_id"] == "oaiapp_fixture_1")
    #expect(fields["scope"] == nil)
  }

  @Test func cancellationAfterDispatchStillCommitsTheReplacementRefreshToken() async throws {
    let fixture = try ChatGPTFixture()
    let original = try await fixture.store().signIn(id: nil)
    fixture.state.withLock { $0.now.addTimeInterval(3600) }
    let started = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()
    defer {
      started.continuation.finish()
      release.continuation.finish()
    }
    let store = ChatGPTAccounts(
      storage: fixture.storage,
      load: { request in
        if request.url?.path == "/api/accounts/oauth/token" {
          started.continuation.yield()
          for await _ in release.stream { break }
          try Task.checkCancellation()
        }
        return try fixture.load(request)
      },
      now: { fixture.state.withLock { $0.now } })
    let request = Task {
      defer { started.continuation.finish() }
      return try await store.accessToken(for: original.id)
    }
    for await _ in started.stream { break }
    request.cancel()
    release.continuation.yield()
    await #expect(throws: CancellationError.self) { try await request.value }
    let token = try await fixture.store().accessToken(for: original.id)
    #expect(token == "access-oaiapp_fixture_1-1")
    #expect(fixture.state.withLock { $0.refreshCount } == 1)
  }

  @Test func refreshRespectsServerMinimumAndSkipsEarlyRenewal() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let session = ChatGPTSession(
      accessToken: "fixture-access", receivedAt: now, refreshToken: "fixture-refresh",
      idToken: "fixture-id", scopes: ["resource.invoke", ChatGPTAuthorization.permission],
      expiresAt: now.addingTimeInterval(3600), earliestRefresh: now.addingTimeInterval(3570))
    #expect(!session.needsRefresh(at: now.addingTimeInterval(3510)))
    #expect(session.needsRefresh(at: now.addingTimeInterval(3570)))
    #expect(session.needsRefresh(at: now.addingTimeInterval(3601)))
  }

  @Test func signingKeyOutageResumesVerificationWithoutReusingConsumedToken() async throws {
    let fixture = try ChatGPTFixture()
    let store = fixture.store()
    let profile = try await store.signIn(id: nil)
    fixture.state.withLock {
      $0.now.addTimeInterval(3600)
      $0.failJWKS = true
    }
    await #expect(throws: URLError.self) { try await store.accessToken(for: profile.id) }
    fixture.state.withLock { $0.failJWKS = false }
    let restart = fixture.store()
    #expect(try await restart.accessToken(for: profile.id) == "access-oaiapp_fixture_1-1")
    #expect(fixture.state.withLock { $0.refreshCount } == 1)
  }

  @Test func expiredAccessCannotBypassAServerRefreshDeadline() async throws {
    let fixture = try ChatGPTFixture()
    fixture.state.withLock { $0.earliestRefreshDelay = 3650 }
    let store = fixture.store()
    let account = try await store.signIn(id: nil)
    let deadline = fixture.state.withLock { state in
      state.now.addTimeInterval(3600)
      return state.now.addingTimeInterval(50)
    }
    await #expect(throws: EmojiSearchIssue(.unavailable, retryAt: deadline)) {
      try await store.accessToken(for: account.id)
    }
    #expect(fixture.state.withLock { $0.refreshCount } == 0)
    fixture.state.withLock { $0.now = deadline }
    #expect(try await store.accessToken(for: account.id) == "access-oaiapp_fixture_1-1")
    #expect(fixture.state.withLock { $0.refreshCount } == 1)
  }

  @Test func transientErrorsPreserveCredentialsAndTerminalRefreshClearsOnlyThisSession()
    async throws
  {
    let fixture = try ChatGPTFixture()
    let store = fixture.store()
    let first = try await store.signIn(id: nil)
    fixture.state.withLock {
      $0.now.addTimeInterval(3600)
      $0.clientID = "oaiapp_fixture_2"
    }
    let second = try await store.signIn(id: nil)
    fixture.state.withLock { $0.tokenFailure = "temporarily_unavailable" }
    await #expect(throws: ChatGPTAuthError.unavailable) {
      try await store.accessToken(for: first.id)
    }
    #expect(try await store.accounts() == [first, second])
    fixture.state.withLock { $0.tokenFailure = "refresh_token_invalidated" }
    await #expect(throws: EmojiSearchIssue(.signIn)) { try await store.accessToken(for: first.id) }
    let after = try await store.accounts()
    #expect(after.first?.isSignedIn == false)
    #expect(after.last == second)
    #expect(try await store.accessToken(for: second.id) == "access-oaiapp_fixture_2-0")
    #expect(fixture.state.withLock { $0.refreshCount } == 2)
  }

  @Test(arguments: [true, false])
  func signOutRevokesOnlyAtTrustedEndpointAndAlwaysClearsLocalTokens(trusted: Bool) async throws {
    let fixture = try ChatGPTFixture()
    let store = fixture.store()
    let profile = try await store.signIn(id: nil)
    fixture.state.withLock { $0.rejectRevocation = !trusted }
    #expect(try await store.disconnect(id: profile.id, forget: false) == trusted)
    let requests = fixture.state.withLock { $0.requests }
    #expect(requests.allSatisfy { $0.url?.host == "auth.openai.com" })
    if trusted {
      let request = try #require(requests.last)
      #expect(request.url?.path == "/api/accounts/oauth/revoke")
      #expect(
        ChatGPTFixture.form(request) == [
          "token_type_hint": "refresh_token", "client_id": "oaiapp_fixture_1",
          "token": "refresh-oaiapp_fixture_1-0"
        ])
    }
    await #expect(throws: EmojiSearchIssue(.signIn)) {
      try await store.accessToken(for: profile.id)
    }
    let loggedOut = try await store.accounts()
    #expect(loggedOut.first?.id == profile.id)
    #expect(loggedOut.first?.isSignedIn == false)
    let restored = try await store.signIn(id: profile.id)
    #expect(fixture.state.withLock { $0.attempts.last?.idTokenHint } == nil)
    #expect(restored == profile)
    _ = try await store.disconnect(id: profile.id, forget: true)
    #expect(try await store.accounts().isEmpty)
  }

  @Test func storageFailureStopsBeforeBrowserAndDoesNotReplaceDamagedData() async throws {
    let fixture = try ChatGPTFixture()
    let store = fixture.store()
    fixture.state.withLock { $0.throwOnSave = true }
    await #expect(throws: ChatGPTAuthError.keychain) { try await store.signIn(id: nil) }
    fixture.state.withLock {
      $0.throwOnSave = false
      $0.vault = Data("damaged".utf8)
    }
    await #expect(throws: ChatGPTAuthError.keychain) { try await store.signIn(id: nil) }
    #expect(fixture.state.withLock { $0.vault } == Data("damaged".utf8))
    #expect(fixture.state.withLock { $0.attempts.isEmpty })
  }
}
