import AppKit
import CoreText
import Emojis
import Foundation
import Observation

struct EmojiMatchItem: Identifiable, Equatable, Sendable {
  let id: String
  let selection: EmojiSelection
  let accessibilityLabel: String
  var familyBase: EmojiSelection? = nil
}

extension EmojiMatchItem {
  nonisolated static func searchResult(_ result: EmojiSearchResult) -> Self {
    Self(
      id: "search:\(result.id)",
      selection: result.selection,
      accessibilityLabel: result.accessibilityLabel
    )
  }

}

struct EmojiBrowserSection: Identifiable, Sendable {
  let id: String
  let title: LocalizedStringResource
  let symbolName: String
  let items: [EmojiMatchItem]
}

@Observable
final class EmojiBrowserCatalog {
  private(set) var revision: UInt = 0
  private(set) var sections: [EmojiBrowserSection] = []
  private struct SymbolEntry {
    let name: String
    let nameFilter: EmojiTextFingerprint
    let glyphFilter: EmojiTextFingerprint
    let item: EmojiMatchItem
  }
  @ObservationIgnored private var symbolIndex: [SymbolEntry] = []
  private(set) var symbolSections: [EmojiBrowserSection] = []
  private(set) var categoryImages: [String: NSImage] = [:]
  private(set) var loadError: String?
  private var emojisByID: [String: Emoji] = [:]
  private var basesByVariantID: [String: EmojiSelection] = [:]
  @ObservationIgnored private var variantsByBaseID: [String: [EmojiSelection]] = [:]
  @ObservationIgnored private var toneChoices: [ToneKey: EmojiSelection] = [:]
  private struct ToneKey: Hashable {
    let base: String
    let modifier: Unicode.Scalar
  }
  private static var renderSupport: [String: Bool] = [:]
  private static let emojiFont = CTFontCreateWithName("AppleColorEmoji" as CFString, 30, nil)

  private let loader: @MainActor () throws -> [Emoji]
  private let nativeLoader: @MainActor () throws -> [NativeEmojiCategory]
  private let symbolLoader: @MainActor () throws -> [NativeSymbolCategory]

  static let shared = EmojiBrowserCatalog()

  static func prepareForBrowsing() async {
    // Core Text and resource decoding share the index worker's snapshot. Only
    // assemble the AppKit categories here once those resources are ready.
    guard await prepareResources(), !Task.isCancelled else { return }
    _ = shared
  }

  @concurrent nonisolated private static func prepareResources() async -> Bool {
    autoreleasepool { (try? EmojiCatalogMapping.appleEmojis()) != nil }
  }

  var items: [EmojiMatchItem] {
    sections.flatMap(\.items)
  }

  init(
    loadEmojis: (@MainActor () throws -> [Emoji])? = nil,
    loadNativeCategories: @escaping @MainActor () throws -> [NativeEmojiCategory] = {
      try NativeSymbolCatalog.loadEmojiCategories()
    },
    loadSymbols: @escaping @MainActor () throws -> [NativeSymbolCategory] = {
      try NativeSymbolCatalog.load()
    }
  ) {
    loader = loadEmojis ?? { try Self.loadAvailableEmojis() }
    nativeLoader = loadNativeCategories
    symbolLoader = loadSymbols
    reload()
  }
}

extension EmojiBrowserCatalog {
  func symbols(matching query: String, hasStrongKeywords: Bool) -> [EmojiMatchItem] {
    let subject = EmojiSearchNormalization.searchQuery(query)
    guard !subject.isEmpty else { return [] }
    let words = EmojiSearchNormalization.tokens(inNormalized: subject).joined(separator: " ")
    let name = hasStrongKeywords ? " \(words) " : " \(words)"
    let nameFilter = EmojiTextFingerprint(name)
    let glyphFilter = EmojiTextFingerprint(query)
    return symbolIndex.compactMap { symbol in
      if (!words.isEmpty && symbol.nameFilter.mayContain(nameFilter) && symbol.name.contains(name))
        || (symbol.glyphFilter.mayContain(glyphFilter)
          && symbol.item.selection.value.contains(query))
      {
        return symbol.item
      }
      return nil
    }
  }

  func reload() {
    defer { revision &+= 1 }
    symbolIndex = []
    toneChoices = [:]
    do {
      let emojis = try loader()
      let native = (try? nativeLoader()) ?? []
      let symbols = (try? symbolLoader()) ?? []
      sections =
        native.isEmpty ? Self.loadSections(emojis) : Self.loadNativeSections(native, emojis: emojis)
      symbolSections = symbols.map { category in
        EmojiBrowserSection(
          id: category.id, title: LocalizedStringResource(stringLiteral: category.title),
          symbolName: "character",
          items: category.entries.map { selection in
            EmojiMatchItem(
              id: "catalog:\(category.id):\(selection.id)", selection: selection,
              accessibilityLabel: category.descriptionsByID[selection.id] ?? selection.value)
          })
      }
      symbolIndex = symbolSections.flatMap(\.items)
        .map { item in
          let hit = EmojiMatchItem(
            id: "search:\(item.id)", selection: item.selection,
            accessibilityLabel: item.accessibilityLabel)
          let description = EmojiSearchNormalization.normalize(item.accessibilityLabel)
          let words = EmojiSearchNormalization.tokens(inNormalized: description)
          let name = " " + words.joined(separator: " ") + " "
          return SymbolEntry(
            name: name, nameFilter: EmojiTextFingerprint(name),
            glyphFilter: EmojiTextFingerprint(item.selection.value), item: hit)
        }
      categoryImages = [:]
      for category in native { categoryImages[category.id] = category.image }
      for category in symbols { categoryImages[category.id] = category.image }
      if let images = try? NativeSymbolCatalog.loadStickerCategoryImages() {
        categoryImages["imported"] = images.first
        if images.count == 2 { categoryImages["genmoji"] = images[1] }
      }
      emojisByID = Dictionary(uniqueKeysWithValues: emojis.map { ($0.id.rawValue, $0) })
      basesByVariantID = [:]
      variantsByBaseID = [:]
      for emoji in emojis {
        let base = EmojiSelection(id: emoji.id.rawValue, value: emoji.value)
        for variant in emoji.skinToneVariants {
          basesByVariantID[variant.id.rawValue] = base
        }
      }
      loadError = nil
    } catch {
      sections = []
      symbolSections = []
      categoryImages = [:]
      emojisByID = [:]
      basesByVariantID = [:]
      variantsByBaseID = [:]
      loadError = error.localizedDescription
    }
  }

  func base(for selection: EmojiSelection) -> EmojiSelection? {
    guard selection.asset == nil else { return nil }
    if let emoji = emojisByID[selection.id] {
      return EmojiSelection(id: emoji.id.rawValue, value: emoji.value)
    }
    return basesByVariantID[selection.id]
  }

  func hasVariants(for selection: EmojiSelection) -> Bool {
    guard selection.asset == nil else { return false }
    if let emoji = emojisByID[selection.id] { return !emoji.skinToneVariants.isEmpty }
    return basesByVariantID[selection.id] != nil
  }

  func variants(for selection: EmojiSelection) -> [EmojiSelection] {
    guard let base = base(for: selection), let emoji = emojisByID[base.id] else { return [] }
    if let cached = variantsByBaseID[base.id] { return cached }
    let variants =
      [base]
      + emoji.skinToneVariants.compactMap { variant in
        Self.supports(variant.value)
          ? EmojiSelection(id: variant.id.rawValue, value: variant.value) : nil
      }
    variantsByBaseID[base.id] = variants
    return variants
  }

  func label(for variant: EmojiSelection) -> String {
    guard let base = base(for: variant), let emoji = emojisByID[base.id] else {
      return variant.value
    }
    guard let supplied = emoji.skinToneVariants.first(where: { $0.id.rawValue == variant.id })
    else {
      return "\(emoji.localization.name), \(String(localized: "Default")) \(variant.value)"
    }
    let tones = supplied.tones
      .map { tone in
        switch tone {
        case .light: String(localized: "Light skin tone")
        case .mediumLight: String(localized: "Medium-light skin tone")
        case .medium: String(localized: "Medium skin tone")
        case .mediumDark: String(localized: "Medium-dark skin tone")
        case .dark: String(localized: "Dark skin tone")
        }
      }
      .joined(separator: ", ")
    return "\(emoji.localization.name), \(tones) \(variant.value)"
  }

  func preferredItem(
    _ item: EmojiMatchItem, usageStore: EmojiUsageStore, defaultSkinTone: DefaultSkinTone = .yellow
  ) -> EmojiMatchItem {
    guard let base = item.familyBase else { return item }
    let explicit = usageStore.explicitPreferredSelection(for: base)
    if explicit == nil && defaultSkinTone == .yellow { return item }
    let preferred: EmojiSelection?
    if let explicit, variants(for: base).contains(explicit) {
      preferred = explicit
    } else {
      preferred = defaultVariant(for: base, tone: defaultSkinTone)
    }
    guard let preferred else { return item }
    return EmojiMatchItem(
      id: item.id, selection: preferred,
      accessibilityLabel: label(for: preferred), familyBase: base
    )
  }

  func defaultVariant(for base: EmojiSelection, tone: DefaultSkinTone) -> EmojiSelection? {
    guard let modifier = tone.modifier, base.asset == nil, let emoji = emojisByID[base.id],
      !emoji.skinToneVariants.isEmpty
    else { return nil }
    let key = ToneKey(base: base.id, modifier: modifier)
    if let match = toneChoices[key] { return match }
    func structure(_ value: String) -> [Unicode.Scalar] {
      value.unicodeScalars.filter { $0.value != 0xFE0F && !(0x1F3FB...0x1F3FF).contains($0.value) }
    }
    let baseStructure = structure(emoji.value)
    // Resolve only the requested tone. A family can have dozens of mixed variants.
    for variant in emoji.skinToneVariants where variant.value.unicodeScalars.contains(modifier) {
      let scalars = variant.value.unicodeScalars
      guard !scalars.contains(where: { (0x1F3FB...0x1F3FF).contains($0.value) && $0 != modifier }),
        structure(variant.value) == baseStructure, Self.supports(variant.value)
      else { continue }
      let match = EmojiSelection(id: variant.id.rawValue, value: variant.value)
      toneChoices[key] = match
      return match
    }
    return nil
  }

  static func supports(_ value: String) -> Bool {
    if let cached = renderSupport[value] { return cached }
    let font = emojiFont
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: value, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
    )
    guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return false }
    let supported =
      value.count == 1 && !runs.isEmpty
      && runs.allSatisfy { run in
        let count = CTRunGetGlyphCount(run)
        guard count > 0 else { return false }
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
        guard glyphs.allSatisfy({ $0 != 0 }),
          positions.allSatisfy({ abs($0.x) < 0.1 && abs($0.y) < 0.1 })
        else { return false }
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard let runFont = attributes[kCTFontAttributeName] else { return false }
        let name =
          CTFontCopyPostScriptName(unsafeDowncast(runFont as AnyObject, to: CTFont.self)) as String
        return name.contains("AppleColorEmoji")
      }
    renderSupport[value] = supported
    return supported
  }
}

private extension EmojiBrowserCatalog {
  enum Constants {
    static let itemIDPrefix = "catalog"
  }

  static func normalizedValue(_ value: String) -> String {
    String(value.unicodeScalars.filter { $0.value != 0xFE0F }.map(Character.init))
  }

  static func loadNativeSections(
    _ categories: [NativeEmojiCategory], emojis: [Emoji]
  ) -> [EmojiBrowserSection] {
    let exact = Dictionary(grouping: emojis, by: \.value)
    let normalized = Dictionary(grouping: emojis, by: { normalizedValue($0.value) })
    return categories.enumerated()
      .map { index, category in
        EmojiBrowserSection(
          id: category.id, title: LocalizedStringResource(stringLiteral: category.title),
          symbolName: Group.all.indices.contains(index)
            ? Group.all[index].symbolName : "face.smiling",
          items: category.values.map { value in
            let emoji = exact[value]?.first ?? normalized[normalizedValue(value)]?.first
            let id =
              emoji?.id.rawValue
              ?? value.unicodeScalars.map { String($0.value, radix: 16).uppercased() }
              .joined(separator: "-")
            let selection = EmojiSelection(id: id, value: value)
            return EmojiMatchItem(
              id: "\(Constants.itemIDPrefix):\(category.id):\(id)", selection: selection,
              accessibilityLabel: emoji?.localization.name ?? value,
              familyBase: emoji.map { EmojiSelection(id: $0.id.rawValue, value: $0.value) })
          })
      }
  }

  static func loadSections(_ fetchedEmojis: [Emoji]) -> [EmojiBrowserSection] {
    let lookup = Dictionary(grouping: fetchedEmojis, by: \.group)

    return Group.all.compactMap { group -> EmojiBrowserSection? in
      let emojis = group.emojiGroups.flatMap { lookup[$0] ?? [] }
      guard !emojis.isEmpty else {
        return nil
      }

      let items =
        emojis
        .sorted { $0.sortOrder < $1.sortOrder }
        .map { emoji in
          EmojiMatchItem(
            id: "\(Constants.itemIDPrefix):\(group.id):\(emoji.id.rawValue)",
            selection: EmojiSelection(id: emoji.id.rawValue, value: emoji.value),
            accessibilityLabel: emoji.localization.name,
            familyBase: EmojiSelection(id: emoji.id.rawValue, value: emoji.value)
          )
        }

      return EmojiBrowserSection(
        id: group.id,
        title: group.title,
        symbolName: group.symbolName,
        items: items
      )
    }
  }

  static func loadAvailableEmojis() throws -> [Emoji] {
    let emojis = try EmojiCatalogMapping.appleEmojis()
    return emojis.filter { $0.group != .component }
  }
}

private struct Group {
  let emojiGroups: [Emoji.Group]
  let title: LocalizedStringResource
  let symbolName: String

  var id: String { emojiGroups[0].rawValue }

  static let all = [
    Self(
      emojiGroups: [.smileysEmotion, .peopleBody], title: .emojiCategorySmileys,
      symbolName: "face.smiling"),
    Self(emojiGroups: [.animalsNature], title: .emojiCategoryNature, symbolName: "dog"),
    Self(emojiGroups: [.foodDrink], title: .emojiCategoryFood, symbolName: "fork.knife"),
    Self(emojiGroups: [.activities], title: .emojiCategoryActivities, symbolName: "soccerball"),
    Self(emojiGroups: [.travelPlaces], title: .emojiCategoryTravel, symbolName: "car"),
    Self(emojiGroups: [.objects], title: .emojiCategoryObjects, symbolName: "lightbulb"),
    Self(emojiGroups: [.symbols], title: .emojiCategorySymbols, symbolName: "heart"),
    Self(emojiGroups: [.flags], title: .emojiCategoryFlags, symbolName: "flag")
  ]
}
