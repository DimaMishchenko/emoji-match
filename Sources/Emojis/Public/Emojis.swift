import Foundation

public enum Emojis {
  public enum Filter: Sendable {
    case none
    case custom(@Sendable (Emoji) throws -> Bool)

    #if canImport(CoreText)
      case apple
    #endif
  }

  private static let catalog = EmojiCatalog(loader: BundleResourceLoader())

  public static func metadata() throws -> Metadata {
    try catalog.metadata()
  }

  public static func fetch(
    locale: Locale? = nil,
    filter: Filter = .none
  ) throws -> [Emoji] {
    try catalog.fetch(locale: locale, filter: filter)
  }

  public static func searchIndex(
    locales: SearchLocaleSelection = .all
  ) throws -> SearchIndex {
    try catalog.searchIndex(locales: locales)
  }
}

public struct Metadata: Codable, Sendable, Equatable {
  public struct SourceFile: Codable, Sendable, Equatable {
    public let name: String
    public let url: String
    public let sha256: String

    public init(name: String, url: String, sha256: String) {
      self.name = name
      self.url = url
      self.sha256 = sha256
    }
  }

  public let schemaVersion: Int
  public let unicodeEmojiVersion: String
  public let cldrVersion: String
  public let generatedAt: Date
  public let defaultLocaleIdentifier: String
  public let availableLocaleIdentifiers: [String]
  public let sourceFiles: [SourceFile]

  public init(
    schemaVersion: Int,
    unicodeEmojiVersion: String,
    cldrVersion: String,
    generatedAt: Date,
    defaultLocaleIdentifier: String,
    availableLocaleIdentifiers: [String],
    sourceFiles: [SourceFile]
  ) {
    self.schemaVersion = schemaVersion
    self.unicodeEmojiVersion = unicodeEmojiVersion
    self.cldrVersion = cldrVersion
    self.generatedAt = generatedAt
    self.defaultLocaleIdentifier = defaultLocaleIdentifier
    self.availableLocaleIdentifiers = availableLocaleIdentifiers
    self.sourceFiles = sourceFiles
  }
}

public struct Emoji: Codable, Sendable, Hashable {
  public struct ID: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
      self.rawValue = rawValue
    }
  }

  public struct Group: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
      self.rawValue = rawValue
    }

    public static let smileysEmotion = Self(rawValue: "Smileys & Emotion")
    public static let peopleBody = Self(rawValue: "People & Body")
    public static let component = Self(rawValue: "Component")
    public static let animalsNature = Self(rawValue: "Animals & Nature")
    public static let foodDrink = Self(rawValue: "Food & Drink")
    public static let travelPlaces = Self(rawValue: "Travel & Places")
    public static let activities = Self(rawValue: "Activities")
    public static let objects = Self(rawValue: "Objects")
    public static let symbols = Self(rawValue: "Symbols")
    public static let flags = Self(rawValue: "Flags")
  }

  public struct Subgroup: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
      self.rawValue = rawValue
    }
  }

  public struct Localization: Codable, Sendable, Hashable {
    public let localeIdentifier: String
    public let name: String
    public let searchTokens: [String]

    public init(localeIdentifier: String, name: String, searchTokens: [String]) {
      self.localeIdentifier = localeIdentifier
      self.name = name
      self.searchTokens = searchTokens
    }
  }

  public enum SkinTone: String, Codable, Sendable, Hashable, CaseIterable {
    case light
    case mediumLight
    case medium
    case mediumDark
    case dark
  }

  public enum SkinToneSupport: String, Codable, Sendable, Hashable {
    case none
    case single
    case multiple
  }

  public struct SkinToneVariant: Codable, Sendable, Hashable {
    public let id: ID
    public let value: String
    public let tones: [SkinTone]

    public init(id: ID, value: String, tones: [SkinTone]) {
      self.id = id
      self.value = value
      self.tones = tones
    }
  }

  public let id: ID
  public let value: String
  public let group: Group
  public let subgroup: Subgroup
  public let unicodeVersion: String
  public let sortOrder: Int
  public let skinToneSupport: SkinToneSupport
  public let skinToneVariants: [SkinToneVariant]
  public let localization: Localization

  public init(
    id: ID,
    value: String,
    group: Group,
    subgroup: Subgroup,
    unicodeVersion: String,
    sortOrder: Int,
    skinToneSupport: SkinToneSupport,
    skinToneVariants: [SkinToneVariant],
    localization: Localization
  ) {
    self.id = id
    self.value = value
    self.group = group
    self.subgroup = subgroup
    self.unicodeVersion = unicodeVersion
    self.sortOrder = sortOrder
    self.skinToneSupport = skinToneSupport
    self.skinToneVariants = skinToneVariants
    self.localization = localization
  }
}

public enum SearchLocaleSelection: Sendable, Equatable {
  case all
  case explicit([Locale])
}

public struct SearchIndex: Codable, Sendable, Equatable {
  public struct Entry: Codable, Sendable, Hashable {
    public let id: Emoji.ID
    public let value: String
    public let skinToneSupport: Emoji.SkinToneSupport
    public let skinToneVariants: [Emoji.SkinToneVariant]
    public let localizations: [Emoji.Localization]

    public init(
      id: Emoji.ID,
      value: String,
      skinToneSupport: Emoji.SkinToneSupport,
      skinToneVariants: [Emoji.SkinToneVariant],
      localizations: [Emoji.Localization]
    ) {
      self.id = id
      self.value = value
      self.skinToneSupport = skinToneSupport
      self.skinToneVariants = skinToneVariants
      self.localizations = localizations
    }
  }

  public let availableLocaleIdentifiers: [String]
  public let entries: [Entry]

  public init(availableLocaleIdentifiers: [String], entries: [Entry]) {
    self.availableLocaleIdentifiers = availableLocaleIdentifiers
    self.entries = entries
  }
}

public enum EmojisError: Error, Sendable, Equatable {
  case missingBundledResource(String)
  case invalidMetadata
  case invalidEmojiData
  case invalidLocalizationData(String)
  case unsupportedLocale(requested: String, available: [String])
  case missingLocalization(locale: String, emojiID: String)

  #if canImport(CoreText)
    case appleVerificationUnavailable
    case appleVerificationFailed
  #endif
}
