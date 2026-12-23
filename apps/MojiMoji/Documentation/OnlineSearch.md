# Online search

This contract covers OPEN-02, FIND-03, FIND-05 and SET-05. See the [app spec](../../../docs/specs/moji-moji-spec.md)
for query limits, lexical protection, independent local models, navigation and delivery.

| Online source | Authorization | Usage |
| --- | --- | --- |
| Off (default) | None | Searches stay on this Mac |
| ChatGPT plan | Continue with ChatGPT in the system browser | Selected registration’s plan or credits as allowed in [Manage usage](https://chatgpt.com/settings/usage) |
| OpenAI API key | User’s OpenAI key | OpenAI API billing for the selected model |
| Anthropic API key | User’s Anthropic key | Anthropic API billing for the selected model |

## Connection boundaries

- Names, keywords and bundled MiniLM search are always available locally. The multilingual model is optional. All local sources feed one ranked list.
  Enable any subset of the three cloud providers. All start off. Each has a separate connection,
  usage policy, cache, dispatch gate, task and recovery action. Never switch billing paths.
- In Search → Cloud, show Sign In or Add Key until a provider has a saved connection.
  Name the recipient in setup and explain billing in Cloud info. Enable first use only after a selected
  ChatGPT registration grants inference access or a checked API key reaches Keychain.
  Cancelling, closing setup, a failed exchange or declining access leaves a new provider off.
  A failed second sign-in or key check preserves the working connection. Remove an orphaned
  enable flag when its registration or key is confirmed missing. A failed Keychain read
  skips the request and keeps the existing connection identity. Retry in Settings after
  unlocking. A subsequent eligible search may read Keychain again.
  Manage opens saved connections. Replacing a key preserves the switch state. Removing
  the key, signing out or removing the selected registration turns that provider off.
  The Account menu switches, adds, signs out and removes registrations. Explain in setup that the
  connection includes searches from selected text and edits. Use one switch per connection.
- Reserve one row above local results for each eligible cloud provider in ChatGPT, OpenAI API,
  Anthropic API order. Keep the six symbols still during the typing delay. On dispatch expose
  one progress indicator per active provider to accessibility. A low-contrast highlight moves
  along the first active row. Hand it off when that provider finishes. Reduce Motion keeps
  every symbol still. Fill the row in place on success.
  Remove the entire section for a miss or failure, including its heading and spacing.
  Show the Local heading only when a cloud section is also visible.
  Keep local ranking, the selected identity, the caret and the scroll position through late hits.
  Allow the first available result to become the target if nothing is selected.
- Use plain headings without counts. Show a neutral down chevron only for answers with over
  six families. Clicking the chevron reveals the
  extra matches below the first row. Provider names are static headings.
  Moving forward from the sixth also expands that provider and selects the seventh. Moving
  back keeps it open. The upward chevron hides the extra row and moves a selection on that row
  to the same column above. Preserve the search caret, other selections and disclosures.
  Expansion never dispatches a request, changes a cache or affects billing. Reset disclosures
  on edit or dismissal. Return targets only a visible, selectable match.
- Each eligible cloud provider waits 300 ms after the last edit before dispatching an
  uncached query once. A new edit restarts the wait. The delay is fixed for all response
  speeds. Changing speed invalidates only the affected provider. Keep effort, token budgets,
  rate limits and admission spacing unchanged.
- Under Manage, show Response speed only if the current provider and model support a choice.
  Standard omits both `service_tier` and `speed`. Group paid choices under the extra plan usage
  or API cost in the menu before the user chooses one.
  Never send a tier when validating a key, fetching models or checking credentials.
  - ChatGPT uses the selected account's model catalog. Read `service_tiers[].id` or, only
    if absent, `additional_speed_tiers`. Offer Fast for `fast` or `priority`, and Ultrafast
    for `ultrafast`. Pin an explicit choice to that model and send only an advertised ID.
    Ignore unknown tiers. Recheck availability at dispatch. The
    [model metadata](https://github.com/openai/codex/blob/main/codex-rs/protocol/src/openai_models.rs)
    can differ between models and accounts.
  - For API keys offer only documented speed tiers for the selected ID. OpenAI
    [Fast](https://developers.openai.com/api/docs/guides/fast-mode) is available on Luna and Sol.
    Sol also supports [Ultrafast](https://developers.openai.com/api/docs/guides/ultrafast-mode).
    Send the selected tier as `service_tier`. Anthropic [Fast](https://platform.claude.com/docs/en/build-with-claude/fast-mode)
    sends `speed` on Opus 5.5, Fable 5.2 and Mythos 5.2. Haiku 5.5 has no speed choice.
    Newly discovered IDs use Standard until support is known.
  - Reset the affected paid choice on disabling, key replacement, account or model change.
- Store enabled providers, verified identities, the ChatGPT registration UUID and each
  connection’s model and response speed together. A selected-text search uses the exact
  ChatGPT registration or the base64-encoded SHA-256 fingerprint of the API key read from
  or saved to Keychain.
  Store the key itself only in Keychain. Missing, malformed and legacy single-provider
  settings enable no cloud providers.
- Explicitly enabling a connection includes selected text and edits. Selecting a usable
  account while active or saving a verified replacement for an active key binds the new
  connection. Replacing a key while off keeps the provider off. An existing typed-only
  connection stays typed-only until explicitly re-enabled or reconnected. Loading preferences,
  refreshing a connection and changing the model cannot expand access.
- Check the key identity during Settings refresh and before sending a selected-text query.
  Skip requests on a temporary Keychain failure. A missing credential disables its provider.
  An externally changed or malformed key loses access to selected text. A cancelled read
  cannot change the scope of a newer connection. Disabling or changing the credential, account
  or model invalidates the affected task, visible results and cache. Changing the model alone
  retains the same account's selection access. Other providers keep their state.
- With Search selected text on in General, opening the picker can send the selection to each
  eligible connection. A prefilled picker keeps its original provider scope through editing,
  clearing, retyping and Undo. An empty picker sends nothing until typing. A supported literal
  handled by Names & Keywords needs no cloud request. Use the same search field for typed
  and prefilled queries. Keep disclosure and usage information in Settings. Never display raw
  transport errors or credential material.
- Keep results usable. Sign In, Update, Review, Usage and Billing open the affected connection
  from a footer above the category bar. Two repairs can coexist. Three share one Review action
  that names the paused providers and offers sign-in, plan access, key replacement, usage
  or billing. Cancelling a sheet retains unresolved actions. Dismissing the instruction in
  Settings does not dismiss picker repairs. Dismissing a picker repair pauses its action for
  24 hours, ending early after a healthy answer or account or credential change. Suppress
  reservations for a known authorization, billing or plan block for the rest of the picker.
  Reevaluate on a new opening, respecting each service’s dispatch gate.
- Show a single timeout Retry only after all work ends without a match or a higher priority
  repair. Keep offline, cooldown, refused, malformed, storage and configuration failures quiet.
  Never request again just because a hint expires. See the [picker hint rules](../../../docs/specs/moji-moji-spec.md#picker-hints)
  for recommendation timing and persistence.
- Use the app's non-synchronizing macOS Keychain service, isolated by the Debug verification
  namespace when present. Separate accounts hold the OpenAI key (`luna`), Anthropic key
  (`anthropic`) and ChatGPT registrations (`chatGPT`). Serialize Keychain I/O off the main actor.
  Never prefill a saved key into a text field. Reject header control characters and recognizable
  keys for the other provider. Removing a key deletes only that item. Disabling a source preserves
  its connection and leaves removal available.
- Use ephemeral URLSession requests with no cookies, credentials store, cache or redirects.
  Bound declared and received bodies to 1 MiB. Inference timeouts are ten seconds for API keys
  and thirty seconds for the ChatGPT stream. Send only the trimmed query and locale as user input,
  with app-owned instructions. No catalog, history, surrounding text, tools or conversation state.
  Keep tokens, authorization URLs, raw provider errors and queries out of logs.

## Model selection

Open Manage to refresh the selected connection’s models. Load again after sign-in, an account
switch, saving a key or choosing Refresh Models. A saved but inactive connection can refresh its
models from Manage without enabling search. Use the same credential and host as inference.
Model discovery sends no query, conversation, selected text or paid tier. Reject a stale key,
cancel unfinished loads on dismissal and keep lists separate across connections. Ordinary API-key
searches do not fetch models. ChatGPT checks its account catalog on first use and reuses it.

- Show **Recommended** only for available GPT-6 Luna (Low cost) and GPT-6.2 Sol (More accurate),
  in that order. The [232-search benchmark](../../../benchmark/results/scores.csv) measured
  OpenAI API configurations. Standard Luna cost less and Standard Sol scored higher. The plan
  uses the same model guidance. It has no separate measured score. Put every other available
  model in provider order under Other models. With neither recommendation, show a single list.
  This includes Anthropic, which has no recorded run. Hide the hints in the closed control.
- Prefer Luna on ChatGPT and OpenAI. If the plan lacks Luna, use Sol or the first visible model.
  The Anthropic default is Claude Haiku 5.5. If a key cannot use its default, require a deliberate
  choice before enabling an alternative. An explicit selection wins over new arrivals.
  Never switch a saved choice to another model on failure. Show “Model unavailable” and the
  chooser when a selected ID vanishes. A failed catalog request preserves the selection.
- Read [OpenAI models](https://developers.openai.com/api/reference/resources/models/methods/list)
  and [Anthropic models](https://platform.claude.com/docs/en/api/models/list) with GET /v1/models.
  Collect all pages before applying results. Follow last_id as after for OpenAI and after_id
  for Anthropic while has_more is true. Reject missing or repeated continuation cursors, invalid
  pages, more than 100 pages and responses above the per-request bound. Deduplicate IDs.
  OpenAI lists several kinds of model without response-format capabilities. Keep compatible
  GPT and reasoning families and exclude specialized endpoints. Use Claude display names and
  respect retirement and explicit lack of structured output. An API listing alone cannot
  guarantee inference access. Keep the saved choice scoped to the verified key fingerprint.
- The Account menu contains account actions. Manage Key contains Replace Key and Remove Key.
  Updating the model or speed alone cannot turn search on or expand selected-text access.

## ChatGPT plan

Follow OpenAI's [local sign-in](https://developers.openai.com/siwc/token-sharing-open-source/sign-in),
[session management](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions)
and [token reference](https://developers.openai.com/siwc/token-sharing-open-source/token-reference).
Moji Moji is the local public client. It has no client secret, intermediary server or coding CLI.

1. Save a stable opaque host ID. Generate fresh state, nonce and an S256 PKCE verifier per attempt.
   Start an IPv4 loopback listener before opening the system browser. Match the exact
   `http://127.0.0.1:<port>/auth/callback` URI, host and state. Ignore unrelated traffic.
   Stop on cancellation, timeout, denial or completion. Only the user grants permission.
2. First registration uses `dynamic_agent_client` and `Moji Moji` as the agent name. Save the issued client ID
   before exchanging the one-use code. Reuse it and the same host for subsequent sign-ins.
   Send a retained ID-token hint only to the OpenAI authorization endpoint. Require a deliberate
   consent action to ask again after declined plan usage.
3. Verify the ID-token signature against the issuer's JWKS, issuer, audience, time claims,
   nonce on sign-in and the existing subject when reconnecting. Never infer identity from email
   or combine registrations that share an address. An identity-only grant permits no inference.
   Require the granted direct-use and resource invocation scopes. Show the plan notice once.
4. Serialize refresh across tasks and app instances with a lock file containing no credentials.
   Read the latest Keychain vault after acquiring it. Refresh near expiry and respect the earliest
   refresh time. If access expires first, withhold requests until that time. Commit each rotating
   set atomically, even after a query is cancelled. If the signing keys are temporarily
   unreachable, save the replacement in Keychain as pending verification. Never use it for
   inference before verification. Terminal refresh failures clear only the affected session.
   Transient errors preserve credentials.
5. Sign Out attempts revocation at the issuer's discovered and validated endpoint with bounded
   retry on transient failure. Clear local tokens even when revocation cannot be confirmed and
   keep a dismissible warning in Search settings until acknowledged. Retain the registration
   for returning sign-in. Remove Account also forgets the registration. The host ID remains stable.

Use the [account's visible models and Responses stream](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference).
Use only visible entries. Preserve server ordering within the regular list, show display names
and send the selected slug. A missing selected slug requires a new selection. The same account
authorizes both `GET /v1/models` and `POST /v1/responses` on `api.openai.com`. Send an array of user
messages with `instructions`, `store: false`, `stream: true` and no API-key-only output token cap.
See [preview limitations](https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations).
Validate SSE framing across arbitrary byte boundaries, even when URLSession reports no MIME type.
Accept output only at `response.completed` with valid completion data. Discard provisional
deltas on cancellation, failure, refusal, interruption or incomplete responses. A plan limit pauses
that account across pickers and offers Manage usage and explicit resumption. Never infer a reset
time from a plan-limit code. Keep only the HTTP status, body shape, bounded machine-readable code
and request ID with the in-memory issue. See [error recovery](https://developers.openai.com/siwc/token-sharing-open-source/errors-and-recovery).

The sign-in mark comes from [OpenAI's official button asset](https://github.com/openai/sign-in-with-chatgpt-devkit/blob/main/assets/brand/chatgpt-button-black-21.svg).
Follow the [UI guidelines](https://developers.openai.com/siwc/ui-ux-guidelines) and
[Sign in with ChatGPT terms](https://openai.com/policies/sign-in-with-chatgpt-terms/).

## API keys and output

- Check keys only on explicit Save & Enable or Save Key. Reject empty, malformed and
  recognizably wrong-provider input locally. Use the same model, host and authorization as
  search, with a fixed period as the sole input to [OpenAI input tokens](https://developers.openai.com/api/reference/resources/responses/subresources/input_tokens/methods/count)
  or [Anthropic token counting](https://platform.claude.com/docs/en/build-with-claude/token-counting).
  If the default is missing or forbidden, look up alternatives. Exclude the rejected model,
  ask the user to choose one and repeat the count only when they save. Editing the key discards
  those choices. These checks never send user text or generate an answer. Require a successful,
  well-formed token count before writing to Keychain. Cancelled or failed validation leaves any previous
  key, enabled state and selection access intact. A valid count cannot guarantee future inference
  access or billing capacity. Keep sign-in secrets, keys and provider bodies out of diagnostics.
- [OpenAI Responses](https://developers.openai.com/api/reference/resources/responses/methods/create)
  uses Bearer authorization, the selected ID, disabled storage, a 256-token cap and strict JSON
  schema. Match benchmark effort for Luna and Terra (none) and Sol and Astra (low).
  Omit the reasoning override on unrecognized models. Require a completed assistant output,
  the requested model or its dated snapshot and valid usage counters.
- [Anthropic Messages](https://platform.claude.com/docs/en/api/messages/create) uses
  POST https://api.anthropic.com/v1/messages, x-api-key, anthropic-version 2026-10-21,
  the selected ID, a 256-token cap and [structured output](https://platform.claude.com/docs/en/build-with-claude/structured-outputs).
  Use low effort when supported. [Haiku 5.5](https://platform.claude.com/docs/en/models/haiku-5-5/overview)
  disables thinking. Omit the override for models that can require adaptive thinking.
  Require a matching model, assistant message, end of turn and a single final text block.
  Discard any preceding thinking and redacted thinking blocks.
- Require one JSON object whose sole field is an `emojis` array containing zero to twelve
  strings. Ask for close associations without padding. Enforce the count in the parser for all
  providers and in the OpenAI schema. Anthropic uses an unbounded array schema. Empty is a
  successful no-match result. Filter unknown sequences and deduplicate by catalog family.
  A nonempty all-invalid answer, refusal, truncation or malformed response fails that provider. Independent local results and insertion rules stay intact.
- Space inference requests by at least one second per API provider across picker openings.
  A 401 requires replacing or removing the key. After a 403 offer a different model when
  available, or let the user replace the key. A deliberate model change clears only the
  permission block for that key. Do not retry inference or reset billing and cooldowns.
- Separate a confirmed spending limit from a burst of requests. Check structured
  [OpenAI errors](https://developers.openai.com/api/docs/guides/error-codes) for recognized
  429 credit, quota or spend codes. For [Anthropic errors](https://platform.claude.com/docs/en/api/errors),
  check `error.details.error_code` for `enforced_spend_limit_reached` on 400 or 429 and
  treat `billing_error` on 402 as a payment issue. Never classify by message text.
  Pause only the affected key for the running app. Offer the provider's billing page and
  explicit Resume Search. Resuming clears the billing block without sending a query.
- Saving or removing a key resets its authorization and billing blocks and invalidates queued
  work. Cancelled or outdated requests cannot block another key. Ordinary 429 cooldowns
  survive key edits. Honor Retry-After or wait sixty seconds when absent. Recovery never
  sends a request on a timer.
