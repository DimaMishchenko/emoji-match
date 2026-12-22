import Foundation

enum MojiMojiNavigationDirection {
  case left
  case right
  case up
  case down
}

struct MojiMojiNavigationState: Equatable, Sendable {
  private(set) var selectedItemID: String?
  private(set) var pendingProvider: EmojiSearchProvider?
  private(set) var expandedProviders: Set<EmojiSearchProvider> = []
  private var preservesTarget = false

  mutating func update(for content: MojiMojiContent, newQuery: Bool, navigating: Bool) {
    if newQuery { expandedProviders.removeAll() }
    if !newQuery, let pendingProvider,
      content.sections.contains(where: { $0.provider == pendingProvider })
    {
      selectProvider(pendingProvider, in: content)
      return
    }
    pendingProvider = nil
    let layout = content.navigationLayout
    let keepsSelection = !newQuery && (navigating || preservesTarget)
    if keepsSelection {
      clampSelection(in: layout)
    } else {
      selectedItemID = defaultItem(in: layout)?.id
    }
    preservesTarget =
      selectedItemID != nil
      && (keepsSelection || content.hasLeadingMatch || layout.firstLocalItem == nil)
  }

  mutating func selectProvider(_ provider: EmojiSearchProvider, in content: MojiMojiContent) {
    guard let section = content.sections.first(where: { $0.provider == provider }) else { return }
    selectedItemID = section.items.first?.id
    pendingProvider = selectedItemID == nil ? provider : nil
    preservesTarget = selectedItemID != nil
  }

  mutating func selectItemID(_ selectedItemID: String?) {
    pendingProvider = nil
    self.selectedItemID = selectedItemID
  }

  mutating func resetSelection(in layout: MojiMojiNavigationLayout) {
    pendingProvider = nil
    selectedItemID = layout.items.first?.id
  }

  private func defaultItem(in layout: MojiMojiNavigationLayout) -> MojiMojiItem? {
    layout.firstLocalItem ?? layout.items.first
  }

  mutating func clampSelection(in layout: MojiMojiNavigationLayout) {
    pendingProvider = nil
    guard let position = layout.position(of: selectedItemID) else {
      resetSelection(in: layout)
      return
    }
    if let provider = layout.additionalCloudRows[position.row] {
      expandedProviders.insert(provider)
    }
  }

  mutating func toggleExpansion(
    for provider: EmojiSearchProvider, in layout: MojiMojiNavigationLayout
  ) {
    guard layout.additionalCloudRows.values.contains(provider) else { return }
    guard expandedProviders.remove(provider) != nil else {
      expandedProviders.insert(provider)
      return
    }
    guard let position = layout.position(of: selectedItemID),
      layout.additionalCloudRows[position.row] == provider
    else { return }
    var firstRow = position.row
    while layout.additionalCloudRows[firstRow] == provider { firstRow -= 1 }
    selectedItemID = layout.rows[firstRow][position.column].id
    preservesTarget = true
  }

  mutating func move(
    _ direction: MojiMojiNavigationDirection,
    in layout: MojiMojiNavigationLayout
  ) -> Bool {
    pendingProvider = nil
    guard let current = layout.position(of: selectedItemID) else {
      resetSelection(in: layout)
      return selectedItemID != nil
    }
    let next = layout.position(
      moving: direction, from: current, expandedProviders: expandedProviders)
    let nextID = layout.rows[next.row][next.column].id
    if let provider = layout.additionalCloudRows[next.row] {
      expandedProviders.insert(provider)
    }
    let didMove = nextID != selectedItemID
    selectedItemID = nextID
    return didMove
  }

  func returnTargetID(in layout: MojiMojiNavigationLayout) -> String? {
    guard pendingProvider == nil else { return nil }
    return selectedItemID ?? defaultItem(in: layout)?.id
  }

  func resolvedSelection(in layout: MojiMojiNavigationLayout) -> EmojiSelection? {
    guard let position = layout.position(of: returnTargetID(in: layout)) else { return nil }
    guard layout.isVisible(row: position.row, expanding: expandedProviders) else { return nil }
    return layout.rows[position.row][position.column].selection
  }
}

struct MojiMojiNavigationLayout: Equatable, Sendable {
  let rows: [[MojiMojiItem]]
  let items: [MojiMojiItem]
  let firstLocalItem: MojiMojiItem?
  private(set) var additionalCloudRows: [Int: EmojiSearchProvider] = [:]

  func isVisible(row: Int, expanding providers: Set<EmojiSearchProvider>) -> Bool {
    guard let provider = additionalCloudRows[row] else { return true }
    return providers.contains(provider)
  }

  init(rows: [[MojiMojiItem]]) {
    self.rows = rows.filter { !$0.isEmpty }
    items = self.rows.flatMap { $0 }
    firstLocalItem = items.first
  }

  init(sections: [MojiMojiContent.Section], columnCount: Int) {
    var rows: [[MojiMojiItem]] = []
    var firstLocal: MojiMojiItem?
    for section in sections where !section.items.isEmpty {
      let sectionRows = Self.rows(for: section.items, columnCount: columnCount)
      if let provider = section.provider, provider.isOnline {
        for offset in sectionRows.indices.dropFirst() {
          additionalCloudRows[rows.count + offset] = provider
        }
      } else if firstLocal == nil {
        firstLocal = sectionRows.first?.first
      }
      rows += sectionRows
    }
    self.rows = rows
    items = rows.flatMap { $0 }
    firstLocalItem = firstLocal
  }

  init(items: [MojiMojiItem], columnCount: Int) {
    self.rows = Self.rows(for: items, columnCount: columnCount)
    self.items = columnCount > 0 ? items : []
    firstLocalItem = self.items.first
  }

  struct RowID: Hashable {
    let section: String
    let index: Int
  }

  static func rowID(containing id: String, in sections: [MojiMojiContent.Section]) -> RowID? {
    for section in sections {
      if let index = section.items.firstIndex(where: { $0.id == id }) {
        return RowID(section: section.id, index: index / EmojiPickerMetrics.columnCount)
      }
    }
    return nil
  }

  private static func rows(for items: [MojiMojiItem], columnCount: Int) -> [[MojiMojiItem]] {
    guard columnCount > 0 else { return [] }
    return stride(from: 0, to: items.count, by: columnCount)
      .map { start in
        Array(items[start..<min(start + columnCount, items.count)])
      }
  }
}

private extension MojiMojiNavigationLayout {
  func position(of itemID: String?) -> (row: Int, column: Int)? {
    guard let itemID else { return nil }
    for (rowIndex, row) in rows.enumerated() {
      if let columnIndex = row.firstIndex(where: { $0.id == itemID }) {
        return (rowIndex, columnIndex)
      }
    }
    return nil
  }

  func position(
    moving direction: MojiMojiNavigationDirection,
    from position: (row: Int, column: Int), expandedProviders: Set<EmojiSearchProvider>
  ) -> (row: Int, column: Int) {
    let (row, column) = position
    switch direction {
    case .left:
      if column == 0, additionalCloudRows[row] != nil {
        return (row - 1, rows[row - 1].count - 1)
      }
      return (row, max(0, column - 1))
    case .right:
      if column == rows[row].count - 1, additionalCloudRows[row + 1] != nil {
        return (row + 1, 0)
      }
      return (row, min(rows[row].count - 1, column + 1))
    case .up, .down:
      let step = direction == .up ? -1 : 1
      var next = row + step
      while rows.indices.contains(next) {
        if isVisible(row: next, expanding: expandedProviders) {
          return (next, min(column, rows[next].count - 1))
        }
        next += step
      }
      return position
    }
  }
}
