import ProjectDescription

let appBundleID = "com.dimasike.mojimoji"
let baseSettings: SettingsDictionary = [
  "CODE_SIGN_IDENTITY": "Apple Development: Dmytro Mishchenko (K2R6A39AKU)",
  "CODE_SIGN_STYLE": "Manual",
  "SWIFT_APPROACHABLE_CONCURRENCY": "YES",
  "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor",
  "STRING_CATALOG_GENERATE_SYMBOLS": "YES"
]

let project = Project(
  name: "MojiMoji",
  organizationName: "dimasike",
  packages: [
    .package(path: "../../")
  ],
  targets: [
    .target(
      name: "AccessibilitySupport",
      destinations: [.mac],
      product: .framework,
      bundleId: "\(appBundleID).AccessibilitySupport",
      deploymentTargets: .macOS("26.0"),
      buildableFolders: [
        "Feature/AccessibilitySupport/Sources"
      ],
      settings: .settings(base: baseSettings)
    ),
    .target(
      name: "MojiMoji",
      destinations: [.mac],
      product: .app,
      bundleId: appBundleID,
      deploymentTargets: .macOS("26.0"),
      infoPlist: .extendingDefault(
        with: [
          "CFBundleDisplayName": .string("$(PRODUCT_NAME)"),
          "NSHumanReadableCopyright": .string("Copyright © 2026 Dmytro Mishchenko"),
          "LSUIElement": .boolean(true),
          "LSApplicationCategoryType": .string("public.app-category.utilities"),
          "EmojiMultilingualDownloadDescriptor": .string("multilingual-download")
        ]
      ),
      buildableFolders: [
        "AppSources",
        "Resources"
      ],
      dependencies: [
        .package(product: "DesignSystem"),
        .package(product: "Emojis"),
        .target(name: "AccessibilitySupport")
      ],
      settings: .settings(
        base: baseSettings.merging([
          "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "",
          "PRODUCT_NAME": "Moji Moji",
          "PRODUCT_MODULE_NAME": "$(TARGET_NAME)",
          "EXECUTABLE_NAME": "$(TARGET_NAME)"
        ])
      )
    ),
    .target(
      name: "MojiMojiTests",
      destinations: [.mac],
      product: .unitTests,
      bundleId: "\(appBundleID).Tests",
      deploymentTargets: .macOS("26.0"),
      buildableFolders: [
        "Feature/MojiMojiTests"
      ],
      dependencies: [
        .target(name: "MojiMoji")
      ],
      settings: .settings(base: baseSettings)
    ),
    .target(
      name: "AccessibilitySupportTests",
      destinations: [.mac],
      product: .unitTests,
      bundleId: "\(appBundleID).AccessibilitySupportTests",
      deploymentTargets: .macOS("26.0"),
      buildableFolders: [
        "Feature/AccessibilitySupport/Tests"
      ],
      dependencies: [
        .target(name: "AccessibilitySupport")
      ],
      settings: .settings(base: baseSettings)
    )
  ],
  schemes: [
    Scheme.scheme(
      name: "MojiMoji",
      buildAction: .buildAction(
        targets: [
          .target("MojiMoji")
        ]
      ),
      testAction: .targets(
        [
          .testableTarget(target: .target("MojiMojiTests"))
        ]
      )
    ),
    Scheme.scheme(
      name: "AccessibilitySupport",
      buildAction: .buildAction(
        targets: [
          .target("AccessibilitySupport"),
          .target("AccessibilitySupportTests")
        ]
      ),
      testAction: .targets(
        [
          .testableTarget(target: .target("AccessibilitySupportTests"))
        ]
      )
    )
  ],
  additionalFiles: [
    .glob(pattern: "Feature/**/README.md")
  ]
)
