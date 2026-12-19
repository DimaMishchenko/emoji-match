# Emoji Match real-app verification

Use the [feature map](FeatureMap.md) to select affected IDs and dependent flows for each functional
change. Interact with the current built macOS app and observe those outcomes before handoff, or
report exactly what is blocked. A full feature tour is not required for every change. Update the
map when entry points/outcomes change, preserving stable IDs.

Builds and focused logic, persistence and content-transport tests provide supporting evidence.
They do not prove GUI behavior. Do not add automated UI, presentation or browser-rendering tests,
or introduce a UI-test framework. Retain the existing model/data/transport tests.

## Build the current worktree

The full app test suite includes real E5 parity and composition checks. On a fresh checkout,
restore its ignored maintenance package with
`python3 -B scripts/emoji-multilingual/resources.py fetch --descriptor apps/EmojiMatch/Resources/multilingual-download.json --destination apps/EmojiMatch/ModelResources/Multilingual`
before testing. Normal app builds do not require this package and do not bundle E5.

From the repository root, use the installed `xcodebuildmcp` CLI:

```sh
xcodebuildmcp macos build --scheme EmojiMatch \
  --workspace-path "$PWD/emoji-match.xcworkspace" \
  --derived-data-path /tmp/emoji-match-derived
```

The debug app is `/tmp/emoji-match-derived/Build/Products/Debug/EmojiMatch.app`.
Source-only edits inside existing buildable folders do not require Tuist regeneration. Regenerate
with `tuist generate --no-open` when manifests, dependencies, target structure or folder membership
change. If the CLI cannot perform a required workflow, first check its installed help; use direct
`xcodebuild` only as a fallback and pipe its output through `xcbeautify` with pipeline failure enabled.

Before launching, perform read-only checks for existing Emoji Match processes and their executable
paths. Do not mistake another checkout's app or an old process for this build. Record the worktree,
current revision/dirty source state, successful build and executable path; a revision alone does not
identify uncommitted changes. Launch a fresh process and confirm its PID, executable path and launch
time match this worktree's output. Do not terminate another task's instance to make room.

## Isolated launch and fixtures

The debug-only `--verification-directory` argument in [App.swift](../AppSources/App.swift) selects
isolated defaults/history and a local library. Use a unique directory; the resolved path must begin
with `/tmp/emoji-match-` (or `/private/tmp/emoji-match-`). Other paths do not enable isolation.
To exercise missing private APIs, add `--verification-no-native` to an isolated Debug launch.
Check all bundled groups, available labels and icons, keyboard variants, search and manual glyph
import. The optional symbols page and creation controls should be absent. AppKit still owns
the popover, including native detachment on systems that provide it.

```sh
verification_dir=$(mktemp -d /tmp/emoji-match-verification-XXXXXX)
/tmp/emoji-match-derived/Build/Products/Debug/EmojiMatch.app/Contents/MacOS/EmojiMatch \
  --verification-directory "$verification_dir" &
verification_pid=$!
```

Keep this launch identity and directory for the session; confirm the process is alive and owns that
executable before interacting. Isolation covers app settings/history/library, not the system
clipboard, permissions, shortcut registration or recipient documents. The defaults suite is named
`com.dimasike.EmojiMatch.verification.` followed by the directory's final path component.

Use a task-owned recipient document or local editable fixture with known starting content and a
known selection/caret. Never send real messages or change an existing user document. Use original,
nonprivate image/glyph fixtures for rich content; a screenshot of a Genmoji is not an original glyph.
Do not blindly overwrite the general clipboard for setup. Preserve its current ownership and use
controlled fixture copies; restore only while still owning the value, preserving intervening copies.

## Observe the affected outcomes

For FIND-05/SET-05, Settings → Search independently controls Names & Keywords, MiniLM, E5 and Luna. With
Luna off and E5 already installed, verify each local model and automatic selection with both enabled without network, and direct name/shortcode/glyph matches staying
ahead of suggestions. Verify cold model loading, repeated searches, typing during inference, clearing,
dismissal and preserved keyboard selection. Luna requires a saved Keychain key; never paste real keys into logs or fixtures. Verify Save/Remove using a task-owned credential namespace,
and observe local fallback after an injected/unavailable provider without treating it as live success.
With Luna enabled and separate prefill sharing off, verify a lock for selected text and no Luna
results or credential requests after editing, clearing or Undo. A fresh empty picker permits typed
Luna searches. Use only a task-owned fixture to check the second opt-in and cloud indicator. Verify
Settings warns that selected text can be transmitted and billed without further typing. Changes
apply on reopening the picker. Check that clearing and closing remove cached queries while preserving
dispatch cooldowns. Compare E5 requests with and without local results during rapid edits.

Use Settings → Search in the isolated app to configure Luna with its Keychain key.
Request secrets through the secure secret tool. Provider transport unit tests use injected responses;
they do not establish live-provider behavior. No key-file override or search-result recording path is maintained. The five-minute caches are scoped to one picker
presentation. Native tokenizer/vector parity and logic tests support, but do not prove, visible
result order or live-provider quality.

Prefer native computer-use interaction with the actual app and recipient. Bounded native AX or
keyboard helpers are allowed when needed for inspection/input; keep them task-owned and temporary.
They are not a maintained test harness. Do not document ephemeral helper paths as dependencies.
After an input action, wait for the expected window/control state rather than assuming the action
return proves completion. An inactive Settings window may consume a first click only to activate.

Choose flows from the changed IDs and their dependencies, for example:

- Picker/header changes: OPEN-01–03 and FIND-02–03, including anchored and no-anchor opening,
  drag detachment, native-close/header inset behavior, typing and dismissal.
- Library changes: affected LIB IDs, then FIND-01–02 and SEND-02–03 for saved content; include
  restart when persistence changes, and confirm source files remain intact. Check a full 256-item
  library with a cold start and repeated openings. Compare a same-size in-place change with the
  original modification date restored, atomic replacement, removal, repair and a symlink.
  Import 256 distinct images together, then repeat the same batch. Confirm Settings stays responsive,
  one batch becomes visible at a time and the repeat creates no extra items. Mix in an unreadable
  file to check the error report and verify that the other images survive a restart. A missing
  or damaged item must leave picker results and remain manageable in Settings. Copy and paste must
  verify the bytes independently of cached previews. Confirm large animation previews are still
  while their delivered file retains the original frames. In disposable fixtures only, simulate an
  unreadable manifest and an unremovable last copy. Verify backup contents, confirmed reset,
  Finder reveal and Retry Cleanup after restart. Confirm unrelated files and reimports survive.
  With corrupt history, Clear History must resume recording and preserve favorites and both galleries.
- Genmoji changes: GEN-01–02 plus affected library/delivery flows. Move/resize Settings before
  clicking Create Genmoji to check its fresh, horizontally centered button anchor; observe capture,
  cancellation and visibility. Confirm existing prompt text survives, switching applications
  cancels without taking back focus, and no creator polling remains after cancellation or Add.
- Insertion/clipboard changes: SEND-01–03 with an owned recipient, a known selection, actual
  resulting content and an intervening copy. Cover Unicode-only and rich paths relevant to the fix.

For everyday-input changes, sample native fields/editors, Electron editors/search, a browser,
a messaging draft and an owned terminal receiver. Use the apps actually installed; record login,
setup and unavailable-window blockers without treating them as passes. Never send a message,
execute pasted terminal text, overwrite a nonempty draft, or alter another app's setup to obtain a
test result. A terminal receiver should record literal input rather than run it as a shell command.
Allow recipient processing to finish before reading the result or switching apps. Empty web
editors may expose a synthetic newline; verify one exact inserted emoji and restore the logical
empty state without treating that newline as authored content.

For same-window recovery, focus an empty Notes search, open the picker and choose an emoji. Read
the actual search value after its results update, rather than assuming current AX focus still names
the field. A different selected field, window, application or selection must never receive a stale
paste. For rich filtering, compare an input exposing `AXTextualContextSourceCode` with an ordinary
editor and search; missing or unrelated context falls through to the existing heuristics. Verify Unicode still inserts while
all rich categories, recents, favorites, search results and creation respect the restriction.

A screenshot proves appearance, not insertion. Read the recipient's resulting text or inspect its
actual rich attachment/glyph; posting a paste event or recording usage does not prove consumption.
For rich content, distinguish inline insertion from a large attachment, filename or plain title.
Keep Finder, plain TextEdit and unknown rich-recipient gaps qualified until each is observed.

The picker is nonactivating: the recipient may remain frontmost while Emoji Match owns search
keyboard input. Verify where typing actually lands instead of requiring Emoji Match to be frontmost.
For global shortcut takeover/restoration, injected keys may miss the OS path. If so, physical user
input is required to finish that check; report it pending/blocked instead of claiming a pass.
Native Genmoji availability and system permissions can also block a path; describe the exact limit.

## Handoff and cleanup

Report selected feature IDs, build identity, actual recipient/OS scope, observed outcomes and any
failures or blocked checks. Separate build/logic results from real GUI evidence. These documents
remain acceptance guidance; do not commit screenshots, logs or session evidence to the repository.
Retain useful verification captures under the ignored `tmp/verification/emoji-match/` directory
or outside the repository. Captures are deliverables: do not delete them after inspection. Include
their locations in the handoff; cleanup applies to disposable helpers and isolated app data.

Stop only the exact task-owned PID after rechecking its identity; never kill by app name or globally
terminate CharacterPalette. Remove only the task-owned isolated app-data directory, temporary helpers
and fixtures; keep the retained verification captures. Clean the exact isolated defaults suite after app exit; do not reset production
preferences or revoke system permissions. Temporary tools must clean up their files automatically,
including on failure; retain ownership information until cleanup completes.

For SET-03, choose a skin tone in General, reopen the picker and search for a hand/person emoji;
observe the selected tone. Restart the isolated app to check persistence, then choose yellow.
Verify an explicit per-emoji variant remains unchanged and favorites/recents retain their exact
sequences. For OPEN-03, inspect a slow drag as well as the detached result: one native circled
Close control, centered alongside search, no icon swap, query/focus preserved, and usable Close.
For LIB-02, check context-menu deletion on both selected and unselected tiles, plus navigation
with Caps Lock enabled. The gallery has no footer actions or success-status area.

For GEN-01/02, compare the picker and creator content bounds (320×480) and framed bounds,
and check both activation origins: leave Settings open in the background, trigger creation from
the picker and confirm Settings does not come forward; trigger directly from Settings and confirm
it stays visible. For FIND-01, verify headings for catalog and populated saved/recent sections.

For OPEN-03, record the first held drag from both the 11-point top strip and the empty header
background below search. AppKit's native path continues tracking before its release callback;
inspect those frames as well as the final detached state. Repeat a second drag, query editing,
Close and rapid dismissal/reopening. Preserve the before/after captures in the ignored directory.
For SET-04, open the actual status menu with another app active, choose Settings, and observe
the frontmost app and key window. Repeat with minimized Settings and with a quick app switch.

## Direct isolated verification entry points

With a valid `--verification-directory`, Debug `--verification-open-settings` opens the real Settings
window at launch so native control can bind this menu-bar app. `--verification-query "authored probe"`
opens the actual picker with that query and no captured recipient; it can verify visible results,
typing/cancellation and navigation, but cannot establish insertion. For SEND-01 use the normal
menu/shortcut entry from a task-owned recipient. Both overrides are absent in Release.

For independent source controls, check Luna key entry/save appears only while enabled and a saved key remains removable when disabled;
reopen the picker after changing settings. Disable all four and
verify a nonempty query yields no source results while empty-query browsing still works. Enable
Names & Keywords alone and verify imported-title, emoji and symbol matching. Enable each model
alone, then both; ensure disabled sources do not dispatch and only the language-appropriate model
runs. A disabled selected model must not fall back to the other encoder. Enable Luna in an isolated
profile without a Luna key: Luna should report its own missing-key message while other sources
remain usable. Never use a real key for this check.

Enable Group results by provider. Verify fixed labeled sections, independent loading/error/no-results
messages, and the same family under two providers with distinct item identities. Check arrows,
Return and skin-tone variants across section boundaries. Turn grouping off, reopen and confirm
mixed results deduplicate while keeping exact lexical protection. Clearing restores browsing and
cancels every operation; editing query/locale hides stale statuses as well as old matches. Grouping
alone must not alter requests or enabled source membership.

For semantic language routing, use an isolated profile with E5 installed, both models enabled, grouping on and
Luna off. Search “good morning” and verify MiniLM alone appears; replace it with
“Ранкова кава”, “bonjour” or Japanese text and verify E5 alone appears with no stale MiniLM rows
or status. Repeat English text in a non-English interface and non-English text in an English
interface. Ambiguous short terms can use E5. Clear/dismiss must cancel the active model.

## Optional model installation and owned recovery

For FIND-05/SET-05, start with E5 absent in a task-owned isolated profile. MiniLM English search
must work offline; another-language query must offer an explicit model-download action, without
starting a download automatically. In Settings, inspect the approximately 235 MB download and 575 MB installed-size disclosure.
Explicitly start download, observe progress, cancel, retry and remove. The picker also offers Cancel Download while an explicit download is active. Downloading must send no search
query. Verify failure/cancellation leaves no promoted partial model; a successful install validates
the pinned archive, exact extracted inventory and source model, compiles it, and enables offline E5
search. Remove must release the model and retain usable MiniLM/lexical results. Reopen the picker
after source/grouping changes. Treat real download/compilation, cancellation and offline-after-install
as runtime checks; small injected fixtures establish only validation and state-machine behavior.
Do not alter the pinned descriptor or use the production model directory for destructive probes.
In a disposable profile only, interrupt a transfer, then relaunch and verify the abandoned transfer
is reclaimed and a valid previous model still works. With a second lease held, cleanup must skip the
active directory. Inject short, oversized and out-of-space writes, and verify an existing archive
cannot be overwritten. For large files, record peak footprint during validation separately from the
first prediction. Compare ranking and vector parity against the pinned model fixtures.

For Luna, verify app-owned request spacing and rejected-key/cooldown state across close/reopen; a rejected key
requires credential recovery, and reopening cannot evade a rate limit. Inspect typed Settings,
Retry, wait and query-edit recovery without logging credentials or raw responses. Missing/failed
sources must preserve all other enabled sources, grouping and navigation.

Focused input tests should cover exactly 256 extended grapheme clusters, rejection beyond that
limit, and the additional 2,000-scalar/8,000-UTF-8-byte bounds before trimming/cache/routing/model
work, with cancellation taking precedence. Use combining marks, flags and ZWJ emoji to distinguish
characters from scalars or UTF-16 units; a single pathological grapheme must still respect the
scalar/byte bounds. Check that an oversized selected-text prefill is skipped entirely and that programmatic queries keep a bounded prefix.
With owned fixtures, change selected text without moving the range and confirm Copy is offered.
Test missing ranges, competing copies and quitting immediately after dispatch. Start an image
conversion, then select another item, copy outside the app or rename/delete the original. Check
that an older conversion cannot replace a newer copy. Inspect the oriented image and transparent
padding for both PNG and rich paste. Compare total conversion time separately from AppKit stalls.
Exercise restore write failures and recovery on a unique named board only. Verify a conflicting
shortcut restores the previously working binding or reports failure if both are unavailable.

Open an empty picker and type directly, without clicking the search field. Check the focused
search value, caret and vertical alignment. Use Down and Space to open variants, dismiss with
Escape and check editing again. Repeat without native support.
In the native search field, type and paste at the end and middle of a full query, replace a selected
range, and verify the untouched suffix survives and the caret follows the accepted insertion.
Exercise an explicit replacement range different from the selection. Check whole-grapheme clipping
when only part of a pasted string fits. During IME composition, marked text must not dispatch;
committing it must apply all limits before search receives the query, replacing the marked range
and leaving the caret after the accepted insertion. Logic tests alone do not establish native
text-field or IME behavior; record an unavailable hardware IME check as unverified.

Offline release-helper checks (no model download):

```sh
python3 -B -m unittest discover -s scripts/emoji-multilingual -p 'test_resources.py' -v
python3 -B -O -m unittest discover -s scripts/emoji-multilingual -p 'test_resources.py' -v
```

These synthetic fixtures exercise deterministic pack/fetch/unpack validation and cleanup, including
corrupt archives, unsafe inventories, untrusted URLs/redirects and preservation of changed local
resources. They do not verify a hosted asset, real model parity or the installed app. Maintenance
pack/fetch commands and the release boundary are documented in
[`scripts/emoji-multilingual/README.md`](../../../scripts/emoji-multilingual/README.md).

For search visual checks, `--verification-appearance light` or `--verification-appearance dark`
can accompany the isolated Debug launch arguments. This overrides only the task-owned app's
appearance; it does not change macOS appearance preferences and is absent from Release builds.

For FIND-01–05, search for `👍🏽`, `👩🏿‍💻`, `☕️` and an emoji matching a saved title with
a different default skin tone. Check the visible choice before and after the provider delay.
With Names & Keywords enabled the literal keeps its tone without a model request. Search
for `emoji for an "Architecture" section header`, wait, then repeat while moving with arrows.
Confirm the highlight and Return agree and clearing the field reopens browsing. Check a glyph
imported as a sticker and a missing original in isolated storage. Only the available sticker
belongs in the picker. Missing originals remain repairable in Settings.
