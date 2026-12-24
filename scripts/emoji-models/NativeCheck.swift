import CoreML
import Foundation

nonisolated struct Probe: Decodable {
  let query: String
  let tokenIDs: [Int]
  let vector: [Float]
  let topIDs: [String]
  let scores: [Double]
}

@main struct NativeCheck {
  static func main() async throws {
    let scratch = URL(fileURLWithPath: CommandLine.arguments[1])
    let app = URL(fileURLWithPath: "apps/MojiMoji")
    try await check(.miniLM, source: app.appending(path: "Resources/MiniLM"), scratch: scratch)
    try await check(
      .multilingual, source: app.appending(path: "ModelResources/Multilingual"), scratch: scratch)
  }

  static func check(
    _ profile: EmojiModelResourceValidation.Profile, source: URL, scratch: URL
  ) async throws {
    let files = FileManager.default
    let flat = scratch.appending(path: profile.model)
    try files.createDirectory(at: flat, withIntermediateDirectories: true)
    for file in try files.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
    where file.pathExtension != "mlpackage" {
      try files.createSymbolicLink(
        at: flat.appending(path: file.lastPathComponent), withDestinationURL: file)
    }
    let compiled = try await MLModel.compileModel(
      at: source.appending(path: profile.model + ".mlpackage"))
    defer { try? files.removeItem(at: compiled) }
    try files.copyItem(at: compiled, to: flat.appending(path: profile.model + ".mlmodelc"))

    for directory in [source, flat] {
      switch profile {
      case .miniLM:
        let tokenizer = try EmojiMiniLMTokenizer(
          vocabularyURL: directory.appending(path: "vocab.txt"))
        let provider = EmojiMiniLMSearchProvider(resourceDirectory: directory)
        try await verify(
          directory.appending(path: "parity.json"),
          tokens: { try tokenizer.tokenIDs(for: $0) },
          embedding: { try await provider.embedding(for: $0) },
          matches: { try await provider.matches(for: $0, ranking: .nearest(limit: 6)) })
      case .multilingual:
        let tokenizer = try EmojiMultilingualTokenizer(
          vocabularyURL: directory.appending(path: "multilingual-vocab.json"))
        let provider = EmojiMultilingualSearchProvider(resourceDirectory: directory)
        try await verify(
          directory.appending(path: "multilingual-parity.json"),
          tokens: { try tokenizer.tokenIDs(for: "query: " + $0) },
          embedding: { try await provider.embedding(for: $0) },
          matches: { try await provider.matches(for: $0, ranking: .nearest(limit: 6)) })
      }
    }
  }

  static func verify(
    _ fixtures: URL, tokens: (String) throws -> [Int], embedding: (String) async throws -> [Float],
    matches: (String) async throws -> [EmojiSearchMatch]
  ) async throws {
    let probes = try JSONDecoder().decode([Probe].self, from: Data(contentsOf: fixtures))
    for probe in probes {
      if !EmojiSearchInput.accepts(probe.query) {
        do {
          _ = try await embedding(probe.query)
          fatalError("Oversized fixture returned a vector")
        } catch EmojiMiniLMSearchProvider.Failure.invalidInput, EmojiMultilingualSearchProvider
          .Failure.invalidInput
        {
        }
        do {
          _ = try tokens(probe.query)
          fatalError("Oversized fixture returned tokens")
        } catch EmojiMiniLMTokenizer.Failure.invalidInput, EmojiMultilingualTokenizer.Failure
          .invalidInput
        {
        }
        continue
      }
      guard try tokens(probe.query) == probe.tokenIDs else {
        fatalError("Token mismatch: \(probe.query)")
      }
      let vector = try await embedding(probe.query)
      let error = zip(vector, probe.vector).map { abs($0 - $1) }.max() ?? .infinity
      guard error < 0.0001 else { fatalError("Vector mismatch: \(error)") }
      let results = try await matches(probe.query)
      let empty = probe.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      guard results.map(\.id) == (empty ? [] : probe.topIDs) else {
        fatalError("Ranking mismatch: \(probe.query)")
      }
      let scoreError = zip(results, probe.scores).map { abs($0.score - $1) }.max() ?? 0
      guard scoreError < 0.0001 else { fatalError("Score mismatch: \(scoreError)") }
    }
    print("Verified \(probes.count) probes in \(fixtures.path)")
  }
}
