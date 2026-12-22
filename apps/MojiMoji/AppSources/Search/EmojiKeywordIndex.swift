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
    var hasMatchingPhrase = false
    var isWordPrefix = false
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
    var hasWholeKeyword = false
    var isReviewed = false

    var isPreferred: Bool {
      secondaryLocale == nil && priority < Field.curatedAlias.rawValue
    }

    var isPrimary: Bool { isPreferred || isReviewed }
    var isPreferredName: Bool { isPreferred && priority < Field.keyword.rawValue }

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
    let postings: [WordPosting]
  }

  /// Two bytes per row and short key. Preferred names in any locale have priority 0...2,
  /// shortcodes have 1 and literal values have -1. Keywords start at 3.
  private struct Score: Sendable {
    var tier: UInt8 = .max
    var priority: Int8 = .max

    var isCategoryWord: Bool { tier == 7 && priority == Field.category.rawValue }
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
    var hasStandaloneMatch = false
    var hasReviewedWord = false
    var correctedCount = 0
    var correctedWorst = Int.min

    var keywordRank: (Int, Int) {
      if best < Field.keyword.rawValue { return (0, best) }
      return (hasReviewedWord ? 1 : 2, best)
    }

    mutating func match(_ post: WordPosting, correction: Int?, meaningful: Bool, standalone: Bool) {
      let priority = post.priority
      exactCount += 1
      if post.isReviewed { hasReviewedWord = true }
      if meaningful {
        meaningfulCount += 1
        if standalone { hasStandaloneMatch = true }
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
    "it", "is", "am", "i", "me", "we", "you", "us", "let", "s", "please", "m", "re", "ll", "d",
    "so", "do", "with"
  ]
  private var results: [EmojiSearchResult] = []
  private var byID: [String: Int] = [:]
  private var tokens: [String: [WordPosting]] = [:]
  private var preferredPrefixes: [String: [WordPosting]] = [:]
  private var aliasRanges: [Range<Int>] = []
  private var authored: [String: Set<Int>] = [:]
  private var categories: [[String]: Set<Int>] = [:]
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
          if field == .curatedAlias, token != text, !Self.isMeaningful(token) { continue }
          let previous = rowTokens[token]
          let whole = text == token && raw.lowercased() == text
          let posting = WordPosting(
            row: row, priority: priority, secondaryLocale: secondaryLocale,
            isUnaccentedName: field == .name && whole,
            hasWholeKeyword: previous?.hasWholeKeyword ?? false)
          if posting.precedes(previous) { rowTokens[token] = posting }
          if field == .keyword, whole { rowTokens[token]?.hasWholeKeyword = true }
          if field == .curatedAlias { rowTokens[token]?.isReviewed = true }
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
      for term in categoryAliasesByID[id] ?? [] {
        add(term, .category)
        let text = normalized(term)
        let label = EmojiSearchNormalization.tokens(inNormalized: text)
        if !label.isEmpty { categories[label, default: []].insert(row) }
        if text.contains(" & ") {
          let expanded = text.replacingOccurrences(of: " & ", with: " and ")
          categories[EmojiSearchNormalization.tokens(inNormalized: expanded), default: []]
            .insert(row)
        }
      }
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
    }
    for (token, postings) in tokens where Self.isASCIIWord(token) {
      let primary = postings.filter(\.isPrimary)
      guard !primary.isEmpty else { continue }
      for end in token.indices.dropFirst() {
        preferredPrefixes[String(token[..<end]), default: []].append(contentsOf: primary)
      }
      if Self.allowsTypo(token) {
        let correctable = primary.filter { $0.isPreferred && $0.priority >= 0 }
        guard !correctable.isEmpty else { continue }
        fuzzyByLength[token.utf8.count, default: []]
          .append(FuzzyCandidate(bytes: Array(token.utf8), postings: correctable))
      }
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
    let prefixes = wordStarts(query, spelling: spelling, whole: whole)
    var scores: [Score]
    let coverage: [Coverage]
    let preferred: Set<Int>?
    var preferredCorrections = Set<Int>()
    if let prefixes {
      let reviewed = Set(authored.filter { $0.key.hasPrefix(query) }.flatMap(\.value))
      preferred = reviewed
      scores = prefixScores(
        query, prefixes: prefixes, reviewed: reviewed, whole: tokens[query] ?? [])
      coverage = [Coverage](repeating: Coverage(), count: results.count)
    } else {
      scores = aliasScores(query, candidates: whole)
      preferred =
        authored[query] ?? (words.count > 1 ? authored[words.joined(separator: " ")] : nil)
      if words.count > 1 {
        for row in preferred ?? [] { scores[row].consider(0, Field.curatedAlias.rawValue) }
        if preferred == nil { matchPhraseStarts(words, scores: &scores) }
        matchReviewedPhrases(in: words, scores: &scores)
      }
      coverage = matchWords(
        words, allowCorrections: whole == nil && words.count <= 4,
        preferredCorrections: &preferredCorrections)
    }
    var rows: [Int] = []
    for row in results.indices {
      coverage[row].apply(to: &scores[row], tokenCount: words.count)
      if scores[row].tier != .max { rows.append(row) }
    }
    // A long correction to a preferred or English name is stronger than an incidental
    // keyword prefix in a third language. Preserve that locale's exact and full-token hits.
    if prefixes == nil, words.count == 1, query.utf8.count >= 5,
      rows.contains(where: { scores[$0].tier == 4 && scores[$0].priority <= 1 })
    {
      for row in rows
      where scores[row].tier == 1 && scores[row].priority == Field.keyword.rawValue + 2
        && coverage[row].exactCount == 0
      {
        scores[row].tier = 4
      }
    }
    if let whole, prefixes == nil {
      if whole.contains(where: \.isPreferredName) {
        for post in whole where post.isReviewed {
          scores[post.row].consider(0, Field.keyword.rawValue)
        }
      }
      rows = wholeWordRows(whole, query: query, spelling: spelling, scores: scores)
    } else if preferred != nil && prefixes == nil {
      rows.removeAll { row in
        guard scores[row].tier != 0 else { return false }
        return words.count < 2 || scores[row].tier > 3 || !containsPhrase(words, row: row)
      }
    } else if words.count > 1 {
      let complete = rows.filter { coverage[$0].exactCount == words.count || scores[$0].tier <= 2 }
      if complete.contains(where: { scores[$0].isStrong }) {
        rows = complete.filter { !scores[$0].isCategoryWord }
      } else if rows.contains(where: { scores[$0].isStrong }) {
        rows.removeAll { scores[$0].tier == 9 }
      } else if Set(words.filter(Self.isMeaningful)).count > 1 {
        rows.removeAll {
          scores[$0].tier == 9 && coverage[$0].meaningfulCount < 2
            && !coverage[$0].hasStandaloneMatch
        }
      }
    }
    if let members = categories[words] {
      let existing = Set(rows)
      for row in members {
        if !existing.contains(row) {
          scores[row] = Score()
          rows.append(row)
        }
        scores[row].consider(5, Field.category.rawValue)
      }
    }
    rows.sort { left, right in
      let a = scores[left], b = scores[right]
      if a.tier != b.tier { return a.tier < b.tier }
      if a.tier == 9, coverage[left].meaningfulCount != coverage[right].meaningfulCount {
        return coverage[left].meaningfulCount > coverage[right].meaningfulCount
      }
      if a.tier == 9, coverage[left].hasStandaloneMatch != coverage[right].hasStandaloneMatch {
        return coverage[left].hasStandaloneMatch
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
      if a.tier == 0, coverage[left].keywordRank != coverage[right].keywordRank {
        return coverage[left].keywordRank < coverage[right].keywordRank
      }
      return left < right
    }
    var matches = Matches()
    if let first = rows.first {
      let phraseStart =
        words.count > 1 && (1...2).contains(scores[first].tier)
        && coverage[first].exactCount < words.count
      matches.isWordPrefix = prefixes != nil || phraseStart
    }
    matches.all.reserveCapacity(rows.count)
    for row in rows {
      let result = results[row]
      matches.all.append(result)
      let score = scores[row]
      if words.count > 1, score.isStrong,
        score.tier <= 2 || coverage[row].correctedCount == words.count
      {
        matches.hasMatchingPhrase = true
      }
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

  private func matchWords(
    _ words: [String], allowCorrections: Bool, preferredCorrections: inout Set<Int>
  ) -> [Coverage] {
    var coverage = [Coverage](repeating: Coverage(), count: results.count)
    for word in words {
      let meaningful = words.count == 1 || Self.isMeaningful(word)
      let posts = tokens[word] ?? []
      let completions =
        meaningful && (2...4).contains(words.count) && !posts.contains(where: \.isPrimary)
        ? preferredPrefixes[word] : nil
      var corrected =
        allowCorrections && completions == nil
        ? corrections(word, preferred: &preferredCorrections) : [:]
      for post in completions ?? [] where post.priority < corrected[post.row, default: .max] {
        corrected[post.row] = post.priority
      }
      let hasPreferredWord = words.count > 1 && posts.contains(where: \.isPreferred)
      let standaloneKeyword =
        hasPreferredWord && authored[word] == nil
        && !posts.contains(where: \.isPreferredName)
      let usePrimary = hasPreferredWord || completions != nil
      for post in posts where !usePrimary || post.secondaryLocale == nil || post.isReviewed {
        coverage[post.row]
          .match(
            post, correction: corrected.removeValue(forKey: post.row),
            meaningful: meaningful,
            standalone: post.isUnaccentedName || authored[word]?.contains(post.row) == true
              || (standaloneKeyword && post.isPreferred && post.hasWholeKeyword))
      }
      for (row, priority) in corrected { coverage[row].correct(priority) }
    }
    return coverage
  }

  private func matchReviewedPhrases(in words: [String], scores: inout [Score]) {
    guard (3...12).contains(words.count), !words.contains(where: Self.negations.contains) else {
      return
    }
    for start in 0..<(words.count - 1) {
      for end in (start + 2)...min(words.count, start + 4) {
        let phrase = words[start..<end].joined(separator: " ")
        guard let hits = authored[phrase] else { continue }
        for row in hits { scores[row].consider(4, Field.curatedAlias.rawValue) }
      }
    }
  }

  private static func isShortPrefix(_ query: String) -> Bool {
    query.utf8.count <= 3 && isASCIIWord(query)
  }

  private static func isMeaningful(_ word: String) -> Bool {
    !framingWords.contains(word) && !negations.contains(word)
  }

  private static func isASCIIWord(_ query: String) -> Bool {
    query.utf8.allSatisfy { (97...122).contains($0) }
  }

  private func containsPhrase(_ words: [String], row: Int) -> Bool {
    aliasRanges[row]
      .contains { i in
        let alias = aliases[i]
        guard alias.posting.priority < Field.category.rawValue else { return false }
        return EmojiSearchNormalization.tokens(inNormalized: alias.text).contains(words)
      }
  }

  private func matchPhraseStarts(_ words: [String], scores: inout [Score]) {
    guard words.contains(where: { preferredPrefixes[$0] != nil }) else { return }
    var candidates: Set<Int>?
    for (index, word) in words.enumerated()
    where index == words.count - 1 || Self.isMeaningful(word) {
      let exact = (tokens[word] ?? []).filter(\.isPrimary)
      let starts = preferredPrefixes[word] ?? []
      let rows = Set(exact.map(\.row)).union(starts.map(\.row))
      candidates = candidates?.intersection(rows) ?? rows
      if candidates?.isEmpty == true { return }
    }
    let required = words.map(EmojiTextFingerprint.init)
    for row in candidates ?? [] {
      for i in aliasRanges[row] where required.allSatisfy(masks[i].mayContain) {
        let alias = aliases[i]
        guard alias.posting.priority < Field.category.rawValue else { continue }
        let field = EmojiSearchNormalization.tokens(inNormalized: alias.text)
        guard field.count >= words.count else { continue }
        for start in 0...(field.count - words.count)
        where zip(field[start...], words).allSatisfy({ $0.hasPrefix($1) }) {
          scores[row].consider(start == 0 ? 1 : 2, alias.posting.priority)
          break
        }
      }
    }
  }

  private func wordStarts(
    _ query: String, spelling: String?, whole: [WordPosting]?
  ) -> [WordPosting]? {
    guard let prefixes = preferredPrefixes[query], whole?.contains(where: \.isPrimary) != true
    else { return nil }
    if let spelling,
      whole?.contains(where: { originalSpellings[$0.row].contains(spelling) }) == true
    {
      return nil
    }
    return prefixes
  }

  private func prefixScores(
    _ query: String, prefixes: [WordPosting], reviewed: Set<Int>, whole: [WordPosting]
  ) -> [Score] {
    var scores = [Score](repeating: Score(), count: results.count)
    for post in prefixes {
      let leading = post.isUnaccentedName || reviewed.contains(post.row)
      scores[post.row].consider(leading ? 1 : 2, post.priority)
    }
    let namedLocales = Set(whole.compactMap { $0.isUnaccentedName ? $0.secondaryLocale : nil })
    for post in whole {
      guard let locale = post.secondaryLocale else { continue }
      if post.isUnaccentedName {
        scores[post.row].consider(0, post.priority)
      } else if post.hasWholeKeyword {
        scores[post.row].consider(0, Field.keyword.rawValue + 2)
      } else if namedLocales.contains(locale) {
        scores[post.row].consider(2, post.priority)
      }
    }
    if query.utf8.count >= 5, reviewed.isEmpty, !prefixes.contains(where: { $0.priority <= 1 }) {
      var preferred = Set<Int>()
      let corrected = corrections(query, preferred: &preferred, wholeNamesOnly: true)
      for (row, priority) in corrected { scores[row].consider(4, priority) }
    }
    return scores
  }

  private func wholeWord(_ query: String, spelling: String?) -> [WordPosting]? {
    guard let posts = tokens[query],
      posts.contains(where: { $0.priority < Field.category.rawValue })
    else { return nil }
    if Self.isShortPrefix(query), spelling == nil,
      !posts.contains(where: { $0.isPrimary || $0.isUnaccentedName })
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
    let hasExactCategory = categories[[query]] != nil
    let namedLocales = Set(posts.compactMap { scores[$0.row].isDirect ? $0.secondaryLocale : nil })
    if !hasPreferred && namedLocales.isEmpty {
      guard posts.contains(where: { scores[$0.row].tier == 0 }) else { return posts.map(\.row) }
      return posts.filter { $0.isReviewed || scores[$0.row].tier == 0 }.map(\.row)
    }
    return posts.compactMap { post in
      let row = post.row
      if post.isPrimary || post.isUnaccentedName { return row }
      if let spelling, originalSpellings[row].contains(spelling) { return row }
      if hasExactCategory && scores[row].isCategoryWord { return nil }
      guard let code = post.secondaryLocale else { return row }
      if !hasPreferred && namedLocales.contains(code) { return row }
      return nil
    }
  }

  private func corrections(
    _ word: String, preferred: inout Set<Int>, wholeNamesOnly: Bool = false
  ) -> [Int: Int] {
    guard Self.allowsTypo(word) else { return [:] }
    let bytes = Array(word.utf8)
    var result: [Int: Int] = [:]
    var unambiguous: [UInt8]?
    for length in (bytes.count - 1)...(bytes.count + 1) {
      for candidate in fuzzyByLength[length] ?? [] where Self.oneEditApart(bytes, candidate.bytes) {
        unambiguous = result.isEmpty ? candidate.bytes : nil
        for post in candidate.postings
        where (!wholeNamesOnly || post.isUnaccentedName)
          && post.priority < result[post.row, default: .max]
        {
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
