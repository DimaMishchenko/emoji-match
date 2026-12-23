import Foundation
import Testing

@testable import MojiMoji

struct EmojiSearchCredentialTests {
  @Test(arguments: [EmojiSearchProvider.openAI, .anthropic])
  func sharingIdentityRequiresASuccessfullySavedOrReadKey(
    provider: EmojiSearchProvider
  )
    async throws
  {
    let fixture = CredentialsFixture()
    let model = EmojiSearchCredentialModel(
      credentials: fixture.store, validate: { _, _, _ in .verified })
    #expect(model.connection == nil)
    #expect(await model.save("  fixture-key\n", provider: provider))
    let saved = try #require(model.connection)
    #expect(saved.provider == provider)
    #expect(saved == EmojiSearchConnection(apiKey: "fixture-key", provider: provider))
    #expect(saved.identifier != "fixture-key")
    let reopened = EmojiSearchCredentialModel(
      credentials: fixture.store, validate: { _, _, _ in .verified })
    await reopened.refresh(provider: provider)
    #expect(reopened.connection == saved)
    fixture.values[provider] = "replacement-key"
    await reopened.refresh(provider: provider)
    #expect(reopened.connection != saved)
    #expect(
      reopened.connection == EmojiSearchConnection(apiKey: "replacement-key", provider: provider))
    fixture.values[provider] = "invalid header"
    await reopened.refresh(provider: provider)
    #expect(reopened.hasSavedKey)
    #expect(reopened.connection == nil)
    #expect(await reopened.remove(provider: provider))
    #expect(reopened.connection == nil)
  }

  @Test(arguments: [
    EmojiSearchIssue.Kind.rejectedCredential, .insufficientPermission, .quotaExceeded,
    .billingProblem
  ])
  func settingsReadsTheSavedKeysBlockAndOnlyResumesBilling(
    _ issue: EmojiSearchIssue.Kind
  ) async throws {
    let store = CredentialsFixture()
    store.values[.anthropic] = "saved-fixture"
    let gate = EmojiOnlineDispatchGate(minimumSpacing: 0)
    let admission = try await gate.waitToDispatch(credential: "saved-fixture")
    await gate.record(EmojiSearchIssue(issue), admission: admission)
    let model = EmojiSearchCredentialModel(credentials: store.store, gate: gate) { _, _, _ in
      .verified
    }
    await model.refresh(provider: .anthropic)
    let previous = try #require(model.connection)
    #expect(model.blocked == issue)
    #expect(model.requiresNewKey == (issue == .rejectedCredential))
    await model.resumeSearch()
    let remaining = issue.requiresBillingReview ? nil : issue
    #expect(model.blocked == remaining)
    #expect(await gate.block(for: previous) == remaining)
    await gate.modelChanged(for: previous)
    let afterChange = remaining == .insufficientPermission ? nil : remaining
    #expect(await gate.block(for: previous) == afterChange)
    #expect(store.writeCount == 0)
    #expect(await model.save("new-fixture", provider: .anthropic))
    #expect(model.blocked == nil)
    #expect(await gate.block(for: previous) == nil)
    #expect(!model.requiresNewKey)
  }

  @Test func aFailedReadOrWriteCannotReuseThePreviousSharingIdentity() async {
    let fixture = CredentialsFixture()
    fixture.values[.openAI] = "fixture-key"
    var store = fixture.store
    store.read = { provider in
      guard let key = fixture.values[provider] else { throw CredentialFixtureError.privateDetail }
      return key
    }
    store.write = { _, _ in throw CredentialFixtureError.privateDetail }
    let model = EmojiSearchCredentialModel(credentials: store, validate: { _, _, _ in .verified })
    await model.refresh(provider: .openAI)
    #expect(model.connection != nil)
    #expect(!(await model.save("replacement-key", provider: .openAI)))
    #expect(model.connection == nil)
    await model.refresh(provider: .openAI)
    #expect(model.connection != nil)
    fixture.values.removeAll()
    await model.refresh(provider: .openAI)
    #expect(model.message != nil)
    #expect(model.connection == nil)
  }

  @Test func onlyAPIKeySourcesAcceptCredentials() async {
    let fixture = CredentialsFixture()
    let model = EmojiSearchCredentialModel(
      credentials: fixture.store, validate: { _, _, _ in .verified })
    #expect(!(await model.save(" \n", provider: .openAI)))
    #expect(!(await model.save("mock", provider: .lexical)))
    #expect(!(await model.save("mock", provider: .miniLM)))
    #expect(!(await model.save("mock", provider: .multilingual)))
    #expect(fixture.values.isEmpty)
    #expect(await model.save(" mock-luna \n", provider: .openAI))
    #expect(fixture.values[.openAI] == "mock-luna")
    #expect(await model.save("mock-anthropic", provider: .anthropic))
    await model.remove(provider: .openAI)
    #expect(fixture.values == [.anthropic: "mock-anthropic"])
    await model.remove(provider: .anthropic)
    #expect(fixture.values.isEmpty)
  }

  @Test(arguments: [EmojiSearchProvider.lexical, .miniLM, .multilingual, .chatGPT])
  func otherSourcesNeverAccessAPIKeyStore(provider: EmojiSearchProvider) async {
    let fixture = CredentialsFixture()
    let model = EmojiSearchCredentialModel(
      credentials: fixture.store, validate: { _, _, _ in .verified })
    #expect(await model.save("mock-luna", provider: .openAI))
    fixture.readCount = 0
    fixture.writeCount = 0
    await model.refresh(provider: provider)
    #expect(!model.hasSavedKey)
    #expect(model.message == nil)
    #expect(!(await model.save("mock", provider: provider)))
    await model.remove(provider: provider)
    #expect(fixture.readCount == 0)
    #expect(fixture.writeCount == 0)
    #expect(fixture.values[.openAI] == "mock-luna")
  }

  @Test func recognizableKeysInTheWrongFieldNeverReachStorageOrTransport() async throws {
    let fixture = CredentialsFixture()
    let model = EmojiSearchCredentialModel(
      credentials: fixture.store, validate: { _, _, _ in .verified })
    for (provider, key) in [
      (EmojiSearchProvider.openAI, "sk-ant-fixture"), (.anthropic, "sk-proj-fixture")
    ] {
      #expect(!(await model.save(key, provider: provider)))
      #expect(model.message != nil)
      #expect(model.message?.contains(key) == false)
      let api = EmojiAPIKeySearchProvider(
        api: provider == .openAI ? .openAI : .anthropic, apiKey: key,
        mapper: try EmojiCatalogMapping.apple.get(),
        transport: { _ in
          Issue.record("Misdirected key left the device")
          throw CancellationError()
        })
      await #expect(throws: EmojiSearchIssue(.rejectedCredential)) {
        try await api.matches(for: "cat", localeIdentifier: "en")
      }
    }
    #expect(fixture.writeCount == 0)
  }

  @Test(arguments: [
    EmojiSearchIssue.Kind.rejectedCredential, .insufficientPermission,
    .quotaExceeded, .billingProblem, .offline, .rateLimited, .timedOut
  ])
  func failedValidationCannotReplaceASavedConnection(issue: EmojiSearchIssue.Kind) async throws {
    let fixture = CredentialsFixture()
    fixture.values[.openAI] = "working-fixture"
    let model = EmojiSearchCredentialModel(credentials: fixture.store) { key, provider, _ in
      #expect(key == "unverified-fixture")
      #expect(provider == .openAI)
      throw EmojiSearchIssue(issue)
    }
    await model.refresh(provider: .openAI)
    let original = try #require(model.connection)
    #expect(!(await model.save("  unverified-fixture  ", provider: .openAI)))
    #expect(fixture.values[.openAI] == "working-fixture")
    #expect(model.connection == original)
    #expect(model.validationIssue == issue)
    #expect(model.message?.contains("unverified-fixture") == false)
    #expect(fixture.writeCount == 0)
    #expect(!model.isValidating && !model.isBusy)
  }

  @Test func cancellingAKeyCheckCannotCommitItsLaterReply() async throws {
    let fixture = CredentialsFixture()
    var waiting: CheckedContinuation<Void, Never>?
    let model = EmojiSearchCredentialModel(credentials: fixture.store) { _, _, _ in
      await withCheckedContinuation { waiting = $0 }
      return .verified
    }
    let task = Task { await model.save("fixture", provider: .openAI) }
    let deadline = ContinuousClock.now + .seconds(2)
    while waiting == nil && .now < deadline { await Task.yield() }
    task.cancel()
    let continuation = try #require(waiting)
    continuation.resume()
    #expect(!(await task.value))
    #expect(fixture.writeCount == 0)
    #expect(model.connection == nil)
    #expect(!model.hasSavedKey)
  }

  @Test func emptySavePreservesExistingKey() async {
    let fixture = CredentialsFixture()
    let model = EmojiSearchCredentialModel(
      credentials: fixture.store, validate: { _, _, _ in .verified })
    #expect(await model.save("mock-luna", provider: .openAI))
    #expect(!(await model.save(" \n", provider: .openAI)))
    #expect(fixture.values[.openAI] == "mock-luna")
    #expect(model.hasSavedKey)
    await model.refresh(provider: .openAI)
    #expect(model.hasSavedKey)
    await model.remove(provider: .openAI)
    #expect(!model.hasSavedKey)
  }

  @Test func failuresNeverSurfaceCredentialOrBackendErrorDetails() async {
    let model = EmojiSearchCredentialModel(
      credentials: EmojiSearchCredentials(
        read: { _ in throw CredentialFixtureError.privateDetail },
        write: { _, _ in throw CredentialFixtureError.privateDetail }),
      validate: { _, _, _ in .verified })
    await model.refresh(provider: .openAI)
    #expect(!model.hasSavedKey)
    #expect(model.readFailed)
    #expect(!(await model.save("private-key", provider: .openAI)))
    #expect(!model.hasSavedKey)
    #expect(model.readFailed)
    #expect(model.message?.contains("private") == false)
    await model.remove(provider: .openAI)
    #expect(model.message == "Couldn’t remove the saved key from Keychain.")
  }
}

private final class CredentialsFixture {
  var values: [EmojiSearchProvider: String] = [:]
  var readCount = 0
  var writeCount = 0
  var store: EmojiSearchCredentials {
    EmojiSearchCredentials(
      read: {
        self.readCount += 1
        return self.values[$0]
      },
      write: {
        self.writeCount += 1
        self.values[$0] = $1
      })
  }
}

private enum CredentialFixtureError: Error {
  case privateDetail
}
