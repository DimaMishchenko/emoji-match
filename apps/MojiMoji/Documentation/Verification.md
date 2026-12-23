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
Check that typed and selected queries have identical header controls. Use a task-owned
recipient with a known selection. Check that the connection sheet and Cloud info explain
what the provider receives. Enable one provider with a simulated account or verified test
key. Confirm that selected text and edits, including clearing, retyping and Undo, use only
the eligible connections. Check a previously typed-only profile before and after explicit
re-enabling. Confirm there is no provider sharing switch, quote icon or second prompt.
Switch account, disable a provider and replace an active key. Only the affected provider
should change scope or invalidate results. Changing the model on the same account cancels
active work and retains the connection identity. Try a temporary read failure, then a
different key outside Settings. Verify that only the matching key can receive selections.
Starting or cancelling Add Account cannot authorize an older connection.

With staggered synthetic answers, check six muted shapes per provider during typing.
After dispatch, check for one accessible progress indicator per active provider. Watch the
change in brightness pass over the first active row and hand off as results arrive. Shapes
stay in place. Verify that Reduce Motion leaves every row still. Compare the local row
positions, selection, text caret and scroll offset before and after each reply.
Return must never submit a placeholder. Check the selected item and its visibility as earlier
providers finish. A successful response must fit the reserved row. A miss or error must remove
the whole row. Measure the wait from the final edit to the first transport request separately
from server and display latency. An edit during the wait must cancel the prior query.

- Use separate throwaway keys to verify Save, replacement, removal while inactive and persistence
  without making a network request. Do not send a real credential through chat, logs, the
  clipboard, screenshots or a test fixture. Request a live key only through a private secret tool.
- For ChatGPT, have the user complete the browser sign-in and grant plan usage personally.
  Do not inspect browser credentials or other sessions. Check the first-use notice, account and
  model choices, Manage usage, sign-out and removal. Exclude email, callback URLs and identifiers
  from evidence. Cancel an attempt and check the listener stops.
- For each authorized live check, turn off the optional multilingual model and type one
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
leaves the provider off. In Manage, check the model picker and any supported speeds. Check
the Cloud info popover, automatic key-field focus, the Account and Manage Key menus and
saved connection management with the provider disabled. Reopen the picker after a change.
Turn off all optional providers. Verify browsing, keyword lookup and bundled MiniLM matches
even with old disabled preferences. Neither built-in source has a switch. Inspect `cat`, `car`, `hi`, a typo, an imported title,
a symbol and an exact toned emoji. Include short, ambiguous, misspelled, multilingual and
no-answer probes. Compare warm timings separately from model load and dispatch delays.

For FIND-02 and FIND-03, start with the built-in sources. Type `gree`, add `n`, then
append ` tea`. Keep 🍵 and ✅ through the first two edits and only 🍵 for the full phrase.
Backspace to `green` and check both items return. Verify that `appl` excludes pineapple and
wrestlers, `blue hea` includes both blue hearts, and `drink` includes 🥃 without unrelated food.
Compare the full `food & drink` group. Move through results with the arrows and clear with
Escape. Repeat the tea search with both local encoders ready. Confirm that
late suggestions leave `green t`, `green te` and `green tea` focused on 🍵. Verify that
`red flag` finds 🚩 and `flag` still lists countries.

Check that all local results share a single list and that a “Local” heading appears only
when cloud sections are visible. An older grouping preference must have no effect.
With E5 installed, verify that MiniLM, keywords and E5 contribute to the same list
for “cat”, “tea”, “fruit” and “good morning”. Check more than six meaningful suggestions for a
broad query, fewer for a specific query and the absence of unrelated substring matches. Replace
the query with “Ранкова кава”, “bonjour” and Japanese text. Check the original results disappear,
including when MiniLM has no supported input. Try a different interface locale, then turn E5
off and verify that the bundled model remains available. Literal emoji with Names & Keywords stay local.

In a disposable copy, withhold optional aliases and a secondary localization. Verify
ordinary matches remain. Withhold the core catalog, wait for the automatic retry, then
restore it and verify Retry recovers the open query. Include an app path with spaces.

With one or two previously connected providers needing attention in an isolated profile,
verify the affected sheets open from the footer. Three repairs should become one Review
action with a fix per provider in Settings. Cancel a sheet and check that its action remains.
Resolve or disable one connection, verify the hint now names only unresolved providers and
finish the other repairs. Check that the hint disappears when none remain. Dismissing the hint
must leave the provider actions usable. Verify that repeating the same failure does not
reserve a fresh row with each keystroke. Dismiss one or both hints. Verify
the reclaimed grid space, caret and selection, then reopen and relaunch with the same defaults.
Check that a different action or provider remains eligible. Confirm the per-repair 24-hour
expiry and reset after success or a changed connection using isolated logic fixtures.

With the caret in the middle of a query, click a provider name and the gap beside it.
The row should stay unchanged and typing should continue at the same caret. Tab should
still reach the grid. Check provider help and billing in Search settings. Escape clears a
prefilled query immediately. Check both light and dark appearances. Exercise independent
offline transports with staggered responses, including an empty answer, an error and responses
of one, six, seven, ten and twelve. Confirm provider headings omit numeric counts.
Down enters the first ready row. Only answers with more than
six matches show a down chevron. Confirm the first row stays put as the rest appear below.
Click both chevrons with the caret in the middle of a query and continue typing at that position.
Move forward from six to seven with the keyboard, back to six, then vertically through the
visible rows. After scrolling back up, check that the provider heading and its disclosure
are visible. Check a short second row, simultaneous disclosures, collapse with a selection on
each row and a late reply while expanded. Confirm the recipient after Return on a second-row
item and after expanding with a local selection. Scroll down in a long list, replace the query
and verify the first provider is visible with all disclosures reset. Test both a fresh query
and a cached answer. In a right-to-left layout check that the forward and back keys reverse.
Check variant identity. Confirm that expansion never changes dispatch or transmitted input.
Verify that each cloud provider waits 300 ms after the last edit, including on profiles that
previously used a shorter delay. Repeat with a faster response speed. Reopen the picker and
verify that Standard requests omit a service tier.
Open Manage separately for ChatGPT, OpenAI and Anthropic. Use local fixtures with different
catalogs and at least two pages for each API. Make Luna available after Sol in provider order.
Verify Luna is selected by default, both recommendations appear first in Luna then Sol order
and the rest retain their order. Claude uses one list with Haiku 5.5 selected. Change a model,
close and reopen, then verify the next outbound ID. Add a model to the fixture and reopen Manage.
A refresh must discover it without changing a selection. Check missing selections, failed refresh,
a saved but inactive connection and a change of identity while a request is pending.
Inspect supported speeds with different ChatGPT tiers, OpenAI Luna and Sol, and Claude Haiku
and Opus 5.5. Verify the extra usage or charge is visible before a paid choice. Changing models,
accounts or keys resets only the relevant speed. A removed tier must never be sent.
Inspect cloud and language guidance from the picker through Settings in light and dark
appearances. Check that the suggestion symbol and color carry through and that grouped
repairs name only the remaining connections. Check the contrast of labels, icons, actions
and close controls in each appearance.
Report server latency only when measured
against a separately authorized live account. Clearing and dismissal must cancel outstanding work.

When testing GEN-01, distinguish focus restoration from receipt of the actual glyph. Check
a control that reports AX no-value while inactive. Only the original window and unchanged
selection can reactivate through the creator handoff. Verify that a changed field, window,
selection or foreground app prevents stale insertion. Check a task-owned rich recipient’s
final content and the clipboard restoration marker. Never send a message to establish insertion.
Only a confirmed Apple Intelligence off state should offer setup after a creation attempt.
Check a creator that cannot launch and a full library separately. A usable original can be
copied explicitly without entering the library or Recents. Verify the small nonactivating
notice stays horizontally centered in the last picker frame, including after dragging.
Compare its center with the picker center. Expect 80 points lower in the 480-point
picker, or 80 points higher if the insertion anchor was above the picker. Check the
fallback without a caret and the screen edges. Context-menu feedback stays adjacent.
Compare clicking away with explicitly dismissing. Only the former keeps a manual copy
in the menu.
Use a private pasteboard for oversized, unreadable and intervening-copy failures. Verify
automatic restore retries stay quiet. A failed manual restore can show an error.
Distinguish unreadable bytes still referenced by an unchanged library entry from renamed
or deleted entries. Only the former offers the corresponding library. Exercise a failed
deletion, restore write access and retry. After the manifest commits, verify pending file
cleanup recovers in the background without user intervention, including across relaunch.

## Optional model installation and owned recovery

For FIND-05/SET-05, start with E5 absent in a task-owned isolated profile. MiniLM English search
must work offline. A miss should leave a blank grid, without setup in a protected prefill,
a literal or a short query. Type a longer miss. Check the delayed cloud recommendation first.
Dismiss it. Verify no replacement on that search. Enter a new confidently non-English
miss and check the offline languages suggestion. Repeat after explicitly disabling cloud.
Follow each Set Up link in both appearances. Confirm a dismissible instruction above the
correct controls, even when both sections fit. Wait longer than two seconds, then start setup
and confirm the instruction disappears. Try dismissing it, switching pages and reopening
Settings. Normal entry and single repair sheets should have no setup hint. Opening Settings
must not send a query or start a download. Check separate 30-day pauses for dismissal or setup, including repeat dismissals
and relaunch. Ignoring a suggestion delays both for one day. Verify an installed model
turned off by the user never prompts a download.
In Settings check the approximately 235 MB download and 575 MB installed-size help.
Verify no E5 switch before validation. Start, cancel, retry and remove there. Check the
installation spinner and text stay on a single line without moving other rows. Keep progress,
storage errors, cancellation and retry out of the picker. Verify a cancelled or failed
download leaves E5 off. A successful installation must validate the pinned archive, exact
extracted inventory and source model, compile the model and enable offline E5 search.
Relaunch with an immediate verification query that has only E5
matches. Check the first picker before reopening it. It must gain the verified matches,
also accept a second query and respect a previously disabled model. Confirm the same
phrase has no matches with E5 absent and built-in search running.
Remove must release the model and retain usable MiniLM and keyword results. Reopen the picker
after changing the installed model. Treat real download/compilation, cancellation and offline-after-install
as runtime checks; small injected fixtures establish only validation and state-machine behavior.
Do not alter the pinned descriptor or use the production model directory for destructive probes.

Cancel a new sign-in, decline plan access and leave a new API key blank. Each should stay
off. In local fixtures simulate accepted, rejected, cancelled and offline key checks.
Confirm Save sends a fixed token-count probe and no inference. When the default is denied,
check for a model lookup, require an explicit alternative and confirm the second Save probes
that selection. Editing the draft must drop its list. A failed replacement leaves the current key intact. Try a missing key separately from a Keychain read failure. Only
a confirmed absence disables that provider. Neither shows a setup failure in the picker.
For both APIs verify request spacing and saved key rejection across close/reopen. Verify
Update offers replacement and removal for rejected keys. For a restricted model, choose
another without changing the saved key. Verify only the permission block clears. Start with
Settings closed, then repeat with it open. For a rejected key, type immediately after Update
without clicking the key field. Reject the replacement and confirm the field takes keyboard input again and the
previous key is retained. Check that plan limits pause only the affected ChatGPT account. Check Usage, the separate API credit and payment links and Resume Search.
A temporary throttle must remain quiet. A timeout offers one Retry only on an otherwise
settled miss. Offline and cooldown states stay quiet. Missing or failed sources
preserve other enabled sources, local ranking and navigation. Exclude credentials and raw
responses from evidence.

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
