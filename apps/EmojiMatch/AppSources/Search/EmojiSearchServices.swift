import Foundation

final class EmojiSearchServices {
  typealias ReadKey = @MainActor @Sendable (String, EmojiSearchProvider) async throws -> String?

  private let localSearch: SemanticProviderCache
  private let transport: EmojiOnlineHTTP.Transport
  private let readKey: ReadKey
  private var idleRelease: Task<Void, Never>?
  private let openAIGate: EmojiOnlineDispatchGate
  private let anthropicGate = EmojiOnlineDispatchGate()
  private let now: @Sendable () -> Date

  init(
    bundle: Bundle = .main,
    transport: @escaping EmojiOnlineHTTP.Transport = { try await EmojiOnlineHTTP.load($0) },
    readKey: @escaping ReadKey = {
      try await EmojiSearchCredentials.keychain(service: $0).read($1)
    },
    openAIGate: EmojiOnlineDispatchGate = EmojiOnlineDispatchGate(),
    now: @escaping @Sendable () -> Date = { Date() },
    multilingualResourceDirectory: (@Sendable () async throws -> URL)? = nil
  ) {
    let localSearch = SemanticProviderCache(
      resourceDirectory: bundle.resourceURL,
      multilingualResourceDirectory: multilingualResourceDirectory
        ?? { throw EmojiSearchIssue(.modelNotInstalled) })
    self.localSearch = localSearch
    self.transport = transport
    self.readKey = readKey
    self.openAIGate = openAIGate
    self.now = now
  }

  func credentialsDidChange(_ provider: EmojiSearchProvider) async {
    guard provider.usesAPIKey else { return }
    await (provider == .luna ? openAIGate : anthropicGate).credentialsDidChange()
  }

  func releaseEnglishResources() async {
    await localSearch.releaseEnglishResources()
  }

  func releaseMultilingualResources() async {
    await localSearch.releaseMultilingualResources()
  }

  func clearQuery() {
    Task { [localSearch] in await localSearch.clearQueries() }
  }

  func endSession() {
    idleRelease?.cancel()
    idleRelease = Task { [localSearch] in
      guard await localSearch.clearQueries() else { return }
      do { try await Task.sleep(for: .seconds(300)) } catch { return }
      guard !Task.isCancelled else { return }
      await localSearch.releaseIdleResources()
    }
  }

  func models(settings: AppSettings, prefilled: Bool = false) -> [EmojiSearchProviderModel] {
    idleRelease?.cancel()
    idleRelease = nil
    let enabled = settings.searchProviders(prefilled: prefilled)
    let cloudDelay: Duration = settings.fastCloudSearch ? .milliseconds(120) : .milliseconds(300)
    return EmojiSearchProvider.allCases.compactMap { provider in
      guard enabled.contains(provider), provider != .lexical else {
        return nil
      }
      let model: EmojiAsyncSearchModel
      switch provider {
      case .lexical:
        return nil
      case .miniLM, .multilingual:
        model = EmojiAsyncSearchModel(
          search: { [localSearch] query, locale in
            do {
              return try await localSearch.matches(
                for: EmojiSearchNormalization.localModelInput(query),
                localeIdentifier: locale, provider: provider)
            } catch {
              try Task.checkCancellation()
              if error is CancellationError { throw error }
              if let issue = error as? EmojiSearchIssue { throw issue }
              throw EmojiSearchIssue(.modelUnavailable)
            }
          }, debounce: .milliseconds(50), provider: provider,
          failureMessage: "Model unavailable.")
      case .chatGPT:
        let plan = settings.chatGPT
        let accountID = settings.chatGPTAccountID
        let slug = settings.chatGPTModel
        model = EmojiAsyncSearchModel(
          search: { query, locale in
            guard let accountID else { throw EmojiSearchIssue(.signIn) }
            return try await plan.matches(
              query: query, locale: locale, accountID: accountID, model: slug)
          }, debounce: cloudDelay, provider: provider)
      case .luna, .anthropic:
        model = apiKeyModel(
          settings: settings, provider: provider, prefilled: prefilled, debounce: cloudDelay)
      }
      if provider.isOnline {
        settings.bindOnlineSearch(provider) { [weak model] in model?.invalidate() }
      }
      return EmojiSearchProviderModel(provider: provider, model: model)
    }
  }

  private func apiKeyModel(
    settings: AppSettings, provider: EmojiSearchProvider, prefilled: Bool, debounce: Duration
  ) -> EmojiAsyncSearchModel {
    let readCredential = readKey
    let transport = self.transport
    let gate = provider == .luna ? openAIGate : anthropicGate
    let currentTime: @Sendable () -> Date = self.now
    return EmojiAsyncSearchModel(
      search: { query, locale in
        let savedKey = try await Self.apiKey(
          settings: settings, provider: provider, prefilled: prefilled, read: readCredential)
        let mapper: EmojiCatalogMapping
        do {
          mapper = try EmojiCatalogMapping.apple.get()
        } catch {
          throw EmojiSearchIssue(.modelUnavailable)
        }
        let api = EmojiAPIKeySearchProvider(
          api: provider == .luna ? .openAI : .anthropic, apiKey: savedKey, mapper: mapper,
          transport: { request in
            let admission = try await gate.waitToDispatch(credential: savedKey)
            try Task.checkCancellation()
            let result = try await transport(request)
            await gate.record(result.1, admission: admission)
            return result
          }, now: currentTime)
        return try await api.matches(for: query, localeIdentifier: locale)
      }, debounce: debounce, provider: provider)
  }

  private static func apiKey(
    settings: AppSettings, provider: EmojiSearchProvider, prefilled: Bool, read: ReadKey
  ) async throws -> String {
    let key: String?
    do {
      key = try await read(settings.searchCredentialService, provider)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      try Task.checkCancellation()
      settings.revokePrefill(for: provider)
      throw EmojiSearchIssue(.unreadableCredential)
    }
    try Task.checkCancellation()
    if prefilled || settings.sharesPrefill(with: provider) {
      let connection = key.flatMap { EmojiSearchConnection(apiKey: $0, provider: provider) }
      guard settings.verifyPrefill(for: provider, connection: connection) else {
        throw CancellationError()
      }
    }
    guard let key, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw EmojiSearchIssue(.missingCredential)
    }
    return key
  }
}

private actor SemanticProviderCache {
  private let resourceDirectory: URL?
  private var provider: EmojiMiniLMSearchProvider?
  private var multilingual: EmojiMultilingualSearchProvider?
  private let multilingualResourceDirectory: @Sendable () async throws -> URL

  init(
    resourceDirectory: URL?,
    multilingualResourceDirectory: @escaping @Sendable () async throws -> URL
  ) {
    self.resourceDirectory = resourceDirectory
    self.multilingualResourceDirectory = multilingualResourceDirectory
  }

  @discardableResult
  func clearQueries() async -> Bool {
    await provider?.clearQuery()
    await multilingual?.clearQuery()
    return provider != nil || multilingual != nil
  }

  func releaseIdleResources() {
    guard !Task.isCancelled else { return }
    provider = nil
    multilingual = nil
  }

  func releaseEnglishResources() async {
    let previous = provider
    provider = nil
    await previous?.releaseResources()
  }

  func releaseMultilingualResources() async {
    let previous = multilingual
    multilingual = nil
    await previous?.releaseResources()
  }

  func matches(
    for query: String, localeIdentifier: String, provider source: EmojiSearchProvider
  ) async throws -> [EmojiSearchMatch] {
    try Task.checkCancellation()
    guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
    if source == .multilingual {
      if multilingual == nil {
        let directory = try await multilingualResourceDirectory()
        try Task.checkCancellation()
        multilingual = try EmojiMultilingualSearchProvider(resourceDirectory: directory)
      }
      guard let multilingual else { throw ModelError.missingResources }
      return try await multilingual.matches(for: query, localeIdentifier: localeIdentifier)
    }
    if provider == nil {
      guard let resourceDirectory else { throw ModelError.missingResources }
      provider = try EmojiMiniLMSearchProvider(resourceDirectory: resourceDirectory)
    }
    guard let provider else { throw ModelError.missingResources }
    return try await provider.matches(for: query, localeIdentifier: localeIdentifier)
  }

  private enum ModelError: Error {
    case missingResources
  }
}
