import Emojis
import Foundation
import Testing

@testable import MojiMoji

@Suite struct EmojiSearchStoreTests {
  @Test func preparationPublishesOnceAndMakesThePendingQuerySearchable() async {
    let store = EmojiSearchStore(preparingInBackground: true)
    #expect(store.isPreparing)
    #expect(store.results(for: "coffee").isEmpty)
    await store.waitUntilPrepared()
    #expect(!store.isPreparing)
    #expect(store.loadError == nil)
    #expect(store.revision == 1)
    let results = store.results(for: "coffee")
    #expect(results.contains { $0.value == "☕" })
    store.clearQuery()
    #expect(store.results(for: "COFFEE") == results)
  }

  @Test func completeShortWordsExcludeIncidentalPrefixesAndSubstrings() {
    let store = makeStore(
      entries: [
        entry(
          id: "middle", value: "🪿", localizations: [localization("en", name: "padding", tokens: [])]
        ),
        entry(id: "echo", value: "🐦", localizations: [localization("en", name: "a Ａ", tokens: [])]),
        entry(
          id: "start", value: "🦅", localizations: [localization("en", name: "adore", tokens: [])]),
        entry(
          id: "whole", value: "🦆", localizations: [localization("en", name: "ad", tokens: ["a"])]),
        entry(
          id: "category", value: "🦉", localizations: [localization("en", name: "owl", tokens: [])])
      ], categoryAliasesByID: ["category": ["ad"]])
    #expect(store.results(for: "ＡＤ").map(\.id) == ["whole", "category"])
    #expect(store.strongResults(for: "ad").map(\.id) == ["whole"])
    #expect(store.exactResults(for: "ad").map(\.id) == ["whole"])
    #expect(store.results(for: "ado").map(\.id) == ["start"])
    #expect(store.results(for: "a a").first?.id == "echo")
    #expect(store.strongResults(for: "a a").map(\.id) == ["echo", "whole"])
  }

  @Test func weakExactTokensDoNotSuppressAuthoritativeCorrections() {
    let entries = [
      entry(
        id: "meat", value: "🍖", localizations: [localization("en", name: "meat bone", tokens: [])]),
      entry(
        id: "category", value: "🍽️", localizations: [localization("en", name: "plate", tokens: [])]),
      entry(
        id: "partial", value: "🦴", localizations: [localization("en", name: "bone", tokens: [])])
    ]
    for extra in [[], ["meal"]] {
      let store = makeStore(
        entries: entries,
        categoryAliasesByID: [
          "category": ["meal bone", "meal bone unknown"], "meat": extra
        ])
      #expect(store.results(for: "meal bone").map(\.id) == ["meat", "category"])
      #expect(store.results(for: "meal bone unknown").first?.id == "category")
    }
  }

  @Test func completeMultiwordTypoExcludesUnrelatedPartialMatches() {
    let store = makeStore(entries: [
      entry(
        id: "red-fruit", value: "🍎",
        localizations: [localization("en", name: "red apple", tokens: [])]),
      entry(
        id: "heart", value: "❤️", localizations: [localization("en", name: "red heart", tokens: [])])
    ])
    #expect(store.results(for: "red haert").map(\.id) == ["heart"])
    #expect(store.results(for: "red heart").map(\.id) == ["heart"])
    #expect(store.results(for: "red").map(\.id) == ["red-fruit", "heart"])
  }

  @Test func multiwordCoverageKeepsFieldProvenanceAndCategoriesStayBelowNames() {
    let store = makeStore(
      entries: [
        entry(
          id: "broad", value: "🔥", localizations: [localization("en", name: "fire", tokens: [])]),
        entry(
          id: "name", value: "❤️", localizations: [localization("en", name: "heart red", tokens: [])]
        ),
        entry(
          id: "prefix", value: "💗",
          localizations: [localization("en", name: "red heart growing", tokens: [])])
      ], categoryAliasesByID: ["broad": ["red", "heart", "red heart"]])
    #expect(store.results(for: "red heart").map(\.id) == ["prefix", "name", "broad"])
  }

  @Test func namesBeatKeywordsAndCategories() {
    let entries = [
      entry(
        id: "keyword", value: "😃",
        localizations: [localization("en", name: "grinning", tokens: ["coffee"])]),
      entry(
        id: "name", value: "☕", localizations: [localization("en", name: "coffee", tokens: [])]),
      entry(
        id: "category", value: "🍵", localizations: [localization("en", name: "tea", tokens: [])]),
      entry(
        id: "prefix", value: "🔥", localizations: [localization("en", name: "fire", tokens: [])])
    ]
    let store = makeStore(
      entries: entries, categoryAliasesByID: ["category": ["coffee"], "prefix": ["coffee shop"]])
    #expect(store.results(for: "coffee").map(\.id) == ["name", "keyword", "category", "prefix"])
  }

  @Test func preferredLanguageWinsTiesWithoutHidingOtherLocales() {
    let entries = [
      entry(
        id: "english", value: "😀", localizations: [localization("en", name: "chat", tokens: [])]),
      entry(id: "french", value: "🐈", localizations: [localization("fr", name: "chat", tokens: [])])
    ]
    let index = SearchIndex(availableLocaleIdentifiers: ["en", "fr"], entries: entries)
    #expect(
      EmojiSearchStore(searchIndex: index, preferredLocaleIdentifier: "fr_FR").results(for: "chat")
        .map(\.id) == ["french", "english"])
    #expect(
      EmojiSearchStore(searchIndex: index, preferredLocaleIdentifier: "en_US").results(for: "chat")
        .map(\.id) == ["english", "french"])
  }

  @Test func derivedShortcodesAndBoundedTyposFindCanonicalNames() {
    let store = makeStore(entries: [
      entry(
        id: "heart", value: "💔",
        localizations: [localization("en", name: "broken heart", tokens: [])]),
      entry(
        id: "coffee", value: "☕", localizations: [localization("en", name: "coffee", tokens: [])])
    ])
    #expect(store.results(for: ":broken_heart:").first?.id == "heart")
    for query in ["cofee", "cofffee", "coftee", "cofefe"] {
      #expect(store.results(for: query).first?.id == "coffee")
    }
    #expect(store.results(for: "cfee").isEmpty)
    #expect(store.results(for: "xyz").isEmpty)
    #expect(store.results(for: String(repeating: "q", count: 100)).isEmpty)
  }

  @Test func fuzzyMatchingOnlyFillsMissingWordsAndIgnoresCategories() {
    let store = makeStore(
      entries: [
        entry(
          id: "typo", value: "☕", localizations: [localization("en", name: "coffee", tokens: [])]),
        entry(
          id: "literal", value: "😀", localizations: [localization("en", name: "cofee", tokens: [])]),
        entry(
          id: "broad", value: "🔥", localizations: [localization("en", name: "fire", tokens: [])])
      ], categoryAliasesByID: ["broad": ["coffee"]])
    #expect(store.results(for: "cofee").map(\.id) == ["literal"])
    #expect(store.results(for: "cofffe").map(\.id) == ["typo"])
  }

  @Test func spellingCorrectionsReflectReviewedKeywordRankingWithoutFuzzingAliases() {
    let store = makeStore(
      entries: [
        entry(
          id: "cat", value: "😼",
          localizations: [localization("en", name: "cat with wry smile", tokens: [])]),
        entry(
          id: "face", value: "😊",
          localizations: [localization("en", name: "happy face", tokens: ["smile"])])
      ], curatedAliases: ["face": ["smile", "cheerful"]])
    #expect(store.results(for: "smiel").map(\.id) == ["face", "cat"])
    #expect(store.results(for: "cheerfl").isEmpty)
    #expect(store.results(for: "cheerful").first?.id == "face")
  }

  @Test func explicitSpellingDistinguishesVietnameseSandFromEnglishCats() {
    let store = makeStore(entries: [
      entry(id: "cat", value: "🐈", localizations: [localization("en", name: "cat", tokens: [])]),
      entry(
        id: "sand", value: "⌛",
        localizations: [localization("vi", name: "đồng hồ cát", tokens: ["cát"])]),
      entry(
        id: "cut", value: "✂️",
        localizations: [localization("vi", name: "kéo", tokens: ["cắt"])]),
      entry(
        id: "book", value: "📕",
        localizations: [localization("en", name: "catalog", tokens: [])])
    ])
    #expect(store.results(for: "cat").map(\.id) == ["cat"])
    #expect(store.results(for: "cát").first?.id == "sand")
    #expect(store.results(for: "cắt").first?.id == "cut")
    #expect(store.results(for: "cat").map(\.id) == ["cat"])
    #expect(store.results(for: "cata").first?.id == "book")
  }

  @Test func completeForeignNameKeepsRelatedTermsInThatLanguage() {
    let store = makeStore(entries: [
      entry(id: "cat", value: "🐈", localizations: [localization("fr", name: "chat", tokens: [])]),
      entry(
        id: "black", value: "🐈‍⬛",
        localizations: [localization("fr", name: "chat noir", tokens: [])]),
      entry(
        id: "axe", value: "🪓",
        localizations: [localization("vi", name: "rìu", tokens: ["chặt"])])
    ])
    #expect(store.results(for: "chat").map(\.id) == ["cat", "black"])
    #expect(store.results(for: "chặt").first?.id == "axe")
  }

  @Test func aNameInMultipleLanguagesKeepsItsUnaccentedSpelling() {
    let store = makeStore(entries: [
      entry(
        id: "flag", value: "🇸🇹",
        localizations: [localization("en", name: "flag: São Tomé & Príncipe", tokens: [])]),
      entry(
        id: "prince", value: "🤴",
        localizations: [
          localization("es-MX", name: "príncipe", tokens: []),
          localization("it", name: "principe", tokens: [])
        ])
    ])
    #expect(store.results(for: "principe").first?.id == "prince")
    #expect(store.results(for: "príncipe").first?.id == "prince")
  }

  @Test func typingANameDoesNotIncludeEntireCategoriesWithTheSamePrefix() {
    let store = makeStore(
      entries: [
        entry(
          id: "smile", value: "😊",
          localizations: [localization("en", name: "smiling face", tokens: [])]),
        entry(
          id: "sad", value: "😢",
          localizations: [localization("en", name: "crying face", tokens: [])])
      ], categoryAliasesByID: ["smile": ["Smileys & Emotion"], "sad": ["Smileys & Emotion"]])
    #expect(store.results(for: "smi").map(\.id) == ["smile"])
    #expect(store.results(for: "smil").map(\.id) == ["smile"])
    #expect(store.results(for: "smileys").map(\.id) == ["smile", "sad"])
  }

  @Test func completingGreenKeepsReviewedMatchesAndNarrowsToTheRequestedPhrase() {
    let store = EmojiSearchStore()
    let green = Set(["💚", "🍏", "🥬", "🥗", "📗", "🟢", "🟩", "🍵", "✅", "🌳", "🔰"])
    for query in ["gree", "ＧＲＥＥ", "green", "GREEN", "green ", "green"] {
      let matches = store.strongResults(for: query).map(\.value)
      #expect(Set(matches).isSuperset(of: green), "\(query)")
      #expect(Set(matches).count == matches.count)
      #expect(Set(matches).isDisjoint(with: ["🆓", "🩶", "🎄", "🌲"]), "\(query)")
    }
    #expect(!store.results(for: "green").contains { ["🇬🇱", "🇬🇷", "👋"].contains($0.value) })
    let ranked = store.results(for: "green").map(\.value)
    let beforeGolf = ranked.prefix(while: { $0 != "🏌️" })
    #expect(beforeGolf.contains("🍵") && beforeGolf.contains("✅"))
    for query in [
      "green t", "green te", "green tea", "tea green", "green-tea", "gree tea", "tea gr"
    ] {
      #expect(store.results(for: query).map(\.value) == ["🍵"], "\(query)")
    }
    for query in ["green ch", "green che", "green check"] {
      #expect(store.results(for: query).map(\.value) == ["✅"], "\(query)")
    }
  }

  @Test func reviewedWordsSurviveOtherFieldsWithoutPromotingConnectingWords() {
    let store = makeStore(
      entries: [
        entry(
          id: "book", value: "📕",
          localizations: [
            localization("en", name: "book", tokens: ["reading"])
          ]),
        entry(
          id: "chair", value: "🪑",
          localizations: [
            localization("en", name: "chair", tokens: []),
            localization("fr", name: "chaise", tokens: ["reading"])
          ]),
        entry(
          id: "light", value: "💡",
          localizations: [
            localization("en", name: "bulb", tokens: [])
          ])
      ],
      curatedAliases: [
        "chair": ["reading chair", "a place for reading"],
        "light": ["reading light", "for reading"]
      ])
    #expect(store.strongResults(for: "reading").map(\.id) == ["book", "chair", "light"])
    #expect(store.results(for: "place").map(\.id) == ["chair"])
    #expect(store.results(for: "reading light").map(\.id) == ["light"])
    #expect(store.results(for: "reading chair").map(\.id) == ["chair"])
    #expect(store.results(for: "reading").count == 3)
  }

  @Test func reviewedPhraseWordsAlsoMatchInTheMiddleAndAtTheEnd() {
    let bundled = EmojiSearchStore()
    for (query, expected) in [
      ("break", ["☕", "🍽️"]), ("work", ["🚧", "👍", "👏", "💼"]),
      ("ramen", ["🍜", "🍥"]), ("luck", ["🍀", "🤞"]), ("signal", ["📵"])
    ] {
      #expect(
        Set(bundled.strongResults(for: query).map(\.value)).isSuperset(of: expected), "\(query)")
    }
    #expect(bundled.results(for: "us").map(\.value) == ["🇺🇸"])
  }

  @Test func reviewedPhrasesKeepLiteralPhrasesInLongerNames() {
    let store = EmojiSearchStore()
    #expect(Set(store.results(for: "phone off").map(\.value)) == ["📵", "📴"])
    #expect(Set(store.results(for: "tears of joy").map(\.value)).isSuperset(of: ["😂", "😹"]))
    for query in ["good morning", "good-morning", ":good_morning:"] {
      #expect(store.results(for: query).map(\.value) == ["🌅"])
    }
  }

  @Test func typingInsideALongerNameKeepsEveryMatchingFamily() {
    let store = EmojiSearchStore()
    #expect(store.strongResults(for: "a pic").contains { $0.value == "📷" })
    for query in ["blue h", "blue he", "blue hea", "blue hear", "blue heart", "blu heart"] {
      #expect(
        Set(store.strongResults(for: query).map(\.value)).isSuperset(of: ["💙", "🩵"]), "\(query)")
    }
    for (query, expected) in [
      ("crescent mo", ["🌙", "🌒", "🌘"]),
      ("construction wo", ["👷", "👷‍♂️", "👷‍♀️"]),
      ("south sud", ["🇸🇸"]), ("gree te", ["🍵"])
    ] {
      #expect(
        Set(store.strongResults(for: query).map(\.value)).isSuperset(of: expected), "\(query)")
    }
  }

  @Test func partialResultsDoNotCombineTwoUnrelatedLists() {
    let store = EmojiSearchStore()
    #expect(store.results(for: "red flag").map(\.value) == ["🚩"])
    #expect(store.results(for: "red").contains { $0.value == "🚩" })
    #expect(store.results(for: "green flag").isEmpty)
    #expect(store.results(for: "story flag").isEmpty)
    #expect(!store.results(for: "cat food").contains { ["🍔", "🍕", "🌽"].contains($0.value) })
    #expect(store.results(for: "black dog").first?.value == "🐕")
    #expect(store.results(for: "green drink").map(\.value) == ["🍵"])
    #expect(store.results(for: "quiet moment").contains { $0.value == "🤫" })
    #expect(store.strongResults(for: "quiet moment").isEmpty)
    #expect(store.results(for: "flag").count > 200)
  }

  @Test func wordStartsAndReviewedAliasesPreserveWholeTranslations() {
    let store = makeStore(
      entries: [
        entry(id: "cat", value: "🐈", localizations: [localization("fr", name: "chat", tokens: [])]),
        entry(
          id: "black", value: "🐈‍⬛",
          localizations: [localization("fr", name: "chat noir", tokens: [])]),
        entry(
          id: "talk", value: "🗣️", localizations: [localization("en", name: "chatter", tokens: [])])
      ])
    #expect(Set(store.results(for: "chat").map(\.id)) == ["cat", "black", "talk"])
    let bundled = EmojiSearchStore()
    for (query, expected) in [
      ("vert", ["💚", "🟢", "🟩"]), ("Herz", ["❤️", "💚", "💔"]),
      ("hola", ["👋", "🙋"]), ("утро", ["🌄", "🌅"]), ("vin", ["🍷"]),
      ("riz", ["🌾", "🍙", "🍚"]), ("pub", ["🍺", "🍻"])
    ] {
      #expect(Set(bundled.results(for: query).map(\.value)).isSuperset(of: expected), "\(query)")
    }
  }

  @Test func preferredWordStartsIncludeKeywordsButExcludeEmbeddedFragmentsAndTypos() {
    let store = EmojiSearchStore()
    let apples = Set(store.results(for: "appl").map(\.value))
    #expect(apples.isSuperset(of: ["🍏", "🍎", "🥧", "👏"]))
    #expect(apples.isDisjoint(with: ["🍍", "🤼", "🤼‍♂️", "🤼‍♀️"]))
    let happy = Set(store.results(for: "happ").map(\.value))
    #expect(happy.isSuperset(of: ["😀", "😊", "🎂"]))
    #expect(happy.isDisjoint(with: ["😢", "😭", "😞"]))
    for query in ["smi", "smil", "smile"] {
      #expect(store.strongResults(for: query).contains { $0.value == "😀" }, "\(query)")
    }
    #expect(store.strongResults(for: "anim").contains { $0.value == "🌸" })
    #expect(store.strongResults(for: "slee").contains { $0.value == "😴" })
    #expect(store.results(for: "greet").map(\.value) == ["👋"])
    #expect(!store.results(for: "than").contains { $0.value == "🧞" })
    #expect(store.strongResults(for: "haert").first?.value == "❤️")
  }

  @Test func specificCategoriesDoNotPullInTheirWholeParentGroup() {
    let store = EmojiSearchStore()
    let drinks = Set(store.results(for: "drink").map(\.value))
    #expect(drinks.isSuperset(of: ["🍵", "☕", "🧃", "🧋", "🍺", "🥃"]))
    #expect(drinks.isDisjoint(with: ["🍎", "🍕", "🍔"]))
    let group = Set(store.results(for: "food & drink").map(\.value))
    #expect(group.isSuperset(of: ["🍎", "🍕", "🍔", "🍵", "☕", "🧃", "🧋", "🍺"]))
    #expect(Set(store.results(for: "food drink").map(\.value)) == group)
    #expect(Set(store.results(for: "food and drink").map(\.value)) == group)
  }

  @Test func fullGroupAndSubgroupNamesIncludeAllSupportedMembers() throws {
    var categories: [String: Set<String>] = [:]
    for emoji in try EmojiCatalogMapping.appleEmojis() where emoji.group != .component {
      categories[emoji.group.rawValue, default: []].insert(emoji.id.rawValue)
      categories[emoji.subgroup.rawValue, default: []].insert(emoji.id.rawValue)
    }
    let store = EmojiSearchStore()
    for (label, members) in categories {
      let found = store.results(for: label).map(\.id)
      #expect(members.subtracting(found).isEmpty, "\(label)")
      #expect(found.count == Set(found).count, "\(label)")
    }
  }

  @Test func commonQueriesKeepUsefulBreadthWithoutUnrelatedFamilies() {
    let store = EmojiSearchStore()
    let cats = store.results(for: "cat").map(\.value)
    #expect(cats.prefix(3) == ["🐈", "🐱", "🐈‍⬛"])
    #expect(Set(cats).isSuperset(of: ["😺", "😸", "😹", "😻", "😼", "😽", "🙀", "😿", "😾"]))
    #expect(Set(cats).isDisjoint(with: ["⌛", "⏳", "✂️", "💇", "🪚", "💅"]))
    #expect(store.results(for: "black cat").map(\.value) == ["🐈‍⬛"])
    #expect(store.results(for: "cat face").first?.value == "🐱")
    #expect(store.results(for: "black dog").first?.value == "🐕")
    #expect(store.results(for: "hi").map(\.value) == ["👋"])
    #expect(store.results(for: "-1").map(\.value) == ["👎"])
    #expect(!store.results(for: "cake").contains { ["🦯", "☕", "🧑‍🦯"].contains($0.value) })
    #expect(!store.results(for: "apple").contains { $0.value == "🍍" })
    #expect(!store.results(for: "light").contains { $0.value == "🏻" })
    #expect(store.results(for: "zzzxxqqww").isEmpty)
  }

  @Test func ideographsUseWholeTermsAcrossLocalesBeforeCompounds() {
    let store = EmojiSearchStore()
    let cats = Set(store.results(for: "猫").map(\.value))
    #expect(cats.isSuperset(of: ["🐈", "🐱", "🐈‍⬛", "😸"]))
    #expect(cats.isDisjoint(with: ["🐼", "🦉"]))
    #expect(store.results(for: "猫头鹰").first?.value == "🦉")
    #expect(store.results(for: "熊猫").first?.value == "🐼")
    #expect(store.results(for: "ねこ").first?.value == "🐈")
    #expect(store.results(for: "犬").first?.value == "🐕")
    #expect(store.results(for: "いぬ").first?.value == "🐕")
    #expect(store.results(for: "茶").first?.value == "🍵")
  }

  @Test func conversationalAliasesAndAmbiguousNamesHaveUsefulFirstChoices() {
    let store = EmojiSearchStore()
    for (query, expected) in [
      ("bonjour", "👋"), ("привіт", "👋"), ("hola", "👋"), ("こんにちは", "👋"),
      ("merci", "🙏"), ("дякую", "🙏"), ("thank you", "🙏"),
      ("yes", "👍"), ("yep", "👍"), ("так", "👍"), ("nope", "👎"), ("wow", "🤩"),
      ("car", "🚗"), ("moon", "🌙"), ("puppy", "🐶"), ("кава", "☕"),
      ("rain", "🌧️"), ("snowing", "🌨️"), ("bike", "🚲"), ("us flag", "🇺🇸"),
      ("work", "💼"), ("smiel", "😊"), ("haert", "❤️")
    ] {
      #expect(store.strongResults(for: query).first?.value == expected, "\(query)")
    }
  }

  @Test func completeMorningGreetingsExcludeIncidentalKeywords() {
    let store = EmojiSearchStore()
    for query in [
      "good morning", "buenos días", "buenos dias", "Guten Morgen", "доброе утро",
      "おはよう", "早上好", "صباح الخير"
    ] {
      #expect(store.results(for: query).map(\.value) == ["🌅"], "\(query)")
    }
  }

  @Test func translatedNamesSurvivePresentationSelectorAndRegionalFallbacks() {
    let store = EmojiSearchStore()
    for (name, value) in [
      ("corazón rojo", "❤️"), ("coração vermelho", "❤️"),
      ("vliegtuig", "✈️"), ("飛機", "✈️")
    ] {
      #expect(store.results(for: name).first?.value == value)
    }
  }

  @Test func framedSubjectsAndCuratedIntentAreStrongLocalMatches() {
    let store = EmojiSearchStore()
    let subjects: [(String, Set<String>)] = [
      (#"emoji for an "Architecture" section header"#, ["🏛️", "🏗️"]),
      ("emoji for the “red heart” heading", ["❤️"]),
      ("heart", ["❤️"]), ("anime", ["🌸", "🍥"]), ("soft spring vibe", ["🌸"]),
      ("winter aesthetic", ["❄️"]), ("rizz", ["😉", "😏"]),
      ("approved", ["✅"]), ("pending", ["⏳"]), ("under review", ["⏳"]),
      ("lmao", ["😂"]), ("crying laughing", ["😂"]), ("laughing with tears", ["😂"]),
      ("subtle celebration", ["✨"])
    ]
    for (query, accepted) in subjects {
      #expect(accepted.contains(store.results(for: query).first?.value ?? ""), "\(query)")
      #expect(accepted.contains(store.strongResults(for: query).first?.value ?? ""), "\(query)")
    }
  }

  @Test func wholeSubjectPreservesSpellingAndStripsOnlyRecognizedFrames() {
    for (query, expected) in [
      ("Emoji for the “Café Noir” section heading", "Café Noir"),
      ("emoji for an Architecture section header", "Architecture"),
      ("emoji for a rain cloud title", "rain cloud"),
      ("emoji for a section header", "section header"),
      ("I need an  espresso", "espresso"), ("time for a Lunch Break", "Lunch Break"),
      ("SOFT Frühling vibe", "Frühling"), ("What a Mood!", "What a Mood!"),
      ("Piano, not a keyboard", "Piano"), ("espresso, NO milk", "espresso"),
      ("emoji for a Red Fox, not a dog", "Red Fox"),
      ("not a fox", "not a fox"), ("coffee, now", "coffee, now"),
      ("coffee, not only tea", "coffee, not only tea"),
      ("paid, no longer due", "paid, no longer due"),
      ("ice, snow and rain", "ice, snow and rain"),
      ("A cat's  favorite meal", "A cat's  favorite meal")
    ] {
      #expect(EmojiSearchNormalization.localModelInput(query) == expected)
      #expect(
        EmojiSearchNormalization.searchQuery(query) == EmojiSearchNormalization.normalize(expected))
    }
  }

  @Test func excludedSubjectDoesNotNominateAnUnrelatedKeyword() {
    let store = EmojiSearchStore()
    #expect(store.results(for: "cat, not a dog") == store.results(for: "cat"))
    #expect(store.results(for: "coffee, no tea") == store.results(for: "coffee"))
  }

  @Test func completeNamesResolveUnrelatedPrefixesAndKeywordTies() {
    let store = EmojiSearchStore()
    #expect(store.results(for: "pengin").first?.value == "🐧")
    #expect(Set(store.results(for: "사과").prefix(2).map(\.value)) == ["🍎", "🍏"])
    let index = SearchIndex(
      availableLocaleIdentifiers: ["en", "id"],
      entries: [
        entry(
          id: "reminder", value: "🎗️",
          localizations: [
            localization("id", name: "pita", tokens: ["pengingat"])
          ]),
        entry(
          id: "bird", value: "🐧",
          localizations: [
            localization("en", name: "penguin", tokens: [])
          ])
      ])
    let local = EmojiSearchStore(searchIndex: index, preferredLocaleIdentifier: "id")
    let english = EmojiSearchStore(searchIndex: index, preferredLocaleIdentifier: "en")
    #expect(local.results(for: "pengin").map(\.id) == ["reminder", "bird"])
    #expect(english.results(for: "pengin").map(\.id) == ["bird", "reminder"])
    #expect(english.results(for: "pengingat").first?.id == "reminder")
  }

  @Test func foldedKeywordTiesRespectSpellingEvenOnAdjacentCacheHits() {
    let store = makeStore(entries: [
      entry(
        id: "bowl", value: "🥣",
        localizations: [
          localization("tr", name: "kaşıklı kase", tokens: ["kase"])
        ]),
      entry(
        id: "cheese", value: "🧀",
        localizations: [
          localization("de", name: "Käsestück", tokens: ["Käse"])
        ])
    ])
    #expect(store.results(for: "kase").map(\.id) == ["bowl", "cheese"])
    #expect(store.results(for: "KÄSE").map(\.id) == ["cheese", "bowl"])
    #expect(store.results(for: "ka\u{308}se").map(\.id) == ["cheese", "bowl"])
    #expect(store.results(for: "kase").map(\.id) == ["bowl", "cheese"])
  }

  @Test func wholeAuthoredPhrasesSurviveFramingButNeverOverrideCompleteNames() {
    let store = makeStore(
      entries: [
        entry(
          id: "flower", value: "🌸",
          localizations: [
            localization("en", name: "cherry blossom", tokens: [])
          ]),
        entry(
          id: "book", value: "📕",
          localizations: [
            localization("en", name: "a fresh start", tokens: [])
          ])
      ], curatedAliases: ["flower": ["fresh start"]])
    #expect(store.strongResults(for: "this is a fresh start").first?.id == "flower")
    #expect(store.strongResults(for: "a fresh start").first?.id == "book")
    #expect(store.strongResults(for: "not a fresh start").isEmpty)
    #expect(store.strongResults(for: "a fresh starter kit").isEmpty)
  }

  @Test func productionCoffeeAliasesAndCuratedShortcodes() {
    let store = EmojiSearchStore()
    #expect(store.results(for: ":thumbsup:").first?.id == "1F44D")
    #expect(store.results(for: "espresso").contains { $0.id == "2615" })
    for query in ["burning", "danger", "trending"] {
      #expect(!store.results(for: query).contains { $0.id == "2615" })
    }
  }

  @Test func defaultResultsIncludeEveryMatchBeyondTwentyFour() {
    let store = makeStore(
      entries: (0..<61)
        .map { index in
          entry(
            id: "result-\(index)", value: "😀",
            localizations: [localization("en", name: "face \(index)", tokens: ["face"])])
        })
    let results = store.results(for: "face")
    #expect(results.count == 61)
    #expect(store.results(for: "fac").count == 61)
    #expect(Set(results.map(\.id)).count == 61)
    #expect(store.results(for: "face", limit: 24) == Array(results.prefix(24)))
    #expect(store.results(for: "face", limit: -1).isEmpty)
  }

  @Test func cachedNormalizedQueryRetainsCompleteResultsAndReloadInvalidatesThem() {
    let state = RetryState()
    state.shouldFail = false
    let index = SearchIndex(
      availableLocaleIdentifiers: ["en"],
      entries: (0..<30)
        .map { number in
          entry(
            id: "face-\(number)", value: "😀",
            localizations: [localization("en", name: "face \(number)", tokens: [])])
        })
    let store = EmojiSearchStore(loadSearchIndex: {
      if state.shouldFail { throw CocoaError(.fileReadCorruptFile) }
      return state.useReplacement
        ? SearchIndex(
          availableLocaleIdentifiers: ["en"],
          entries: [
            entry(
              id: "replacement", value: "😃",
              localizations: [localization("en", name: "face replacement", tokens: [])])
          ]) : index
    })
    #expect(store.results(for: "ＦＡＣＥ", limit: 1).count == 1)
    let all = store.results(for: "face")
    #expect(all.count == 30)
    #expect(store.results(for: " face ", limit: 3) == Array(all.prefix(3)))
    #expect(store.results(for: "face", limit: -1).isEmpty)
    state.shouldFail = true
    store.reload()
    #expect(store.results(for: "face").isEmpty)
    state.shouldFail = false
    store.reload()
    #expect(store.results(for: "face") == all)
    state.useReplacement = true
    store.reload()
    #expect(store.results(for: "face").map(\.id) == ["replacement"])
  }

  @Test func fastFoldingKeepsSpacingAndTokenBoundariesAcrossScripts() {
    for value in [
      "  RED  heart ", "\tred\r\nheart", "ＲＥＤ　heárt", "Red\u{a0}heart",
      "\u{1680}Red\u{2009} \u{200a}Heart\u{2029}", "RED heart "
    ] {
      #expect(EmojiSearchNormalization.normalize(value) == "red heart")
    }
    #expect(EmojiSearchNormalization.normalize("\n \t") == "")
    #expect(
      EmojiSearchNormalization.tokens(inNormalized: "日本語・model—fit/🎶")
        == ["日本語", "model", "fit", "🎶"])
    #expect(
      EmojiSearchNormalization.tokens(inNormalized: "a+b = 2")
        == ["a+b", "=", "2"])
    #expect(EmojiSearchNormalization.tokens(inNormalized: "👩🏿‍💻") == ["👩🏿‍💻"])
    #expect(EmojiSearchNormalization.tokens(inNormalized: "coder 👩🏿‍💻") == ["coder", "👩🏿‍💻"])
    for (name, query) in [
      ("grinning face", "face"), ("München", "u\u{308}n"),
      ("literal ♥︎", "♥"), ("한글", "\u{1112}\u{1161}\u{11ab}"),
      ("éclair", "e\u{301}cl"), ("👩🏿‍💻", "🏿")
    ] {
      #expect(EmojiTextFingerprint(name).mayContain(EmojiTextFingerprint(query)))
    }
  }

  @Test func phraseMatchingPreservesCanonicalEquivalenceAndEmojiSequences() {
    let store = makeStore(entries: [
      entry(
        id: "accent", value: "👩‍💻", localizations: [localization("en", name: "café", tokens: [])]),
      entry(
        id: "heart", value: "❤️", localizations: [localization("en", name: "heart", tokens: [])]),
      entry(id: "hangul", value: "🇰🇷", localizations: [localization("ko", name: "가", tokens: [])])
    ])
    #expect(store.results(for: "\u{1100}\u{1161}").map(\.id) == ["hangul"])
    #expect(store.results(for: "cafe\u{301}").map(\.id) == ["accent"])
    #expect(store.results(for: "👩‍💻").map(\.id) == ["accent"])
    #expect(store.results(for: "❤️").map(\.id) == ["heart"])
  }

  @Test func failedIndexLoadCanRetryWithoutBecomingAnEmptySuccess() {
    let retry = RetryState()
    let index = SearchIndex(
      availableLocaleIdentifiers: ["en"],
      entries: [
        entry(
          id: "1F600", value: "😀", localizations: [localization("en", name: "smile", tokens: [])])
      ])
    let store = EmojiSearchStore(loadSearchIndex: {
      if retry.shouldFail { throw CocoaError(.fileReadCorruptFile) }
      return index
    })
    #expect(store.loadError != nil)
    #expect(store.results(for: "smile").isEmpty)
    retry.shouldFail = false
    store.reload()
    #expect(store.loadError == nil)
    #expect(store.results(for: "smile").map(\.id) == ["1F600"])
  }

  @Test func normalizedSearchMatchesAcrossCaseDiacriticsAndWidth() {
    let store = makeStore(
      entries: [
        entry(
          id: "1F600",
          value: "😀",
          localizations: [
            localization("en", name: "Café", tokens: ["coffee", "drink"])
          ]
        )
      ]
    )

    let results = store.results(for: "ＣＡＦＥ")

    #expect(results.first?.id == "1F600")
    #expect(results.first?.displayName == "Café")
  }

  @Test func multilingualTokensAreIncludedInSearch() {
    let store = makeStore(
      entries: [
        entry(
          id: "1F600",
          value: "😀",
          localizations: [
            localization("en", name: "grinning face", tokens: ["grin", "smile"]),
            localization("fr", name: "visage souriant", tokens: ["visage", "souriant"])
          ]
        )
      ]
    )

    let results = store.results(for: "souriant")

    #expect(results.map(\.id) == ["1F600"])
  }

  @Test func maintainedAliasesParticipateInSearch() {
    let store = makeStore(
      entries: [
        entry(
          id: "1F4A9",
          value: "💩",
          localizations: [
            localization("en", name: "pile of poo", tokens: ["poo"])
          ]
        )
      ],
      curatedAliases: [
        "1F4A9": ["poop"]
      ]
    )

    let results = store.results(for: "poop")

    #expect(results.first?.id == "1F4A9")
  }

  @Test func productionStoreLoadsOnlyReviewedAliases() {
    let results = EmojiSearchStore().results(for: "anime")

    #expect(results.contains { $0.id == "2728" })
    #expect(results.contains { $0.id == "1F338" })
    let search = EmojiSearchStore()
    #expect(!search.results(for: "cheers").contains { $0.value == "🫚" })
    #expect(!search.results(for: "celebration").contains { $0.value == "🍠" })
  }

  @Test func exactMatchesRankAheadOfPrefixAndContainsMatches() {
    let store = makeStore(
      entries: [
        entry(
          id: "1F34E",
          value: "🍎",
          localizations: [
            localization("en", name: "apple", tokens: ["apple"])
          ]
        ),
        entry(
          id: "1F34F",
          value: "🍏",
          localizations: [
            localization("en", name: "apple juice", tokens: ["juice"])
          ]
        ),
        entry(
          id: "1F951",
          value: "🥑",
          localizations: [
            localization("en", name: "green apple avocado", tokens: ["green", "fruit"])
          ]
        )
      ]
    )

    let results = store.results(for: "apple")

    #expect(results.map(\.id) == ["1F34E", "1F34F", "1F951"])
  }

  @Test func partialTokenMatchesPrefixAndContainsAliases() {
    let store = makeStore(
      entries: [
        entry(
          id: "2728",
          value: "✨",
          localizations: [
            localization("en", name: "sparkles", tokens: ["sparkle"])
          ]
        ),
        entry(
          id: "1F31F",
          value: "🌟",
          localizations: [
            localization("en", name: "glowing sparkle", tokens: ["star"])
          ]
        )
      ]
    )

    let results = store.results(for: "spa")

    #expect(results.map(\.id) == ["2728", "1F31F"])
  }

  @Test func categoryAliasesParticipateInSearch() {
    let store = makeStore(
      entries: [
        entry(
          id: "1F98A",
          value: "🦊",
          localizations: [
            localization("en", name: "fox", tokens: ["fox"])
          ]
        )
      ],
      categoryAliasesByID: [
        "1F98A": ["Animals & Nature", "animal-mammal"]
      ]
    )

    #expect(store.results(for: "animals").map(\.id) == ["1F98A"])
    #expect(store.results(for: "mammal").map(\.id) == ["1F98A"])
  }

  @Test func emptyQueryHasNoImplicitSelection() {
    let store = makeStore(
      entries: [
        entry(
          id: "1F600",
          value: "😀",
          localizations: [
            localization("en", name: "grinning face", tokens: ["grin"])
          ]
        )
      ]
    )

    #expect(store.results(for: "").isEmpty)
    #expect(store.results(for: "   ", limit: 1).first == nil)
  }

  @Test func framingPrefixDoesNotOutrankMeaningfulQuery() {
    let store = makeStore(
      entries: [
        entry(
          id: "1F928",
          value: "🤨",
          localizations: [
            localization("en", name: "face with raised eyebrow", tokens: ["emoji"])
          ]
        ),
        entry(
          id: "1F33C",
          value: "🌼",
          localizations: [
            localization("en", name: "blossom", tokens: ["flower"])
          ]
        )
      ]
    )

    #expect(store.results(for: "emoji for a flower").map(\.id) == ["1F33C"])
  }

  @Test func unsupportedEmojiAreFilteredOutConsistently() {
    let store = makeStore(
      entries: [
        entry(
          id: "1F600",
          value: "😀",
          localizations: [
            localization("en", name: "grinning face", tokens: ["grin"])
          ]
        ),
        entry(
          id: "1F4A9",
          value: "💩",
          localizations: [
            localization("en", name: "pile of poo", tokens: ["poo"])
          ]
        )
      ],
      supportedEmojiIDs: ["1F600"]
    )

    let grinResults = store.results(for: "grin")
    let pooResults = store.results(for: "poo")

    #expect(grinResults.map(\.id) == ["1F600"])
    #expect(pooResults.isEmpty)
  }

  @Test func emptySupportedSetFiltersEveryEmoji() {
    let store = makeStore(
      entries: [
        entry(
          id: "1F600",
          value: "😀",
          localizations: [
            localization("en", name: "grinning face", tokens: ["grin"])
          ]
        )
      ],
      supportedEmojiIDs: []
    )

    #expect(store.results(for: "grin").isEmpty)
  }
}

private func makeStore(
  entries: [SearchIndex.Entry],
  categoryAliasesByID: [String: [String]] = [:],
  curatedAliases: [String: [String]] = [:],
  supportedEmojiIDs: Set<String>? = nil
) -> EmojiSearchStore {
  EmojiSearchStore(
    searchIndex: SearchIndex(
      availableLocaleIdentifiers: ["en", "fr"],
      entries: entries
    ),
    displayNamesByID: Dictionary(
      uniqueKeysWithValues: entries.map { entry in
        let displayName = entry.localizations.first?.name ?? entry.value
        return (entry.id.rawValue, displayName)
      }),
    categoryAliasesByID: categoryAliasesByID,
    curatedAliases: curatedAliases,
    supportedEmojiIDs: supportedEmojiIDs,
    preferredLocaleIdentifier: "en_US"
  )
}

private func entry(
  id: String,
  value: String,
  localizations: [Emoji.Localization]
) -> SearchIndex.Entry {
  SearchIndex.Entry(
    id: .init(rawValue: id),
    value: value,
    skinToneSupport: .none,
    skinToneVariants: [],
    localizations: localizations
  )
}

private func localization(
  _ localeIdentifier: String,
  name: String,
  tokens: [String]
) -> Emoji.Localization {
  Emoji.Localization(
    localeIdentifier: localeIdentifier,
    name: name,
    searchTokens: tokens
  )
}

@MainActor
private final class RetryState {
  var shouldFail = true
  var useReplacement = false
}
