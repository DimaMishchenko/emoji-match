# First run and recovery

The [controller](../AppSources/Onboarding/OnboardingController.swift) owns the window and practice
picker. [Progress](../AppSources/Onboarding/OnboardingProgress.swift) records the next unfinished
step. The regular picker and Settings use the same local preferences and connections.

## Order

1. **Find the emoji you mean.** Open with a wave. The hand lands in the first result for
   “hello”. One second later, cycle through cat, trees, rizz, aww, ship it and hello.
   Give each example 1.6 seconds, restarting the timer on any manual pick. Pause while
   the window is out of sight. Use system emoji. Continue requires no typing.
2. **Permission.** Check live Accessibility access. When full access is missing, stop here.
   Preview the steps on macOS 27.3 and later. Open System Settings only from the user's
   action and show the companion window beside it.
3. **On this Mac.** Show permission, on-device search and launch at login. The login switch
   suggests On for a new registration. Preserve an earlier version’s configured state,
   including a disabled login item. Save edits and apply them only on Continue. Respect
   later changes in Login Items. Never register on launch, on a permission grant or
   on opening the checklist. A failed or pending registration offers a way to continue
   without it. General changes the registration directly after setup.
4. **Languages.** Offer the offline pack when a preferred language other than English is
   present and the pack is missing. Use preferred languages for examples when possible.
   Show the download size before starting. Cancel returns to the offer. Continue in background
   advances immediately. Only a verified install can enable the model. Installed models
   contribute to the same ranked list as names, keywords and bundled English search.
5. **Cloud search.** The offline examples introduce ChatGPT, OpenAI API and Anthropic API.
   Keep it local appears only here. Skip this offer when a provider is already enabled.
   Show “You may have free API credits” on both API forms before the user opens details.
   Verify a new key with a token count before saving it in Keychain. Use a single
   period as input.
6. **Pick your first emoji.** Show the current shortcut, initially Control–Command–Space.
   Reflect each pressed key. If the shortcut is unavailable, suggest clicking the keycaps.
   Change the shortcut in Settings → General. Fade out the keys and show “Choose any emoji”
   above the real local picker. Escape restores the keys. Return or a click chooses an emoji
   inside setup. Never capture a recipient, search the cloud, paste or record a delivery.
7. **You’re all set.** Save completion on the pick. Show the emoji and shortcut for three
   seconds before “One last tip.” With selected-text search on, select “search” in “Let’s
   search”, show the shortcut and Return, then move 🔍 into the sentence. Keep Done
   available throughout. The shortcut stays inside setup until the farewell ends or
   the window closes.

Choosing Keep it local or skipping the language pack suppresses the matching picker
suggestion. Both options remain available in Settings → Search.

## Opening and finishing

Play the entrance on a fresh welcome screen and on explicit replay. Five emoji
fan out around 👋. A ripple reveals the window, and the hand settles into the search
preview. Choosing a term or continuing ends the entrance immediately. Back and Continue
Setup return directly to the examples when the welcome screen has already appeared.

After setup, choose Settings → General → Onboarding → Replay… to see the tour again.
Replay keeps the completed checkpoint on disk and starts a temporary walkthrough.
Check the current grant, installed language pack and enabled providers as usual.
Closing a replay returns the shortcut to normal. Quitting during replay keeps setup
complete on next launch. Explicit changes to settings still apply.

On Done, lift 🔍 from its current position. If the lesson has yet to reach the picker
or the user disabled selected-text search, introduce the lens beside the first pick.
Magnify that emoji and turn the lens into the smiling menu bar icon. Fly to the app’s
visible status button on the same display. If its position is unavailable, fade in place.

The effects accept no input, capture no screen content and add no checkpoint. Moving
the window, losing focus or changing displays ends the effect. During launch macOS can
report a screen change even when the window stays put. Keep playing while the display
ID, frame and scale are unchanged. Closing the window removes the effect immediately.
Reduce Motion and VoiceOver use still examples and close directly on Done. Reduce
Transparency omits the desktop blur and glass.

## Permission

- Before macOS 27.3, a quiet trust check precedes the Settings link. On macOS 27.2 the
  pane is Device Control and Data Access. Guide the user to the app switch. Keep instructions
  for manually locating the app behind “Can’t find Moji Moji?”.
- Starting with macOS 27.3, check and request the [all-applications target](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes).
  A generic trust check can return true for limited access. Explain why insertion needs
  access across apps. On macOS 27.3.1 the link opens System & App Protection Override.
- Without a grant on macOS 27.3 or later, show a silent, locally bundled walkthrough
  in the current appearance. The user can pause, play or open Settings immediately.
  Start paused with Reduce Motion or VoiceOver and pause while the window is hidden.
  The movie illustrates the steps with sample data. It requires no screen capture.
  After setup, opening the picker or choosing Settings → General → Accessibility →
  Restore Access… brings back the same guidance if access is lost.
- For a new request, use + → Recently Requested → Moji Moji. If the app is missing,
  click **?** in the guide for help with Choose App… and Show in Finder. The guide
  illustrates the app row and the bottom-left “Override System Protections” button. The blue
  “Choose Apps” button opens the per-app list. The system owns the choices,
  [warnings and confirmation](https://support.apple.com/en-us/149699).
- The five OK buttons acknowledge the capabilities of a single broad grant. On
  27.3.1 the list scrolls and Allow System & App Protection Override starts disabled.
  “Why full access?” in setup and “Why five warnings?” beside Settings show the same
  two cards. The picker finds the focused field, uses the clipboard to paste and can
  read the selection for search. The “What we do” card reflects the “Search selected text”
  setting. Moji Moji does not scan photos, read browsing history or log keystrokes.
  Keep the system warning sheet out of screenshots and recordings because it may
  display personal content.
- Both Ask First and Always for individual apps count as limited. The info button
  and adding an existing entry reopen the per-app list. To switch to full access,
  close that list with Done, select Moji Moji in the main list, click − and confirm
  removal. This clears Moji Moji’s existing permissions. Once macOS reports no
  access, the guide returns to the add instructions. Do not select or remove any
  other app. Only the all-applications grant dismisses the guide automatically.
- The helper uses window bounds for initial placement. It never clicks controls or infers
  the state of a system dialog. Check the grant while setup is open and when it regains
  focus. Stop watching on close. If the user moved elsewhere, avoid pulling them back.
- On a blocked invocation, abandon the old picker session. A lost grant during delivery
  stops automatic insertion. Reopening after repair always uses a fresh invocation.

For live revocation tests, turn off or remove the test copy in System Settings. For a clean
start, quit that copy before using `tccutil reset Accessibility` with its bundle ID.
On macOS 27.2.1 the running process can still report full access after a command-line
reset. Relaunch before checking the permission gate.

## What reopens

The Dock icon stays while setup or Settings is open, including when minimized or showing
the access guide. Closing the last of these windows leaves Moji Moji in the menu bar.
The regular picker alone stays out of the Dock.

Continue Setup or reopening the app brings back the first unfinished step. Quit and launch
use the same checkpoint. A missing grant after the intro pauses that step until the system
reports full access.

| Interruption | Resume |
| --- | --- |
| Before the first Continue | Show the examples. Only a fresh launch replays the wave. |
| Permission, guide, denial or limited access | Show the permission request. Recheck access without opening Settings or replaying a prompt. |
| Permission repair during setup | Resume the saved step. A first grant returns to On this Mac. |
| Checklist, explanation or Login Items | Show the checklist with the saved choice and live service status. |
| Language offer | Recheck preferred languages and installed files. Skip when no longer relevant. |
| Foreground download | Continue the live operation in the same process. After a quit, use a verified pack or offer retry. Never invent a progress percentage. |
| Background download | Keep the later step. A quit can interrupt the transfer. Search settings can start it again. |
| Cloud intro | Show the three destinations and Keep it local. |
| Model comparison, sign-in or incomplete browser exchange | Restore the last confirmed recommendation. Cancel unfinished authorization and require a new click to start it again. |
| Model alternative or no eligible model | Recheck the authorized model list. Ask before changing models or accounts. |
| First ChatGPT usage notice | Recheck the same registration, grant and model. Keep the provider off until Got it. Opening usage leaves the notice in place. |
| Key help, credits, an unfinished check or an unsaved model choice | Return to that provider and recheck Keychain. Discard drafts and pending checks. Never resubmit the key on restore. An unreadable Keychain offers retry. |
| Saved and enabled connection or local choice | Resume practice without repeating setup. |
| Shortcut practice or open practice picker | Restore practice with the current shortcut. Clear pressed keys, query and selection. |
| Successful first pick, including during the tip or exit | Launch quietly in the menu bar. Repair a later revocation without repeating the tour or posting an insertion. |

The versioned defaults record contains only step, language decision, cloud route, account
reference and model choice. Missing or unknown records start at the introduction. Login
choice, registration-specific usage acknowledgement and provider settings have their own
storage. Never persist a permission verdict, text, search, clipboard item, secret, callback,
pressed key or practice selection in onboarding state. Reinstalling the app can leave
preferences, Keychain entries and system grants intact. Recheck each independently.

Search selected text defaults on in General. Each provider’s info button explains what gets
sent, including selected text and edits. The connection buttons include a VoiceOver hint.
The grant belongs to that account or exact key.
Changing its model or speed preserves the grant. An older typed-only connection retains
its scope until explicitly enabled again or reconnected.

## Cloud setup

For a new or replacement API key, show two choices with estimated prices per 1,000 requests.
Start with Haiku 5.5 or Luna for low cost. Offer Sonnet 5.6 or Sol for more accurate results.
Validate the choice before saving the key. A saved key keeps its model and any supported speed.
Anthropic always uses Standard. Restoring a previous Fast selection keeps the model and key.

For ChatGPT, offer Luna and Sol. Check the signed-in account’s available models and ask before switching.
Keep ChatGPT off until the first usage notice is acknowledged for that registration.
[Manage usage](https://chatgpt.com/settings/usage) opens the browser. A previously saved API
key needs a matching fingerprint. Unreadable Keychain data offers a retry. A successful
token count checks the key, but the first search can still surface billing or model restrictions.

ChatGPT can pause a single app or apply an overall usage limit. The
[usage error](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery)
alone cannot distinguish them. Offer Manage usage and Retry on Next Search. Loading
models leaves the retry pending until a search succeeds. A missing grant requires
plan access and an expired or revoked session requires sign-in.

The comparison uses 1,000 requests over 30 days. The [measured token mix](../../../benchmark/data/openai.jsonl.gz)
and [published rate card](https://help.openai.com/en/articles/12642688-chatgpt-rate-card-for-plus-pro-and-business)
give roughly 0.664 and 13.642 credit equivalents for Luna and Sol. The illustrative weekly
percentages use 7/30 of those amounts divided by a [sample Plus allowance](https://community.openai.com/t/please-keep-chatgpt-and-codex-usage-limits-separate-in-december-2026/1411466/3942)
of 1,200. This is a third-party observation for a different workload. Verify the estimate using
a consenting plan before release or omit percentages. The [Luna API rate](https://developers.openai.com/api/docs/models/gpt-6-luna)
gives about 3 US cents. The [standard Sol run](../../../benchmark/results/scores.csv) gives about 55 cents.
The [picker measurements](../../../benchmark/data/anthropic-picker.csv.gz) at
[Anthropic's standard rates](https://platform.claude.com/docs/en/about-claude/pricing)
give about 5 cents for Haiku 5.5 and $1.29 for Sonnet 5.6. Other versions and speeds show
the provider's billing label.

Settings groups compatible models after loading every page. For Anthropic, use the provider's
[line and release date](https://platform.claude.com/docs/en/api/models/list).
The [OpenAI catalog](https://developers.openai.com/api/reference/resources/models/methods/list)
and ChatGPT list use numeric versions within each named variant. Prefer an undated alias over
a snapshot of the same version. Keep unknown names visible. Earlier versions and models with
announced retirement move to Older models. The saved model stays in the main menu until the
user changes it. Missing access still requires an explicit replacement.
