# Moji Moji feature map

Inventory of implemented macOS capabilities, independent of a test framework. Stable IDs identify
entry points and observable acceptance outcomes; inclusion does not claim verification on every
recipient app or macOS version. The [working spec](../../../docs/specs/moji-moji-spec.md) also
contains planned behavior; this map describes the implemented app.

For functional changes, select affected IDs and dependent flows, then follow
[real-app verification](Verification.md). Update changed entries in the same change, preserving IDs.
These are current acceptance instructions, not a verification report.

## Opening and presentation

Owners: [app composition](../AppSources/App.swift),
[shortcut monitor](../AppSources/System/SystemShortcutMonitor.swift),
[destination capture](../AppSources/System/InsertionDestination.swift),
[anchor resolution](../Feature/AccessibilitySupport/Sources/Public/TextAnchorResolver.swift).

| ID | Capability / entry point | Observable outcome |
| --- | --- | --- |
| OPEN-01 | Menu bar → Open Moji Moji; configured global shortcut | The menu bar item identifies the app as Moji Moji. The smiling magnifier changes to a warning triangle when shortcut registration fails, clipboard recovery is needed or a selection awaits manual copying. The menu exposes the error or recovery actions. Open Moji Moji shows one picker with search ready for typing; repeated opening replaces the prior session and captures the intended recipient. Verify shortcut takeover and restoration through the actual system path. An app switch during the asynchronous anchor lookup cancels that opening. An empty picker must accept typing without an initial click, including when private APIs are disabled. |
| OPEN-02 | Open with selected text · General → Search selected text | Enabled prefill uses only the accessible selection for this picker. Disabled, unavailable, incomplete or oversized selections start empty. Opening leaves the recipient unchanged. With cloud search off, show no status button. With cloud search enabled but no sharing permission, a lock explains why the selection and edits stay local through clear, retype and Undo. Only separately approved cloud connections can receive the selection on opening. Bind consent to the ChatGPT registration or exact API key. Verify that a changed key cannot inherit a grant. For a selection with sharing enabled, a neutral cloud opens permitted destinations, billing help, status, result links and excluded providers. Only eligible connections reserve rows for this search. Changing the account, model or credential or disabling a provider revokes its permission. |
| OPEN-03 | Open at a text anchor or without an available anchor | Anchored presentation follows the resolved text location; missing anchors use the fallback panel. Dragging the top strip or the native header background detaches/moves the picker; the detached header moves the same native circled Close button into a vertically centered slot while search animates aside, without swapping icons. The same circled control is laid out against the actual search field before a short fade-in; Reduce Motion skips the fade. Control placement recovers after host/window migration, and native held-drag tracking shows no default-position X. Both paths remain searchable and dismissible. Ready geometry is used immediately. Missing geometry has bounded retries without spinning the run loop. Anchoring uses numeric ranges, character counts and geometry only. Secure fields expose their bounds alone. |

Presentation owners: [panel](../AppSources/UI/MojiMojiPanel.swift),
[picker/header](../AppSources/UI/MojiMojiView.swift),
[metrics](../AppSources/UI/EmojiPickerMetrics.swift).

## Finding and choosing

Owners: [browser](../AppSources/UI/BrowserView.swift),
[content](../AppSources/UI/MojiMojiContent.swift),
[catalog](../AppSources/UI/MojiMojiItem.swift),
[picker keyboard handling](../AppSources/UI/MojiMojiView.swift),
[row navigation and disclosure](../AppSources/UI/MojiMojiNavigationState.swift),
[search field](../AppSources/UI/NativeEmojiSearchField.swift),
[source eligibility](../AppSources/Search/EmojiSearchRoute.swift),
[local ranking](../AppSources/Search/EmojiSearchFusion.swift),
[search privacy](../AppSources/UI/EmojiSearchPrivacyButton.swift).

| ID | Capability / entry point | Observable outcome |
| --- | --- | --- |
| FIND-01 | Empty-query browser → category buttons and page controls | Catalog, Recents, Favorites and available custom content have visible, accessible section headings (including Genmoji) and remain browsable; changing category/page shows the corresponding items and keeps selection valid. Unavailable originals stay in Settings. A glyph saved to Stickers appears there in browsing too. Unavailable or changed files are excluded immediately on refresh. Validated additions appear as background preview preparation completes. Search and browsing share one localized catalog. Symbols use Unicode names without presentation selectors. When system categories are unavailable, browse the bundled catalog without the optional symbol page. |
| FIND-02 | Type/edit/clear a search query | Whole names, words, reviewed aliases and complete corrections suppress stray partials. Short Latin prefixes use word starts. Exact ideographs avoid unrelated compounds. Strong names require whole symbol terms. A search for cat puts 🐈, 🐱 and 🐈‍⬛ first and excludes word fragments such as “category”. Bundled multilingual names/keywords, derived shortcodes and maintained aliases produce source-aware local results; complete bounded typo/transposition matches precede partial matches, while categories remain weak evidence and cannot suppress stronger authoritative corrections; changing the query resets selection appropriately. Empty/no-match states remain usable; clearing returns to browsing. During cold start the field accepts edits while local search prepares. The current query resolves when the index becomes available. Closing clears its cached lookup. A supported literal, including a tone or joined sequence, keeps its own identity ahead of matching titles and tone preferences. Local search focuses on the subject in conversational or quoted requests and simple exclusions such as “coffee, no tea”. Whole name tokens resolve keyword ties. A strong English match excludes saved titles with only a substring match. An exact saved title suppresses unrelated model guesses in the mixed list. Identical repeated emoji select the literal, with different sequences kept distinct. Joined emoji stay intact next to words. Selector sequences use localized CLDR names, including Mexican Spanish regional and language fallback. |
| FIND-03 | Search/grid → arrows, Return, Escape | Down at the end of search enters the first ready row. Vertical arrows skip empty, pending and failed rows, preserving the visible column where possible. Moving forward from the sixth cloud match reveals any additional results below and selects the seventh. Moving back to the sixth keeps the extra row open. The chevron expands or collapses a provider and preserves the caret for further editing. Keyboard navigation keeps the selected cloud provider’s heading in view. Return submits the highlighted result. Escape clears a nonempty query before closing an empty-query picker. Normal text editing and marked-text composition retain their keyboard behavior. Nonempty search highlights the Return target. Each row reuses rendered catalog emoji at the current display scale and keeps individual accessible buttons. A press or context-menu action ignores a replacement item if the ranking changes. An authoritative or navigated choice survives late results while present. Escape dismisses selected-text privacy details before clearing the query and preserves the caret. Plan-limit details offer Manage usage. Passive changes to the highlight do not animate a second scroll after an edit. |
| FIND-04 | Supported item → variants by hold/context menu or Space during grid navigation | Available skin-tone/combined variants can be selected or cancelled. Choosing inserts the chosen variant and saves its preference for subsequent browsing. Only variant-bearing cells create an anchor when requested. Full tone lists and their labels are prepared on demand. Keyboard and pointer choices fall back to app-owned controls when the system menu is unavailable. |
| FIND-05 | Settings → Search → Local and Cloud · Type, edit and clear | Names & Keywords appears immediately once prepared. MiniLM and installed E5 can answer the same query. Each starts after 50 ms without editing, except E5 waits 150 ms when local results are visible. Missing E5 requires a manual download. Literal emoji use Names & Keywords alone when enabled. Mixed results protect direct matches and admit additional model-only suggestions alongside a strong lexical lead when both models agree. Local → Results defaults to Combined. For strong matches, show the “Local” heading only when cloud rows are present. By source shows separate local rankings with an inline empty status. Eligible cloud providers appear above local results in ChatGPT, OpenAI API and Anthropic API order. Each reserves a row through typing, search, results, empty and recovery states. Skeletons stay still during typing and pulse while searching unless Reduce Motion is on. Typed searches have no status button. Search-field help lists permitted cloud destinations before typing. Provider names are plain headings with hover help. Clicking a heading leaves the row and search caret unchanged. Headings and the selection privacy popover omit result counts. For more than six matches, the neutral down chevron reveals the rest below the original row. The up chevron collapses them, moving a hidden selection to the same column above. Disclosures are independent, keep other selections, reset on edit and dismissal and make no requests. Late replies preserve local order, the Return target, caret and scroll. A provider row in the selection privacy popover selects that provider’s first answer without changing expansion. Return waits for a selectable item in that section. Each cloud waits 300 ms, or 120 ms in Fast mode. Local shortlists adapt up to 18, cloud shortlists up to 12. No padding. The same family can recur in separately navigable sections. Unapproved sources do no work. Clear and dismissal cancel all requests and drop cached queries and last embeddings. Each model caches 64 answers for five minutes per picker. Idle resources release after five minutes. Requests and feedback stay bound to the query, locale and connection. Preserve IME editing and replacement ranges within the 256-character, 2,000-scalar and 8,000-byte limits. |

Variant owners: [cell actions](../AppSources/UI/MojiMojiCell.swift),
[native variants](../AppSources/UI/NativeEmojiVariants.swift),
[skin-tone menu](../AppSources/UI/NativeSkinToneMenu.swift).

## Insertion and clipboard

Owners: [delivery coordination](../AppSources/App.swift),
[destination](../AppSources/System/InsertionDestination.swift),
[recipient policy](../AppSources/System/RecipientContentPolicy.swift),
[paste/copy transactions](../AppSources/System/TextPasteController.swift),
[rich paste command](../AppSources/System/RecipientPasteCommand.swift).

| ID | Capability / entry point | Observable outcome |
| --- | --- | --- |
| SEND-01 | Choose Unicode emoji by click or Return | Picker closes and the captured, still-valid recipient receives the exact emoji at its intended selection/caret. Invalid or changed destinations do not receive a stale insertion. Observe recipient content; posted events alone do not prove consumption. A missing numeric range or different prefilled bytes disables automatic paste. Offer Copy on failure, or Copy Last Selection in the menu after an app switch. |
| SEND-02 | Choose imported sticker or adaptive glyph for a rich recipient | A compatible recipient receives the intended inline image/glyph rather than its title or a file path. Identified Terminal, web-search fields and inputs explicitly exposing source-code textual context offer Unicode-only content; unknown recipients remain eligible, without a compatibility guarantee. Failed delivery remains distinguishable from successful insertion. Image validation and conversion keep the main thread free. A rename or deletion during preparation cancels the stale delivery. |
| SEND-03 | Item context menu/Settings → Copy; automatic paste restoration | Explicit Copy leaves the selected payload on the clipboard. Automatic paste restores the prior snapshot only while it owns the clipboard; an intervening copy survives. Failed writes/delivery do not silently replace unrelated clipboard contents. Oversize or unreadable boards block automatic paste. Explicit replacement needs consent. A failed restore retries while owned, exposes a one-minute menu recovery, and is retried on Quit. A newer selection or intervening copy also wins during image conversion. |

Image transport owner: [inline sticker conversion](../AppSources/System/InlineStickerImage.swift).
Native fields can temporarily report their window as focused while the picker is open. Restoration
may reassert the captured writable field only in the same window with a concrete, unchanged selection;
another field, window or application prevents recovery. Full destination validation still precedes
clipboard mutation. Verify both an empty native search field and ordinary document editors.
Finder fields, plain TextEdit and unknown rich editors need recipient-specific checks; a successful
rich TextEdit fixture or model test does not establish those outcomes. Record unverified or blocked
recipients explicitly rather than treating unknown policy assessment as confirmed rich support.

## Local library and history

Owners: [usage store](../AppSources/Usage/EmojiUsageStore.swift),
[library storage](../AppSources/Usage/EmojiLibraryStorage.swift),
[import decoding](../AppSources/System/RichContentImport.swift),
[library model](../AppSources/Settings/StickerLibraryModel.swift),
[library Settings](../AppSources/Settings/StickerLibrarySettingsView.swift).

| ID | Capability / entry point | Observable outcome |
| --- | --- | --- |
| LIB-01 | Settings → Stickers → Add Images / Import from Clipboard; Genmoji → Import from Clipboard | Empty collections offer their import and creation actions in the center. Supported originals are copied into the local library; partial failures report imported, duplicate and failed counts with recovery guidance; successful imports do not add status chrome. Genmoji accepts original adaptive glyphs, with ordinary images directed to Stickers. Imported file titles omit the extension by default; originals remain untouched. Damaged metadata pauses edits. Export Backup copies metadata and originals outside the library. Confirming Reset Library preserves the whole previous folder and keeps recent Unicode entries. A batch shows import progress and publishes successful entries together in input order. Reimport of an unchanged file retains its preview. |
| LIB-02 | Settings → Stickers/Genmoji → search and select | Separate collections show compact frameless 72-point previews with titles. Search, mouse selection, Command multiselection, arrow/Shift-arrow navigation and context-menu Copy/Rename/Favorite/Delete operate on the intended items; there is no gallery footer. Delete on a selected tile applies to the multiselection; otherwise it applies only to that tile. Missing originals are visible. Search appears once populated, shares the picker’s input limits and keeps focus after clearing a filter. The gallery indicates background checks, reuses unchanged thumbnails and keeps large animations as still previews without changing originals. |
| LIB-03 | Library item → Rename | Nonempty names update the displayed/searchable title while preserving asset identity, favorites and history references. Cancelling or an invalid name does not change the item. |
| LIB-04 | Picker/library item → favorite, remove from Recents, delete custom item | Favorites update across picker and Settings. Removing a recent preserves its saved original; deleting a saved asset removes its library/favorite/history references. Settings deletion requires confirmation; failures remain visible. Last-copy cleanup failures remain visible and retryable across restart. Shared files and reimports are protected. |
| LIB-05 | Successful delivery; General → Recents → Clear; restart | Usage is recorded after a paste operation is accepted for dispatch, without claiming recipient consumption. Local recents/preferences/favorites/library survive restart; confirmed Clear Recents removes history while retaining saved items and favorites. Pasting a saved item verifies it off the main thread once per attempt. Usage reuses that verified payload. Unreadable history is preserved until confirmed clearing, which resumes recording. |

## Genmoji and Settings

Owners: [native Genmoji](../AppSources/Genmoji/NativeGenmoji.swift),
[Genmoji capture](../AppSources/Genmoji/GenmojiCaptureSession.swift),
[app routing](../AppSources/App.swift),
[Settings](../AppSources/Settings/MojiMojiSettingsView.swift),
[screen anchor button](../AppSources/Settings/ScreenAnchoredButton.swift).

| ID | Capability / entry point | Observable outcome |
| --- | --- | --- |
| SET-04 | Menu bar → Settings, including an inactive or minimized Settings window | After menu tracking ends, Settings becomes the active key/front window. The title follows the selected page. The sidebar has the accessibility label Moji Moji. Superseded requests, closure or an intervening app switch prevent delayed focus stealing. The Genmoji sidebar uses Apple Intelligence artwork. |
| GEN-01 | Eligible picker → Genmoji button | Available native creation opens with the current query/anchor and the same 320×480 content size as the picker. Picker-origin creation hides owned Settings before activation so a background Settings window does not come forward. A captured original is saved and delivered to the captured recipient. Returning from the creator can reactivate an inactive editor such as T3 Code when it reports no focused element, the original writable field, window and range are unchanged and Moji Moji still owns the foreground. Allow a brief delay for the system palette and the editor to release and report focus. Never write focus on this path. Recheck writability and selection after clipboard capture and before dispatch. A changed target prevents stale insertion. Cancellation or error restores the appropriate focus without inserting stale content. Unavailable or Unicode-only destinations do not expose creation. Creation requires both system availability and the runtime entry. Bound prompt retries and stop polling after capture or cancellation. |
| GEN-02 | Settings → Genmoji → Create Genmoji | Label has no ellipsis. Each click supplies the current AppKit button rectangle, including after moving/resizing Settings. The popover arrow aligns with the button’s horizontal center; Settings stays visible, capture updates its library without pasting into another app, and cancellation/failure leaves Settings usable. Keep manual glyph import available when system creation is absent. |
| SET-01 | Settings → General → Keyboard shortcut and Search selected text | Valid modified shortcuts and prefill preference persist. Recording suspends the global trigger, stops on cancellation/focus loss/navigation, and reports invalid or failed registration; Cancel appears while recording. Reset appears for a custom shortcut and restores the default. A conflicting new binding tries the previous shortcut and updates the saved value only if rollback succeeds. |
| SET-05 | Settings → Search → Local and Cloud | Names & keywords, English suggestions (MiniLM) and Multilingual suggestions (E5) default on. Local grouping, Fast mode, all cloud providers and selected-text sharing default off. Enable any combination in [Online Search](OnlineSearch.md). Sign In or Add Key opens provider setup from Settings or the picker. First setup enables a provider after plan access or Save & Enable. ChatGPT uses browser sign-in, explicit permission and account-specific models. Manage usage opens ChatGPT settings. Account options includes Add Account, Sign Out (keep registration) and Remove Account (forget registration). Signing out or removing the selected account turns that provider off. OpenAI API key (Luna) and Anthropic API key (Haiku) have independent billing and secure setup sheets. Manage saved keys in this Mac’s Keychain. Replacing a key preserves the enabled state. Removing it turns that provider off. Inactive connections remain removable. Sharing selected text requires separate consent per connection. New account setup and unsaved key edits cannot authorize an old connection. Unrecognized or older single-provider settings keep cloud search off. Search speed appears with an enabled cloud provider. The Cloud info popover explains how Fast can increase usage by sending more partial queries. It keeps billing, models, effort and limits unchanged. Apply changes to a new picker. The E5 menu controls Show Download in Picker before installation. E5 offers an explicit ~235 MB GitHub ZIP download, progress, Cancel, Remove and retry after failure; source plus compiled resources occupy ~575 MB and work offline after installation. Downloading sends no query; a pinned descriptor validates archive and exact file identities. One provider failure preserves other enabled sources. Typed recovery offers Settings, Retry, wait or query editing. Per-provider and per-registration gates retain cooldowns across picker presentations. Rejected keys require recovery. A ChatGPT usage limit pauses requests until explicit resumption. An out-of-space warning preserves the previous model. Reopening Search checks for newly available files. Launch or retry reclaims abandoned staging while skipping active downloads. |
| SET-03 | Settings → General → Default skin tone | Six hand choices persist: yellow plus five skin tones. Browse/search use supported supplied variants of the same emoji structure. Explicit per-emoji choices, including yellow, override the default; favorites/recents retain exact sequences. |
| SET-02 | Settings → General → Accessibility → System Settings | Granted/not-granted status reflects access when returning to the app. The action opens the correct macOS permission pane; denial/unavailable focused text remains distinguishable from verified positioning/insertion. |

## Acceptance dimensions

Apply relevant dimensions to the affected IDs: light/dark appearance, Reduce Motion, accessible
labels and keyboard focus, long titles, resizing, permission state, cold/warm launch, and local
storage/import failures. Nonactivating picker behavior may leave the recipient frontmost while
Moji Moji owns search input; frontmost application alone is not a focus failure.
