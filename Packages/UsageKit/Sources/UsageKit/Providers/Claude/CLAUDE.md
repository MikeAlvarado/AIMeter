## Data source (Claude) — all isolated in Providers/Claude/

Undocumented endpoints Claude Code uses internally. Treat as unstable; a
server change must only touch these files. Validate against reality with
`Scripts/probe-usage-endpoint.sh` (see `Scripts/sample-response.json` for a
captured response) before changing the model.

- `GET https://api.anthropic.com/api/oauth/usage` — rate-limit windows.
  Modern shape is the `limits` array (kinds: `session`, `weekly_all`,
  `weekly_scoped` + `scope.model.display_name`); top-level `five_hour` /
  `seven_day` objects are a legacy fallback. Also `spend` (amounts in
  `amount_minor` scaled by `exponent`) and `extra_usage` (credits scaled by
  `decimal_places`). `resets_at` is ISO 8601 with fractional seconds, and
  is **null for windows with no usage yet**. An Ultra account has no
  `session` entry at all and `five_hour` is null (captured 2026-11-03,
  `Tests/UsageKitTests/Fixtures/claude-usage-response-ultra.json`): the
  plan has no 5-hour limit. `seven_day_breakdown` (`as_of`,
  `window_started_at`, `rows[]` of `key`, `display_name`, `percent`: the
  week's usage by app, Claude Code, Chats, Cowork, Other, shares of what
  was used) maps to `UsageSnapshot.breakdown`; a row without a name or a
  share is skipped. The other top-level keys (`iguana_necktie`,
  `seven_day_cowork`, … code names, mostly null) are not decoded.
- `GET https://api.anthropic.com/api/oauth/profile` — the only source of
  the plan name (the usage response carries no subscription field):
  `account.has_claude_pro` / `has_claude_max` → "pro"/"max" (max wins),
  and a Max whose `organization.rate_limit_tier` is the 20x one
  (`default_claude_max_20x`; Max is `default_claude_max_5x`) → "ultra":
  Anthropic renamed Max 5x to Max and Max 20x to Ultra on 2026-10-30
  and the profile has no Ultra flag (measured 2026-11-03 on both; a
  Team seat carries `default_claude_max_5x` with both flags false, and
  keeps no pill). A tier naming "ultra" itself counts too, unmeasured,
  in case the tier follows the plan's new name,
  and of the account's identity: `account.uuid` (36 characters, stable
  for a login whatever device it is on), which iCloud sync keys the
  history by. Shape measured 2026-10-19 with
  `Scripts/probe-status-endpoint.sh`'s sibling,
  `Scripts/probe-profile-endpoint.sh` (it prints every key with its
  value's type and a string's length, never a value, since the response
  carries the user's name, email and ids): `account` (`uuid`, `email`,
  `full_name`, `display_name`, `created_at`, the two plan flags),
  `organization` (`uuid`, `name`, `organization_type`,
  `rate_limit_tier`, `billing_type`, `subscription_status`, …),
  `application` (`uuid`, `name`, `slug`) and `enabled_plugins`. Only
  `account.uuid`, the two flags and `organization.rate_limit_tier` are
  decoded.
  The result is cached in the stored credentials (`subscriptionType`) with
  the date it was confirmed (`planCheckedAt`), and re-confirmed once the
  cache is older than `ClaudeProvider.planRecheckInterval` (6 h) — a
  subscription changes whenever the user upgrades, and a cache with no
  expiry kept showing "Pro" forever after a move to Max. A failed profile
  call (or one reporting no subscription at all, which is also what a wire
  shape change would look like) keeps the last known plan rather than
  blanking it. Read-only sources have nowhere to persist `planCheckedAt`,
  so `ClaudeProvider`'s in-memory `PlanCache` holds the resolved plan for
  the life of the provider instance and takes precedence over the CLI
  item's own `subscriptionType`.
- Auth headers on every call: `Authorization: Bearer <token>`,
  `anthropic-beta: oauth-2025-04-20`, and a Claude Code-like
  `User-Agent: claude-code/<version>` — other agents hit an aggressively
  rate-limited bucket (persistent 429s).
- OAuth: PKCE against `https://claude.ai/oauth/authorize` (client ID
  `9d1c250a-e61b-44d9-88ed-5944d1962f5e`, scope `user:profile` **only** —
  the scope `/api/oauth/usage` and `/api/oauth/profile` gate on.
  `user:inference` is deliberately never requested, so a token AIMeter
  mints cannot run inference at all: least privilege for a read-only
  meter, and the line Anthropic's authentication policy draws for
  third-party tools. `ClaudeOAuthTests` pins the scope; the Privacy screen's
  scope chip must match it); the user pastes back `<code>#<state>`
  (an empty or malformed paste, e.g. just `"#"`, throws a typed error
  instead of indexing a possibly-empty split result); exchange/refresh at
  `https://console.anthropic.com/v1/oauth/token`.

Both probes take the token from Claude Code's Keychain item, then
`~/.claude/.credentials.json`, then AIMeter's own item (a login signed in
through the app, `claude.credentials.<accountID>` under the bundle ID):
Claude Code leaves its item behind with empty tokens after a logout
(measured 2026-10-19: `accessToken` "", `expiresAt` 0, the plan still
there), which is not a login.

Credential sources (per account — see "Accounts vs. providers" in the
repo-root CLAUDE.md):
- macOS, the one `.autoDetected` account only: `ClaudeAutoCredentialSource`
  — read-only mirror of Claude Code's own login (Keychain item
  `Claude Code-credentials`, fallback `~/.claude/.credentials.json`); never
  refreshes those tokens (that would log out the CLI). Falls back to the
  app's own Keychain copy if the CLI login isn't found. `UsageModel`
  speculatively tries this account (as accountID `"claude"`) whenever the
  registry is empty, registering it only once a refresh actually confirms
  real credentials — a Mac with no Claude Code login never gets a phantom
  account, and this never adds a second, redundant Keychain-authorization
  probe beyond what that one refresh attempt already does.
- Every `.managed` account (iOS always; macOS for every account past the
  first): `ClaudeKeychainCredentialSource` — the app owns its copy (from
  the in-app OAuth flow, or — macOS only — a pasted credentials JSON; the
  iOS build accepts nothing but the OAuth code, see the Connect sheet in
  `AIMeter/CLAUDE.md`) and refreshes it,
  keyed by `ClaudeKeychainCredentialSource.storageKey(for: accountID)`
  (the legacy default key for `"claude"`, `"claude.credentials.<accountID>"`
  for every other account — both the app and the widget extension call
  this same helper so they can never diverge).
- `RefreshService.migrateCredentialsToSharedGroup()` migrates pre-sharing
  credentials into the shared access group once, from `AccountMigration`
  at `UsageModel.init` — unrelated to the per-account keying above, and
  unchanged since before multi-account support.
- Token rotation races: `ClaudeProvider.refreshed` treats a rejected
  refresh as "someone else may have rotated this first" — it re-reads the
  source and, if the stored refresh token differs from the one it sent,
  uses the stored pair (refreshing it in turn if already expired) instead
  of throwing `notAuthenticated`. An unchanged pair gets one more look
  after `rejectionRecheckDelay` (1.5 s; the winner's request reached the
  endpoint first, but its save can land after the loser's rejection), and
  only then is a real rejection. The exchange and its save run in an
  unstructured `Task`, so a cancelled caller (a view's task, an expired
  background task) never drops a pair Anthropic has already rotated: the
  old refresh token is spent the moment the endpoint accepts it.
- Token endpoint statuses: only 400 (`invalid_grant`) and 401
  (`invalid_client`) mean `notAuthenticated` (`ClaudeOAuthClient.rejectsLogin`,
  refresh and exchange alike); a 429 maps to `rateLimited`, which would
  otherwise trip the sign-in-expired alert on a throttle, and any other
  status to `httpError` with its body (a firewall's 403 says nothing about
  the login).
- `CredentialStore.invalidateCache()` (UsageKit core, default no-op;
  `ClaudeCredentialSource` refines `CredentialStore`) is called by
  the provider on a 401 from a source that can't refresh — i.e. the
  macOS CLI mirror, whose `cachedLocal` copy would otherwise keep serving
  a token Claude Code has since replaced (logout, account switch) until
  it expired on its own. `CredentialStore.clear()` is what disconnect
  calls without knowing the provider; `ClaudeCodeLocalCredentialSource`'s
  is a deliberate no-op (never log the CLI out).
- `ClaudeProvider.providerID` / `providerDisplayName` are the only place
  the `"claude"` / `"Claude"` literals live; the app and widgets go through
  `ProviderCatalog` (Shared/). `ClaudeUsageResponse.duration(of:)` stamps
  every mapped window with its length (5 h sessions, 7-day weeks) so
  `UsageWindow.effectiveDuration` never has to fall back to the kind's
  default for a Claude window.

## Service status (Statuspage)

- `ClaudeStatusSource` reads Claude's public status page, an Atlassian
  Statuspage: `GET https://status.claude.com/api/v2/summary.json`
  (status.anthropic.com 301s there; the code uses the canonical host).
  No auth, no parameters, `Accept: application/json`, 10 s timeout. It is
  the one request in this package that carries nothing about the user.
  Since 4.0 the reading itself is `StatuspageSource` (UsageKit core),
  which Codex's (status.openai.com) and Copilot's (githubstatus.com)
  pages go through too; `ClaudeStatusSource` names the URLs and
  delegates, and the rules below are the shared reader's.
- Fields read (everything else is ignored by construction — the
  `Decodable`s only declare these): `status.indicator` (`none` →
  `.operational`, `minor`/`major`/`critical`/`maintenance` → same, anything
  else → `.unknown`) and `status.description` (shown verbatim);
  `components[].name` / `status` / `group` (non-operational,
  non-group names become `affectedComponents`, page order); the first
  `incidents[]` entry's `name` and `shortlink` (Statuspage lists only
  unresolved incidents in the summary, newest first), falling back to
  `scheduled_maintenances[0]` when the indicator is `maintenance`.
- Fixtures: `Tests/UsageKitTests/Fixtures/status-summary-operational.json`
  is a real capture (2026-10-02, `Scripts/probe-status-endpoint.sh -o`);
  `status-summary-incident-synthetic.json` is hand-built on the same
  schema because an incident can't be captured on demand — re-run the
  probe during a real one and replace it. Non-200 → `UsageError.httpError`;
  a body that doesn't decode → `invalidResponse`. The app turns either
  into "unknown", never into an incident.
- `ClaudeStatusSource.pageURL` is the human page the banner opens when an
  incident has no `shortlink` of its own.

## Claude Code local logs (`ClaudeCode/`, macOS app only)

- Source: `~/.claude/projects/<encoded-cwd>/<sessionId>.jsonl`, one JSON
  record per line, plus nested `…/<sessionId>/subagents/agent-*.jsonl`
  (enumerated recursively). Undocumented and versioned by Claude Code
  itself; `Scripts/probe-claude-code-logs.sh` prints the shape seen on a
  machine (record types, keys, models, versions — never content). Shape
  as of Claude Code 2.1.28x (2026-10-02):
  - `type: "assistant"` lines carry `timestamp` (ISO 8601 with
    fractional seconds), `requestId`, `sessionId` (absent in subagent
    files → the enclosing file's name is used), and `message.id`,
    `message.model`, `message.usage` (`input_tokens`, `output_tokens` —
    which already includes `output_tokens_details.thinking_tokens` —
    `cache_creation_input_tokens` with its `cache_creation.ephemeral_5m_input_tokens`
    / `ephemeral_1h_input_tokens` split, `cache_read_input_tokens`,
    `server_tool_use.web_search_requests` / `web_fetch_requests`).
    **Streaming writes one message as several lines with identical
    `usage`** (measured: 3,999 lines for ~1,600 messages) — dedupe on
    `message.id` + `requestId`, keeping the first. A line whose message
    has no `usage` (an API error record, `isApiErrorMessage`) is skipped;
    a `<synthetic>` model id prices to nil like any unknown model.
  - `type: "cost-state"` lines (one per file in practice, no timestamp):
    `sessionId`, `totalCostUSD` (cumulative — the last one is the
    session's total), `modelUsage` per model (`inputTokens`,
    `outputTokens`, `thinkingTokens`, `cacheReadInputTokens`,
    `cacheCreationInputTokens`, `webSearchRequests`, `costUSD`) and
    `hasUnknownModelCost`. Claude Code's own price table, used as the
    cross-check (`ClaudeCodeUsageModel.pricingDrift`), not as the
    displayed figure (no time → no buckets).
  - Everything else (`user`, `attachment`, `queue-operation`, …) is
    ignored, and only the fields above are declared on the `Decodable`s,
    so conversation content is never decoded.
- `ClaudeCodeLogReader` (actor): per file, reads only the bytes appended
  since the last scan — tracked by **size** and byte offset in its own
  index (`ClaudeCodeUsageLedger`, JSON at the app's
  `Application Support/AIMeter/claude-code-usage.json`), never by
  modification date (a required-reason API) — re-reads from zero when a
  file shrank, leaves a trailing partial line for the next scan, keeps
  the deduplicated entries and the `seen` keys in the ledger so a
  relaunch doesn't re-parse gigabytes. `reset()` deletes the index.
- `ClaudeModelPricing`: USD per MTok per model-id *prefix* (a dated
  snapshot `claude-opus-4-5-20251101` matches `claude-opus-4-5`; the
  longest whole-component match wins, so `claude-opus-5` never swallows
  `claude-opus-5-5`), with 5-minute / 1-hour cache writes, cache reads
  and web searches ($10 per 1,000); Haiku 5.5 carries a second
  `longPrompt` set that applies when a message's prompt (input plus
  every cache category) exceeds `longPromptThreshold` (100,000 tokens),
  the one model the page prices by prompt length. Verified against
  platform.claude.com/docs/en/about-claude/pricing on `lastVerified`
  (2026-10-07); an unknown model prices to nil.
- Fixtures: `Tests/UsageKitTests/Fixtures/claude-code/` is synthetic on
  the real shape (two sessions, a subagent file, a duplicate line, a
  non-JSON line, two cumulative `cost-state`s, an unknown model, a
  trailing partial line).

## Claude Code session state (`ClaudeCode/ClaudeCodeSession*.swift`, macOS app only)

What the notch island's "working / needs permission / done" comes from
(see "Claude Code sessions" in the repo-root CLAUDE.md). Shapes measured
on 2026-10-14 over every log on the development Mac (Claude Code
2.1.295, desktop app and CLI), shape only, never content:

- Layout: `<encoded-cwd>/<sessionId>.jsonl` is the session's own thread;
  its subagents write `<sessionId>/subagents/agent-<agentId>.jsonl`, and
  workflow agents `<sessionId>/subagents/workflows/wf_<id>/agent-<agentId>.jsonl`
  beside a `journal.jsonl` of `started` / `result` / `failed` /
  `launched` records (not a log of any agent; skipped). Every record of
  a subagent file carries `agentId` (equal to the file's id) and
  `isSidechain: true`; no record of a session's own file has either.
- Declared on `ClaudeCodeSessionRecord`, nothing else: `type`,
  `subtype`, `timestamp`, `sessionId`, `agentId`, `isSidechain`,
  `isMeta`, `isApiErrorMessage`, `cwd`, `interruptedMessageId`,
  `customTitle` / `aiTitle` (the title records), `message.stop_reason`,
  the `type` of each `message.content` item (or "a plain string"), the
  `id` and `name` of each `tool_use` item, and the *presence* of
  `promptSource`. A `tool_use` item is `caller`, `id`, `input`, `name`,
  `type` (measured 2026-10-23); its `input` is never decoded, but for
  the desktop app's plan tool, `mcp__ccd_turn__update_plan`, whose input
  is a whole plan (`items`, each `content` and `status`: `pending`,
  `in_progress`, `completed`; `scope` `first_task`, `continuation`, …),
  `{"advance": true}` (the step in progress is done, the next starts), or
  `done` (step numbers from 1) with `start`: only each item's `status`
  and those three are decoded, never an item's text. The CLI's own task
  tools have never appeared in this Mac's logs, so none is read.
  `ClaudeCodeTurn` builds a turn's steps from the names
  (`ClaudeCodeTurn.Action`), counting a streamed reply's repeated lines
  once by the tool's `id`; the desktop app's other `mcp__ccd_turn__`
  tools (`wrap_up`) are bookkeeping, not a step.
- A turn: a prompt (`user`, plain-string content or `image`+`text`
  items, with `promptSource`: `sdk`, `typed`, `queued`, or `system` for
  a task notification, and `origin.kind` `human` / `task-notification`),
  tool traffic (`assistant` with `stop_reason` `tool_use`, one record per
  content block, every block of a streamed message carrying the
  message's final stop reason; `user` records of `tool_result` items), and
  an end: an `assistant` record whose stop reason is `end_turn`,
  `stop_sequence`, `max_tokens` or `refusal`, followed by
  `system`/`stop_hook_summary` (or `turn_duration`); an API error
  (`isApiErrorMessage`) ends it too.
- The interruption marker (the user stopping a reply, a tool or a
  permission prompt): a `user` record whose content is a *list* of
  `text` items alone and which has no `promptSource` (37 of 37 such
  records on that Mac; a typed prompt is a plain string, and every
  prompt has a source). Only one of the 37 also carried
  `interruptedMessageId` (with string content), which counts on its own.
  A declined permission writes a `tool_result` with `toolDenialKind`
  (`user-rejected`; also `automode-blocked`, `automode-unavailable`,
  `permission-rule`, `interrupted`) and then the marker.
- `endsTurn` (a finish on the session's own thread, not a prompt: a
  prompt sent while a turn runs joins it) is how far back the app reads
  a log it sees for the first time: everything after the previous
  turn's end is the turn in progress, read from its start.
- Ignored types (no effect on the state): `attachment`,
  `queue-operation`, `last-prompt`, `agent-name`, `mode`, `atis-latch`,
  `pr-link`, `history-suppression`, `bridge-session`,
  `file-history-snapshot`, `cost-state`; `custom-title` / `ai-title` only
  name the session (the user's own title wins).
- Hook events (`ClaudeCodeHookEvent`, documented by Claude Code; fields
  decoded: `hook_event_name`, `session_id`, `cwd`, `agent_id`,
  `notification_type`): `UserPromptSubmit` starts a turn,
  `PermissionRequest` opens a prompt for its agent (fires the moment
  the prompt shows, unlike the `permission_prompt` notification six
  seconds later, which is not used), `Stop` / `StopFailure` end the
  turn, the `idle_prompt` notification ends one the log missed, and
  `SessionEnd` drops the session. `Stop` does not fire on a user
  interrupt, and nothing fires when a prompt is answered: the asking
  agent's next record says it, unless the app answered it itself
  (`ClaudeCodeSessionTracker.answered`, the session moved on at once). `SubagentStop` is not used (it also fires
  for Claude Code's own internal agents after a turn).
- Answering from the island (the app's answering mode, see "Claude Code
  sessions" in the repo-root CLAUDE.md): a synchronous
  `PermissionRequest` hook sends the same JSON with `tool_name` and
  `tool_input`, decoded as `ClaudeCodePermissionAsk` (`session_id`,
  `agent_id`, `tool_name`, and of the input only `command`, `file_path`,
  `notebook_path`, `url`, `query` or `pattern`, the first present, on
  one line and cut to 300 characters), and prints
  `{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}`
  (or `deny` with a `message`, and `interrupt: true` to stop). A
  synchronous `PreToolUse` hook (its `session_id` alone is decoded)
  prints `{"continue":false,"stopReason":…}` to end a turn before its
  next tool. Measured with Claude Code 2.1.306 (2026-10-23): the
  terminal's own prompt shows while the hook waits, and whichever
  answers first decides.
