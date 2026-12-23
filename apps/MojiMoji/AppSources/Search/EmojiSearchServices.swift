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

  func validate(
    _ key: String, for provider: EmojiSearchProvider, modelID: String?
  ) async throws -> EmojiSearchCredentialModel.KeyCheck {
    do {
      try await EmojiAPIKeySearchProvider.validate(
        key: key, for: provider, modelID: modelID, transport: transport)
      return .verified
    } catch {
      let issue = EmojiSearchIssue.from(error)
      guard modelID == nil,
        issue.kind == .modelUnavailable || issue.kind == .insufficientPermission,
        let api = EmojiAPIKeySearchProvider.API(provider: provider),
        let choices = try? await api.models(key: key, transport: transport)
      else { throw error }
      let alternatives = choices.filter { $0.id != api.defaultModel.id }
      guard !alternatives.isEmpty else { throw error }
      return .chooseModel(alternatives)
    }
  }

  func availableModels(
    for connection: EmojiSearchConnection, service: String
  ) async throws -> [CloudSearchModel] {
    guard let key = try await readKey(service, connection.provider),
      EmojiSearchConnection(apiKey: key, provider: connection.provider) == connection
    else { throw EmojiSearchIssue(.unreadableCredential) }
    guard let api = EmojiAPIKeySearchProvider.API(provider: connection.provider) else {
      throw EmojiSearchIssue(.rejectedCredential)
    }
    return try await api.models(key: key, transport: transport)
  }

  func apiGate(for provider: EmojiSearchProvider) -> EmojiOnlineDispatchGate {
    precondition(provider.usesAPIKey)
    return provider == .openAI ? openAIGate : anthropicGate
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
          }, debounce: .milliseconds(50), provider: provider)
      case .chatGPT:
        let plan = settings.chatGPT
        guard let accountID = settings.chatGPTAccountID else { return nil }
        let slug = settings.chatGPTModel
        let speed = settings.chatGPTSpeed
        model = EmojiAsyncSearchModel(
          search: { query, locale in
            try await plan.matches(
              query: query, locale: locale, accountID: accountID, model: slug, speed: speed)
          }, provider: provider)
      case .openAI, .anthropic:
        model = apiKeyModel(settings: settings, provider: provider, prefilled: prefilled)
      }
      if provider.isOnline {
        settings.bindOnlineSearch(provider) { [weak model] in model?.invalidate() }
      }
      return EmojiSearchProviderModel(provider: provider, model: model)
    }
  }

  private func apiKeyModel(
    settings: AppSettings, provider: EmojiSearchProvider, prefilled: Bool
  ) -> EmojiAsyncSearchModel {
    let readCredential = readKey
    let transport: EmojiOnlineHTTP.Transport = self.transport
    let gate = apiGate(for: provider)
    let currentTime: @Sendable () -> Date = self.now
    return EmojiAsyncSearchModel(
      search: { query, locale in
        let (savedKey, selection, speed) = try await Self.apiKey(
          settings: settings, provider: provider, prefilled: prefilled, read: readCredential)
        let mapper: EmojiCatalogMapping
        do {
          mapper = try EmojiCatalogMapping.apple.get()
        } catch {
          throw EmojiSearchIssue(.modelUnavailable)
        }
        let api = EmojiAPIKeySearchProvider(
          api: provider == .openAI ? .openAI : .anthropic, apiKey: savedKey, mapper: mapper,
          model: selection, speed: speed, transport: transport, gate: gate, now: currentTime)
        return try await api.matches(for: query, localeIdentifier: locale)
      }, provider: provider)
  }

  private static func apiKey(
    settings: AppSettings, provider: EmojiSearchProvider, prefilled: Bool, read: ReadKey
  ) async throws -> (key: String, model: CloudSearchModel, speed: SearchResponseSpeed) {
    let key: String?
    do {
      key = try await read(settings.searchCredentialService, provider)
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      try Task.checkCancellation()
      throw EmojiSearchIssue(.unreadableCredential)
    }
    try Task.checkCancellation()
    guard let key, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      settings.disable(provider, userInitiated: false)
      throw CancellationError()
    }
    let connection = EmojiSearchConnection(apiKey: key, provider: provider)
    let requiresIdentity = prefilled || settings.sharesPrefill(with: provider)
    let verified = settings.verifyPrefill(for: provider, connection: connection)
    guard !requiresIdentity || verified else { throw CancellationError() }
    guard let connection else { throw EmojiSearchIssue(.rejectedCredential) }
    guard let model = settings.apiModel(for: connection) else {
      throw EmojiSearchIssue(.modelUnavailable)
    }
    return (key, model, settings.apiSpeed(for: connection))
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
