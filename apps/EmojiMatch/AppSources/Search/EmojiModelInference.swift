import CoreML
import Foundation

nonisolated enum EmojiModelInference {
  /// Only the first six results are shown. Maintain that short, stable prefix as we
  /// scan the catalog, without sorting or allocating an array of all 1,932 indices.
  static func topSix(_ scores: [Float]) -> [Int] {
    var best: [Int] = []
    best.reserveCapacity(6)
    for index in scores.indices {
      let score = scores[index]
      if best.count == 6 {
        guard score > scores[best[5]] else { continue }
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
