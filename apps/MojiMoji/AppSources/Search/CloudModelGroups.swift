import Foundation

nonisolated struct CloudModelGroups {
  let recommended: [CloudSearchModel]
  let other: [CloudSearchModel]
  let older: [CloudSearchModel]

  init(_ models: [CloudSearchModel], selectedID: String?) {
    var latest: [String: Release] = [:]
    for model in models where !model.retiring {
      let release = Release(model)
      if let current = latest[release.line], !release.isNewer(than: current) { continue }
      latest[release.line] = release
    }

    let current = Set(latest.values.map(\.id))
    let featured = CloudSearchModel.recommended(in: models.filter { current.contains($0.id) })
    let featuredIDs = Set(featured.map(\.id))
    recommended = featured
    other = models.filter {
      !featuredIDs.contains($0.id) && (current.contains($0.id) || $0.id == selectedID)
    }
    older = models.filter { !current.contains($0.id) && $0.id != selectedID }
  }

  private struct Release {
    let id: String
    let line: String
    let released: Date?
    let version: String
    let snapshot: String?

    init(_ model: CloudSearchModel) {
      id = model.id
      released = model.released
      if let family = model.line, !family.isEmpty {
        line = family
        version = ""
        snapshot = nil
        return
      }

      let date = model.id.firstMatch(of: /-(\d{4}-\d{2}-\d{2})$/)
      let base = date.map { String(model.id[..<$0.range.lowerBound]) } ?? model.id
      if let match = base.wholeMatch(of: /(gpt-|o)(\d+(?:\.\d+)?)o?(-[a-z0-9.-]+)?/) {
        line = String(match.1) + String(match.3 ?? "")
        version = String(match.2)
        snapshot = date.map { String($0.1) }
      } else {
        line = model.id
        version = ""
        snapshot = nil
      }
    }

    func isNewer(than other: Self) -> Bool {
      if let released, let previous = other.released { return released > previous }
      let order = version.compare(other.version, options: .numeric)
      if order != .orderedSame { return order == .orderedDescending }
      if let snapshot, let previous = other.snapshot { return snapshot > previous }
      return snapshot == nil && other.snapshot != nil
    }
  }
}
