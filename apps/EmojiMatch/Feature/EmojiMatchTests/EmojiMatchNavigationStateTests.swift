import Foundation
import SwiftUI
import Testing

@testable import EmojiMatch

@Suite struct EmojiMatchNavigationStateTests {
  @Test(arguments: [1, 5, 6, 7, 10, EmojiCatalogMapping.maximumOnlineMatches])
  func horizontalMovementRevealsExtraCloudMatchesAndKeepsTheFirstRow(count: Int) {
    let items = makeLayout(rowCounts: [count]).items
    let sections = [
      EmojiMatchContent.Section(
        id: "luna", title: "", symbolName: "", items: items, provider: .luna)
    ]
    let layout = EmojiMatchNavigationLayout(sections: sections, columnCount: 6)
    #expect(layout.rows.count == (count > 6 ? 2 : 1))
    #expect(layout.rows.first == Array(items.prefix(6)))
    var state = EmojiMatchNavigationState()
    state.resetSelection(in: layout)
    for (index, item) in items.enumerated() {
      if index > 0 {
        let moved = state.move(.right, in: layout)
        #expect(moved)
      }
      #expect(state.expandedProviders.contains(.luna) == (index >= 6))
      #expect(layout.isVisible(row: 0, expanding: state.expandedProviders))
      #expect(layout.isVisible(row: index / 6, expanding: state.expandedProviders))
      #expect(state.resolvedSelection(in: layout) == item.selection)
      #expect(
        EmojiMatchNavigationLayout.rowID(containing: item.id, in: sections)?.index == index / 6)
    }
    let atEnd = state.move(.right, in: layout)
    #expect(!atEnd)
    for item in items.dropLast().reversed() {
      let moved = state.move(.left, in: layout)
      #expect(moved)
      #expect(state.expandedProviders.contains(.luna) == (count > 6))
      #expect(state.resolvedSelection(in: layout) == item.selection)
    }
    let atStart = state.move(.left, in: layout)
    #expect(!atStart)
    state.toggleExpansion(for: .luna, in: layout)
    #expect(state.expandedProviders.isEmpty)
    #expect(state.selectedItemID == items.first?.id)
  }

  @Test func collapsingMovesOnlyAHiddenSelectionToTheSameColumnAbove() {
    let items = makeLayout(rowCounts: [10]).items
    let layout = EmojiMatchNavigationLayout(
      sections: [.init(id: "luna", title: "", symbolName: "", items: items, provider: .luna)],
      columnCount: 6)
    var state = EmojiMatchNavigationState()
    for (index, item) in items.enumerated() {
      state.selectItemID(items[index % 6].id)
      state.toggleExpansion(for: .luna, in: layout)
      #expect(state.selectedItemID == items[index % 6].id)
      state.selectItemID(item.id)
      state.toggleExpansion(for: .luna, in: layout)
      #expect(state.expandedProviders.isEmpty)
      #expect(state.selectedItemID == items[index % 6].id)
      #expect(state.resolvedSelection(in: layout) == items[index % 6].selection)
    }
  }

  @Test func returnUsesTheVisibleDefaultAndCannotSubmitAHiddenOrMissingItem() {
    let rows = makeLayout(rowCounts: [9, 3]).rows
    let layout = EmojiMatchNavigationLayout(
      sections: [
        .init(id: "luna", title: "", symbolName: "", items: rows[0], provider: .luna),
        .init(id: "local", title: "", symbolName: "", items: rows[1])
      ], columnCount: 6)
    var state = EmojiMatchNavigationState()
    #expect(state.returnTargetID(in: layout) == rows[1][0].id)
    #expect(state.resolvedSelection(in: layout) == rows[1][0].selection)
    state.selectItemID(rows[0][7].id)
    #expect(state.resolvedSelection(in: layout) == nil)
    state.clampSelection(in: layout)
    #expect(state.expandedProviders == [.luna])
    #expect(state.resolvedSelection(in: layout) == rows[0][7].selection)
    state.selectItemID("removed")
    #expect(state.resolvedSelection(in: layout) == nil)
  }

  @Test func verticalMovementFollowsVisibleRowsAcrossIndependentDisclosures() {
    let rows = makeLayout(rowCounts: [10, 12, 8]).rows
    let sections = [
      EmojiMatchContent.Section(
        id: "plan", title: "", symbolName: "", items: rows[0], provider: .chatGPT),
      .init(id: "luna", title: "", symbolName: "", items: [], provider: .luna, isLoading: true),
      .init(id: "haiku", title: "", symbolName: "", items: rows[1], provider: .anthropic),
      .init(id: "local", title: "", symbolName: "", items: rows[2])
    ]
    let layout = EmojiMatchNavigationLayout(sections: sections, columnCount: 6)
    #expect(layout.rows.map(\.count) == [6, 4, 6, 6, 6, 2])
    var state = EmojiMatchNavigationState()
    state.selectItemID(rows[2][5].id)
    state.toggleExpansion(for: .chatGPT, in: layout)
    state.toggleExpansion(for: .luna, in: layout)
    #expect(state.selectedItemID == rows[2][5].id)
    #expect(state.expandedProviders == [.chatGPT])
    for (direction, expected) in [
      (EmojiMatchNavigationDirection.up, rows[1][5]), (.up, rows[0][9]),
      (.up, rows[0][3]), (.down, rows[0][9]), (.down, rows[1][3]),
      (.down, rows[2][3]), (.down, rows[2][7])
    ] {
      let moved = state.move(direction, in: layout)
      #expect(moved)
      #expect(state.selectedItemID == expected.id)
    }
    state.toggleExpansion(for: .anthropic, in: layout)
    #expect(state.expandedProviders == [.chatGPT, .anthropic])
    state.toggleExpansion(for: .chatGPT, in: layout)
    #expect(state.expandedProviders == [.anthropic])
    state.resetSelection(in: layout)
    #expect(state.selectedItemID == rows[0][0].id)
    for expected in [rows[1][0], rows[1][6], rows[2][0]] {
      let moved = state.move(.down, in: layout)
      #expect(moved)
      #expect(state.resolvedSelection(in: layout) == expected.selection)
    }
  }

  @Test func verticalMovementAtTheBottomStopsBeforeCollapsedResults() {
    let items = makeLayout(rowCounts: [7]).items
    let layout = EmojiMatchNavigationLayout(
      sections: [.init(id: "plan", title: "", symbolName: "", items: items, provider: .chatGPT)],
      columnCount: 6)
    var state = EmojiMatchNavigationState()
    state.selectItemID(items[5].id)
    let moved = state.move(.down, in: layout)
    #expect(!moved)
    #expect(state.selectedItemID == items[5].id)
    state.toggleExpansion(for: .chatGPT, in: layout)
    let advanced = state.move(.down, in: layout)
    #expect(advanced)
    #expect(state.selectedItemID == items[6].id)
    let atBottom = state.move(.down, in: layout)
    #expect(!atBottom)
  }

  @Test func resetSelectionDefaultsToFirstItem() {
    var state = EmojiMatchNavigationState()
    let layout = makeLayout(rowCounts: [3])

    state.resetSelection(in: layout)

    #expect(state.selectedItemID == layout.items.first?.id)
    #expect(state.resolvedSelection(in: layout) == layout.items.first?.selection)
  }

  @Test func scrollAnchorBelongsToTheSelectedRowAcrossPartialSections() {
    let rows = makeLayout(rowCounts: [2, 6, 4]).rows
    let sections = [
      EmojiMatchContent.Section(id: "first", title: "", symbolName: "", items: rows[0]),
      EmojiMatchContent.Section(id: "next", title: "", symbolName: "", items: rows[1] + rows[2])
    ]
    for (index, row) in rows.enumerated() {
      let expected = EmojiMatchNavigationLayout.RowID(
        section: index == 0 ? "first" : "next", index: index == 2 ? 1 : 0)
      for item in row {
        #expect(EmojiMatchNavigationLayout.rowID(containing: item.id, in: sections) == expected)
      }
    }
    #expect(EmojiMatchNavigationLayout.rowID(containing: "removed", in: sections) == nil)
  }

  @Test func horizontalMovementClampsAtRowEdges() {
    var state = EmojiMatchNavigationState()
    let layout = makeLayout(rowCounts: [6, 6])

    state.selectItemID(layout.rows[0][5].id)
    let movedRight = state.move(.right, in: layout)
    #expect(!movedRight)
    #expect(state.selectedItemID == layout.rows[0][5].id)

    state.selectItemID(layout.rows[1][0].id)
    let movedLeft = state.move(.left, in: layout)
    #expect(!movedLeft)
    #expect(state.selectedItemID == layout.rows[1][0].id)
  }

  @Test func verticalMovementPreservesColumnAndClampsInPartialRow() {
    var state = EmojiMatchNavigationState()
    let layout = makeLayout(rowCounts: [6, 3])

    state.selectItemID(layout.rows[0][1].id)
    let movedDown = state.move(.down, in: layout)
    #expect(movedDown)
    #expect(state.selectedItemID == layout.rows[1][1].id)

    state.selectItemID(layout.rows[0][5].id)
    let movedDownToPartialRow = state.move(.down, in: layout)
    #expect(movedDownToPartialRow)
    #expect(state.selectedItemID == layout.rows[1][2].id)

    let movedUp = state.move(.up, in: layout)
    #expect(movedUp)
    #expect(state.selectedItemID == layout.rows[0][2].id)
  }

  @Test func verticalMovementCrossesIndependentVisualSectionsByRow() {
    var state = EmojiMatchNavigationState()
    let layout = makeLayout(rowCounts: [2, 6, 4])

    state.selectItemID(layout.rows[0][1].id)
    let movedToNextSection = state.move(.down, in: layout)
    #expect(movedToNextSection)
    #expect(state.selectedItemID == layout.rows[1][1].id)

    state.selectItemID(layout.rows[1][5].id)
    let movedToPartialSection = state.move(.down, in: layout)
    #expect(movedToPartialSection)
    #expect(state.selectedItemID == layout.rows[2][3].id)
  }

  @Test func clampSelectionFallsBackWhenTheCurrentItemDisappears() {
    var state = EmojiMatchNavigationState()
    let originalLayout = makeLayout(rowCounts: [4])
    let nextLayout = EmojiMatchNavigationLayout(rows: [Array(originalLayout.items.dropFirst(2))])

    state.selectItemID(originalLayout.items[1].id)
    state.clampSelection(in: nextLayout)

    #expect(state.selectedItemID == nextLayout.items.first?.id)
  }

  @Test func emptyLayoutsClearSelectionAndIgnoreMovement() {
    var state = EmojiMatchNavigationState()
    let layout = EmojiMatchNavigationLayout(rows: [])

    state.resetSelection(in: layout)
    #expect(state.selectedItemID == nil)
    let didMove = state.move(.right, in: layout)
    #expect(!didMove)
    #expect(state.resolvedSelection(in: layout) == nil)
  }

  @Test func arrowModifierPolicyPreservesTextEditingShortcuts() {
    #expect(EmojiMatchView.handlesArrowModifiers([]))
    #expect(EmojiMatchView.handlesArrowModifiers(.capsLock))
    #expect(EmojiMatchView.handlesArrowModifiers(.numericPad))
    #expect(!EmojiMatchView.handlesArrowModifiers(.shift))
    #expect(!EmojiMatchView.handlesArrowModifiers(.control))
    #expect(!EmojiMatchView.handlesArrowModifiers(.option))
    #expect(!EmojiMatchView.handlesArrowModifiers(.command))
  }
}

private func makeLayout(rowCounts: [Int]) -> EmojiMatchNavigationLayout {
  var index = 0
  let rows = rowCounts.map { count in
    (0..<count)
      .map { _ in
        defer { index += 1 }
        return EmojiMatchItem(
          id: "item-\(index)",
          selection: EmojiSelection(id: "emoji-\(index)", value: "\(index)"),
          accessibilityLabel: "item \(index)"
        )
      }
  }
  return EmojiMatchNavigationLayout(rows: rows)
}
