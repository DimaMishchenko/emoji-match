import Emojis
import Foundation

/// Immutable postings and alias scores. All construction, including locale folding, is
/// independent of the picker and may run on a worker thread.
nonisolated struct EmojiKeywordIndex: Sendable {
  struct Matches: Sendable {
    var all: [EmojiSearchResult] = []
    var strong: [EmojiSearchResult] = []
    var exact: [EmojiSearchResult] = []
    var literal: EmojiSearchResult?
  }

  private enum Field: Int {
    case name = 0
    case derivedShortcode = 1
    case keyword = 3
    case curatedAlias = 6
    case category = 7
    case legacyExtension = 8
    case value = -1
  }

  private struct Posting: Sendable {
    let row: Int
    let priority: Int
  }

  private struct Alias: Sendable {
    let text: String
    let posting: Posting
  }

  private struct FuzzyCandidate: Sendable {
    let bytes: [UInt8]
    let postings: [Posting]
  }

  /// Two bytes per row and short key. Preferred names in any locale have priority 0...2,
  /// shortcodes have 1 and literal values have -1. Keywords start at 3.
  private struct Score: Sendable {
    var tier: UInt8 = .max
    var priority: Int8 = .max

    var isDirect: Bool { tier == 0 && priority < Field.keyword.rawValue }
    var isStrong: Bool {
      priority < Field.category.rawValue && (tier <= 2 || tier == 4)
    }

    mutating func consider(_ tier: Int, _ priority: Int) {
      if tier < self.tier || (tier == self.tier && priority < self.priority) {
        self.tier = UInt8(tier)
        self.priority = Int8(priority)
      }
    }

    mutating func considerAlias(quality: Int, priority: Int) {
      consider(quality + (priority >= Field.category.rawValue ? 5 : 0), priority)
    }
  }

  private struct Coverage {
    var exactCount = 0
    var best = Int.max
    var worst = Int.min
    var correctedCount = 0
    var correctedWorst = Int.min

    mutating func match(_ priority: Int, correction: Int?) {
      exactCount += 1
      best = min(best, priority)
      worst = max(worst, priority)
      correct(min(priority, correction ?? .max))
    }

    mutating func correct(_ priority: Int) {
      correctedCount += 1
      correctedWorst = max(correctedWorst, priority)
    }

    func apply(to score: inout Score, tokenCount: Int) {
      if exactCount > 0 {
        if exactCount == tokenCount {
          score.consider(worst >= Field.category.rawValue ? 7 : 2, worst)
        } else {
          score.consider(9, best)
        }
      }
      if tokenCount > 0, tokenCount <= 4, correctedCount == tokenCount {
        score.consider(correctedWorst >= Field.category.rawValue ? 8 : 4, correctedWorst)
      }
    }
  }

  private var results: [EmojiSearchResult] = []
  private var byID: [String: Int] = [:]
  private var tokens: [String: [Posting]] = [:]
  private var authored: [String: Set<Int>] = [:]
  private var fuzzyByLength: [Int: [FuzzyCandidate]] = [:]
  // Scan contiguous fingerprints without loading any Strings for rejected aliases.
  private var masks: [UInt64] = []
  private var aliases: [Alias] = []
  private static let alphabet = 26
  private static let shortKeyCount = alphabet + alphabet * alphabet
  private var shortScores: [[Score]]

  init(
    searchIndex: SearchIndex, displayNamesByID: [String: String] = [:],
    categoryAliasesByID: [String: [String]] = [:], keywordExtensions: [String: [String]] = [:],
    curatedAliases: [String: [String]] = [:], supportedEmojiIDs: Set<String>? = nil,
    preferredLocaleIdentifier: String = Locale.current.identifier
  ) {
    let language =
      preferredLocaleIdentifier.replacingOccurrences(of: "_", with: "-")
      .split(separator: "-").first?
      .lowercased() ?? "en"
    let count = searchIndex.entries.count
    shortScores = (0..<Self.shortKeyCount)
      .map { _ in
        var values: [Score] = []
        values.reserveCapacity(count)
        return values
      }
    results.reserveCapacity(count)
    var normalizations: [String: String] = [:]
    var fuzzyPostings: [String: [Posting]] = [:]
    var locales: [String: Int] = [:]
    for entry in searchIndex.entries {
      let id = entry.id.rawValue
      if let supportedEmojiIDs, !supportedEmojiIDs.contains(id) { continue }
      let row = results.count
      let name = displayNamesByID[id] ?? entry.localizations.first?.name ?? entry.value
      results.append(EmojiSearchResult(id: id, value: entry.value, displayName: name))
      if byID[id] == nil { byID[id] = row }
      var priorities: [String: Int] = [:]
      var fuzzy: [String: Int] = [:]
      func normalized(_ raw: String) -> String {
        if let text = normalizations[raw] { return text }
        let text = EmojiSearchNormalization.normalize(raw)
        normalizations[raw] = text
        return text
      }
      func add(_ raw: String, _ field: Field, locale: Int = 0, correctable: Bool = false) {
        let text = normalized(raw)
        guard !text.isEmpty else { return }
        let priority = field.rawValue + locale
        if priority < priorities[text, default: .max] { priorities[text] = priority }
        if correctable {
          for token in EmojiSearchNormalization.tokens(inNormalized: text)
          where Self.allowsTypo(token) {
            if priority < fuzzy[token, default: .max] { fuzzy[token] = priority }
          }
        }
      }
      for localization in entry.localizations {
        let code = localization.localeIdentifier
        let locale: Int
        if let cached = locales[code] {
          locale = cached
        } else {
          let key = code.split(separator: "-").first?.lowercased()
          locale = key == language ? 0 : (key == "en" ? 1 : 2)
          locales[code] = locale
        }
        add(localization.name, .name, locale: locale, correctable: locale < 2)
        for keyword in localization.searchTokens {
          add(keyword, .keyword, locale: locale, correctable: locale < 2)
        }
        if code == "en" {
          let words = EmojiSearchNormalization.tokens(inNormalized: normalized(localization.name))
          add(words.joined(separator: "_"), .derivedShortcode)
        }
      }
      for term in curatedAliases[id] ?? [] {
        add(term, .curatedAlias)
        authored[normalized(term), default: []].insert(row)
      }
      for term in categoryAliasesByID[id] ?? [] { add(term, .category) }
      for term in keywordExtensions[id] ?? [] { add(term, .legacyExtension) }
      add(entry.value, .value)

      var tokenPriorities: [String: Int] = [:]
      var short = [Score](repeating: Score(), count: Self.shortKeyCount)
      for (text, priority) in priorities {
        let posting = Posting(row: row, priority: priority)
        aliases.append(Alias(text: text, posting: posting))
        masks.append(Self.mask(text))
        Self.collectShortScores(text, priority: priority, into: &short)
        for token in EmojiSearchNormalization.tokens(inNormalized: text)
        where priority < tokenPriorities[token, default: .max] {
          tokenPriorities[token] = priority
        }
      }
      for key in short.indices { shortScores[key].append(short[key]) }
      for (token, priority) in tokenPriorities {
        tokens[token, default: []].append(Posting(row: row, priority: priority))
      }
      for (token, priority) in fuzzy {
        fuzzyPostings[token, default: []].append(Posting(row: row, priority: priority))
      }
    }
    for (token, postings) in fuzzyPostings {
      let bytes = Array(token.utf8)
      fuzzyByLength[bytes.count, default: []]
        .append(FuzzyCandidate(bytes: bytes, postings: postings))
    }
  }

  func result(id: String) -> EmojiSearchResult? {
    guard let row = byID[id] else { return nil }
    return results[row]
  }

  func matches(_ query: String) -> Matches {
    guard !query.isEmpty else { return Matches() }
    let words = EmojiSearchNormalization.tokens(inNormalized: query)
    var scores = aliasScores(query)
    var coverage = [Coverage](repeating: Coverage(), count: results.count)
    for word in words {
      var corrected = words.count <= 4 ? corrections(word) : [:]
      for post in tokens[word] ?? [] {
        coverage[post.row].match(post.priority, correction: corrected.removeValue(forKey: post.row))
      }
      for (row, priority) in corrected { coverage[row].correct(priority) }
    }
    var rows: [Int] = []
    for row in results.indices {
      coverage[row].apply(to: &scores[row], tokenCount: words.count)
      if scores[row].tier != .max { rows.append(row) }
    }
    let preferred = authored[query]
    rows.sort { left, right in
      let a = scores[left], b = scores[right]
      if a.tier != b.tier { return a.tier < b.tier }
      if coverage[left].exactCount != coverage[right].exactCount {
        return coverage[left].exactCount > coverage[right].exactCount
      }
      // Whole product synonyms resolve keyword and cross-language ambiguity after
      // literals, preferred-language/English names and derived shortcodes.
      if let preferred, a.tier == 0, a.priority >= 2, b.priority >= 2 {
        let l = preferred.contains(left), r = preferred.contains(right)
        if l != r { return l }
      }
      if a.priority != b.priority { return a.priority < b.priority }
      return left < right
    }
    var matches = Matches()
    matches.all.reserveCapacity(rows.count)
    for row in rows {
      let result = results[row]
      matches.all.append(result)
      if scores[row].isStrong { matches.strong.append(result) }
      if scores[row].isDirect { matches.exact.append(result) }
    }
    return matches
  }

  private func corrections(_ word: String) -> [Int: Int] {
    guard Self.allowsTypo(word) else { return [:] }
    let bytes = Array(word.utf8)
    var result: [Int: Int] = [:]
    for length in (bytes.count - 1)...(bytes.count + 1) {
      for candidate in fuzzyByLength[length] ?? [] where Self.oneEditApart(bytes, candidate.bytes) {
        for p in candidate.postings where p.priority < result[p.row, default: .max] {
          result[p.row] = p.priority
        }
      }
    }
    return result
  }
  // A missing bit rules out a substring. Collisions only cost an extra string check.
  // Decomposition keeps canonically equivalent spellings on the same path.
  private static func mask(_ text: String) -> UInt64 {
    let source =
      text.utf8.allSatisfy { $0 < 128 } ? text : text.decomposedStringWithCanonicalMapping
    var mask: UInt64 = 0
    var previous: UInt64?
    for byte in source.utf8 {
      let b = UInt64(byte)
      mask |= 1 &<< b
      if let previous { mask |= 1 &<< ((previous &* 29) ^ (b &* 13) ^ (b >> 3)) }
      previous = b
    }
    return mask
  }

  private func aliasScores(_ query: String) -> [Score] {
    if let key = Self.shortKey(query) { return shortScores[key] }
    let required = Self.mask(query)
    var scores = [Score](repeating: Score(), count: results.count)
    for i in masks.indices where masks[i] & required == required {
      let alias = aliases[i]
      guard let quality = Self.quality(alias.text, query) else { continue }
      scores[alias.posting.row].considerAlias(quality: quality, priority: alias.posting.priority)
    }
    return scores
  }

  private static func quality(_ text: String, _ query: String) -> Int? {
    if text == query { return 0 }
    if text.hasPrefix(query) { return 1 }
    return text.contains(query) ? 3 : nil
  }

  private static func letter(_ byte: UInt8) -> Int? {
    (97...122).contains(byte) ? Int(byte) - 97 : nil
  }
  private static func pair(_ first: Int, _ second: Int) -> Int {
    alphabet + first * alphabet + second
  }
  private static func shortKey(_ query: String) -> Int? {
    let bytes = query.utf8
    guard bytes.count <= 2, let firstByte = bytes.first, let a = letter(firstByte) else {
      return nil
    }
    if bytes.count == 1 { return a }
    guard let lastByte = bytes.last, let b = letter(lastByte) else { return nil }
    return pair(a, b)
  }

  private static func collectShortScores(_ text: String, priority: Int, into scores: inout [Score])
  {
    let bytes = Array(text.utf8)
    let ascii = bytes.allSatisfy { $0 < 128 }
    func consider(_ key: Int, at i: Int, length: Int) {
      let quality: Int
      if ascii {
        quality = i == 0 ? (bytes.count == length ? 0 : 1) : 3
      } else {
        // A byte adjacent to a combining scalar can be part of a larger character.
        let fragment = String(decoding: bytes[i..<(i + length)], as: UTF8.self)
        guard let match = Self.quality(text, fragment) else { return }
        quality = match
      }
      scores[key].considerAlias(quality: quality, priority: priority)
    }
    for i in bytes.indices {
      guard let a = letter(bytes[i]) else { continue }
      consider(a, at: i, length: 1)
      if i + 1 < bytes.count, let b = letter(bytes[i + 1]) {
        consider(pair(a, b), at: i, length: 2)
      }
    }
  }

  static func allowsTypo(_ token: String) -> Bool {
    (4...32).contains(token.utf8.count) && token.utf8.allSatisfy { (97...122).contains($0) }
  }

  static func oneEditApart(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
    guard abs(lhs.count - rhs.count) <= 1 else { return false }
    var index = 0
    while index < min(lhs.count, rhs.count), lhs[index] == rhs[index] { index += 1 }
    if index == min(lhs.count, rhs.count) { return true }
    if lhs.count == rhs.count {
      if lhs.dropFirst(index + 1).elementsEqual(rhs.dropFirst(index + 1)) { return true }
      return index + 1 < lhs.count && lhs[index] == rhs[index + 1]
        && lhs[index + 1] == rhs[index]
        && lhs.dropFirst(index + 2).elementsEqual(rhs.dropFirst(index + 2))
    }
    if lhs.count > rhs.count {
      return lhs.dropFirst(index + 1).elementsEqual(rhs.dropFirst(index))
    }
    return lhs.dropFirst(index).elementsEqual(rhs.dropFirst(index + 1))
  }

}

nonisolated enum EmojiSearchNormalization {
  private static let framingPrefixes = [
    "emoji for an ",
    "emoji for a ",
    "emoji for the ",
    "emoji for "
  ]
  private static let separatorScalars = CharacterSet.whitespacesAndNewlines
    .union(.punctuationCharacters)
    .union(.controlCharacters)

  static func normalize(_ value: String) -> String {
    // Most catalog tokens need neither ICU folding nor whitespace normalization.
    if value.utf8.allSatisfy({ (33...126).contains($0) }) {
      return value.lowercased()
    }
    let folded = value.folding(
      options: [
        .caseInsensitive,
        .diacriticInsensitive,
        .widthInsensitive
      ],
      locale: Locale(identifier: "en_US_POSIX")
    )

    let trimmed = folded.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.contains)
    else { return trimmed }
    return trimmed.replacingOccurrences(
      of: #"\s+"#,
      with: " ",
      options: .regularExpression
    )
  }

  static func searchQuery(_ value: String) -> String {
    let normalized = normalize(value)
    if normalized.hasPrefix(":"), normalized.hasSuffix(":"), normalized.count > 2 {
      return String(normalized.dropFirst().dropLast())
    }

    for prefix in framingPrefixes where normalized.hasPrefix(prefix) {
      let subject = normalized.dropFirst(prefix.count)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let pairs: [Character: Character] = ["\"": "\"", "“": "”", "'": "'", "‘": "’", "«": "»"]
      if let first = subject.first, let closing = pairs[first],
        let end = subject.dropFirst().firstIndex(of: closing)
      {
        let quoted = subject.dropFirst()[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        if !quoted.isEmpty { return quoted }
      }
      return subject
    }

    if let suffix = [" vibe", " vibes", " aesthetic", " mood"].first(where: normalized.hasSuffix) {
      let subject = normalized.dropLast(suffix.count)
      if let style = ["soft ", "cozy ", "cosy "].first(where: subject.hasPrefix),
        subject.count > style.count
      {
        return String(subject.dropFirst(style.count))
      }
      return String(subject)
    }
    return normalized
  }

  static func tokens(inNormalized normalized: String) -> [String] {
    guard !normalized.isEmpty else {
      return []
    }

    var tokens: [String] = []
    var current = String()

    for scalar in normalized.unicodeScalars {
      if separatorScalars.contains(scalar) {
        if !current.isEmpty {
          tokens.append(current)
          current.removeAll(keepingCapacity: true)
        }
      } else {
        current.unicodeScalars.append(scalar)
      }
    }

    if !current.isEmpty {
      tokens.append(current)
    }

    return tokens
  }
}
