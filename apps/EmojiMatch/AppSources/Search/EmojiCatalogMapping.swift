import Emojis
import Foundation

nonisolated struct EmojiCatalogMapping: Sendable {
  static let maximumOnlineMatches = 12

  private struct Entry: Equatable, Sendable {
    let family: EmojiSelection
    let literal: EmojiSearchResult
  }

  /// Load and verify the localized catalog once for browsing, keywords and literal
  /// matches. A transient read failure must not make a subsequent retry fail forever.
  private static let firstLoad = Result { try Emojis.fetch(filter: .apple) }
  static func appleEmojis() throws -> [Emoji] {
    if case .success(let emojis) = firstLoad { return emojis }
    return try Emojis.fetch(filter: .apple)
  }

  /// The app's local picker and the online response parser share the same family identities.
  private static let mapping = firstLoad.map(EmojiCatalogMapping.init)
  static var apple: Result<EmojiCatalogMapping, Error> {
    if case .success = mapping { return mapping }
    return Result { try EmojiCatalogMapping(emojis: appleEmojis()) }
  }

  private let exact: [String: Entry]
  private let aliases: [String: Entry]

  init(emojis: [Emoji]) {
    var exact: [String: Entry] = [:]
    var aliases: [String: Entry] = [:]
    var ambiguous = Set<String>()
    for emoji in emojis where emoji.group != .component {
      let family = EmojiSelection(id: emoji.id.rawValue, value: emoji.value)
      func add(_ id: String, _ sequence: String) {
        guard sequence.count == 1, !Self.isComponent(sequence) else { return }
        let entry = Entry(
          family: family,
          literal: EmojiSearchResult(
            id: id, value: sequence, displayName: emoji.localization.name))
        exact[sequence] = entry
        for form in Self.presentationForms(sequence) where form != sequence {
          if let other = aliases[form], other != entry { ambiguous.insert(form) }
          aliases[form] = entry
        }
      }
      add(family.id, family.value)
      for variant in emoji.skinToneVariants { add(variant.id.rawValue, variant.value) }
    }
    self.exact = exact
    self.aliases = aliases.filter { !ambiguous.contains($0.key) }
  }

  func match(for sequence: String) -> EmojiSearchMatch? {
    guard let family = (exact[sequence] ?? aliases[sequence])?.family else { return nil }
    return EmojiSearchMatch(id: family.id, value: family.value, score: 1, sourceURLs: [])
  }

  /// Be forgiving of an extra presentation selector on pasted single pictographs such
  /// as ☕️. The provider parser still requires a catalog sequence or its defined forms.
  func literal(for sequence: String) -> EmojiSearchResult? {
    guard sequence.count == 1 else { return nil }
    if let entry = exact[sequence] ?? aliases[sequence] { return entry.literal }
    let scalars = sequence.unicodeScalars
    guard scalars.count == 2, let first = scalars.first, first.properties.isEmoji,
      scalars.last == "\u{FE0E}" || scalars.last == "\u{FE0F}"
    else { return nil }
    return exact[String(first)]?.literal
  }

  func matches(
    for sequences: [String], limit: Int = EmojiCatalogMapping.maximumOnlineMatches
  ) -> [EmojiSearchMatch] {
    guard limit > 0 else { return [] }
    var seen: Set<String> = []
    var result: [EmojiSearchMatch] = []
    for (index, sequence) in sequences.enumerated() {
      guard let match = match(for: sequence), seen.insert(match.id).inserted else { continue }
      result.append(
        EmojiSearchMatch(
          id: match.id, value: match.value, score: 1 / Double(index + 1), sourceURLs: []))
      if result.count == limit { break }
    }
    return result
  }

  private static func isComponent(_ value: String) -> Bool {
    value.unicodeScalars.allSatisfy {
      (0x1F3FB...0x1F3FF).contains($0.value) || (0x1F9B0...0x1F9B3).contains($0.value)
        || $0.value == 0xFE0E || $0.value == 0xFE0F
    }
  }

  private static func presentationForms(_ value: String) -> [String] {
    var forms = [""]
    for scalar in value.unicodeScalars {
      if scalar.value == 0xFE0F {
        forms = forms.flatMap { [$0, $0 + "\u{FE0E}", $0 + "\u{FE0F}"] }
      } else {
        forms = forms.map { $0 + String(scalar) }
      }
    }
    return forms
  }
}
