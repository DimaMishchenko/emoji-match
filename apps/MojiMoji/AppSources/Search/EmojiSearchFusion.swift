import Foundation

nonisolated enum EmojiSearchFusion {
  private struct Evidence {
    var count = 0
    var score = 0.0
    var positions: [Int]

    mutating func add(rank: Int, source: Int) {
      count += 1
      score += 1 / Double(60 + rank)
      positions[source] = rank
    }
  }

  /// Each source contributes at most one vote per family. Only families suggested by
  /// a model can have consensus. All other scores decrease monotonically with rank.
  static func rankedIDs(
    exactIDs: [String], lexicalIDs: [String], providers: [EmojiSearchProviderResult]
  ) -> [String] {
    var lists = [unique(lexicalIDs)]
    for provider in EmojiSearchProvider.local where provider != .lexical {
      let ids = providers.filter { $0.provider == provider }.flatMap { $0.matches.map(\.id) }
      if !ids.isEmpty { lists.append(unique(ids)) }
    }

    var seen = Set<String>()
    var result = exactIDs.filter { seen.insert($0).inserted }
    let suggested = Set(lists.dropFirst().joined())
    if !suggested.isEmpty {
      var evidence: [String: Evidence] = [:]
      let empty = Evidence(positions: Array(repeating: .max, count: lists.count))
      for (source, list) in lists.enumerated() {
        for (index, id) in list.enumerated() where source > 0 || suggested.contains(id) {
          evidence[id, default: empty].add(rank: index + 1, source: source)
        }
      }
      let consensus = evidence.filter { $0.value.count > 1 }
        .sorted { lhs, rhs in
          if lhs.value.score != rhs.value.score { return lhs.value.score > rhs.value.score }
          if lhs.value.positions != rhs.value.positions {
            return lhs.value.positions.lexicographicallyPrecedes(rhs.value.positions)
          }
          return lhs.key < rhs.key
        }
      for (id, _) in consensus where seen.insert(id).inserted { result.append(id) }
    }
    if !exactIDs.isEmpty {
      result.append(contentsOf: lexicalIDs.filter { seen.insert($0).inserted })
      return result
    }
    for rank in 0..<(lists.map(\.count).max() ?? 0) {
      for list in lists where rank < list.count {
        let id = list[rank]
        if seen.insert(id).inserted { result.append(id) }
      }
    }
    return result
  }

  private static func unique(_ ids: [String]) -> [String] {
    var seen = Set<String>()
    return ids.filter { seen.insert($0).inserted }
  }
}
