import Foundation
import Testing

@testable import MojiMoji

@Suite struct EmojiMiniLMSearchProviderTests {
  @Test func boundedRankingMatchesStableCatalogOrder() {
    for size in [0, 1, 5, 6, 12, 1932] {
      let scores = (0..<size).map { Float(($0 * 13 + 19) % 97 - 50) }
      let expected = scores.indices.sorted { scores[$0] > scores[$1] }
      for limit in [0, 1, 6, 18, 30] {
        #expect(
          EmojiModelInference.topIndices(scores, limit: limit) == Array(expected.prefix(limit)))
      }
    }
  }

  private var resourceDirectory: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appending(path: "Resources/MiniLM")
  }

  private struct Probe: Decodable {
    let query: String
    let tokenIDs: [Int]
    let vector: [Float]
    let topIDs: [String]
    let scores: [Double]
  }

  private struct CatalogEntry: Decodable {
    let id: String
  }

  @Test func tokenizerAndNativeVectorsMatchPinnedPythonOnAuthoredProbes() async throws {
    let probes = try JSONDecoder()
      .decode(
        [Probe].self, from: Data(contentsOf: resourceDirectory.appending(path: "parity.json")))
    let tokenizer = try EmojiMiniLMTokenizer(
      vocabularyURL: resourceDirectory.appending(path: "vocab.txt"))
    let provider = EmojiMiniLMSearchProvider(resourceDirectory: resourceDirectory)
    for probe in probes {
      if !EmojiSearchInput.accepts(probe.query) {
        #expect(throws: EmojiMiniLMTokenizer.Failure.invalidInput) {
          try tokenizer.tokenIDs(for: probe.query)
        }
        continue
      }
      #expect(try tokenizer.tokenIDs(for: probe.query) == probe.tokenIDs)
      let vector = try await provider.embedding(for: probe.query)
      #expect(vector.count == 384)
      #expect(zip(vector, probe.vector).allSatisfy { abs($0 - $1) < 0.0001 })
      let matches = try await provider.matches(for: probe.query, ranking: .nearest(limit: 6))
      if probe.query.isEmpty {
        #expect(matches.isEmpty)
      } else {
        #expect(matches.map(\.id) == probe.topIDs)
        #expect(zip(matches, probe.scores).allSatisfy { abs($0.score - $1) < 0.0001 })
        #expect(matches.allSatisfy { !$0.value.isEmpty })
        #expect(
          try await provider.matches(for: probe.query, ranking: .nearest(limit: 6)) == matches)
      }
    }
  }

  @Test func broadSuggestionsKeepStableTiesWithoutIncludingTheTail() {
    let scores = [Float](repeating: 0.8, count: 25) + [Float](repeating: 0.4, count: 1907)
    let embedding = EmojiModelInference.Embedding(query: "fruit", vector: [], tokenCount: 1)
    let ranking = EmojiModelInference.Ranking.suggestions
    #expect(
      ranking.indices(for: scores, embedding: embedding, profile: .miniLM) == Array(0..<18))
    #expect(
      ranking.indices(for: [0.5, 0.5, 0.5], embedding: embedding, profile: .miniLM).isEmpty)
  }

  @Test func shortAndBroadQueriesReturnOnlyCompetitiveMatches() async throws {
    let provider = EmojiMiniLMSearchProvider(resourceDirectory: resourceDirectory)
    let cats = try await provider.matches(for: "cat")
    #expect(cats.first?.value == "🐈")
    #expect(cats.contains { $0.value == "🐱" })
    #expect(cats.allSatisfy { "🐈🐈‍⬛🐱😾🙀😺😸😹😻😼😽😿".contains($0.value) })
    let fruits = try await provider.matches(for: "fruit")
    #expect((7...18).contains(fruits.count))
    #expect(fruits.contains { $0.value == "🍐" })
    #expect(fruits.contains { $0.value == "🍌" })
    let fox = try await provider.matches(for: "fox")
    #expect(fox.map(\.value) == ["🦊"])
    let ok = try await provider.matches(for: "ok")
    #expect(ok.first?.value == "🆗")
    let espresso = try await provider.matches(for: "espresso")
    #expect(espresso.map(\.value) == ["☕"])
    for query in ["qzmxvbp", "[UNK]", String(repeating: "a", count: 101)] {
      #expect(try await provider.matches(for: query).isEmpty)
    }
  }

  @Test func nearestMatchesAgreeWithTheFullCatalogMatrix() async throws {
    let catalog = try JSONDecoder()
      .decode(
        [CatalogEntry].self,
        from: Data(contentsOf: resourceDirectory.appending(path: "catalog.json")))
    let probes = try JSONDecoder()
      .decode(
        [Probe].self, from: Data(contentsOf: resourceDirectory.appending(path: "parity.json")))
    let data = try Data(contentsOf: resourceDirectory.appending(path: "index.f32"))
    let matrix = data.withUnsafeBytes { bytes in
      stride(from: 0, to: data.count, by: 4)
        .map { offset in
          Float(
            bitPattern: UInt32(
              littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
        }
    }
    let provider = EmojiMiniLMSearchProvider(resourceDirectory: resourceDirectory)
    for probe in probes where !probe.query.isEmpty && EmojiSearchInput.accepts(probe.query) {
      let vector = try await provider.embedding(for: probe.query)
      let scores = catalog.indices.map { row in
        (0..<384).reduce(0.0) { $0 + Double(matrix[row * 384 + $1]) * Double(vector[$1]) }
      }
      let expected = catalog.indices
        .sorted {
          scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1]
        }
        .map { catalog[$0].id }
      let ranked =
        try await provider.matches(
          for: probe.query, ranking: .nearest(limit: catalog.count)
        )
        .map(\.id)
      #expect(ranked == expected)
      #expect(ranked.count == 1932)
      #expect(Array(ranked.prefix(6)) == probe.topIDs)
    }
  }

  @Test func cachedEmbeddingStillHonorsCancellation() async throws {
    let provider = EmojiMiniLMSearchProvider(resourceDirectory: resourceDirectory)
    _ = try await provider.embedding(for: "a paper kite")
    let operation = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await provider.embedding(for: "a paper kite")
    }
    do {
      _ = try await operation.value
      Issue.record("Cancelled cached embedding returned a vector")
    } catch is CancellationError {
    }
  }

  @Test func oversizedTokenizerInputFailsBeforeCleaning() throws {
    let tokenizer = try EmojiMiniLMTokenizer(
      vocabularyURL: resourceDirectory.appending(path: "vocab.txt"))
    for text in [String(repeating: "a", count: 2049), String(repeating: "\u{0301}", count: 2049)] {
      #expect(throws: EmojiMiniLMTokenizer.Failure.invalidInput) {
        try tokenizer.tokenIDs(for: text)
      }
    }
    #expect(try !tokenizer.tokenIDs(for: "query: " + String(repeating: "a", count: 2000)).isEmpty)
  }

  @Test func cancelledTokenizerInputPrecedesBoundsCheck() async throws {
    let tokenizer = try EmojiMiniLMTokenizer(
      vocabularyURL: resourceDirectory.appending(path: "vocab.txt"))
    let operation = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try tokenizer.tokenIDs(for: String(repeating: "a", count: 2049))
    }
    do {
      _ = try await operation.value
      Issue.record("Cancelled tokenizer returned tokens")
    } catch is CancellationError {
    }
  }

  @Test func emptyAndUnsupportedQueriesNeedNoResources() async throws {
    let provider = EmojiMiniLMSearchProvider(
      resourceDirectory: URL(fileURLWithPath: "/missing-minilm-resources"))
    for query in [" \n\t", "猫", "Ранкова кава", "고양이", "🐈", "!!!"] {
      #expect(try await provider.matches(for: query).isEmpty)
    }
  }

  @Test func cancellationPrecedesLoading() async throws {
    let provider = EmojiMiniLMSearchProvider(
      resourceDirectory: URL(fileURLWithPath: "/missing-minilm-resources"))
    let operation = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await provider.matches(for: "a paper kite")
    }
    do {
      _ = try await operation.value
      Issue.record("Cancelled search returned results")
    } catch is CancellationError {
    }
  }
  @Test func oversizedProviderInputsFailBeforeResourceLoading() async throws {
    let provider = EmojiMiniLMSearchProvider(
      resourceDirectory: URL(fileURLWithPath: "/missing-model-resources"))
    for query in [String(repeating: " ", count: 2001), String(repeating: "a", count: 2001)] {
      do {
        _ = try await provider.matches(for: query)
        Issue.record("Oversized query returned matches")
      } catch EmojiMiniLMSearchProvider.Failure.invalidInput {
      }
      do {
        _ = try await provider.embedding(for: query)
        Issue.record("Oversized query returned an embedding")
      } catch EmojiMiniLMSearchProvider.Failure.invalidInput {
      }
    }
  }

  @Test func resourceDigestsRejectSameSizeChangesAndCatalogReordering() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    for file in try FileManager.default.contentsOfDirectory(
      at: resourceDirectory, includingPropertiesForKeys: nil)
    {
      try FileManager.default.createSymbolicLink(
        at: directory.appending(path: file.lastPathComponent), withDestinationURL: file)
    }
    for name in ["vocab.txt", "index.f32"] {
      let target = directory.appending(path: name)
      try FileManager.default.removeItem(at: target)
      var data = try Data(contentsOf: resourceDirectory.appending(path: name))
      data[data.startIndex] ^= 1
      try data.write(to: target)
      #expect(throws: EmojiModelResourceValidation.Failure.invalidResources) {
        try EmojiModelResourceValidation.validate(directory: directory, profile: .miniLM)
      }
      try FileManager.default.removeItem(at: target)
      try FileManager.default.createSymbolicLink(
        at: target, withDestinationURL: resourceDirectory.appending(path: name))
    }
    let catalogURL = directory.appending(path: "catalog.json")
    var entries = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [[String: Any]])
    entries.swapAt(0, 1)
    try FileManager.default.removeItem(at: catalogURL)
    try JSONSerialization.data(withJSONObject: entries, options: [.sortedKeys])
      .write(to: catalogURL)
    #expect(throws: EmojiModelResourceValidation.Failure.invalidResources) {
      try EmojiModelResourceValidation.validate(directory: directory, profile: .miniLM)
    }
  }

  @Test func modelDigestRejectsChangedGraphBeforeLoading() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    for name in ["vocab.txt", "catalog.json", "index.f32", "manifest.json"] {
      try FileManager.default.createSymbolicLink(
        at: directory.appending(path: name),
        withDestinationURL: resourceDirectory.appending(path: name))
    }
    let package = directory.appending(path: "MiniLM.mlpackage")
    try FileManager.default.createDirectory(
      at: package.appending(path: "Data/com.apple.CoreML/weights"),
      withIntermediateDirectories: true)
    for name in ["Manifest.json", "Data/com.apple.CoreML/weights/weight.bin"] {
      try FileManager.default.createSymbolicLink(
        at: package.appending(path: name),
        withDestinationURL: resourceDirectory.appending(path: "MiniLM.mlpackage/" + name))
    }
    var graph = try Data(
      contentsOf: resourceDirectory.appending(
        path: "MiniLM.mlpackage/Data/com.apple.CoreML/model.mlmodel"))
    graph[graph.startIndex] ^= 1
    try graph.write(to: package.appending(path: "Data/com.apple.CoreML/model.mlmodel"))
    #expect(throws: EmojiModelResourceValidation.Failure.invalidResources) {
      try EmojiModelResourceValidation.validate(directory: directory, profile: .miniLM)
    }
  }

  @Test func malformedVocabularyThrowsInsteadOfOverwritingTokens() throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let original = try String(
      contentsOf: resourceDirectory.appending(path: "vocab.txt"), encoding: .utf8
    )
    .components(separatedBy: "\n")
    for position in [101, 1000] {
      var tokens = original
      tokens[position] = position == 101 ? "invalid-special" : tokens[999]
      try tokens.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
      #expect(throws: EmojiMiniLMTokenizer.Failure.invalidVocabulary) {
        try EmojiMiniLMTokenizer(vocabularyURL: url)
      }
    }
  }

  @Test func releasingResourcesClearsTheCachedEmbedding() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    for file in try FileManager.default.contentsOfDirectory(
      at: resourceDirectory, includingPropertiesForKeys: nil)
    {
      try FileManager.default.createSymbolicLink(
        at: directory.appending(path: file.lastPathComponent), withDestinationURL: file)
    }
    let provider = EmojiMiniLMSearchProvider(resourceDirectory: directory)
    _ = try await provider.embedding(for: "a paper kite")
    try FileManager.default.removeItem(at: directory.appending(path: "manifest.json"))
    #expect(try await provider.embedding(for: "a paper kite").count == 384)
    await provider.releaseResources()
    do {
      _ = try await provider.embedding(for: "a paper kite")
      Issue.record("Released resources returned a cached embedding")
    } catch EmojiMiniLMSearchProvider.Failure.invalidResources {
    }
  }

}
