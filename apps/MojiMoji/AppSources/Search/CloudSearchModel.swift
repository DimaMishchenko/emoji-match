import Foundation

nonisolated struct CloudSearchModel: Identifiable, Equatable, Sendable {
  static let luna = "gpt-6-luna"
  static let sol = "gpt-6.2-sol"
  static let haiku = "claude-haiku-5-5"

  static func recommended(in models: [Self]) -> [Self] {
    [luna, sol].compactMap { id in models.first { $0.id == id } }
  }

  static func preferred(in models: [Self]) -> Self? {
    recommended(in: models).first ?? models.first
  }

  var recommendation: String? {
    switch id {
    case Self.luna: "Low cost"
    case Self.sol: "More accurate"
    default: nil
    }
  }

  let id: String
  let name: String
  private let serviceTiers: Set<String>
  let supportsLowEffort: Bool

  init(id: String, name: String, serviceTiers: [String] = [], supportsLowEffort: Bool = false) {
    self.id = id
    self.name = name
    self.supportsLowEffort = supportsLowEffort
    self.serviceTiers = Set(serviceTiers)
  }

  init(apiID: String, name: String, lowEffort: Bool = false) {
    let tiers: [String]
    switch apiID {
    case Self.sol, "gpt-6.2-astra", "gpt-6-astra", "gpt-6.1-sol":
      tiers = ["fast", "ultrafast"]
    case Self.luna, "gpt-6.1-terra", "gpt-6.3-astra",
      "claude-fable-5-2", "claude-mythos-5-2", "claude-opus-5-5":
      tiers = ["fast"]
    default: tiers = []
    }
    self.init(id: apiID, name: name, serviceTiers: tiers, supportsLowEffort: lowEffort)
  }

  var speeds: [SearchResponseSpeed] {
    var choices: [SearchResponseSpeed] = [.standard]
    if serviceTier(for: .fast) != nil { choices.append(.fast) }
    if serviceTier(for: .ultrafast) != nil { choices.append(.ultrafast) }
    return choices
  }

  func serviceTier(for speed: SearchResponseSpeed) -> String? {
    guard speed != .standard else { return nil }
    if serviceTiers.contains(speed.rawValue) { return speed.rawValue }
    if speed == .fast, serviceTiers.contains("priority") { return "priority" }
    return nil
  }
}
