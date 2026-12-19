import Foundation
import os

/// Instruments can correlate these fixed events with AppKit, Core Animation
/// and CPU samples. Do not include queries, asset IDs or recipient information.
enum PickerPerformance {
  private static let signposter = OSSignposter(
    subsystem: "com.dimasike.EmojiMatch", category: "Interaction")

  #if DEBUG
    static var traceToStandardError = false
  #endif

  static func mark(_ phase: StaticString) {
    if signposter.isEnabled { signposter.emitEvent(phase) }
    #if DEBUG
      if traceToStandardError {
        let now = DispatchTime.now().uptimeNanoseconds
        FileHandle.standardError.write(Data("Interaction \(now) \(phase)\n".utf8))
      }
    #endif
  }
}
