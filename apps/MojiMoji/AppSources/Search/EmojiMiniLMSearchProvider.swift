import CoreML
import Foundation

actor EmojiMiniLMSearchProvider {
  enum Failure: Error {
    case invalidInput
    case invalidResources
    case invalidEmbedding
  }

  private struct Entry: Decodable {
    let id: String
    let value: String
  }

  private struct Resources {
    let model: MLModel
    let tokenizer: EmojiMiniLMTokenizer
    let catalog: [Entry]
    let matrix: [Float]
  }

  private let resourceDirectory: URL
  private var resources: Resources?
  private var lastEmbedding: EmojiModelInference.Embedding?

  init(resourceDirectory: URL) {
    self.resourceDirectory = resourceDirectory
  }

  func matches(
    for query: String, ranking: EmojiModelInference.Ranking = .suggestions
  ) async throws -> [EmojiSearchMatch] {
    try Task.checkCancellation()
    guard EmojiSearchInput.accepts(query) else { throw Failure.invalidInput }
    guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
    if ranking == .suggestions {
      let letters = query.decomposedStringWithCanonicalMapping.unicodeScalars
      guard letters.contains(where: { $0.isASCII && CharacterSet.alphanumerics.contains($0) })
      else { return [] }
    }
    let embedding = try prediction(for: query)
    guard let resources else { throw Failure.invalidResources }
    let scores = EmojiModelInference.scores(matrix: resources.matrix, vector: embedding.vector)
    try Task.checkCancellation()
    return ranking.indices(for: scores, embedding: embedding, profile: .miniLM)
      .map { index in
        let entry = resources.catalog[index]
        return EmojiSearchMatch(
          id: entry.id, value: entry.value, score: Double(scores[index]))
      }
  }

  func embedding(for query: String) throws -> [Float] {
    try prediction(for: query).vector
  }

  private func prediction(for query: String) throws -> EmojiModelInference.Embedding {
    try Task.checkCancellation()
    guard EmojiSearchInput.accepts(query) else { throw Failure.invalidInput }
    if let lastEmbedding, lastEmbedding.query == query {
      guard lastEmbedding.vector.count == 384, lastEmbedding.vector.allSatisfy(\.isFinite) else {
        throw Failure.invalidEmbedding
      }
      try Task.checkCancellation()
      return lastEmbedding
    }
    let resources = try loadResources()
    let ids = try resources.tokenizer.tokenIDs(for: query)
    let features = try EmojiModelInference.features(ids: ids, length: 256, padding: 0)
    try Task.checkCancellation()
    let prediction = try resources.model.prediction(from: features)
    try Task.checkCancellation()
    guard let output = prediction.featureValue(for: "embedding")?.multiArrayValue,
      output.count == 384
    else {
      throw Failure.invalidEmbedding
    }
    let vector = EmojiModelInference.vector(output)
    guard vector.allSatisfy(\.isFinite) else { throw Failure.invalidEmbedding }
    try Task.checkCancellation()
    let tokens = ids.dropFirst().dropLast()
    let embedding = EmojiModelInference.Embedding(
      query: query, vector: vector, tokenCount: tokens.contains { $0 > 103 } ? tokens.count : 0)
    lastEmbedding = embedding
    return embedding
  }

  func clearQuery() {
    lastEmbedding = nil
  }

  func releaseResources() {
    resources = nil
    clearQuery()
  }

  private func loadResources() throws -> Resources {
    if let resources { return resources }
    do {
      try EmojiModelResourceValidation.validate(directory: resourceDirectory, profile: .miniLM)
    } catch {
      try Task.checkCancellation()
      throw Failure.invalidResources
    }
    let tokenizer = try EmojiMiniLMTokenizer(
      vocabularyURL: resourceDirectory.appending(path: "vocab.txt"))
    let catalog = try JSONDecoder()
      .decode(
        [Entry].self, from: Data(contentsOf: resourceDirectory.appending(path: "catalog.json")))
    let data = try Data(contentsOf: resourceDirectory.appending(path: "index.f32"))
    guard catalog.count == 1932, Set(catalog.map(\.id)).count == 1932,
      data.count == catalog.count * 384 * MemoryLayout<Float>.size
    else { throw Failure.invalidResources }
    let matrix: [Float]
    do {
      matrix = try EmojiModelInference.matrix(data, rows: catalog.count)
    } catch EmojiModelResourceValidation.Failure.invalidResources {
      throw Failure.invalidResources
    }
    let configuration = MLModelConfiguration()
    configuration.computeUnits = .cpuOnly
    let compiled = resourceDirectory.appending(path: "MiniLM.mlmodelc")
    let model: MLModel
    if FileManager.default.fileExists(atPath: compiled.path) {
      model = try MLModel(contentsOf: compiled, configuration: configuration)
    } else {
      let temporary = try MLModel.compileModel(
        at: resourceDirectory.appending(path: "MiniLM.mlpackage"))
      defer { try? FileManager.default.removeItem(at: temporary) }
      model = try MLModel(contentsOf: temporary, configuration: configuration)
    }
    guard let metadata = model.modelDescription.metadata[.creatorDefinedKey] as? [String: String],
      metadata["revision"] == EmojiModelResourceValidation.Profile.miniLM.revision
    else { throw Failure.invalidResources }
    try Task.checkCancellation()
    let loaded = Resources(
      model: model, tokenizer: tokenizer, catalog: catalog,
      matrix: matrix)
    resources = loaded
    return loaded
  }
}
