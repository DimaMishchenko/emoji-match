import Foundation
import Testing

@testable import EmojiMatch

struct EmojiSearchCredentialTests {
  @Test(arguments: [EmojiSearchProvider.luna, .anthropic])
  func sharingIdentityRequiresASuccessfullySavedOrReadKey(
    provider: EmojiSearchProvider
  )
    async throws
  {
    let fixture = CredentialsFixture()
    let model = EmojiSearchCredentialModel(credentials: fixture.store)
    #expect(model.connection == nil)
    #expect(await model.save("  fixture-key\n", provider: provider))
    let saved = try #require(model.connection)
    #expect(saved.provider == provider)
    #expect(saved == EmojiSearchConnection(apiKey: "fixture-key", provider: provider))
    #expect(saved.identifier != "fixture-key")
    let reopened = EmojiSearchCredentialModel(credentials: fixture.store)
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

  @Test func aFailedReadOrWriteCannotReuseThePreviousSharingIdentity() async {
    let fixture = CredentialsFixture()
    fixture.values[.luna] = "fixture-key"
    var store = fixture.store
    store.read = { provider in
      guard let key = fixture.values[provider] else { throw CredentialFixtureError.privateDetail }
      return key
    }
    store.write = { _, _ in throw CredentialFixtureError.privateDetail }
    let model = EmojiSearchCredentialModel(credentials: store)
    await model.refresh(provider: .luna)
    #expect(model.connection != nil)
    #expect(!(await model.save("replacement-key", provider: .luna)))
    #expect(model.connection == nil)
    await model.refresh(provider: .luna)
    #expect(model.connection != nil)
    fixture.values.removeAll()
    await model.refresh(provider: .luna)
    #expect(model.hasError)
    #expect(model.connection == nil)
  }

  @Test func onlyAPIKeySourcesAcceptCredentials() async {
    let fixture = CredentialsFixture()
    let model = EmojiSearchCredentialModel(credentials: fixture.store)
    #expect(!(await model.save(" \n", provider: .luna)))
    #expect(!(await model.save("mock", provider: .lexical)))
    #expect(!(await model.save("mock", provider: .miniLM)))
    #expect(!(await model.save("mock", provider: .multilingual)))
    #expect(fixture.values.isEmpty)
    #expect(await model.save(" mock-luna \n", provider: .luna))
    #expect(fixture.values[.luna] == "mock-luna")
    #expect(await model.save("mock-anthropic", provider: .anthropic))
    await model.remove(provider: .luna)
    #expect(fixture.values == [.anthropic: "mock-anthropic"])
    await model.remove(provider: .anthropic)
    #expect(fixture.values.isEmpty)
  }

  @Test(arguments: [EmojiSearchProvider.lexical, .miniLM, .multilingual, .chatGPT])
  func otherSourcesNeverAccessAPIKeyStore(provider: EmojiSearchProvider) async {
    let fixture = CredentialsFixture()
    let model = EmojiSearchCredentialModel(credentials: fixture.store)
    #expect(await model.save("mock-luna", provider: .luna))
    fixture.readCount = 0
    fixture.writeCount = 0
    await model.refresh(provider: provider)
    #expect(!model.hasSavedKey)
    #expect(model.message == nil)
    #expect(!(await model.save("mock", provider: provider)))
    await model.remove(provider: provider)
    #expect(fixture.readCount == 0)
    #expect(fixture.writeCount == 0)
    #expect(fixture.values[.luna] == "mock-luna")
  }

  @Test func recognizableKeysInTheWrongFieldNeverReachStorageOrTransport() async throws {
    let fixture = CredentialsFixture()
    let model = EmojiSearchCredentialModel(credentials: fixture.store)
    for (provider, key) in [
      (EmojiSearchProvider.luna, "sk-ant-fixture"), (.anthropic, "sk-proj-fixture")
    ] {
      #expect(!(await model.save(key, provider: provider)))
      #expect(model.hasError)
      #expect(model.message?.contains(key) == false)
      let api = EmojiAPIKeySearchProvider(
        api: provider == .luna ? .openAI : .anthropic, apiKey: key,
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

  @Test func emptySavePreservesExistingKey() async {
    let fixture = CredentialsFixture()
    let model = EmojiSearchCredentialModel(credentials: fixture.store)
    #expect(await model.save("mock-luna", provider: .luna))
    #expect(!(await model.save(" \n", provider: .luna)))
    #expect(fixture.values[.luna] == "mock-luna")
    #expect(model.hasSavedKey)
    await model.refresh(provider: .luna)
    #expect(model.hasSavedKey)
    await model.remove(provider: .luna)
    #expect(!model.hasSavedKey)
  }

  @Test func failuresNeverSurfaceCredentialOrBackendErrorDetails() async {
    let model = EmojiSearchCredentialModel(
      credentials: EmojiSearchCredentials(
        read: { _ in throw CredentialFixtureError.privateDetail },
        write: { _, _ in throw CredentialFixtureError.privateDetail }))
    await model.refresh(provider: .luna)
    #expect(!model.hasSavedKey)
    #expect(model.message == "Couldn’t read the saved key from Keychain.")
    #expect(!(await model.save("private-key", provider: .luna)))
    #expect(!model.hasSavedKey)
    #expect(model.message == "Couldn’t save the key in Keychain.")
    await model.remove(provider: .luna)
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
