<img src="website/assets/moji-moji.png" width="104" height="104" alt="">

# Moji Moji

A better emoji picker for Mac. Press **Control-Command-Space**, type what you mean, and press **Return** to insert an emoji.

Moji Moji adds itself to your Mac’s login items on first launch. You can turn this off in **Settings → General → Launch at login**.

This repository contains the app, its shared Swift packages, and the tooling that generates its bundled emoji data. The [working spec](docs/specs/moji-moji-spec.md) describes the intended experience.

## Development

Requires macOS 26 or later, Xcode with Swift 6.3 or later, and Tuist.

Generate the Xcode workspace:

```sh
tuist generate --no-open
open moji-moji.xcworkspace
```

Build and run the `MojiMoji` scheme on your Mac. App targets live in `apps/MojiMoji` and are managed by Tuist. The root Swift package contains `DesignSystem`, `Emojis`, and the `EmojiKit` data generator with its `emoji` command-line tool.

Run shared package tests and lint Swift code from the repository root:

```sh
swift test
swift format lint Sources Tests apps -r -p
```

For app changes, follow [real-app verification](apps/MojiMoji/Documentation/Verification.md).

See the [emoji data contract](docs/specs/emojis-spec.md) for generation and resource details.

## Website

Open [the Moji Moji landing page](website/index.html) directly in a browser. It works offline.
Click the wordmark to cycle through the four emoji from the app icon.
