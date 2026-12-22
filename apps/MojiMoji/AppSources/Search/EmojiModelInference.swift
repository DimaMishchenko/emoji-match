import Accelerate
import CoreML
import Foundation

nonisolated enum EmojiModelInference {
  struct Embedding {
    let query: String
    let vector: [Float]
    let tokenCount: Int
  }

  enum Ranking: Equatable {
    case suggestions
    case nearest(limit: Int)

    func indices(
      for scores: [Float], embedding: Embedding, profile: EmojiModelResourceValidation.Profile
    ) -> [Int] {
      if case .nearest(let limit) = self {
        return topIndices(scores, limit: limit)
      }
      guard embedding.tokenCount > 0, !scores.isEmpty else { return [] }
      let miniLM = profile == .miniLM
      let mean = vDSP.mean(scores)
      let peak = vDSP.maximum(scores)
      let lift = peak - mean
      guard lift > 0 else { return [] }
      let query = embedding.query
      let strongLift: Float = miniLM ? 0.32 : 0.06
      if lift < strongLift, miniLM || query.unicodeScalars.allSatisfy(\.isASCII) {
        let length = query.count
        if length == 1 { return [] }
        let wordCount = query.split(whereSeparator: \.isWhitespace).count
        let fragmented = embedding.tokenCount > wordCount * (miniLM ? 1 : 2)
        if fragmented, length > 3 {
          let charactersPerToken = Double(length) / Double(embedding.tokenCount)
          return charactersPerToken > 2.5 ? topIndices(scores, limit: 1) : []
        }
      }
      let variance =
        scores.reduce(Float.zero) { sum, score in
          let delta = score - mean
          return sum + delta * delta
        } / Float(scores.count)
      let noiseFloor = min(3.8 * sqrt(variance), strongLift)
      let cutoff = mean + max(noiseFloor, lift * (miniLM ? 0.72 : 0.78))
      let maximumDrop: Float = miniLM ? 0.16 : 0.014
      let candidates = topIndices(scores, limit: 18)
      for offset in candidates.indices.dropFirst() {
        let score = scores[candidates[offset]]
        let drop = scores[candidates[offset - 1]] - score
        if score < cutoff || (lift > 2 * strongLift && drop > maximumDrop) {
          return Array(candidates.prefix(offset))
        }
      }
      return candidates
    }
  }

  static func scores(matrix: [Float], vector: [Float]) -> [Float] {
    precondition(vector.count == 384 && matrix.count == 1932 * 384)
    let rows = matrix.count / 384
    var scores = [Float](repeating: 0, count: rows)
    vDSP_mmul(matrix, 1, vector, 1, &scores, 1, vDSP_Length(rows), 1, 384)
    return scores
  }

  static func topIndices(_ scores: [Float], limit: Int) -> [Int] {
    guard limit > 0 else { return [] }
    var best: [Int] = []
    best.reserveCapacity(min(limit, scores.count))
    for index in scores.indices {
      let score = scores[index]
      if best.count == limit {
        guard score > scores[best[limit - 1]] else { continue }
        best.removeLast()
      }
      var position = best.count
      while position > 0 && score > scores[best[position - 1]] { position -= 1 }
      best.insert(index, at: position)
    }
    return best
  }

  /// The packaged matrix is contiguous little-endian Float32, in catalog order.
  static func matrix(_ data: Data, rows: Int) throws -> [Float] {
    guard rows == 1932 else { throw EmojiModelResourceValidation.Failure.invalidResources }
    let count = rows * 384
    guard data.count == count * MemoryLayout<Float>.size else {
      throw EmojiModelResourceValidation.Failure.invalidResources
    }
    try Task.checkCancellation()
    var matrix = [Float](repeating: 0, count: count)
    _ = matrix.withUnsafeMutableBytes { data.copyBytes(to: $0) }
    #if _endian(big)
      for i in matrix.indices { matrix[i] = Float(bitPattern: matrix[i].bitPattern.byteSwapped) }
    #endif
    guard matrix.allSatisfy(\.isFinite) else {
      throw EmojiModelResourceValidation.Failure.invalidResources
    }
    try Task.checkCancellation()
    return matrix
  }

  static func features(
    ids: [Int], length: Int, padding: Int32
  ) throws -> MLDictionaryFeatureProvider {
    guard (length == 256 || length == 512), ids.count <= length,
      ids.allSatisfy({ (0...Int(Int32.max)).contains($0) })
    else { throw EmojiModelResourceValidation.Failure.invalidResources }
    let shape: [NSNumber] = [1, NSNumber(value: length)]
    let input = try MLMultiArray(shape: shape, dataType: .int32)
    let mask = try MLMultiArray(shape: shape, dataType: .int32)
    try input.withUnsafeMutableBufferPointer(ofType: Int32.self) { values, strides in
      guard strides.last == 1, values.count >= length else {
        throw EmojiModelResourceValidation.Failure.invalidResources
      }
      for i in 0..<length { values[i] = i < ids.count ? Int32(ids[i]) : padding }
    }
    try mask.withUnsafeMutableBufferPointer(ofType: Int32.self) { values, strides in
      guard strides.last == 1, values.count >= length else {
        throw EmojiModelResourceValidation.Failure.invalidResources
      }
      for i in 0..<length { values[i] = i < ids.count ? 1 : 0 }
    }
    return try MLDictionaryFeatureProvider(dictionary: ["input_ids": input, "attention_mask": mask])
  }

  static func vector(_ output: MLMultiArray) -> [Float] {
    if output.dataType == .float32, output.strides.last?.intValue == 1,
      let values = output.withUnsafeBufferPointer(
        ofType: Float.self,
        { buffer -> [Float]? in
          buffer.count == output.count ? Array(buffer) : nil
        })
    {
      return values
    }
    return (0..<output.count).map { output[$0].floatValue }
  }
}
