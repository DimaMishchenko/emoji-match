import Foundation
import Testing

@testable import EmojiMatch

struct EmojiSearchCredentialTests {
  @Test func onlyLunaAcceptsCredentials() async {
    let fixture = CredentialsFixture()
    let model = EmojiSearchCredentialModel(credentials: fixture.store)
    #expect(!(await model.save(" \n", provider: .luna)))
    #expect(!(await model.save("mock", provider: .lexical)))
    #expect(!(await model.save("mock", provider: .miniLM)))
    #expect(!(await model.save("mock", provider: .multilingual)))
    #expect(fixture.values.isEmpty)
    #expect(await model.save(" mock-luna \n", provider: .luna))
    #expect(fixture.values[.luna] == "mock-luna")
    await model.remove(provider: .luna)
    #expect(fixture.values.isEmpty)
  }

  @Test(arguments: [EmojiSearchProvider.lexical, .miniLM, .multilingual])
  func nonLunaSourcesNeverAccessCredentialStore(provider: EmojiSearchProvider) async {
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
