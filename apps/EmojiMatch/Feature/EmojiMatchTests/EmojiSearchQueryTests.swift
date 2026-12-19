import Foundation
import Testing

@testable import EmojiMatch

struct EmojiSearchQueryTests {
  @Test func exactCharacterBoundaryAndOversizedRawRequests() {
    let limit = EmojiSearchQuery.maximumCharacters
    #expect(limit == 256)
    #expect(EmojiSearchQuery.accepts(String(repeating: "a", count: limit)))
    #expect(!EmojiSearchQuery.accepts(String(repeating: "a", count: limit + 1)))
    #expect(!EmojiSearchQuery.accepts(String(repeating: " ", count: 100_000)))
    #expect(EmojiSearchQuery.normalized("  coffee \n") == "coffee")
    #expect(EmojiSearchQuery.normalized(String(repeating: " ", count: limit) + "cat") == nil)
  }

  @Test(arguments: ["e\u{301}", "👩🏿‍🔬", "👨‍👩‍👧‍👦", "🇨🇿", "क", "猫"])
  func capsWholeCharactersWithoutSplittingSequences(_ character: String) {
    let value = String(repeating: character, count: 257)
    let limited = EmojiSearchQuery.limited(value)
    #expect(limited == String(repeating: character, count: 256))
    #expect(EmojiSearchQuery.accepts(limited))
    #expect(!EmojiSearchQuery.accepts(value))
  }

  @Test func pathologicalSingleCharacterStillRespectsScalarAndByteBounds() {
    let value = "a" + String(repeating: "\u{301}", count: 8_000)
    #expect(value.count == 1)
    #expect(!EmojiSearchQuery.accepts(value))
    #expect(EmojiSearchQuery.limited(value).isEmpty)
  }

  @Test func pasteAtEndUsesRemainingCapacity() {
    let original = String(repeating: "a", count: 250)
    #expect(
      EmojiSearchQuery.edit(
        previous: original, range: NSRange(location: 250, length: 0), replacement: "0123456789"
      )
      .text
        == original + "012345")
  }

  @Test func insertionAtCapacityDoesNotDeleteTheExistingSuffix() {
    let original = String(repeating: "a", count: 128) + String(repeating: "b", count: 128)
    let edit = EmojiSearchQuery.edit(
      previous: original, range: NSRange(location: 128, length: 0), replacement: "cat")
    #expect(edit.text == original)
    #expect(edit.selection == NSRange(location: 128, length: 0))
  }

  @Test func replacementUsesFreedCapacityAndDeletionAlwaysWorks() {
    let prefix = String(repeating: "a", count: 125)
    let suffix = String(repeating: "b", count: 125)
    let original = prefix + "123456" + suffix
    #expect(
      EmojiSearchQuery.edit(
        previous: original, range: NSRange(location: 125, length: 6), replacement: "abcdefghij"
      )
      .text
        == prefix + "abcdef" + suffix)
    #expect(
      EmojiSearchQuery.edit(
        previous: original, range: NSRange(location: 125, length: 6), replacement: ""
      )
      .text
        == prefix + suffix)
  }

  @Test func selectedReplacementIsNotConfusedWithIdenticalSurroundingText() {
    let original = String(repeating: "a", count: 256)
    let edit = EmojiSearchQuery.edit(
      previous: original, range: NSRange(location: 0, length: 1), replacement: "ba")
    #expect(edit.text == "b" + String(repeating: "a", count: 255))
    #expect(edit.selection == NSRange(location: 1, length: 0))
  }

  @Test func oversizedMarkedTextCommitPreservesBothSurroundingSides() {
    let prefix = String(repeating: "a", count: 128)
    let suffix = String(repeating: "b", count: 128)
    let marked = String(repeating: "に", count: 100)
    let edit = EmojiSearchQuery.edit(
      previous: prefix + marked + suffix,
      range: NSRange(location: 128, length: marked.utf16.count), replacement: "日本")
    #expect(edit.text == prefix + suffix)
    #expect(edit.selection == NSRange(location: 128, length: 0))
  }

  @Test func unicodeEditReturnsUTF16CursorAfterWholeAcceptedGraphemes() {
    let prefix = String(repeating: "😀", count: 127)
    let suffix = String(repeating: "猫", count: 127)
    let original = prefix + "ab" + suffix
    let edit = EmojiSearchQuery.edit(
      previous: original, range: NSRange(location: prefix.utf16.count, length: 2),
      replacement: "👩🏿‍🔬🇨🇿猫")
    #expect(edit.text == prefix + "👩🏿‍🔬🇨🇿" + suffix)
    #expect(edit.selection == NSRange(location: (prefix + "👩🏿‍🔬🇨🇿").utf16.count, length: 0))
    let invalid = EmojiSearchQuery.edit(
      previous: "😀", range: NSRange(location: 1, length: 0), replacement: "a")
    #expect(invalid.text == "😀")
    #expect(invalid.selection == NSRange(location: 2, length: 0))
  }

  @Test func hugePrefillOrPasteStopsAtTheSameLimit() {
    let value = String(repeating: "coffee ", count: 10_000)
    #expect(EmojiSearchQuery.limited(value) == String(value.prefix(256)))
    #expect(
      EmojiSearchQuery.edit(
        previous: "", range: NSRange(location: 0, length: 0), replacement: value
      )
      .text == String(value.prefix(256)))
  }
}
