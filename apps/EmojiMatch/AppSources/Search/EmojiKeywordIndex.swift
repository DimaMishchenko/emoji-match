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
    var leadingIDs: [String] = []
  }

  private enum Field: Int {
    case name = 0
    case derivedShortcode = 1
    case keyword = 3
    case curatedAlias = 6
    case category = 7
    case value = -1
  }

  private struct Posting: Sendable {
    let row: Int
    let priority: Int
  }

  private struct WordPosting: Sendable {
    let row: Int
    let priority: Int
    let secondaryLocale: String?
    let isUnaccentedName: Bool

    var isPreferred: Bool {
      secondaryLocale == nil && priority < Field.curatedAlias.rawValue
    }

    func precedes(_ previous: Self?) -> Bool {
      guard let previous else { return true }
      if isPreferred != previous.isPreferred { return isPreferred }
      if priority != previous.priority { return priority < previous.priority }
      return isUnaccentedName && !previous.isUnaccentedName
    }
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

    var isPreferredPrefix: Bool { tier == 1 && priority <= 1 }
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
    var meaningfulCount = 0
    var hasCompleteName = false
    var correctedCount = 0
    var correctedWorst = Int.min

    mutating func match(_ post: WordPosting, correction: Int?, meaningful: Bool) {
      let priority = post.priority
      exactCount += 1
      if meaningful {
        meaningfulCount += 1
        if post.isUnaccentedName { hasCompleteName = true }
      }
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
        } else if meaningfulCount > 0 {
          score.consider(9, best)
        }
      }
      if tokenCount > 0, tokenCount <= 4, correctedCount == tokenCount {
        score.consider(correctedWorst >= Field.category.rawValue ? 8 : 4, correctedWorst)
      }
    }
  }

  // Apostrophes are token separators. A trailing “t” covers English contractions.
  private static let negations: Set<String> = ["no", "not", "never", "without", "t"]
  private static let framingWords: Set<String> = [
    "a", "an", "the", "of", "in", "on", "and", "for", "to", "my", "your", "this",
    "it", "is", "am", "i", "me", "we", "you", "us", "let", "s", "please", "m", "re", "ll", "d"
  ]
  private var results: [EmojiSearchResult] = []
  private var byID: [String: Int] = [:]
  private var tokens: [String: [WordPosting]] = [:]
  private var aliasRanges: [Range<Int>] = []
  private var authored: [String: Set<Int>] = [:]
  private var originalSpellings: [[String]] = []
  private var fuzzyByLength: [Int: [FuzzyCandidate]] = [:]
  // Scan contiguous fingerprints without loading any Strings for rejected aliases.
  private var masks: [EmojiTextFingerprint] = []
  private var aliases: [Alias] = []
  private static let alphabet = 26
  private static let shortKeyCount = alphabet + alphabet * alphabet
  private var shortScores: [[Score]]

  init(
    searchIndex: SearchIndex, displayNamesByID: [String: String] = [:],
    categoryAliasesByID: [String: [String]] = [:],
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
    let localeCount = searchIndex.availableLocaleIdentifiers.count
    // Each locale typically contributes five unique names or keywords per family.
    // Avoid repeatedly moving the largest buffers during the cold build.
    let estimate = count * min(localeCount, 32) * 5
    aliases.reserveCapacity(estimate)
    masks.reserveCapacity(estimate)
    tokens.reserveCapacity(estimate / 2)
    var normalizations = [String: String](minimumCapacity: estimate / 2)
    var fuzzyPostings: [String: [Posting]] = [:]
    var locales: [String: Int] = [:]
    for entry in searchIndex.entries {
      let id = entry.id.rawValue
      if let supportedEmojiIDs, !supportedEmojiIDs.contains(id) { continue }
      let row = results.count
      let name = displayNamesByID[id] ?? entry.localizations.first?.name ?? entry.value
      results.append(EmojiSearchResult(id: id, value: entry.value, displayName: name))
      if byID[id] == nil { byID[id] = row }
      var priorities = [String: Int](minimumCapacity: entry.localizations.count * 5)
      var distinctSpellings: [String] = []
      var rowTokens = [String: WordPosting](minimumCapacity: entry.localizations.count * 5)
      var fuzzy: [String: Int] = [:]
      func normalized(_ raw: String) -> String {
        if let text = normalizations[raw] { return text }
        let text = EmojiSearchNormalization.normalize(raw)
        normalizations[raw] = text
        return text
      }
      func add(_ raw: String, _ field: Field, locale: Int = 0, secondaryLocale: String? = nil) {
        let text = normalized(raw)
        guard !text.isEmpty else { return }
        // A small bounded list per row suffices for ties such as German “Käse”
        // versus Turkish “kase”. Compare only when folding lost that distinction.
        if (field == .name || field == .keyword || field == .curatedAlias),
          !raw.utf8.allSatisfy({ $0 < 128 }),
          text.utf8.allSatisfy({ $0 < 128 })
        {
          distinctSpellings.append(raw.lowercased())
        }
        let priority = field.rawValue + locale
        if priority < priorities[text, default: .max] { priorities[text] = priority }
        for token in EmojiSearchNormalization.tokens(inNormalized: text) {
          let posting = WordPosting(
            row: row, priority: priority, secondaryLocale: secondaryLocale,
            isUnaccentedName: field == .name && text == token && raw.lowercased() == text)
          if posting.precedes(rowTokens[token]) { rowTokens[token] = posting }
          if locale < 2, field == .name || field == .keyword, Self.allowsTypo(token),
            priority < fuzzy[token, default: .max]
          {
            fuzzy[token] = priority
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
        let secondaryLocale = locale == 2 ? code : nil
        add(localization.name, .name, locale: locale, secondaryLocale: secondaryLocale)
        for keyword in localization.searchTokens where keyword != localization.name {
          add(keyword, .keyword, locale: locale, secondaryLocale: secondaryLocale)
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
      add(entry.value, .value)
      originalSpellings.append(distinctSpellings)

      let start = aliases.count
      var short = [Score](repeating: Score(), count: Self.shortKeyCount)
      for (text, priority) in priorities {
        let posting = Posting(row: row, priority: priority)
        aliases.append(Alias(text: text, posting: posting))
        masks.append(EmojiTextFingerprint(text))
        Self.collectShortScores(text, priority: priority, into: &short)
      }
      aliasRanges.append(start..<aliases.count)
      for key in short.indices { shortScores[key].append(short[key]) }
      for (token, posting) in rowTokens {
        tokens[token, default: []].append(posting)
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

  func matches(_ query: String, spelling: String? = nil) -> Matches {
    guard !query.isEmpty else { return Matches() }
    let words = EmojiSearchNormalization.tokens(inNormalized: query)
    let whole = wholeWord(query, spelling: spelling)
    var scores = aliasScores(query, candidates: whole)
    var coverage = [Coverage](repeating: Coverage(), count: results.count)
    var preferredCorrections = Set<Int>()
    for word in words {
      let meaningful =
        words.count == 1 || (!Self.framingWords.contains(word) && !Self.negations.contains(word))
      var corrected =
        whole == nil && words.count <= 4
        ? corrections(word, preferred: &preferredCorrections) : [:]
      let posts = tokens[word] ?? []
      let hasPreferredWord = words.count > 1 && posts.contains(where: \.isPreferred)
      for post in posts where !hasPreferredWord || post.secondaryLocale == nil {
        coverage[post.row]
          .match(
            post, correction: corrected.removeValue(forKey: post.row),
            meaningful: meaningful)
      }
      for (row, priority) in corrected { coverage[row].correct(priority) }
    }
    // Keep multiword product phrases in conversational requests, below complete
    // names and corrections. Check whole words only, and let models handle negation.
    if (3...12).contains(words.count), !words.contains(where: Self.negations.contains) {
      for start in 0..<(words.count - 1) {
        for end in (start + 2)...min(words.count, start + 4) {
          let phrase = words[start..<end].joined(separator: " ")
          guard let hits = authored[phrase] else { continue }
          for row in hits { scores[row].consider(4, Field.curatedAlias.rawValue) }
        }
      }
    }
    var rows: [Int] = []
    for row in results.indices {
      coverage[row].apply(to: &scores[row], tokenCount: words.count)
      if scores[row].tier != .max { rows.append(row) }
    }
    // A long correction to a preferred or English name is stronger than an incidental
    // keyword prefix in a third language. Preserve that locale's exact and full-token hits.
    if words.count == 1, query.utf8.count >= 5,
      rows.contains(where: { scores[$0].tier == 4 && scores[$0].priority <= 1 })
    {
      for row in rows
      where scores[row].tier == 1 && scores[row].priority == Field.keyword.rawValue + 2
        && coverage[row].exactCount == 0
      {
        scores[row].tier = 4
      }
    }
    var preferred = authored[query]
    if let whole {
      rows = wholeWordRows(whole, query: query, spelling: spelling, scores: scores)
    } else if preferred != nil && words.first != query {
      rows.removeAll { scores[$0].tier != 0 }
    } else if words.count > 1 {
      let complete = rows.filter { coverage[$0].exactCount == words.count || scores[$0].tier <= 1 }
      if complete.contains(where: { scores[$0].isStrong }) {
        rows = complete
      } else if rows.contains(where: { scores[$0].isStrong }) {
        rows.removeAll { scores[$0].tier == 9 }
      }
    } else if Self.isASCIIWord(query), rows.contains(where: { scores[$0].isPreferredPrefix }) {
      let short = Self.isShortPrefix(query)
      preferred = Set(authored.filter { $0.key.hasPrefix(query) }.flatMap(\.value))
      rows.removeAll { row in
        let score = scores[row]
        if !short && (score.tier == 0 || score.tier == 4 || coverage[row].exactCount > 0) {
          return false
        }
        return !score.isPreferredPrefix && preferred?.contains(row) != true
          && !(score.tier == 3 && score.priority <= 1)
      }
    }
    rows.sort { left, right in
      let a = scores[left], b = scores[right]
      if a.tier != b.tier { return a.tier < b.tier }
      if a.tier == 9, coverage[left].meaningfulCount != coverage[right].meaningfulCount {
        return coverage[left].meaningfulCount > coverage[right].meaningfulCount
      }
      if a.tier == 9, coverage[left].hasCompleteName != coverage[right].hasCompleteName {
        return coverage[left].hasCompleteName
      }
      if coverage[left].exactCount != coverage[right].exactCount {
        return coverage[left].exactCount > coverage[right].exactCount
      }

      if a.tier == 0, let spelling {
        let l = originalSpellings[left].contains(spelling)
        let r = originalSpellings[right].contains(spelling)
        if l != r { return l }
      }
      if a.tier == 4 {
        let l = preferredCorrections.contains(left), r = preferredCorrections.contains(right)
        if l != r { return l }
      }
      if let preferred, a.tier == 1 || (a.tier == 0 && a.priority >= 2 && b.priority >= 2) {
        let l = preferred.contains(left), r = preferred.contains(right)
        if l != r { return l }
      }
      if a.priority != b.priority { return a.priority < b.priority }
      if a.tier == 0, coverage[left].best != coverage[right].best {
        return coverage[left].best < coverage[right].best
      }
      return left < right
    }
    var matches = Matches()
    matches.all.reserveCapacity(rows.count)
    for row in rows {
      let result = results[row]
      matches.all.append(result)
      let score = scores[row]
      if score.isStrong { matches.strong.append(result) }
      if score.isDirect { matches.exact.append(result) }
      if score.isDirect || (score.tier == 0 && matches.leadingIDs.count < 3)
        || (matches.leadingIDs.isEmpty && score.isStrong)
      {
        matches.leadingIDs.append(result.id)
      }
    }
    return matches
  }

  private static func isShortPrefix(_ query: String) -> Bool {
    query.utf8.count <= 3 && isASCIIWord(query)
  }

  private static func isASCIIWord(_ query: String) -> Bool {
    query.utf8.allSatisfy { (97...122).contains($0) }
  }

  private func wholeWord(_ query: String, spelling: String?) -> [WordPosting]? {
    guard let posts = tokens[query],
      posts.contains(where: { $0.priority < Field.category.rawValue })
    else { return nil }
    if Self.isShortPrefix(query), spelling == nil, authored[query] == nil,
      !posts.contains(where: { $0.isPreferred || $0.isUnaccentedName })
    {
      return nil
    }
    return posts
  }

  private func wholeWordRows(
    _ posts: [WordPosting], query: String, spelling: String?, scores: [Score]
  ) -> [Int] {
    if query.unicodeScalars.contains(where: { $0.properties.isIdeographic }) {
      return posts.map(\.row)
    }
    let hasPreferred = posts.contains(where: \.isPreferred)
    let namedLocales = Set(posts.compactMap { scores[$0.row].isDirect ? $0.secondaryLocale : nil })
    let preferred = authored[query]
    if !hasPreferred && namedLocales.isEmpty {
      let exact = posts.filter { scores[$0.row].tier == 0 }
      return (exact.isEmpty ? posts : exact).map(\.row)
    }
    return posts.compactMap { post in
      let row = post.row
      if preferred?.contains(row) == true || post.isPreferred || post.isUnaccentedName {
        return row
      }
      if let spelling, originalSpellings[row].contains(spelling) { return row }
      if post.priority == Field.curatedAlias.rawValue { return nil }
      guard let code = post.secondaryLocale else { return row }
      if !hasPreferred && namedLocales.contains(code) { return row }
      return nil
    }
  }

  private func corrections(_ word: String, preferred: inout Set<Int>) -> [Int: Int] {
    guard Self.allowsTypo(word) else { return [:] }
    let bytes = Array(word.utf8)
    var result: [Int: Int] = [:]
    var unambiguous: [UInt8]?
    for length in (bytes.count - 1)...(bytes.count + 1) {
      for candidate in fuzzyByLength[length] ?? [] where Self.oneEditApart(bytes, candidate.bytes) {
        unambiguous = result.isEmpty ? candidate.bytes : nil
        for post in candidate.postings where post.priority < result[post.row, default: .max] {
          result[post.row] = post.priority
        }
      }
    }
    if let unambiguous, let reviewed = authored[String(decoding: unambiguous, as: UTF8.self)] {
      for row in reviewed where result[row] != nil { preferred.insert(row) }
    }
    return result
  }

  private func aliasScores(_ query: String, candidates: [WordPosting]?) -> [Score] {
    if let key = Self.shortKey(query) { return shortScores[key] }
    let required = EmojiTextFingerprint(query)
    var scores = [Score](repeating: Score(), count: results.count)
    func scan(_ range: Range<Int>) {
      for i in range where masks[i].mayContain(required) {
        let alias = aliases[i]
        guard let quality = Self.quality(alias.text, query) else { continue }
        scores[alias.posting.row].considerAlias(quality: quality, priority: alias.posting.priority)
      }
    }
    if let candidates {
      for candidate in candidates { scan(aliasRanges[candidate.row]) }
    } else {
      scan(masks.indices)
    }
    return scores
  }

  private static func quality(_ text: String, _ query: String) -> Int? {
    if text == query { return 0 }
    if text.hasPrefix(query) { return 1 }
    guard text.contains(query) else { return nil }
    if isShortPrefix(query) {
      return EmojiSearchNormalization.tokens(inNormalized: text)
        .contains(where: { $0.hasPrefix(query) }) ? 3 : nil
    }
    return 3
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
    guard let first = text.first?.asciiValue.flatMap(letter) else { return }
    let rest = text.dropFirst()
    scores[first].considerAlias(quality: rest.isEmpty ? 0 : 1, priority: priority)
    guard let second = rest.first?.asciiValue.flatMap(letter) else { return }
    scores[pair(first, second)]
      .considerAlias(
        quality: rest.dropFirst().isEmpty ? 0 : 1, priority: priority)
  }

  static func allowsTypo(_ token: String) -> Bool {
    (4...32).contains(token.utf8.count) && isASCIIWord(token)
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

/// A substring must contribute all its letters and adjacent byte pairs to the
/// containing string. Keep Latin letters collision-free for quick rejection on
/// multilingual data. Always verify a surviving candidate on the original text.
nonisolated struct EmojiTextFingerprint: Sendable {
  private let bits: UInt64

  init(_ text: String) {
    let source =
      text.utf8.allSatisfy { $0 < 128 } ? text : text.decomposedStringWithCanonicalMapping
    var mask: UInt64 = 0
    var previous: UInt64?
    for byte in source.utf8 {
      let b = UInt64(byte)
      if (97...122).contains(byte) {
        mask |= 1 &<< (b - 97)
      } else {
        mask |= 1 &<< (32 + (b & 31))
      }
      if let previous {
        mask |= 1 &<< (32 + (((previous &* 29) ^ (b &* 13) ^ (b >> 3)) & 31))
      }
      previous = b
    }
    // Six spare bits reject long repeated queries even when every letter and
    // adjacent pair also occurs in a short alias.
    let chunks = min(6, source.utf8.count / 8)
    bits = mask | (((1 &<< chunks) - 1) &<< 26)
  }

  func mayContain(_ other: Self) -> Bool {
    bits & other.bits == other.bits
  }
}

nonisolated enum EmojiSearchNormalization {
  private static let framingPrefixes = [
    "emoji for an ",
    "emoji for a ",
    "emoji for the ",
    "emoji for ", "i need an ", "i need a ", "i have an ", "i have a ",
    "time for an ", "time for a "
  ]
  private static let framingSuffixes = [
    " section header", " section heading", " section title", " header", " heading", " title"
  ]
  private static let quotationMarks: [Character: Character] = [
    "\"": "\"", "“": "”", "'": "'", "‘": "’", "«": "»"
  ]
  private static let separatorScalars = CharacterSet.whitespacesAndNewlines
    .union(.punctuationCharacters)
    .union(.controlCharacters)
    .subtracting(CharacterSet(charactersIn: "\u{200D}"))

  private static let asciiSeparators = (0..<128)
    .map {
      separatorScalars.contains(Unicode.Scalar(UInt8($0)))
    }
  private static let foldingLocale = Locale(identifier: "en_US_POSIX")

  static func normalize(_ value: String) -> String {
    let folded: String
    if value.utf8.allSatisfy({ (32...126).contains($0) }) {
      folded = value.lowercased()
    } else {
      folded = value.folding(
        options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
        locale: foldingLocale)
    }

    // Only collapse spacing when it needs to change. Most names already have
    // ordinary single spaces, even in the non-Latin catalogs.
    var previousSpace = true
    for scalar in folded.unicodeScalars {
      if scalar == " " {
        if previousSpace { return collapseSpaces(folded) }
        previousSpace = true
      } else {
        if (scalar.value < 32 || scalar.value >= 128),
          CharacterSet.whitespacesAndNewlines.contains(scalar)
        {
          return collapseSpaces(folded)
        }
        previousSpace = false
      }
    }
    return previousSpace && !folded.isEmpty ? String(folded.dropLast()) : folded
  }

  private static func collapseSpaces(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines)
      .unicodeScalars.split(whereSeparator: \.properties.isWhitespace)
      .map(String.init).joined(separator: " ")
  }

  static func searchQuery(_ value: String) -> String {
    let normalized = normalize(value)
    if normalized.hasPrefix(":"), normalized.hasSuffix(":"), normalized.count > 2 {
      return String(normalized.dropFirst().dropLast())
    }

    return subject(in: normalized, lowercased: normalized) ?? normalized
  }

  /// Send the subject to the on-device encoder without losing accents, case or
  /// original spelling. Ordinary queries and the online provider stay unchanged.
  static func localModelInput(_ query: String) -> String {
    guard query.contains(where: \.isWhitespace) else { return query }
    let text = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return subject(in: text, lowercased: text.lowercased()) ?? query
  }

  private static func subject(in text: String, lowercased: String) -> String? {
    guard lowercased.utf8.contains(32) else { return nil }
    if let comma = text.lastIndex(of: ",") {
      let qualifier = text[text.index(after: comma)...].trimmingCharacters(in: .whitespaces)
        .lowercased()
      if (qualifier.hasPrefix("not ") || qualifier.hasPrefix("no ")),
        !qualifier.hasPrefix("not only "), !qualifier.hasPrefix("no longer ")
      {
        let included = text[..<comma].trimmingCharacters(in: .whitespaces)
        if !included.isEmpty {
          return framedSubject(in: included, lowercased: included.lowercased()) ?? included
        }
      }
    }
    return framedSubject(in: text, lowercased: lowercased)
  }

  private static func framedSubject(in text: String, lowercased: String) -> String? {
    if let prefix = framingPrefixes.first(where: lowercased.hasPrefix) {
      let subject = text.dropFirst(prefix.count)
      guard !subject.isEmpty else { return nil }
      if let first = subject.first, let closing = quotationMarks[first],
        let end = subject.dropFirst().firstIndex(of: closing)
      {
        let quoted = subject.dropFirst()[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        if !quoted.isEmpty { return quoted }
      }
      if prefix.hasPrefix("emoji for"),
        let suffix = framingSuffixes.first(where: lowercased.hasSuffix),
        subject.count > suffix.count
      {
        return String(subject.dropLast(suffix.count))
      }
      return String(subject)
    }

    if let suffix = [" vibe", " vibes", " aesthetic", " mood"].first(where: lowercased.hasSuffix) {
      let subject = text.dropLast(suffix.count)
      if let style = ["soft ", "cozy ", "cosy "].first(where: lowercased.hasPrefix),
        subject.count > style.count
      {
        return String(subject.dropFirst(style.count))
      }
      if !subject.isEmpty { return String(subject) }
    }
    return nil
  }

  static func tokens(inNormalized normalized: String) -> [String] {
    guard !normalized.isEmpty else { return [] }
    func isSeparator(_ scalar: Unicode.Scalar) -> Bool {
      scalar.value < 128 ? asciiSeparators[Int(scalar.value)] : separatorScalars.contains(scalar)
    }
    let scalars = normalized.unicodeScalars
    guard scalars.contains(where: isSeparator) else { return [normalized] }
    return scalars.split(whereSeparator: isSeparator).map(String.init)
  }
}
