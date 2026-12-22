# Moji Moji real-app verification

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
`python3 -B scripts/emoji-multilingual/resources.py fetch --descriptor apps/MojiMoji/Resources/multilingual-download.json --destination apps/MojiMoji/ModelResources/Multilingual`
before testing. Normal app builds do not require this package and do not bundle E5.

From the repository root, use the installed `xcodebuildmcp` CLI:

```sh
xcodebuildmcp macos build --scheme MojiMoji \
  --workspace-path "$PWD/moji-moji.xcworkspace" \
  --derived-data-path /tmp/moji-moji-derived
```

The debug app is `/tmp/moji-moji-derived/Build/Products/Debug/Moji Moji.app`.
Source-only edits inside existing buildable folders do not require Tuist regeneration. Regenerate
with `tuist generate --no-open` when manifests, dependencies, target structure or folder membership
change. If the CLI cannot perform a required workflow, first check its installed help; use direct
`xcodebuild` only as a fallback and pipe its output through `xcbeautify` with pipeline failure enabled.

Before launching, perform read-only checks for existing Moji Moji processes and their executable
paths. Do not mistake another checkout's app or an old process for this build. Record the worktree,
current revision/dirty source state, successful build and executable path; a revision alone does not
identify uncommitted changes. Launch a fresh process and confirm its PID, executable path and launch
time match this worktree's output. Do not terminate another task's instance to make room.

## Isolated launch and fixtures

The debug-only `--verification-directory` argument in [App.swift](../AppSources/App.swift) selects
isolated defaults/history and a local library. Use a unique directory; the resolved path must begin
with `/tmp/moji-moji-` (or `/private/tmp/moji-moji-`). Other paths do not enable isolation.

```sh
verification_dir=$(mktemp -d /tmp/moji-moji-verification-XXXXXX)
"/tmp/moji-moji-derived/Build/Products/Debug/Moji Moji.app/Contents/MacOS/MojiMoji" \
  --verification-directory "$verification_dir" &
verification_pid=$!
```

Keep this launch identity and directory for the session; confirm the process is alive and owns that
executable before interacting. Isolation covers app settings/history/library, not the system
clipboard, permissions, shortcut registration or recipient documents. The defaults suite is named
`com.dimasike.mojimoji.verification.` followed by the directory's final path component.

For SET-06, test hosts and isolated Debug launches skip automatic registration. The switch
controls the real macOS login item even with isolated defaults. Use a separately signed copy
with a unique, task-owned bundle identifier and fresh defaults before changing it. Launch
normally and confirm it appears in Login Items without opening a window. Switch
Launch at login off, check that the app keeps running and relaunch to verify the opt-out. Switch
it on. If macOS offers a background activity switch for the test copy, turn it off and reopen
General. Check the approval guidance and Login Items button, then restore the test copy’s
approval. Remove only the test copy from Open at Login in System Settings. Return to General
and relaunch to check that the item stays off. Confirm both system lists are clear of test items
before retiring the copy and its data. Report an actual sign-out and login separately.

Use a task-owned recipient document or local editable fixture with known starting content and a
known selection/caret. Never send real messages or change an existing user document. Use original,
nonprivate image/glyph fixtures for rich content; a screenshot of a Genmoji is not an original glyph.
Do not blindly overwrite the general clipboard for setup. Preserve its current ownership and use
controlled fixture copies; restore only while still owning the value, preserving intervening copies.

## Observe the affected outcomes

For OPEN-02, FIND-03, FIND-05, SET-05 and dependent SEND-01, start with all cloud providers
off. Check immediate local matches, both local encoders, late results, editing and dismissal.
Check that neither typing nor opening with selected text shows a lock when cloud search is off.
Use a task-owned recipient with known selected text. Enable all providers without sharing and
verify the lock explanation, editing, clearing, retyping and Undo. A separate opt-in is
required for each prefilled destination. Check a permitted subset and verify the selection privacy popover
identifies allowed, excluded and billable destinations. Change the ChatGPT account or model,
disable one provider and replace one credential. Each change should revoke only the affected
grant and cancel only that provider's in-flight results. Use an injected key change outside
Settings too. Verify that the new key receives no selected text until explicitly approved.
Verify that starting and cancelling Add Account cannot grant access to the prior registration.

With staggered synthetic answers, check the six static circles during typing, then the
accessible searching state and gentle pulse. With Reduce Motion on, keep the circles still. Compare the
local row positions, selection, text caret and scroll offset before and after each reply.
In the privacy popover, select a provider while its section is loading. Return must never select
a hidden local item. Once loaded, check the selected item and its visibility as earlier providers
finish. Compare normal and Fast mode at the transport boundary using identical models and
credentials. Report that measurement separately from server and display latency.

- Use separate throwaway keys to verify Save, replacement, removal while inactive and persistence
  without making a network request. Do not send a real credential through chat, logs, the
  clipboard, screenshots or a test fixture. Request a live key only through a private secret tool.
- For ChatGPT, have the user complete the browser sign-in and grant plan usage personally.
  Do not inspect browser credentials or other sessions. Check the first-use notice, account and
  model choices, Manage usage, sign-out and removal. Exclude email, callback URLs and identifiers
  from evidence. Cancel an attempt and check the listener stops.
- For each authorized live check, enable grouping, disable the local sources and type one
  synthetic query such as “coffee” into an initially empty picker. Check that the selected
  provider returns a catalog family. Check the recipient's final value separately if testing
  insertion. Do not count a browser redirect, saved credential, model list, HTTP success alone,
  injected response or local result as a live recommendation. Report gaps separately for each path.

No key-file override or result recording path is maintained in the app. Follow the
[online search contract](OnlineSearch.md) for credential isolation and recovery.

Prefer native computer-use interaction with the actual app and recipient. Bounded native AX or
keyboard helpers are allowed when needed for inspection/input; keep them task-owned and temporary.
They are not a maintained test harness. Do not document ephemeral helper paths as dependencies.
After an input action, wait for the expected window/control state rather than assuming the action
return proves completion. An inactive Settings window may consume a first click only to activate.

Choose flows from the changed IDs and their dependencies, for example:

- Picker/header changes: OPEN-01–03 and FIND-02–03, including anchored and no-anchor opening,
  drag detachment, native-close/header inset behavior, typing and dismissal.
- Library changes: affected LIB IDs, then FIND-01–02 and SEND-02–03 for saved content; include
  restart when persistence changes, and confirm source files remain intact.
- Genmoji changes: GEN-01–02 plus affected library/delivery flows. Move/resize Settings before
  clicking Create Genmoji to check its fresh, horizontally centered button anchor; observe capture,
  cancellation and visibility. For picker-origin creation, check return to a task-owned
  recipient that temporarily hides its focused control. Inspect the final range and glyph
  representation. A focus-only probe, a supplied adaptive glyph and a real system-generated
  glyph are different checks. Distinguish each from a T3 composer actually accepting the paste.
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

The picker is nonactivating: the recipient may remain frontmost while Moji Moji owns search
keyboard input. Verify where typing actually lands instead of requiring Moji Moji to be frontmost.
For global shortcut takeover/restoration, injected keys may miss the OS path. If so, physical user
input is required to finish that check; report it pending/blocked instead of claiming a pass.
Native Genmoji availability and system permissions can also block a path; describe the exact limit.

## Handoff and cleanup

Report selected feature IDs, build identity, actual recipient/OS scope, observed outcomes and any
failures or blocked checks. Separate build/logic results from real GUI evidence. These documents
remain acceptance guidance; do not commit screenshots, logs or session evidence to the repository.
Retain useful verification captures under the ignored `tmp/verification/moji-moji/` directory
or outside the repository. Captures are deliverables: do not delete them after inspection. Include
their locations in the handoff; cleanup applies to disposable helpers and isolated app data.

Stop only the exact task-owned PID after rechecking its identity; never kill by app name or globally
terminate CharacterPalette. Remove only the task-owned isolated app-data directory, temporary helpers
and fixtures; keep the retained verification captures. Clean the exact isolated defaults suite after app exit; do not reset production
preferences or revoke system permissions. Temporary tools must clean up their files automatically,
including on failure; retain ownership information until cleanup completes.

For SET-01 and SET-02, use General to record a shortcut, test invalid input, cancel, then
record a valid one. Check that Reset appears for a custom shortcut and the permission row
reflects current Accessibility access. Check the Recents confirmation before clearing history.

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

In Search settings check Local and Cloud. Verify that cancelling Sign In or Add Key
leaves the provider off. Compare Standard and Fast after enabling one. Check the Cloud
info popover, automatic key-field focus, sharing confirmation, the Account options menu and
saved connection management with the provider disabled. Reopen the picker after a change.
Disable every source and verify that an empty query still browses and a typed query offers
settings. With Names & Keywords alone inspect `cat`, `car`, `hi`, a typo, an imported title,
a symbol and an exact toned emoji. Include short, ambiguous, misspelled, multilingual and
no-answer probes. Compare warm timings separately from model load and dispatch delays.

For FIND-02 and FIND-03, start with Names & Keywords alone. Type `gree`, add `n`, then
append ` tea`. Keep 🍵 and ✅ through the first two edits and only 🍵 for the full phrase.
Backspace to `green` and check both items return. Verify that `appl` excludes pineapple and
wrestlers, `blue hea` includes both blue hearts, and `drink` includes 🥃 without unrelated food.
Compare the full `food & drink` group. Move through results with the arrows and clear with
Escape. Repeat the tea search with both local encoders ready. In Combined confirm that
late suggestions leave `green t`, `green te` and `green tea` focused on 🍵. Inspect each
source separately. Verify that `red flag` finds 🚩 and `flag` still lists countries.

In Local → Results compare Combined (the default) and By source for the same query. Check
that a strong combined result only has a “Local” heading when cloud rows are present.
With E5 installed, choose By source and verify English and multilingual suggestions together
for “cat”, “tea”, “fruit” and “good morning”. Check more than six meaningful suggestions for a
broad query, fewer for a specific query and the absence of unrelated substring matches. Replace
the query with “Ранкова кава”, “bonjour” and Japanese text. Check the original results disappear,
including when MiniLM has no supported input. Try a different interface locale, then each encoder
alone. Only enabled sources should dispatch. Literal emoji with Names & Keywords stay local.

With all three cloud providers enabled, inspect sign-in and missing-key states in an isolated
profile. Confirm the actions open the correct setup sheet directly. Before typing, check field
help names the enabled destinations. A typed query has no separate cloud button. Check
billing help on provider names. With the caret in the middle of a query, click a provider
name and the gap beside it. The row should stay unchanged and typing should continue at
the same caret. Tab should still reach the grid. Clicking the chevron toggles extra matches.
With selected text, check usage, settings and result links in the privacy popover. Press Escape to dismiss it
and continue typing at the original caret. Check both light and dark appearances. Exercise
independent offline transports with staggered responses, including an empty answer, an error
and responses of one, six, seven, ten and twelve. Confirm that the selection privacy popover
and provider headings omit numeric counts. Down enters the first ready row. Only answers with more than
six matches show a down chevron. Confirm the first row stays put as the rest appear below.
Click both chevrons with the caret in the middle of a query and continue typing at that position.
Move forward from six to seven with the keyboard, back to six, then vertically through the
visible rows. After scrolling back up, check that the provider heading and its disclosure
are visible. Check a short second row, simultaneous disclosures, collapse with a selection on
each row and a late reply while expanded. Confirm the recipient after Return on a second-row
item and after expanding with a local selection. Scroll down in a long list, replace the query
and verify the first provider is visible with all disclosures reset. Test both a fresh query
and a cached answer. In a right-to-left layout check that the forward and back keys reverse.
Check variant identity and grouping on and off.
Confirm expansion and grouping never change dispatch or transmitted input. Compare Fast mode dispatch
to standard mode with the same model and billing route. Report server latency only when measured
against a separately authorized live account. Clearing and dismissal must cancel outstanding work.

When testing GEN-01, distinguish focus restoration from receipt of the actual glyph. Check
a control that reports AX no-value while inactive. Only the original window and unchanged
selection can reactivate through the creator handoff. Verify that a changed field, window,
selection or foreground app prevents stale insertion. Check a task-owned rich recipient’s
final content and the clipboard restoration marker. Never send a message to establish insertion.

## Optional model installation and owned recovery

For FIND-05/SET-05, start with E5 absent in a task-owned isolated profile. MiniLM English search
must work offline. Grouped E5 or an unresolved query must offer an explicit download action
without starting it automatically. In Settings, check the approximately 235 MB download and
the 575 MB installed-size help. Toggle Show Download in Picker and reopen to check visibility.
Explicitly start download, observe progress, cancel, retry and remove. The picker also offers
Cancel during a download. Downloading must send no search
query. Verify failure/cancellation leaves no promoted partial model; a successful install validates
the pinned archive, exact extracted inventory and source model, compiles it, and enables offline E5
search. Remove must release the model and retain usable MiniLM/lexical results. Reopen the picker
after source/grouping changes. Treat real download/compilation, cancellation and offline-after-install
as runtime checks; small injected fixtures establish only validation and state-machine behavior.
Do not alter the pinned descriptor or use the production model directory for destructive probes.

For both API providers, verify request spacing and rejected-key/cooldown state across close/reopen.
A rejected key requires credential recovery, and reopening cannot evade a rate limit.
Check that plan limits pause only the affected ChatGPT account and no provider substitutes for it. Inspect typed Settings,
Retry, wait and query-edit recovery without logging credentials or raw responses. Missing/failed
sources must preserve all other enabled sources, grouping and navigation.

The search field accepts 256 whole characters, with additional provider bounds of 2,000 Unicode
scalars and 8,000 UTF-8 bytes. See the [app spec](../../../docs/specs/moji-moji-spec.md) for
input semantics.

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
