import Emojis
import Foundation
import Observation

nonisolated struct EmojiSearchResult: Identifiable, Equatable, Sendable {
  let id: String
  let value: String
  let displayName: String

  nonisolated var selection: EmojiSelection {
    EmojiSelection(id: id, value: value)
  }

  nonisolated var accessibilityLabel: String {
    "\(displayName) \(value)"
  }
}

@Observable
final class EmojiSearchStore {
  @ObservationIgnored private var index: EmojiKeywordIndex?
  @ObservationIgnored private var cache:
    (query: String, spelling: String?, matches: EmojiKeywordIndex.Matches)?
  @ObservationIgnored private let loader: (@MainActor () throws -> EmojiKeywordIndex)?
  @ObservationIgnored private var preparation: Task<Void, Never>?
  private(set) var revision: UInt = 0
  private(set) var isPreparing = false
  private(set) var loadError: String?

  init(
    searchIndex: SearchIndex,
    displayNamesByID: [String: String] = [:],
    categoryAliasesByID: [String: [String]] = [:],
    curatedAliases: [String: [String]] = [:],
    supportedEmojiIDs: Set<String>? = nil,
    preferredLocaleIdentifier: String = Locale.current.identifier
  ) {
    loader = {
      EmojiKeywordIndex(
        searchIndex: searchIndex, displayNamesByID: displayNamesByID,
        categoryAliasesByID: categoryAliasesByID,
        curatedAliases: curatedAliases, supportedEmojiIDs: supportedEmojiIDs,
        preferredLocaleIdentifier: preferredLocaleIdentifier)
    }
    reload()
  }

  init(loadSearchIndex: @escaping @MainActor () throws -> SearchIndex) {
    loader = { EmojiKeywordIndex(searchIndex: try loadSearchIndex()) }
    reload()
  }

  /// The menu and shortcut can open before the immutable index has been published.
  init(preparingInBackground: Bool = false) {
    loader = nil
    if preparingInBackground { startPreparation(retry: false) } else { publish(Self.bundled) }
  }

  func reload() {
    if let loader { publish(Result { try loader() }) } else { startPreparation(retry: true) }
  }

  private func startPreparation(retry: Bool) {
    guard !isPreparing else { return }
    isPreparing = true
    loadError = nil
    preparation = Task { [weak self] in
      let result = await Self.prepare(retry: retry)
      guard !Task.isCancelled else { return }
      self?.publish(result)
      PickerPerformance.mark("IndexPublished")
    }
  }

  func waitUntilPrepared() async {
    await preparation?.value
  }

  private func publish(_ result: Result<EmojiKeywordIndex, Error>) {
    cache = nil
    switch result {
    case .success(let ready):
      index = ready
      loadError = nil
    case .failure(let error):
      index = nil
      loadError = error.localizedDescription
    }
    revision &+= 1
    isPreparing = false
    preparation = nil
  }

  func clearQuery() { cache = nil }

  static func literal(for query: String) -> EmojiSearchResult? {
    guard let value = EmojiSearchQuery.normalized(query),
      value.unicodeScalars.first?.properties.isEmoji == true, let first = value.first,
      value.dropFirst().allSatisfy({ $0 == first }),
      let match = try? EmojiCatalogMapping.apple.get().literal(for: String(first)),
      EmojiBrowserCatalog.supports(match.value)
    else { return nil }
    return match
  }

  func lookup(_ query: String) -> EmojiKeywordIndex.Matches {
    _ = revision
    guard EmojiSearchQuery.accepts(query) else { return .init() }
    if loader == nil, let literal = Self.literal(for: query) {
      return .init(all: [literal], strong: [literal], exact: [literal], literal: literal)
    }
    guard let index else { return .init() }
    let normalized = EmojiSearchNormalization.searchQuery(query)
    guard !normalized.isEmpty else { return .init() }
    let spelling: String?
    if !query.utf8.allSatisfy({ $0 < 128 }), normalized.utf8.allSatisfy({ $0 < 128 }) {
      let subject = EmojiSearchNormalization.localModelInput(query)
      spelling = subject.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    } else {
      spelling = nil
    }
    if let cache, cache.query == normalized, cache.spelling == spelling { return cache.matches }
    let matches = index.matches(normalized, spelling: spelling)
    cache = (normalized, spelling, matches)
    return matches
  }

  func results(for query: String, limit: Int = .max) -> [EmojiSearchResult] {
    guard limit > 0 else { return [] }
    let matches = lookup(query).all
    return limit >= matches.count ? matches : Array(matches.prefix(limit))
  }

  func result(id: String) -> EmojiSearchResult? {
    _ = revision
    return index?.result(id: id)
  }

  func strongResults(for query: String) -> [EmojiSearchResult] { lookup(query).strong }
  func exactResults(for query: String) -> [EmojiSearchResult] { lookup(query).exact }

  nonisolated private static let bundled = Result { try loadIndex() }

  @concurrent nonisolated private static func prepare(
    retry: Bool
  ) async -> Result<EmojiKeywordIndex, Error> {
    autoreleasepool { retry ? Result { try loadIndex() } : bundled }
  }

  nonisolated private static func loadIndex() throws -> EmojiKeywordIndex {
    let curatedAliases = (try? EmojiAliasLoader().load()) ?? [:]
    let displayEmojis = try EmojiCatalogMapping.appleEmojis().filter { $0.group != .component }
    let displayNamesByID = Dictionary(
      uniqueKeysWithValues: displayEmojis.map { emoji in
        (emoji.id.rawValue, emoji.localization.name)
      })
    let categoryAliasesByID = Dictionary(
      uniqueKeysWithValues: displayEmojis.map { emoji in
        (
          emoji.id.rawValue,
          [emoji.group.rawValue, emoji.subgroup.rawValue]
        )
      })
    let supportedEmojiIDs = Set(displayEmojis.map(\.id.rawValue))

    _ = EmojiCatalogMapping.apple
    let searchIndex: SearchIndex
    do {
      searchIndex = try Emojis.searchIndex(locales: .all)
    } catch {
      guard let locale = displayEmojis.first?.localization.localeIdentifier else { throw error }
      searchIndex = try Emojis.searchIndex(locales: .explicit([Locale(identifier: locale)]))
    }

    return EmojiKeywordIndex(
      searchIndex: searchIndex,
      displayNamesByID: displayNamesByID,
      categoryAliasesByID: categoryAliasesByID,
      curatedAliases: curatedAliases,
      supportedEmojiIDs: supportedEmojiIDs
    )
  }
}

nonisolated private final class EmojiAliasLoader {
  private let bundle: Bundle

  init(bundle: Bundle = Bundle(for: EmojiSearchBundleToken.self)) {
    self.bundle = bundle
  }

  private struct CuratedAliases: Decodable {
    let provenance: String
    let aliases: [String: [String]]
  }

  func load() throws -> [String: [String]] {
    guard let url = bundle.url(forResource: "emoji-search-aliases", withExtension: "json") else {
      throw CocoaError(.fileNoSuchFile)
    }
    let decoded = try JSONDecoder().decode(CuratedAliases.self, from: Data(contentsOf: url))
    guard !decoded.provenance.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    return decoded.aliases
  }
}

nonisolated private final class EmojiSearchBundleToken {}
