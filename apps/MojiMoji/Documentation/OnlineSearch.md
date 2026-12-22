# Online search

This contract covers OPEN-02, FIND-03, FIND-05 and SET-05. See the [app spec](../../../docs/specs/moji-moji-spec.md)
for query limits, lexical protection, independent local models, navigation and delivery.

| Online source | Authorization | Usage |
| --- | --- | --- |
| Off (default) | None | Searches stay on this Mac |
| ChatGPT plan | Continue with ChatGPT in the system browser | Selected registration’s plan or credits as allowed in [Manage usage](https://chatgpt.com/settings/usage) |
| OpenAI API key | User’s OpenAI key | Separate OpenAI API billing for GPT-6 Luna |
| Anthropic API key | User’s Anthropic key | Anthropic API billing for Claude Haiku 5.5 |

## Connection boundaries

- Enable any subset of the three cloud providers. All start off. Local switches and grouping
  remain independent. Each selected provider has a separate connection, usage policy, cache,
  dispatch gate, task and recovery action. Never fall back to another billing path.
- In Search → Cloud, offer Sign In for ChatGPT and Add Key for the APIs. Show the recipient,
  input and billing route at setup. First setup enables a provider after plan access or
  Save & Enable. Cancelling setup, a failed exchange or declining plan access leaves it off.
  Manage opens saved connections. Replacing a key preserves the switch state. Removing
  the key, signing out or removing the selected registration turns that provider off.
  Use the Account options menu to add, sign out or remove a registration. Request
  per-connection confirmation before enabling selected-text sharing.
- Reserve one row above the local results for each eligible provider in ChatGPT, OpenAI API,
  Anthropic API order, regardless of grouping or completion order. Show six quiet skeleton cells
  during the typing delay. Pulse them during search unless Reduce Motion is on. Results, empty
  answers and recovery actions occupy the same space. Keep the searching state accessible
  without a repeated caption. Sign In and Add Key open the affected provider directly.
  Late responses leave the local order,
  Return target, caret and scroll position intact. When nothing is selected yet, the first
  available result can become the target.
- Omit result counts in provider headings and selected-text privacy details. Show a neutral
  down chevron only for answers with over six families. Clicking the chevron reveals the
  extra matches below the first row. Provider names are static headings.
  Moving forward from the sixth also expands that provider and selects the seventh. Moving
  back keeps it open. The upward chevron hides the extra row and moves a selection on that row
  to the same column above. Preserve the search caret, other selections and disclosures.
  Expansion never dispatches a request, changes a cache or affects billing. Reset disclosures
  on edit or dismissal. In selected-text privacy details, click a provider row to jump to its
  first match without collapsing it. Return stays inactive until there is an answer.
- Start one request per eligible uncached query after a 300 ms pause, or 120 ms with Fast mode.
  Show Search speed when at least one cloud provider is on. The Cloud info button describes
  both delays, usage and the default selection policy.
  Shorter pauses can send more incomplete phrases and increase usage or API costs. Keep the
  selected account, model, effort, token budget, rate limits and admission spacing unchanged.
  Changing the delay invalidates the current cloud tasks. New settings apply to a new picker.
- Store enabled providers, provider-specific prefill grants, the ChatGPT registration UUID and
  model slug and Fast mode together. Missing, malformed and legacy settings enable no cloud
  providers. Each grant records the provider and its selected ChatGPT registration UUID or the
  base64-encoded SHA-256 fingerprint of the exact API key read from or saved to Keychain.
  Retain the key itself only in Keychain. Disabling a provider, changing credentials, or changing the
  account or model invalidates the affected task, visible results, cache and sharing permission.
  Unrelated providers retain their state. Cancelling the picker invalidates all tasks. A stale
  completion cannot populate a different query, registration or provider.
- Verify the key against the grant during Settings refresh and before sending a prefilled query.
  A replaced, missing, malformed or unreadable key revokes that grant, even when the change
  happened outside the app. A cancelled read cannot revoke newer consent. Allow new grants
  only for a saved key or a selected ChatGPT registration that permits inference. Adding a
  ChatGPT account or entering a replacement key cannot grant access to the previous connection.
- A prefilled picker constructs models only for providers with explicit permission for that
  connection. This restriction survives editing, clearing, retyping and Undo. Opening alone
  can send a selection to each approved provider. A fresh empty picker sends nothing until
  the user types. A supported literal handled by Names & Keywords needs no cloud request.
- Leave the search bar free of status buttons for typed searches and when cloud search is off.
  When cloud search is enabled, field help identifies permitted destinations before typing.
  Keep provider and billing information in heading help and Search settings. No heading opens
  a details popover. Show loading, empty answers and recovery in each provider’s row.
- For selected text with cloud search enabled, keep a neutral button beside the field. A lock
  explains why the selection stays local. The cloud button shows which providers can receive
  the selection, their status, result links and Search Settings. List any excluded providers.
  Escape dismisses this popover first and preserves the query and caret. Label ChatGPT matches
  “Using ChatGPT plan” and keep its usage link accessible. Never display raw transport errors
  or credential material.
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
Preserve server ordering, show display names and send the selected slug. Use the first listed model
until the user chooses one. A missing selected slug requires a new selection. The same account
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

- [OpenAI Luna](https://developers.openai.com/api/docs/models/gpt-6-luna) uses Bearer authorization
  on public Responses with `gpt-6-luna`, no reasoning effort, `store: false`, a 256-token cap and
  strict JSON schema. Require a completed assistant output, the expected model family and valid
  usage counters.
- [Anthropic Messages](https://platform.claude.com/docs/en/api/messages/create) uses
  `POST https://api.anthropic.com/v1/messages`, `x-api-key` and `anthropic-version: 2026-10-21`.
  [Haiku 5.5](https://platform.claude.com/docs/en/models/haiku-5-5/overview) uses low effort,
  disabled thinking, a 256-token cap and [structured output](https://platform.claude.com/docs/en/build-with-claude/structured-outputs).
  Require a matching model, assistant message, end of turn and a single text block.
- Require one JSON object whose sole field is an `emojis` array containing zero to twelve
  strings. Ask for close associations without padding. Enforce the count in the parser for all
  providers and in the OpenAI schema. Anthropic uses an unbounded array schema. Empty is a
  successful no-match result. Filter unknown sequences and deduplicate by catalog family.
  A nonempty all-invalid answer, refusal, truncation or malformed response fails that provider. Independent local results and insertion rules stay intact.
- Keep rejected-key state and one-second dispatch spacing per API provider across presentations.
  Saving or removing a key clears its authorization failure and invalidates queued requests,
  even when saving the same key. Cancelled lookups cannot reset a different key’s rejection.
  Explicit rate limits survive key edits.
  Honor Retry-After or wait sixty seconds when absent. Recovery never sends a request on a timer.
