import CoreFoundation
import Foundation
import Testing

@testable import AccessibilitySupport

@Suite struct TextAnchorHeuristicsTests {
  @Test func plausibleInsertionPointLineAcceptsReasonableValues() {
    #expect(FocusedTextAnchorHeuristics.isPlausibleInsertionPointLine(0))
    #expect(FocusedTextAnchorHeuristics.isPlausibleInsertionPointLine(42))
    #expect(
      FocusedTextAnchorHeuristics.isPlausibleInsertionPointLine(
        FocusedTextAnchorHeuristics.maximumPlausibleInsertionPointLine
      )
    )
  }

  @Test func plausibleInsertionPointLineRejectsBogusSentinels() {
    #expect(!FocusedTextAnchorHeuristics.isPlausibleInsertionPointLine(-1))
    #expect(!FocusedTextAnchorHeuristics.isPlausibleInsertionPointLine(.max))
  }

  @Test func candidateCharacterRangesIncludePreviousCharacterWhenPossible() {
    let ranges = FocusedTextAnchorHeuristics.candidateCharacterRanges(
      for: CFRange(location: 4, length: 0)
    )

    #expect(rangeDescriptions(ranges) == ["3:1", "4:1"])
  }

  @Test func candidateCharacterRangesAtDocumentStartSkipNegativeRange() {
    let ranges = FocusedTextAnchorHeuristics.candidateCharacterRanges(
      for: CFRange(location: 0, length: 0)
    )

    #expect(rangeDescriptions(ranges) == ["0:1"])
  }

  @Test func candidateCharacterRangesRejectUnknownSelection() {
    let ranges = FocusedTextAnchorHeuristics.candidateCharacterRanges(
      for: CFRange(location: kCFNotFound, length: 0)
    )

    #expect(ranges.isEmpty)
  }

  @Test func insertionIndexRejectsOutOfBoundsSelection() {
    let textLength = 5

    #expect(
      FocusedTextAnchorHeuristics.insertionIndex(
        in: textLength,
        for: CFRange(location: 99, length: 0)
      ) == nil
    )
    #expect(
      FocusedTextAnchorHeuristics.insertionIndex(
        in: textLength,
        for: CFRange(location: 2, length: 2)
      ) == 4
    )
  }

  @Test func malformedRangesAreRejectedWithoutOverflow() {
    for range in [
      CFRange(location: -2, length: 0), CFRange(location: 0, length: -1),
      CFRange(location: Int.max, length: 1), CFRange(location: 1, length: Int.max)
    ] {
      #expect(!FocusedTextAnchorHeuristics.isValidRange(range))
      #expect(FocusedTextAnchorHeuristics.candidateCharacterRanges(for: range).isEmpty)
      #expect(FocusedTextAnchorHeuristics.insertionIndex(in: 5, for: range) == nil)
    }
  }

  @Test func selectedTextDoesNotProduceAdjacentCaretGuesses() {
    #expect(
      FocusedTextAnchorHeuristics.candidateCharacterRanges(
        for: CFRange(location: 2, length: 3)
      )
      .isEmpty)
  }

  @Test func zeroWidthCaretBoundsAreUsable() {
    #expect(
      FocusedTextAnchorHeuristics.isUsableTextBounds(
        CGRect(x: 10, y: 10, width: 0, height: 18)))
  }

  @Test func nonfiniteAndNegativeGeometryIsRejected() {
    for rect in [
      CGRect(x: CGFloat.nan, y: 0, width: 1, height: 18),
      CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 18),
      CGRect(x: 0, y: 0, width: -1, height: 18),
      CGRect(x: 0, y: 0, width: 1, height: 0),
      CGRect(x: 0, y: 0, width: 1, height: -18)
    ] {
      #expect(!FocusedTextAnchorHeuristics.isUsableTextBounds(rect))
    }
  }

  @Test func insertionIndexRejectsUnknownSelection() {
    let textLength = 5

    #expect(
      FocusedTextAnchorHeuristics.insertionIndex(
        in: textLength,
        for: CFRange(location: kCFNotFound, length: 0)
      ) == nil
    )
  }

  @Test func columnUsesOnlyValidatedUTF16OffsetsInsideTheCurrentLine() {
    let line = CFRange(location: 6, length: 5)
    #expect(FocusedTextAnchorHeuristics.column(at: 6, in: line, textLength: 11) == 0)
    #expect(FocusedTextAnchorHeuristics.column(at: 9, in: line, textLength: nil) == 3)
    #expect(FocusedTextAnchorHeuristics.column(at: 11, in: line, textLength: 11) == 5)
    #expect(FocusedTextAnchorHeuristics.column(at: 5, in: line, textLength: 11) == nil)
    #expect(FocusedTextAnchorHeuristics.column(at: 12, in: line, textLength: 12) == nil)
    #expect(FocusedTextAnchorHeuristics.column(at: 6, in: line, textLength: 8) == nil)
    #expect(
      FocusedTextAnchorHeuristics.column(
        at: 6, in: CFRange(location: 5, length: .max), textLength: nil) == nil)
  }

  @Test func horizontalInsetUsesLeadingAccessoryTrailingEdge() {
    #expect(
      FocusedTextAnchorHeuristics.horizontalInset(
        baseInset: 12,
        elementMinX: 20,
        leadingAccessoryTrailingEdge: 56
      ) == 44
    )
  }

  @Test func horizontalInsetCapsLargeAccessoryValues() {
    #expect(
      FocusedTextAnchorHeuristics.horizontalInset(
        baseInset: 12,
        elementMinX: 20,
        leadingAccessoryTrailingEdge: 200
      ) == FocusedTextAnchorHeuristics.maximumEstimatedAccessoryTextInset
    )
  }
}

private func rangeDescriptions(_ ranges: [CFRange]) -> [String] {
  ranges.map { "\($0.location):\($0.length)" }
}
