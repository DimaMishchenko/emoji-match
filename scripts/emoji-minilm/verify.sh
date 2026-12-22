#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/emoji-minilm-native-XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/module-cache"
frameworks="$(xcrun --show-sdk-platform-path)/Developer/Library/Frameworks"
flags=(-parse-as-library -default-isolation MainActor -enable-upcoming-feature NonisolatedNonsendingByDefault -module-cache-path "$work/module-cache")
sources=(apps/MojiMoji/AppSources/Search/EmojiMiniLM*.swift apps/MojiMoji/AppSources/Search/EmojiSearchMatch.swift apps/MojiMoji/AppSources/Search/EmojiSearchInput.swift apps/MojiMoji/AppSources/Search/EmojiModelResourceValidation.swift apps/MojiMoji/AppSources/Search/EmojiModelInference.swift)
swiftc "${flags[@]}" "${sources[@]}" scripts/emoji-minilm/NativeCheck.swift -o "$work/native-check"
"$work/native-check" "$PWD/apps/MojiMoji/Resources/MiniLM" > "$work/native-source-parity.json"
"$work/native-check" "$PWD/apps/MojiMoji/Resources/MiniLM" "$work/flat-app-resources"
"$work/native-check" "$work/flat-app-resources" > "$work/native-parity.json"
swiftc "${flags[@]}" -enable-testing -emit-library -emit-module -module-name MojiMoji -emit-module-path "$work/MojiMoji.swiftmodule" "${sources[@]}" -o "$work/libMojiMoji.dylib"
cat > "$work/TestMain.swift" <<'SWIFT'
import Testing
@main struct TestMain {
  static func main() async {
    let result: CInt = await Testing.__swiftPMEntryPoint()
    if result != 0 { fatalError("Tests failed with code \(result)") }
  }
}
SWIFT
swiftc "${flags[@]}" -load-plugin-library "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib" -I "$work" -L "$work" -lMojiMoji -F "$frameworks" -framework Testing -Xlinker -rpath -Xlinker "$frameworks" -Xlinker -rpath -Xlinker "$work" apps/MojiMoji/Feature/MojiMojiTests/EmojiMiniLM*.swift "$work/TestMain.swift" -o "$work/focused-tests"
"$work/focused-tests" 2>&1 | tee "$work/focused-tests.log"
cat "$work/native-parity.json"
