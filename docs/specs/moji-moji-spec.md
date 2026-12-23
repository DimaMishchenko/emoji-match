# Moji Moji

> Working spec for shaping the first version of the app. This document is intentionally temporary
> and may later be replaced by app-level documentation such as a README.

## Summary

Moji Moji is an emoji picker for Mac. It opens where you’re typing and adds search, favorites,
and recent selections to the familiar system picker experience.

The app ships as `Moji Moji.app` with the bundle identifier `com.dimasike.mojimoji`. Settings,
Keychain services, history, libraries, and downloaded models use that identity. A fresh install
starts with its own data and permissions. It leaves installations under other identifiers untouched.

The core loop is:

1. Trigger a global shortcut while typing.
2. Type what you mean, or use currently selected text as the starting query.
3. See a ranked list of emoji suggestions.
4. Press Enter to paste the best result into the current app.

## Problem

Default emoji pickers are good when the user already knows the emoji or exact keyword.

They are poor at intent-based lookup such as:

- `emoji for an "Architecture" section header`
- `emoji for a section header`
- `anime`
- `soft spring vibe`
- `subtle celebration`

The current workaround is to leave the writing flow and ask an LLM for emoji suggestions. That is
slow, repetitive, and unnecessary for such a small task.

## Current Development Target

- macOS only
- global shortcut first
- native-sized emoji popover, not a replacement keyboard
- default action is paste
- semantic lookup is core
- supports quick browsing of the full emoji library

## V1 Scope

### Core Features

#### 1. Global shortcut launcher

The app opens from a user-configurable global shortcut or from Open Moji Moji in the menu bar.
The menu bar shows a smiling magnifier. A warning triangle replaces it if shortcut registration
fails, the clipboard needs restoring or a selection is waiting for manual copying.

Expected behavior:

- opens directly into the full emoji browser in a native AppKit popover
- focuses the search field immediately
- can be used without touching the mouse
- still allows quick browsing of the full emoji library, similar to the default picker

#### 2. Query-based emoji search

The app supports:

- direct keyword search with normalized matching
- category and group search
- multilingual search across all bundled locales
- deterministic ranking of exact, prefix, and contains matches
- maintainer-authored aliases bundled with the app

Examples:

- `sparkle`
- `flower`
- `emoji for an "Architecture" section header`
- `anime`
- `subtle celebration`

Concrete search behavior:

- normalize case, accents, and width before matching
- tokenize queries and emoji keywords on punctuation and whitespace
- prepare the immutable keyword index away from the main actor. Accept edits while preparation runs,
  update the pending query on completion and expose retry on failure. Keep the last query's rankings
  only for the open session. Reuse them for normal, strong and exact results.
- search against every bundled locale loaded through `Emojis.searchIndex(locales: .all)`
- index reviewed aliases from `emoji-search-aliases.json` and the meaningful words in each phrase
- include all qualifying Names & Keywords results without a count limit
- rank exact matches ahead of prefix matches, prefix matches ahead of contains matches, and use
  stable sort-order ties after that
- ignore unsupported Apple-only emoji in the same way the app’s browser already does

#### 3. Selected-text prefill

If the user has text selected when the shortcut is triggered, that text becomes the initial query.

Expected behavior:

- selected text is used only for the current lookup
- if the selection is inaccessible, incomplete or larger than the query limit, the launcher opens empty
- no automatic replacement occurs in v1

If text is selected, the UI may also expose an explicit `Emojify` action that enriches the selected
text with emoji suggestions. This should be a deliberate secondary action, not the default path.

#### 4. Ranked suggestions

The app shows a small ranked list of emoji results.

The top result should usually be the default action.

The list should favor:

- strong exact matches
- semantically relevant results
- common and broadly useful emoji over overly obscure matches when relevance is similar

#### 5. Paste as the default action

Pressing Enter pastes the selected emoji into the current app.

This is the primary success path for the product.

Secondary actions may exist, but the default should remain:

- trigger
- query
- Enter

#### 6. Recents and most used

The app stores local usage history on device.

V1 behavior:

- recent selections
- frequently used selections
- local only
- deterministic ranking that favors recency first and frequency second
- stable tie-breaking by emoji id and displayed value
- empty-query browsing can surface history above the catalog without replacing catalog browsing
- persist to `UserDefaults` or an equivalent local store
- record only after the app successfully creates and posts the paste shortcut events
- merge repeated emoji selections by stable ID/value
- retain count and last-used timestamp for each emoji
- bound the retained history to a small fixed window
- sort empty-query suggestions by recency first, then frequency as a tie-breaker, then stable emoji key

The empty-query default state should surface these results above the catalog browser when history
exists, but it should not replace catalog browsing itself.

#### 7. Secondary copy actions

Secondary actions may include:

- copy emoji to clipboard
- copy emoji as image

These are useful, but not the defining behavior of v1.

## Core UX Flow

### Flow A: Direct lookup

1. User triggers the global shortcut.
2. Launcher appears and search field is focused.
3. User types a query such as `flower`.
4. Results update immediately.
5. User presses Enter to paste the top emoji, or chooses a different result.

### Flow B: Intent lookup

1. User triggers the global shortcut.
2. User types a natural-language query such as `emoji for an "Architecture" section header`.
3. Search system interprets the phrase as intent, not literal keyword matching only.
4. Results are ranked by semantic relevance.
5. User presses Enter to paste the best match.

### Flow C: Selected-text prefill

1. User selects text in another app.
2. User triggers the global shortcut.
3. The selected text is inserted into the search field automatically.
4. Results are shown immediately.
5. User chooses one and pastes it manually via Enter.

### Flow D: Selected-text emojify

1. User selects text in another app.
2. User triggers the global shortcut.
3. The selected text is inserted into the search field automatically.
4. User chooses the `Emojify` action instead of the default paste action.
5. The app produces an emoji-enriched version of the selected text and inserts it back only after
   explicit confirmation.

## Supported Flows

This section lists the flows the product should intentionally support, even while some details are
still open.

### Primary Flows

#### Flow 1: Open launcher

1. User triggers the global shortcut with no selected text.
2. Launcher appears and focuses the search field.
3. If the query is empty and history exists, the launcher may show recent/frequent suggestions as a
   lightweight default state above the catalog browser.
4. User can begin typing immediately.

#### Flow 2: Search and insert

1. User types a query such as `flower`, `sparkle`, or `emoji for a section header`.
2. Local search results appear immediately while typing when relevant matches exist.
3. AI-enhanced results may appear later as a secondary layer when helpful.
4. User can confirm a result without waiting for AI if the direct result is already good enough.
5. Confirming inserts the chosen emoji into the current app and closes the launcher.

Notes:
- direct and natural-language queries are not separate product flows; both use the same search UI
- natural-language queries may sometimes show mostly AI-driven results

#### Flow 3: Selected-text prefill

1. User selects text in another app.
2. User triggers the global shortcut.
3. The selected text becomes the initial query when available.
4. Results appear for that query.
5. User selects an emoji to insert.

#### Flow 4: Recents and most used

1. User opens the launcher with an empty query.
2. Launcher may show recent selections and frequently used emoji while keeping the catalog browser
   available below them.
3. User can choose one directly without typing.
4. Once typing starts, search results become the primary view.

#### Flow 5: Full catalog browsing

1. User opens the launcher.
2. The emoji catalog is visible immediately.
3. User browses by category, grouping, or search within the catalog.
4. User selects an emoji and inserts it into the current app.

### Result States

Show ready results immediately. Eligible cloud connections reserve a row above local matches.
Swap in successful replies in place. Drop empty and failed sections, including their spacing.
Keep the grid scrollable and the field editable. A settled miss leaves a blank grid.

### Picker hints

Use compact, individually dismissible hints above the category strip. A hint has a symbol,
one short message and one action. Reclaim its full height on dismissal. Do not separate search
sections with notices. Preserve the active search, selection, editing focus and access to the
last row. Direct responses to a creation or library action take priority over search feedback.
Pair suggestions with purple sparkles for cloud, a teal globe for languages or the Apple
Intelligence symbol for Genmoji. Carry the corresponding symbol and tone into Search settings.
Use amber for a recoverable pause and red for a failed operation. Name the affected connections
and label each fix. Never rely on color alone. Use opaque hint fills with readable text, action
and close controls in both appearances.

- A previously connected ChatGPT account can request sign-in again, ask for plan consent
  or report a plan usage limit. A saved API key can be rejected, lack endpoint access,
  reach a spending limit or have a billing issue. Sign In, Review, Usage, Update and Billing
  open the affected controls in Search settings once the window is active. A rejected key
  focuses the replacement field on entry and after a rejected save. A permission failure
  offers other eligible models and Manage Key. Two repairs stack. Three share
  one Review action. Search settings name paused connections and offer a button for each fix.
  Cancel leaves the repair available. Fixing or turning off one connection keeps the remaining
  fixes visible. Dismissing the Settings instruction has no effect on provider state or picker
  deadlines. Dismissing a picker repair pauses that
  provider and action for 24 hours, across picker openings and restarts. A healthy reply
  or changed account or credential clears its pause.
- Only a settled miss without another repair can offer one Retry for a timed-out cloud search.
  Retry only that query and provider. Leave offline, cooldown, refused, malformed, Keychain
  and configuration failures quiet. Keep downloads, progress, storage and model errors in
  Settings. No picker hint asks users to finish an abandoned setup.
- After an error-free typed miss containing at least three letters, wait 800 ms after results
  settle. Skip marked text and any picker opened with selected text, including subsequent
  edits. Offer cloud search first if no provider is enabled. Respect explicit opt-out.
  If that tip is ineligible or snoozed, offer offline languages only for a confidently
  non-English query and a confirmed absent E5 model. Never stack these suggestions.
  Set Up opens Search settings with a dismissible instruction above the relevant controls.
  Explain how to sign in or add a key for cloud search, or how to download the model for
  offline languages. Keep the guidance until action, dismissal or leaving the page. A normal
  Settings visit has no extra hint. Opening Settings never sends a query, connects a provider
  or starts a download. Keep progress next to its status on one line during installation.
- Dismissal or Set Up pauses just that suggestion for 30 days each time. The other
  suggestion may appear on the next eligible search, never as an immediate replacement.
  Ignoring a suggestion pauses both for 24 hours. Persist only deadlines and provider,
  action or suggestion identifiers in local preferences. Never persist search text.
- A missing alias file leaves the standard index available. If loading all locales fails,
  fall back to the catalog locale. On a remaining catalog or index failure, try again once
  automatically per picker. Only show Retry for persistent failure with no usable items.
  Retry reads the resources again without clearing the current query.

### Keyboard And Dismissal

#### Flow 6: Keyboard-only operation

1. User opens the launcher without using the mouse.
2. User types, navigates results and supplied variants, and confirms a choice.
3. The full primary flow can be completed entirely by keyboard.

Exact keyboard shortcuts are:

- `Control-Command-Space`: open Moji Moji in place of the native emoji picker while the app is running
- `Down` at the end of an unmarked search enters the first ready row.
- `Space` on a variant-bearing grid item opens its supplied variants.
- `Up` and `Down` move one selectable row, skipping loading, empty and error states. Preserve
  the visible column, clamping at the end of a partial row. Skip collapsed matches. Keep the
  selected cloud provider’s heading in view during keyboard navigation.
- `Left` and `Right` move one cell in the interface direction. Moving forward from the sixth
  cloud result reveals any further matches below it and selects the seventh. Moving back
  from the seventh selects the sixth and leaves both rows visible. Stop at the first and
  last results of that provider. Local horizontal navigation stops at row edges.
- `Return`: paste the currently selected emoji
- `Escape`: clear a non-empty query first, then close the launcher when the query is already empty
- `Tab`: keeps the platform focus chain and is not used as the primary emoji navigation key

Empty browsing starts without a highlight. A nonempty search shows its Return target even while
the field retains typing focus. Each edit establishes a new target. Prefer an immediate local
result. With no selectable item, the first available answer can become the target. An incoming
cloud response never displaces a selection. Weak partial hits may yield to stronger local
suggestions until the user navigates. The highlight is a
56 × 42-point gray capsule with no colored outline. A changed nonempty query scrolls to the top;
clicking a category clears search and scrolls to that category. Only explicit grid movement
animates scrolling to the selected cell. The picker requests focus as soon as the AppKit search
editor is available and retries on the next turn if the editor is still attaching. A rapid
edit and Undo that coalesce into the same query still replace cancelled provider work. Closing
detaches the hosting controller before the session clears provider state and returns focus.

Current implementation uses an invisible, nonactivating all-spaces anchor panel and an AppKit
`NSPopover` for the picker. AppKit supplies the pointer, material, rounded corners, shadow,
screen-edge clamping, edge flipping, and outside-click dismissal. The anchor panel can accompany
fullscreen apps and uses the native picker's observed window level.
The picker opens directly at 320 × 480 points of content, matching native Genmoji creation for
a seamless transition. The fixed header and category strip leave the remaining height for the
scrolling grid. Hints occupy only their measured height. There is no compact or expansion state.
The measured layout uses a 49.5-point header, 28-point search field, six emoji columns with a
44-point row pitch, 32-point emoji artwork with a measured one-point baseline adjustment,
and a 44-point category bar. Catalog section gaps are 14 points. Nonempty browse sections, including Recents and saved items,
have visible, accessible headings. Search results use “Local” only when there is also a cloud section.
Static symbol glyphs use
the adaptive text color rather than label color. The scroll content continues behind the material footer, with bottom
content padding so final items can scroll fully clear of the controls.
Each visible row draws its catalog glyphs in one pass. The first page prepares in the background
after catalog loading. A disposable cache of rendered system emoji is keyed by glyph and display
scale, with limits of 512 entries and 12 MiB of pixel data. Imported content and search strings
are excluded. Each item retains its own accessible button and selected state. Context menus
open on demand. A press or menu action cannot select a replacement item after a ranking change.
Keyboard scrolling follows the row within its section, including a partial final row.
Search uses AppKit's NSSearchField at 13 points, retaining the system bezel, focus ring, clear
button and text-editing behavior. Settings is available from the status menu; library import lives in Settings → Stickers; the footer
chevron pages between emoji and symbols in the same picker. Eight emoji category arrays, their
order and artwork come from signature-checked static CharacterPicker APIs on the installed OS.
The canonical Unicode/CLDR dataset remains independent and supplies search, names and variants.
Browsing and local search share one verified, localized catalog snapshot, prepared after launch
without delaying shortcut registration. A failed resource load remains retryable.
If native emoji data is unavailable, canonical grouping is the fallback. When available, the
second page contains the five installed static symbol categories, including their stored ASCII
entries, with native glyph filtering. Labels come from the Unicode name of each symbol's leading
scalar, omitting presentation selectors. No guessed emoticon catalog is synthesized. Stickers and Genmoji
footer entries browse the app-owned library; this does not enumerate the system sticker library. Grid intent is tracked
independently of AppKit's search responder: unmodified arrows and Space navigate/open variants;
modified editing keys, search focus and marked-text composition return control to native editing. Search, localized data, usage history, keyboard
navigation remain app-owned features. The adjacent header action opens Genmoji when system
generation is available. Escape clears search and returns to the catalog.
The default shortcut is registered only while Moji Moji is running, without changing macOS
keyboard settings. Quitting Moji Moji releases the shortcut so the native picker is available again.
Current implementation closes the launcher when the user clicks outside it.
Current implementation anchors the launcher near the focused text caret or selection when available.
It prefers exact AX marker and selected-range bounds within the nearest focused input subtree, then
nearby-character and line bounds, then estimates from a valid selection, then the focused input’s
bounds. Exact geometry on the focused editor takes precedence over descendant traversal. The
anchor resolver requests only geometry and numeric metadata. It never reads a document value or
text from an adjacent range. Secure fields use control bounds alone. Marker geometry does not
require a numeric selection range. Numeric ranges must avoid overflow and sentinel offsets
and fit the exposed character count before parameterized AX queries. Zero-width carets are valid; nonfinite,
negative-size, or out-of-input geometry is rejected. Exact geometry is not shifted or rejected based
on estimated text insets or estimated line layout. Discovery does not borrow sibling input selection
through a window or application ancestor. When no focused text input is identifiable, placement
falls back to the current screen center.
Field-bound placement and estimated layout are degraded fallbacks, not claims of native caret parity.
A bounded leading control in the same-bounds parent can inform estimated text insets when the
field lacks useful AX caret bounds. Sibling placeholders and arbitrary labels are not accessories.
The Interaction signposts use fixed event names for opening, AppKit drawing and focus, search,
delivery and restoration. Only isolated Debug launches with explicit timing enabled mirror event
names and monotonic timestamps to standard error. These events exclude query text, content and
recipient identifiers. A draw pass or dispatch event cannot establish what a recipient displayed.
Visual matching and cross-app verification evidence is maintained in
local, untracked validation notes.
Current implementation requests Accessibility access from app code when caret-based positioning is
first needed, while keeping the accessibility module itself limited to status and anchor utilities.
Current implementation requests `AXManualAccessibility` and `AXEnhancedUserInterface` on the
frontmost app before reading the accessibility tree, once per process, to support Electron and
Chromium/WebView accessibility exposure. Setter return status is not treated as proof of a usable
tree; focus resolution still validates the actual returned structure.
Current implementation pastes the current keyboard selection on Return, falling back to the top
search match or top recent/frequent selection when no explicit keyboard movement has occurred yet.
Insertion captures the original application, focused editable control and available selection range.
Anchoring and insertion use the same semantic input resolver. When focus is an active result inside
a list, it accepts exactly one editable input in the nearest dialog explicitly owning/linking that
list through AXOwns or AXLinkedUIElements. Ambiguous, incomplete or out-of-dialog matches fail closed;
result labels are not treated as input controls. Searches are bounded by depth and element count.
Unreadable child/ownership arrays cancel discovery; visible-only or other partial child collections
cannot establish a complete subtree. Unsupported child attributes on a true leaf are distinct from
failed reads of advertised attributes.
The original application is checked across suspensions. A ready anchor has no fixed wait.
On a miss the resolver retries after 35 and 90 ms for a newly warmed process or after 25 ms
for a known one. It never pumps the main run loop during lookup. A newer session cancels the old one.
The application and control/range are checked again after dismissal and before delivery.
Automatic insertion requires a concrete unchanged numeric range. When selected text supplied
prefill, compare its UTF-8 bytes and recheck the range. Opt-out never reads selection text for prefill.
If automatic insertion is unavailable, offer Copy in a small nonactivating notice. Center
post-dismissal notices horizontally in the picker’s last content frame, including after
a drag. Place their center two thirds down the frame, 80 points below center at the
standard height. Mirror the offset when the text anchor is above the picker. Use the
lower position when an anchor is unavailable. A context action with the picker still open,
a Settings action or a menu command uses an adjacent notice instead.
Keep the notice on the relevant screen. Dismissing the offer leaves the clipboard unchanged.
Clicking away preserves Copy Last Selection until the next opening, copy or discard.
An unreadable original still in the library offers its Stickers or Genmoji page. Renamed,
deleted or superseded selections invalidate delivery silently. Unicode uses PID-targeted
Cmd-V. Rich selections prefer the recipient's unique, enabled primary Cmd-V menu command
through AXPress. Discovery is shallow, bounded and independent of localized menu titles. Focus,
control/range and clipboard ownership are revalidated after discovery immediately before the action.
Unavailable discovery falls back to PID-targeted Cmd-V after another validation; a failed action or
validation cancels without a second paste.
A changed or destroyed destination cancels automatic delivery. Focus restoration explicitly activates
the validated recipient even when it appears frontmost, because a nonactivating native menu can
retain keyboard focus. Start the 20 ms focus turn while preparing the original in parallel. Retry
unsettled focus in 20 ms steps (25 attempts at most) only before touching the board. Application
and focused control identity are reread after AX range queries before posting. The last selection remains available
through explicit Copy; posting an event or completing AXPress does not acknowledge that the recipient
consumed the payload.
Capture the board change count and a new request identity before the first asynchronous read for
Copy or automatic insertion. Recheck both before mutation. A newer request wins even when an older
image finishes last. Only a verified restoration by the previous paste can advance a pending
request’s change count. Renaming or deleting an original during preparation invalidates that delivery.
Clipboard writes must succeed. Restoration runs after one second only while our transaction still
owns the pasteboard change count; overlapping operations retain the original snapshot and stale
callbacks cannot overwrite a newer copy. This delay is not a universal slow-reader guarantee.
Snapshot capture rejects unreadable data, more than 512 items or 2,048 representations, and a
cumulative payload over 32 MiB before clearing the board. An explicit Copy can replace an
unsnapshotable board only after confirmation and a fresh ownership check. No saved data is written
to disk. A restore failure retains the original, recreates the items on each retry and offers
manual recovery in the menu. Retry after 100 ms, 500 ms and 2 s, and once at the one-minute
expiry. Show a restore error only if an explicit menu retry still fails while owned. Notify
on a failed explicit copy only for a current request. A cancelled replacement stays quiet.
Lose ownership on an external copy. Drain pending restoration during orderly quit and offer to cancel
quit on failure. Forced termination or a continuously unavailable pasteboard cannot guarantee recovery.

#### Flow 7: Dismiss without side effects

1. User opens the launcher.
2. User decides not to insert anything.
3. User dismisses the launcher.
4. No text is inserted and the prior app remains in focus or regains focus appropriately.

### System And Failure Cases

These are support cases around the main flows.

- `Accessibility permission missing`
  - Settings explains Accessibility and links to the system control
  - if access is lost during use, skip automatic insertion and offer the ordinary Copy
    fallback without a second permission-specific picker message

- `Selected text unavailable`
  - user expects selected-text prefill
  - current app does not expose selected text, or access fails
  - launcher opens with an empty query instead of failing

- `Search source unavailable`
  - keep working sources available and follow the [picker hint rules](#picker-hints)
- `Insertion or paste failure`
  - offer an explicit copy if the original is still valid
  - preserve the clipboard and any intervening copy
  - require confirmation with Cancel as the default for explicit replacement of an unreadable
    or oversized clipboard

### Settings And App Management Flows

#### Flow 8: Settings

1. User opens settings.
2. User updates app preferences.
3. Changes take effect immediately or with clearly defined behavior.

Settings persist the opening shortcut and selected-text prefill preference. The shortcut recorder
supports reset and reports registration conflicts. A failed registration tries the last working
binding and restores the saved shortcut on success. Listener setup and binding failures appear in
the menu and Settings. Our registered shortcut is suspended while
recording; ending recording or losing the Settings window restores registration with the current
setting. Settings show Accessibility permission status,
link to its system settings, and clear recents without deleting favorites or saved items. The
system picker remains available after Moji Moji quits and releases its shortcut. When creation
is unavailable, importing copied Genmoji remains available. Search settings control the offline
multilingual model and each cloud connection’s model and response speed. General controls selected-text prefill.

#### Flow 9: First run

1. User launches Moji Moji for the first time.
2. Moji Moji requests launch at login for the current Mac user unless macOS already manages the item.
3. App explains the core shortcut-driven model briefly.
4. App may surface any important permission or setup steps.

Exact onboarding depth remains open.

#### Flow 10: Reopening while already running

1. Moji Moji is already running in the background.
2. User triggers the shortcut again.
3. Launcher opens or toggles predictably.

Exact toggle behavior remains open.

## Deferred decisions

Emojify and synchronization remain future product decisions.
Current navigation, fixed picker dimensions, native catalog grouping, settings, copy actions and
clipboard ownership are specified by the implemented contracts below rather than undecided.
Finder direct input and generic plain/rich recipient capability detection remain open platform work.

## Search Model

Settings → Search separates Local from Cloud. Names, keywords and the bundled MiniLM
encoder always run for eligible searches. Ignore old off preferences and omit these switches.
Multilingual search (E5) has a switch only after installation and verification. Cloud
providers default off. Local results always share one ranked list. Enable any combination of ChatGPT
plan, OpenAI API and Anthropic API. Sign In and Add Key disclose selected text and edits.
A new provider stays off until a selected ChatGPT account permits inference or the provider
validates the API key and it is saved in Keychain. Closing setup or rejecting a new key leaves
the provider off. A failed replacement retains the saved key.
A confirmed missing key turns off only its provider. An expired ChatGPT session can reconnect.
Manage opens connection-specific controls. Saved connections remain removable while inactive.
Manage refreshes models for the selected account or key on opening. Refresh Models in
the menu repeats the lookup without a search. New compatible models appear automatically.
Recommend GPT-6 Luna (Low cost) then GPT-6.2 Sol (More accurate) when listed. Preserve provider
order for the rest. With no recommended model, use one plain list. ChatGPT prefers Luna,
then Sol, then the first listed model. The OpenAI API default is Luna. The Anthropic default
is Claude Haiku 5.5. If a key cannot use its default, require a choice before enabling an
alternative. Bind saved model choices to that account or key. An unavailable selection
asks for another model. A failed refresh preserves the selection. Manage shows Response speed
only when the selected model on an enabled connection supports a choice.
The Cloud info button explains sharing, plan usage and API charges. Disabled providers do no search work. Imported titles, symbol
lookup and empty-query browsing remain available independently of optional sources.

After the keyword index is ready, names, keywords, shortcodes and corrections appear
synchronously. The trimmed query determines eligibility. A supported literal emoji or
repetitions of it use only Names & Keywords and retain the original tone or joined sequence.
Otherwise, each enabled local encoder can answer the same input regardless of language
hypotheses or interface locale. Both encoders use CPU-only inference to avoid a fatal GPU
graph preparation error in Core ML. MiniLM starts after 50 ms without an edit. E5 also
waits 50 ms, or 150 ms when local results are already visible. A picker opened during
startup validation can use the installed model for its first query. Only E5 waits for
the check. Inference requires a verified installation and the user's preference. A
failed check never downloads anything or restarts other searches. After a confirmed
missing installation, skip E5 until recheck or installation and keep Download available. The pinned `all-MiniLM-L6-v2` Core ML encoder and
`multilingual-e5-small` with native SentencePiece/Unigram tokenization, `query: `/`passage: ` prefixes
and normalized vectors each score all 1,932 canonical families. MiniLM and its licenses ship with
the app for offline English search. E5 is optional. Only Settings offers an explicit download
of the roughly 235 MB GitHub release ZIP. The retained source and compiled installation use
roughly 575 MB and work offline. Downloading sends no query. Only a verified installation
can participate in search. Checking, downloading, cancelling and failure never enable E5.
A successful installation enables it. Settings owns progress, Cancel, Remove, storage errors
and Retry. Removal disables E5 and snoozes the offline suggestion for 30 days.
`Resources/multilingual-download.json` pins the revision, archive bytes/SHA256 and exact extracted
file inventory with per-file sizes/digests. Installation validates those identities, rejects unsafe
or unexpected entries, compiles Core ML and validates before promotion. Before the transfer, check
available capacity against the archive, expanded source, compiled weights and 64 MiB of headroom.
Write incoming chunks to a new file only, rejecting excess bytes before writing. Verify the total
and digest before extraction. Hash large files in bounded chunks and reuse verified source digests
only in the same validation pass. Validate the compiled weights separately. Cancellation or failure
preserves a previous installation and cleans up staging. A lease protects a live staging directory.
On launch and before download, reclaim abandoned marked installs, leaving active, linked or
unrecognized directories alone. Unmarked legacy transfers require a known layout at least two days
old. Cache missing installations until a Settings recheck or an explicit installation attempt.
Maintenance sources live in `ModelResources/Multilingual`, excluded
from the bundle; model `.mlpackage` directories are ignored by Git. The E5 NOTICE links the model
card; licenses and NOTICE accompany the download. No Python or model server is needed at runtime. Each encoder loads lazily on its own actor and
stays available across picker presentations. Tokenization checks cancellation during normalization
and segmentation. Synchronous Core ML prediction checks cancellation before and after inference.
Both encoders score the contiguous Float32 matrices in catalog order. Raw nearest-neighbor
parity is a separate maintenance operation. Picker suggestions use the distribution for the
current query, including the distance of the best score above the mean, score spread and
gaps between candidates. Cap each encoder at 18 families, preserve catalog ties and never pad. Empty,
unsupported or poorly tokenized input can yield no suggestions. English MiniLM skips text
without a usable Latin or numeric token. E5 subtracts 75 percent of each positive deviation
from the average score of its empty query prefix. Compute that correction once per loaded
model to reduce the tendency to repeat unrelated high-scoring symbols. Scores from different
encoders are never compared as probabilities.

Each enabled, permitted cloud provider waits 300 ms after the last edit and can make one
inference request per uncached settled query. Response speed never changes this delay.
Show usage or cost in the speed menu. Standard requests no tier.
ChatGPT offers Fast and Ultrafast only when advertised by the selected model. OpenAI API
offers Fast for Luna and both faster tiers for Sol. Claude Haiku 5.5 uses Standard.
Offer Fast on compatible Claude models such as Opus 5.5. Reset paid speed when
disabling a provider or changing its account, model or key. Invalidate only the affected
provider's work and keep rate limits and effort unchanged.
Never retry inference automatically or switch the provider, account, model
or billing path on failure. The [online search contract](../../apps/MojiMoji/Documentation/OnlineSearch.md)
defines sign-in, model selection, Keychain storage, transport and recovery. A ChatGPT registration
uses its own plan allowance or permitted credits. An API key uses the selected model
with separate OpenAI or Anthropic billing.

Only the trimmed query and locale are inference input. Enabling a connection includes
selected text and edits without a separate toggle or confirmation. With Search selected text
on in General, opening the picker can send the selection and consume usage. Existing
typed-only connections keep their previous scope until explicitly enabled again or
reconnected. Editing, clearing, retyping and Undo cannot expand a picker's initial scope.
Keep the same header for typed and prefilled queries. Provider names are noninteractive.
Never send surrounding text, clipboard contents, history, the catalog or other recipient context.

Bind selected-text access to a ChatGPT registration or a fingerprint of a verified API key.
Disabling, switching credentials, changing account or changing model invalidates the affected
provider's outstanding work and cache. Changing the model retains the same account's scope.
A newly enabled connection, a verified replacement for an active key or a new permitted
account selected on an active connection takes effect in the next picker. Verify the key
identity before dispatch. Skip a failed Keychain read and recheck identity on the next search.
A changed key outside Settings cannot receive selected text without explicit reactivation.
Missing, invalid or older single-provider configuration leaves cloud search off. Closing
prevents late work from restarting.

Expect zero to twelve Unicode emoji sequences. An empty array is a valid no-match answer.
A nonempty array without any recognizable sequence fails. Map known sequences to local families.
Collapse tones to the base and preserve ZWJ, gender and flag structure. Reject unknown or composite
strings and deduplicate by family. Refusals, incomplete streams, invalid output and provider errors
preserve other enabled results. Each API provider and each ChatGPT connection has its own admission
state. Space inference starts at least one second apart across pickers and honor Retry-After
seconds and HTTP dates, including waits beyond five minutes. Only an explicit retry or another
user search can cause a new request. A ChatGPT usage limit pauses that registration.
Usage opens ChatGPT usage management and explicit resumption. Confirmed API spend or
payment blocks affect only that key and open its billing controls. Suppress further requests
and reservations for a known authorization, billing or plan block in the same picker.
Keep the service's dispatch gate intact across openings.

Search input is capped at 256 extended grapheme clusters (Swift `Character` values), with
additional bounds of 2,000 Unicode scalars and 8,000 UTF-8 bytes. All three limits apply to raw
input before trimming, cache lookup, source selection, model loading or provider dispatch.
Cancellation takes precedence. Programmatic query updates use a bounded whole-grapheme prefix. Selected-text
prefill requires the entire selection to fit, including a 1,024 UTF-16 unit capture ceiling. The app search boundary rejects oversized raw queries before
provider dispatch; standalone model/tokenizer safety bounds remain unchanged.

The search field uses AppKit's cell factory for the bounded editor. Preserve native editability,
selection, padding and Undo when the field first gains focus and after opening a variants menu.
Native typing and paste apply the actual replacement range, preserving the untouched prefix and
suffix while accepting only the longest whole-grapheme insertion that fits all three limits. The
caret stays immediately after the accepted insertion, including middle-of-query edits and selection
replacement. Command-V uses the same range-aware insertion as typed text. A rejected keystroke at
capacity leaves Undo unchanged. An explicit replacement range takes precedence. Otherwise a marked range is replaced
before falling back to the selected range. IME marked text may temporarily exceed the cap during
composition, but is not dispatched. Committing composition applies the cap before the committed
query reaches search. Limits never split a grapheme to use remaining scalar or byte capacity.

A single supported emoji resolves locally without dispatch,
including supported skin tones, joined sequences, optional presentation selectors and a run of
identical copies of the same emoji. Different sequences stay distinct. Keep the
catalog spelling and requested variant even when a different tone is preferred. Local titles
containing a direct match follow it. Skip unavailable originals throughout the picker and group
available custom selections by their saved collection, including adaptive glyphs in Stickers.

Keep direct names, shortcodes and emoji values in the leading group. Preserve the first three
whole-alias matches in lexical order, or the first strong lexical hit if no whole alias matches.
Hide missing-E5 suggestions for such hits while keeping Settings and grouped recovery available.
Strong lexical evidence, MiniLM and E5 each contribute one vote per family. If there are no
strong lexical hits, partial matches can support candidates already proposed by a model.
Rank agreement from multiple local sources by the sum of `1/(60+rank)`, breaking ties by lexical, MiniLM
and E5 positions and then ID. When a strong keyword result covers every word of a multiword
query, including an unfinished word or a complete correction, keep the lexical ranking
even if both encoders propose additional families. With other protected lexical leads, admit
additional model-only families only on agreement between the encoders. Otherwise interleave
remaining suggestions by source rank. Append all remaining lexical candidates. Apply tone
preferences after merging.
Match a saved title at word boundaries for strong English queries. Allow the last word to
continue while the user is typing a prefix. A completed keyword requires a whole word.
An exact saved title keeps unrelated model guesses out of the mixed list. When the final
clause starts with “no” or “not” after a comma, as in “coffee, no tea”, use the positive
subject for local retrieval. Keep clauses beginning with “no longer” or “not only”.
Preserve the full query for display, editing and any permitted cloud requests.

Use a single local list without labels for individual retrieval methods. Show “Local” only
below a visible cloud section. Ignore older grouping preferences. Put eligible cloud providers
above local results in ChatGPT, OpenAI API and Anthropic
API order. Cloud answers never vote in the local ranking.

Each eligible cloud provider starts with a fixed-height heading and one six-cell row.
Show six still, noninteractive symbols during the typing delay. On dispatch expose one
accessible progress indicator per active provider. Sweep a subtle change in opacity over
the first active row only. Leave shapes and positions fixed. Hand off to the next active row
on completion. Keep all symbols still with Reduce Motion. Stop on edit or dismissal.
Fill the row in place.
Remove the whole section for an empty answer or failure. Preserve the field, pointer targets,
local order, selected identity and scroll position through late hits. Local encoders never
reserve empty rows. Deduplicate families within each section. The same family can recur
across sections with distinct navigation identities and the same underlying selection.

Omit numeric result counts from provider headings. For seven
through twelve matches, show a neutral disclosure chevron beside the heading. Clicking a
heading or the space next to it leaves the row and search caret unchanged. Click the
chevron to reveal the remaining matches below the first six, keeping
the selected item. Click it again to collapse that provider. Both actions preserve the
insertion point for further editing.
If the selected item is being hidden, select the same column in the first row. Expanding
and collapsing leave other providers alone and never start a search. Reset disclosures on
query change and dismissal.
Empty input shows the ordinary browser without provider sections.

Local and online work run independently, with separate 64-key/five-minute per-picker memory caches.
Query-and-locale identity, cancellation and generation checks reject stale results, including providers
that ignore cancellation. Empty input returns to browsing without dispatch. Clear/dismiss cancels
all provider operations, drops cached answers and lexical keys, and clears both encoders’ last
query and vector. Online dispatch gates retain their cooldowns. Loaded local models are shared
between pickers and released after five minutes without a picker. A single per-picker content snapshot supplies the visible highlight,
arrow-key navigation and Return. Invalidate it on changes to the query, data, page, locale or
source responses. Give loading, repair actions and dismissal accessible labels. Never
expose keys or raw server errors.

Provider switches, response speeds and credentials come only from Settings and its Keychain namespace in
both Debug and Release. Key-file overrides and search-result recording are not supported. Unit tests inject provider transports directly.

A valid task-owned Debug `--verification-directory` isolates settings/history/library and credential
namespace. Isolated startup can open Settings with `--verification-open-settings` or open an authored
picker query with `--verification-query`. These flags are honored only with a valid isolated
verification directory. The query override never captures or delivers into an existing recipient,
so it does not establish recipient insertion.

## Usage History Model

The usage-history stack is deterministic and local for this pass.

History entries are stored on device and merged by stable emoji selection identity. The primary
ordering is:

1. `lastUsedAt` descending
2. `count` descending
3. `emoji id` ascending
4. `emoji value` ascending

This keeps recency dominant while still letting frequency break ties in a deterministic way. The
empty-query browser can surface the top history entries above the full catalog sections, but it
does not replace catalog browsing.

### Local rich library, favorites and variants

The original v1 Unicode history remains readable with its IDs, counts and timestamps. Imported
content uses a typed adaptive-glyph/image asset reference. A version-1 Application Support manifest
owns favorites, exact family preferences and imported metadata; separate files retain original bytes
and SHA-256 hashes. Publication is atomic. Defaults are 256 assets and 100 MiB; quota rejects new
imports instead of evicting pinned content. Detect malformed records and external file replacements.
If metadata cannot be read safely, keep any readable entries available and stop writes. Settings
offers a backup of the manifest and original files in a new folder outside the library. A separately
confirmed reset renames the entire old library to a sibling recovery folder before starting empty.
Expose the backup in Finder. Retain Unicode history and remove references to the retired assets.

Paste / Import is explicit and reads only the current clipboard. RTFD/RTF imports extract adaptive
glyphs and supported image attachments without surrounding text; direct PNG, JPEG, GIF, TIFF, HEIC,
WebP and BMP are validated with ImageIO. Richer animated representations take priority over TIFF.
Settings reads file imports sequentially, preparing thumbnails, hashes and original copies outside
the main actor. It retains only the prepared previews and metadata between files and publishes the
successful entries in one manifest write, preserving input order and reporting individual failures.
The initial clipboard capture remains on the main actor. A repeated validated file reuses its
preview. Duplicate bytes are reused. Valid reimport repairs a missing or damaged asset. Unavailable custom
items remain visible for explicit deletion, and invalid bytes cannot be delivered. Deleting an
imported item removes its local references and unreferenced bytes, never Apple's system original.
Save batch deletions and pending last-copy digests in one manifest write before attempting
cleanup. Retry pending file removal automatically, including on a later launch. Never delete
an unexpected folder, follow a link, remove a shared file or delete a replacement. Reimport
withdraws the matching cleanup intent. If recording a picker deletion fails, offer Retry
only for the same unchanged item. Dismissal, editing or closing the picker clears the offer.
Clearing recent usage preserves assets and favorites. Preserve unreadable history until
the user explicitly confirms Clear History, then
remove that key and resume writing recents. GIF previews use AppKit animation unless
Reduce Motion is enabled; original-format retention does not imply every host preserves animation.

Favorites retain the selected concrete sequence. Catalog items may apply a separately remembered
family preference. Variant IDs are supplied by the dataset, never constructed from tone tuples;
base/reset, single and multiple-person variants use their exact supplied Unicode sequences after
Apple-font rendering validation. Context actions, press-and-hold and keyboard Space expose variants.
Only variant-bearing cells create an anchor, on press or on a keyboard or accessibility request.
Resolve the requested default tone independently,
and build the complete choices and their accessibility labels only when needed.
For base plus five tones, a signature-checked CPKHorizontalPopupMenu supplies the actual native
335 × 60-point window, default-tone divider and press-drag-release tracking. Its returned string
must match an offered exact selection. A single source dispatcher and session ownership prevent
multiple menus and stale callbacks. Larger multi-person sets and unavailable/mismatching private
runtime contracts use the accessible app-owned grid fallback.

Search displays every ranked keyword match by default and searches imported descriptions. Visible
items and keyboard navigation share one content model with separate occurrence IDs.
The local baseline is deterministic multilingual keyword matching. Bundled English MiniLM,
optionally installed E5 and enabled cloud providers augment it asynchronously. Custom, Favorites and Recent
sections augment the existing native-size grid.

### Baseline search

Use the bundled emoji dataset for:

- emoji value matching
- localized name matching
- localized keyword matching
- English-name-derived shortcodes, with optional surrounding colons (`:broken_heart:`)
- maintained product aliases with provenance in `emoji-search-aliases.json`
- exact, prefix, complete-token, substring, bounded typo and partial-token ranking

Ranking retains field and locale evidence. Preferred-language names precede English and other-language
names on equal match quality. A whole maintained alias follows preferred-language names,
English names and shortcodes. It resolves conflicts with names from other languages and keywords.
For a word that occurs in a preferred-language or English name, rank corresponding name
words and reviewed phrase words above incidental keyword tags. Otherwise give a whole
CLDR keyword priority over a fragment of a reviewed phrase. Group and subgroup evidence
ranks below complete names, keywords, maintained aliases and complete typo matches. Rank a
multiword match by its weakest contributing field. A partial match or a weak exact token
must leave room for a stronger complete correction. For a single word of at least five ASCII
letters, a one-edit correction to a preferred or English name precedes a keyword-only prefix
in another language. Break exact keyword ties using the original spelling when folding loses
accents, then a corresponding whole name token. Include that spelling in the cache key.
Prefer meaningful words over isolated
English function words for incomplete matches. In requests of 3–12 words, a whole, consecutive
2–4 word maintained phrase may lead partial results, below complete names and corrections.
Skip this phrase rule for explicit English negation. Equal evidence falls back to catalog order.
Search all bundled locales. For a whole word include every preferred-language and English name
or keyword containing that word, along with reviewed aliases containing it anywhere. Skip English
framing words and negations within reviewed aliases while preserving the original phrases and
standalone aliases. Keep independent evidence for reviewed words even when another translation
uses the same spelling. A completed term suppresses incidental prefixes, substrings and typos.
Use whole terms for ideographs when available.

When typing an unfinished Latin word, search word starts in preferred-language and English
names, keywords and reviewed phrases. Include words inside a field, so `gree` and `green` both
return 🍵 and ✅. Exclude embedded fragments such as `appl` inside `pineapple`. Keep verbatim
whole names and keywords from other languages alongside matching word starts. Retain the
original spelling for explicit accents. A long correction to a complete name can still follow
a keyword-only prefix.

For phrases, keep consecutive word starts anywhere in a field, so `blue hea` includes 💙 and 🩵.
Allow unfinished words in different positions of a short query. A whole reviewed phrase keeps
other literal occurrences within longer names or keywords, as in `phone off`. Prefer complete
matches over corrected phrases and corrected phrases over loose partials. If a query has
several meaningful words and no complete match, keep a partial result with at least two
meaningful matches or a standalone name, reviewed alias or keyword that has no competing
name or reviewed alias. Avoid combining every result for each word.

Keep group and subgroup membership independent of other translations. Return all members
for the whole label, including `food & drink`, `food drink` and `food and drink`. A specific
subgroup such as `drink` must not pull in every other item through the end of its parent label.
A category word alone cannot complete an unrelated phrase alongside stronger keyword results.
Require full symbol terms alongside a completed strong match. Allow symbol word starts
while the keyword itself is unfinished.

Return every qualifying lexical result without a count limit. Keep the zero-width joiner
inside a token so a pasted sequence stays intact beside words. Short Latin lookups use
precomputed scores for whole characters. Fast substring filters can reject impossible matches,
but must verify surviving names, aliases and symbols with their original text and preserve
canonical equivalence. Existing Apple support filtering remains at production load time.

Typo retrieval accepts one insertion, deletion, substitution or adjacent transposition per word, only
for normalized Latin words of 4–32 ASCII letters in preferred-language/English names and CLDR keywords.
Queries have at most four words for this path, and every word must match. Category and product aliases
are not fuzzed. Eligible fuzzy tokens are indexed once with entry postings and length buckets, and
corrections are resolved once per query. The store memoizes the last normalized query’s complete
results without observation notifications, applies requested limits afterward, and invalidates the
cache on every reload, including failed loads. This is lexical retrieval, not semantic inference. See [maintenance](../emoji-data-maintenance.md).

### Query interpretation

Lexical search and local encoders extract the subject of requests framed with “emoji for”,
including immediately quoted phrases and section titles or headings, or introductory phrases
such as “I need a” and “time for a”. Bare aesthetic requests ending in “vibe”, “vibes”, “mood”
or “aesthetic” search for the subject. Local model input keeps its case and accents. Request
identity and every eligible cloud provider use the original trimmed query.

## Technical Notes

### App shape

Likely a small macOS utility app with:

- global shortcut support
- floating launcher panel
- accessibility integration where needed
- pasteboard and insertion support

### Search data

The app should use the existing `Emojis` package and bundled resources as the canonical search
dataset.

This gives:

- multilingual emoji names
- multilingual keywords
- group and subgroup metadata
- deterministic local search behavior
- app-maintained product aliases

### Semantic and online search

The Search Model contract above is authoritative. Names and keywords remain available locally.
MiniLM and installed E5 can both answer the same query. Each cloud provider needs an explicit
opt-in. Failed providers preserve other results. Surface only actionable [picker hints](#picker-hints).

### Selected text

Selected-text prefill captures at most 1,024 UTF-16 code units through AX before opening the panel,
when enabled. Secure, unavailable or unsupported controls produce an empty query. Surrounding
document text is neither collected nor persisted. Replacement uses the unchanged captured selection;
IME marked text does not submit or trigger grid navigation.

### Paste behavior

The default action attempts insertion into the captured destination using the checked clipboard
transaction above. Unicode is sent as text; adaptive glyphs offer RTFD, original glyph data and a
genuine PNG decoded from that data in one pasteboard item. The PNG retains up to 512 pixels on
its longest edge without upscaling. DPI metadata requests a 24-point maximum display edge for
native image readers. An additional self-contained HTML image uses the same PNG with a 24-CSS-pixel
maximum display edge for web editors. Both preserve aspect ratio; recipients that ignore sizing
metadata or choose raw PNG can display the full pixel dimensions. Original glyph bytes and RTFD
remain intact. The recipient chooses its supported representation in one paste. Copy offers the
same representations. Static photo stickers use the conversion described below; GIF and multi-frame
images retain their original type. The app does not replace a rich payload with a text description or retry insertion to discover
whether a first paste succeeded. Explicit Copy in the picker and library provides a manual fallback.
Recipient support is measured per control and payload; universal rich compatibility is not claimed.

If a native field resigns its field editor while the picker is open and AX focus falls back to the
captured window, restoration may reassert focus on the original field. Recovery requires the
original application/window, a live writable eligible field and a concrete, unchanged captured selection;
missing raw focus or another semantic field is insufficient. Foreground/window ownership is
rechecked across AX reads and activation. Delivery still requires the original field and selection
to regain full validity before the clipboard is changed. Recovery never retargets another window
or treats uncertain native focus as permission to paste.

Some applications, including the T3 Code composer, report AX no-value for the focused control
while the native Genmoji receiver owns input. Only on return from the creator, Moji Moji
may reactivate the captured application when Moji Moji is still frontmost, the exact original
window remains focused in that application, the original field remains live, editable and writable,
and the range and any prefilled bytes still match. Check window and missing-focus identity
again immediately before activation. A failed AX read or a different control is insufficient.
Wait briefly while the system character palette returns the foreground. After activation,
allow up to 25 checks at 20 ms intervals for the editor to report the original control.
Never write focus or repeat activation in this branch. Recheck full identity, writability
and selection before preparing the paste, after capturing the clipboard snapshot and before
dispatch. An application switch, changed target or newer request vetoes stale delivery.

### Destination rich-content capability

The intended policy is adaptive glyphs when supported, ordinary image fallback when only images are
supported, and no creation/rich-history UI when both are known unsupported. Detection must refer to
the captured original control, not Moji Moji's own creator receiver or a whole-app allowlist.
The same decision must cover creation, recents, favorites, imported sections and search.

An input explicitly exposing `AXTextualContextSourceCode` receives a conservative Unicode-only
policy regardless of application identity. Read this context from the resolved input itself,
without inheriting it from arbitrary ancestors. This describes the field's purpose; it is not an
authoritative glyph/image-support query. Missing or unrelated contexts fall through to the existing
Terminal and web-search heuristics. The policy is captured when the picker opens.

The generic automatic capability query is not implemented. Visibility uses a structural web-search
heuristic: a web-backed single-line input is hidden when it exposes a search subrole, belongs to a
search landmark, or explicitly owns/links a result list inside the same nearest dialog. DOM class
values, placeholder strings and application names are not matched. Multiline inputs and inputs
inside multiline editable ancestors remain unknown/allowed. Parent traversal is bounded to 12
ancestors; missing, ambiguous or insufficient metadata does not become unsupported.

Terminal AXTextArea remains an explicit application exception. Spotify and T3 have no bundle-name
branches. Identical input traits have identical decisions across all other apps. Create and every
rich occurrence use this same captured visibility decision; delivery rejects hidden rich content
before clipboard mutation and preserves stored assets. Native Finder fields, Notes, rich TextEdit,
Safari contenteditable and T3 multiline composers remain unknown/allowed.

Search semantics do not prove the absence of a custom image-upload paste handler. This is a visibility
heuristic rather than a confirmed text-only capability. Plain TextEdit remains unknown despite its
observed failed rich paste; it is not solved by a web-search rule. Finder's native glyph insertion
continues to require a verified direct-input transport. See
generic rule review (local validation; artifacts not tracked).
The native picker obtains the explicit
adaptive-glyph flag from its active IMK client, but this investigation did not establish a passive
cross-process client channel for Moji Moji, nor an equivalent reliable image-paste flag. Missing
AX attributes, text-area roles, rich formatting and enabled Paste commands are not sufficient.
Unavailable evidence remains unknown, so existing rich UI stays available rather than being hidden
under an unsupported classification. Format negotiation provides a fallback; it does not establish
capability or acknowledge insertion. See the [capability investigation](../investigations/moji-moji-rich-content-capabilities.md).

### Copy as image

Copy as image can be implemented by rendering the selected emoji to an image using Apple emoji
rendering on macOS and writing that representation to the pasteboard.

This is a secondary feature and should not complicate the main insertion flow.

### Genmoji

- Require a rich-capable recipient, Image Playground availability and the runtime entry to
  launch creation from the picker. With runtime support and confirmed Apple Intelligence
  disablement, the creation button instead offers a dismissible system setup hint on demand.
  Never infer this cause from general unavailability. Keep manual import and browsing of saved
  originals available. Optional artwork, tone menus and detachment have independent guards.
- If the system creator fails to open, offer Retry when the action is still current. When a
  captured original cannot be saved, offer explicit Copy if it is valid. Do not register an
  unsaved glyph as a library item or recent selection. Cancellation stays silent.
- The header hosts `CPKGenmojiAnimationView` when its runtime contract is available. Each fresh
  presentation invokes Apple's `roll`, retaining its short, long and static choices. Query edits
  and hover do not restart it. The static asset is the actual held final animation frame, exported
  separately for light and dark appearances at 1x, 2x and 3x. Reduce Motion and unavailable private
  animation support use that same resting artwork. The viewport is 16 × 16 points.
- Creating closes the picker and starts one app-owned capture session. An invisible 2 × 2-point
  ordinary key window hosts a real rich NSTextView. The session waits for app activation and two
  stable checks of key window, first responder and current input-context ownership. It calls the
  guarded no-argument private `CPKShowGenmojiCreationFirstOnNextSession` entry, then opens Apple's
  actual compact creator through `orderFrontCharacterPalette`. The creation UI is not redrawn.
- With existing Accessibility trust, try to fill a prompt at most eight times in the first
  two seconds of visibility. Bound each pass by depth, reads and a deadline. Verify the same
  session and foreground owner and re-read the empty field after focusing it. Existing input
  remains untouched. Apple owns generation and photo/person/emoji choices. Add delivers an
  NSAdaptiveImageGlyph to the owned input client. Original bytes, identifier and description are
  saved locally before optional delivery through the existing destination-validated rich transaction.
  Capture alone does not increment usage. The saved item remains available if delivery cannot proceed.
- Session tokens reject stale/duplicate callbacks. Reopening Moji Moji or Settings, switching to
  another app, native disappearance or Escape delivered to the owned input client cancels.
  The native creator may consume Escape while editing its prompt. Activation/input acquisition and first native
  presentation have deadlines. Cancellation does not reactivate an unrelated app. The invisible
  receiver and monitoring are removed at completion.
- If the native creator has never appeared after 500 ms, the session makes one startup retry only
  while it still owns app activation, the key window, first responder and current input context.
  Ownership and session identity are rechecked after diagnostics. A five-second deadline remains;
  disappearance after a visible presentation cancels rather than retries. Check WindowServer
  metadata on a worker thread. Once the prompt is settled, check only the observed creator window
  every 500 ms while it stays visible. Reacquire on a miss and confirm three misses with 100 ms
  between checks before cancelling. Diagnostics exclude the prompt and the captured identifier.
- Explicit clipboard import remains available for existing Genmoji and supported image attachments.
  App-owned Genmoji and ordinary image/sticker originals have separate footer sections. Clearing
  recents does not delete those originals. This implementation does not synchronize or enumerate the
  system sticker database, claim restricted entitlements, or support native collection management.
- Live macOS 27.2.1 evidence covers compact creation, Add, persistence, TextEdit delivery and reuse
  with exact adaptive-glyph bytes preserved. Other OS builds and recipient types require their own
  runtime verification. Plain-text recipients cannot preserve adaptive glyphs.

### Library rendering snapshot

Storage indexes validated asset identities and normalized titles. At launch and on presentation,
check regular-file type, device, inode, byte count and nanosecond modification and change times.
Reuse unchanged previews without rereading bytes or publishing a new revision. Changed or missing
files lose their preview and eligibility immediately. Prepare new previews off the main actor and
publish them together only if both the job and file identity remain current. A failed digest does
not authorize a preview. Neither symlinks nor non-regular files qualify. Imports, repairs and
deletions update this snapshot. Drawing, favorites, recents and typed searches never read files.

Static thumbnails use at most 256 pixels per side. Animated image previews preserve frame timing
and respect Reduce Motion within a limit of 256 frames, 16 MiB encoded and 16,777,216 frame pixels
combined, estimated from the first frame. Larger animations show a still preview. Original bytes
remain unchanged for delivery. Copy and paste reopen and verify the exact original on every action.
For automatic paste this read happens off the main actor. Record a successful dispatch using that
verified payload without a second file read.

Fallback variant menus support arrow navigation by six-column rows, Return/Space submission of the
exact selected sequence, and Escape dismissal through the owning session. Modified keys retain
native handling. Obsolete native-animation presentation IDs and unused fallback assets are removed;
window attachment and Reduce Motion transitions own replay.

Context menus must not leave the picker open after an outside click. Local/global mouse-down
monitors supplement transient AppKit dismissal and are removed before panel closure. Picker and
visible auxiliary menu/child-window bounds remain interactive while clicks elsewhere close the
picker; closing is idempotent across menu, popover-delegate and monitor callbacks.

### Sidebar Settings and sticker management

Settings uses a resizable native macOS sidebar with General, Search, Stickers and Genmoji.
The sidebar is always visible, without a toggle toolbar item. General groups Keyboard shortcut,
Search selected text and Default skin tone under Picker. Reset appears for a custom shortcut.
Accessibility shows permission status and a link to System Settings in General.
Recents has a trailing Clear button and confirmation that preserves saved items and favorites.
Switching panels or leaving the window ends shortcut recording and resumes registration.

Launch at login controls the main app’s macOS login item. On the first normal launch with this
feature, request registration once if the main app has no record or is unregistered. Remember
only that setup ran. Later launches respect changes made in General or System Settings. At login
the app starts in the menu bar without opening the picker or Settings. Turning the switch off
leaves the current session running.

Show the status reported by macOS when General opens and when the app becomes active again.
If macOS requires approval, explain how to allow background activity and link to Login Items
in System Settings. If the item is unavailable or a change fails, keep the actual state visible
and offer the same link. Never open System Settings automatically. Test hosts and isolated Debug
launches skip automatic registration.

Settings → Stickers is a thumbnail gallery for saved images and photo stickers. Settings → Genmoji
is a separate gallery for items saved through Create Genmoji or explicitly imported there as adaptive
glyphs. Both use compact, frameless item galleries with 72-point artwork, centered titles, no type subtitles,
and selection-only highlighting. Empty collections center their available creation and import
actions. Once populated, a compact header contains flexible search with the same 256-character
and raw-input bounds as the picker, Add Images or Create Genmoji, and an icon-only clipboard
import control. Clearing a filter keeps the field focused. Add Images has no ellipsis.
The galleries have no footer.
Copy, Rename, Favorite and confirmed Delete are available from item context menus. Delete on a selected
tile uses the multiselection; on an unselected tile it targets only that item.
Arrow, Shift-arrow and logical Command-C remain available with Caps Lock enabled.
The gallery has one keyboard focus owner. Native move commands advance the active item and
selection; if it disappears, a surviving selected item takes priority. Search editing, header
controls and sheets retain their own keyboard handling. Column counts and keyboard navigation adapt together to the available width. Stickers supports
image-file and clipboard import; Genmoji accepts adaptive glyphs from the clipboard and offers
Create Genmoji when available. The button has no ellipsis and supplies its current AppKit screen
rectangle at click time. The input caret anchor uses its horizontal midpoint and bottom edge, so
the native creator arrow is centered under the button while Settings remains visible.
Creating from Settings saves to the library without insertion into an external recipient.
Picker-origin creation orders out the owned Settings window before receiver activation, so a
previously open background Settings window cannot come forward. It retains its instance/page
and can be reopened explicitly; only Settings-origin creation keeps it visible. Repeated
creation requests cancel the prior capture session. Closing Settings prevents it from being reopened
by a later creator completion. There is no mixed-type filter or native-picker action.

Collection membership is persisted separately from payload type in optional library metadata.
Existing assets without this metadata remain in Stickers; adaptive format alone does not prove
Genmoji origin. Reimporting an existing glyph through Genmoji moves it into that collection without
changing its identity, bytes, favorites or history. Deletion also removes its collection membership.
The status menu contains Open Moji Moji, Settings, Quit and any pending clipboard recovery. Imports
retain originals and do not count as use or paste into the last recipient. Import reports partial
success, duplicate counts and actionable failures only when there are failures; successful imports
do not show a status footer. Original image content determines file type, not the extension. New file imports use the filename
without its final extension as the default title; existing user titles are not rewritten.
Missing/corrupt assets stay listed for deletion or reimport. Deletion removes local originals,
favorites and recent usage; clearing recent history retains saved assets. These changes do not
synchronize with or delete Apple's system sticker library.

File import uses the native chooser and scoped file access. Settings reuses the library's in-memory
preview/availability snapshot and existing integrity-checked copy transport. The status-menu import
command is removed; picker context actions remain shortcuts to the same saved library operations.

### Inline photo stickers

Static image selections now use a real adaptive-image-glyph representation for Copy and Paste,
matching the inline behavior of native photo stickers. The conversion decodes the original,
preserves orientation/aspect ratio on a transparent square canvas (maximum 512 px), and writes
HEIC with stable content identity and description metadata. The original asset remains unchanged
in local storage. Rich paste receives RTFD/glyph data; image-only recipients can negotiate the
high-resolution PNG/HTML fallback from the same clipboard item. Use the same oriented and padded
canvas for PNG and HEIC to avoid a second lossy decode. Validate and convert images away from the
main actor, leaving AppKit RTFD serialization and the actual pasteboard write on the main actor.
GIF and multi-frame images retain their original image transport and animation; unavailable HEIC
conversion also falls back to the validated original image instead of discarding the selection.

An adaptive glyph is not proof of AI generation: native photo stickers also use this format.
The picker labels its adaptive-glyph section and category Genmoji. This is a display label; captured
Genmoji and imported native stickers retain their original adaptive representation.
Settings separates Stickers and explicitly classified Genmoji rather than treating all glyphs as Genmoji.
The Create Genmoji action remains explicitly named for the system creation feature. Existing asset
IDs, original bytes, favorites and history remain intact; no library migration is required.

### Draggable picker

The native popover permits AppKit detachment. Dragging eligible native chrome/background detaches
the picker from its text-field anchor and allows it to move freely, including presentations without
a resolved text field. The same content, search state and captured insertion destination are retained.
A native window-drag gesture is confined to the empty 11-point strip above search so subsequent
moves remain available with SwiftUI content. Search editing and emoji/variant interactions remain
controls rather than drag handles. Outside-click
dismissal and idempotent teardown apply to the content’s current window, including detached windows.

### Saved-item names

Renaming a saved item updates its library title, favorite/preference references and recent-usage
titles while retaining the item ID, original asset reference and bytes, collection membership,
counts and usage timestamps. Names are trimmed and must be nonempty, single-line, and at most 256
UTF-16 code units; attachment replacement characters are rejected. Failed library metadata writes
leave the prior name and usage references intact. A rename does not modify an existing adaptive
glyph's embedded original description.

### Detached picker header

The detached header reserves a close-button slot and animates search into the remaining width,
keeping the close control and search vertically centered together. The header drag completes
native detachment through a runtime-signature-checked popover entry before applying detached chrome. Reduce Motion disables the
transition. The same native circled Close button is moved into an always-mounted header host when it can
be identified through the native window accessor or a unique accessibility close-button control.
Native-background dragging is handled while tracking, before AppKit's release-only detach callback.
Native-button suppression starts on initial presentation and detach preparation. Confirmed inset
state is independent of control readiness; host attachment, window migration, layout and drag events
reconcile a pending installation against the current, nonnil content window. Its artwork, native fitting size, target and action are preserved; there
is no custom-icon replacement. The control is hidden while it is reparented and initially laid out
against the actual search field’s vertical center. Once search has made space, the control fades in
over the quick motion interval,
with no fade under Reduce Motion. The reveal timer uses common run-loop modes so it can fire
during native mouse tracking; old host/window/button callbacks cannot reveal a superseded control. Any existing native button is hidden before detachment to avoid
showing its default position. Native detachment and reparenting suppress implicit layer animations. Search state and responder identity persist across detachment; attached picker geometry
remains unchanged.

### Verification scope

Automated tests cover models, persistence, search/navigation data, accessibility resolution and
clipboard/content transport. View/presentation and browser-rendering UI test suites are excluded.
Functional changes are verified in the real built app using the affected IDs in the maintained
[feature map](../../apps/MojiMoji/Documentation/FeatureMap.md) and its
[verification guide](../../apps/MojiMoji/Documentation/Verification.md). Native interaction tools
can drive those checks; build and unit-test results do not replace observing the user-visible outcome.

Favorite and per-family variant-preference writes return success to their callers. Settings reports
actionable save failures; picker actions beep without taking focus away from insertion. A failed
preference save does not prevent inserting the explicitly selected variant. Damaged metadata is
not overwritten.

### Default skin tone

General Settings offers six hand choices, yellow and the five Unicode skin tones, persisted by
AppSettings. Browse and search apply this default only to supplied, Apple-renderable variants
whose structure matches the base emoji after removing skin modifiers and variation selectors.
All present tone modifiers must match the selected default; unsupported or structurally different
variants leave the original item unchanged. Explicit per-family preferences, including yellow
and mixed tones, take precedence. Changing the default never rewrites favorites, recent usage,
original sequences or explicit family preferences, and yellow resets only the global default.

### Explicit Settings presentation

The status-menu Settings action is deferred to the default run-loop mode, after menu tracking ends.
It deminiaturizes and presents the existing Settings window, explicitly activates the app for this
user action, and makes Settings key/front after activation is confirmed. The initiating foreground
app is retained only to reject intervening app switches, not to assume cooperative activation.
Genmoji restoration remains a separate best-effort path guarded by foreground ownership. A bounded activation
wait revalidates the session, window visibility and foreground app; reopening the picker, closing
Settings or switching to another app prevents an old request from bringing Settings forward.
The Genmoji sidebar uses the Apple Intelligence symbol.
