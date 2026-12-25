import Foundation

nonisolated struct OnboardingProgress: Codable, Equatable {
  enum Step: String, Codable {
    case welcome, mac, languages, cloud, practice, finished
  }

  enum Languages: String, Codable {
    case undecided, downloading, skipped, accepted
  }

  var step: Step = .welcome
  var languages: Languages = .undecided
  var cloud: OnboardingCloudCheckpoint = .intro

  static func load(_ data: Data?) -> Self {
    guard let data, let progress = try? JSONDecoder().decode(Self.self, from: data) else {
      return Self()
    }
    return progress
  }

  var isFinished: Bool { step == .finished }

  mutating func continueAfterMac(offerLanguages: Bool, hasCloud: Bool) {
    if offerLanguages && (languages == .undecided || languages == .downloading) {
      step = .languages
    } else {
      continueToCloud(hasCloud: hasCloud)
    }
  }

  mutating func continueToCloud(hasCloud: Bool) {
    step = hasCloud ? .practice : .cloud
  }

  mutating func startPractice() {
    cloud = .intro
    step = .practice
  }

  mutating func finish() {
    self = Self(step: .finished)
  }
}
