# MCP Phase 2 — Server Registry and Settings UI

**Status:** approved design (Phase 2 of issue #15)
**Date:** 2026-11-29
**Builds on:** Phase 1 protocol core, PR #40 (`docs/superpowers/plans/2026-10-18-mcp-client-protocol-core.md`)

## Intent and why

Thinai is an offline-first Flutter app (Android + iOS) that runs GGUF models
locally and exposes an Ollama/OpenAI-compatible HTTP API. MCP is how it gains
extensible tool access beyond the one built-in tool (web search).

Phase 1 shipped the protocol core: `McpConnectionConfig`, `McpConnection`
(connect / disconnect / listTools / callTool), the `McpException` family with
user-safe messages, and `McpTool` / `McpToolResult`. Nothing persists a server
or owns a connection yet, and `connect()` is explicitly waiting for a consent
gate in front of it.

Phase 2 makes configured servers durable and user-managed: add a server once,
consent once, and it reconnects on every launch with its tools visible in
Settings. Phase 3 then reads "which servers are enabled and what tools they
expose" from a finished registry, with consent already captured, and hands
those tools to the chat loop.

## Goals

1. Users can add, edit, enable/disable, and delete MCP servers (HTTP endpoint,
   optional bearer token) in Settings.
2. Tokens live in platform secure storage (Android Keystore / iOS Keychain) via
   `flutter_secure_storage` — never in SharedPreferences.
3. Enabling a server requires explicit consent naming the endpoint.
4. Enabled servers auto-connect at app startup and fetch their tool lists.
   Startup work is background, unawaited, and can never crash the app (mirrors
   `_resumeServerIfConfigured` in `lib/state/providers.dart`).
5. The registry state carries each connected server's `List<McpTool>` and the
   controller exposes `callTool`, so Phase 3 consumes the registry without
   reopening it. Settings shows connection state: idle / connecting / connected
   with tool count / failed with a user-safe one-line message.
6. Bilingual English + Tamil UI from the first commit; new `lib/` files at 100%
   line coverage; `dart format` + `flutter analyze` clean.

## Non-goals

- Wiring tools into the chat loop (Phase 3).
- Reconnect/backoff/health-check machinery (Phase 3+; a failed server shows its
  error until the user retries or the app relaunches).
- OAuth flows (static bearer tokens only).
- Thinai acting as an MCP server (Phase 4).
- Importing/exporting server configs.

## Anti-goals

- Tokens in SharedPreferences, logs, error messages, or rendered back into the
  edit form — violates the Phase 1 spec's secure-storage mandate.
- Any network connection to a server the user has not consented to.
- English-only strings with Tamil "later".
- `mcp_dart` imported anywhere outside `lib/mcp/mcp_connection.dart`.

## Constraints

- Coverage: the project policy is 100% line coverage of new `lib/` code. The CI
  script `tool/check_coverage.dart` enforces a 50% aggregate floor and lists
  every file below 100%; tooling is not modified in this phase.
- Tests bind loopback only (`127.0.0.1`); never the public internet.
- State idiom: Riverpod 2.5.1 `StateNotifier` controllers; providers
  centralized in `lib/state/providers.dart` (`WebSearchController` is the model).
- Settings hub uses `_SectionNavTile` + `Navigator.push` subpages; strings via
  `context.l10n` with keys in `lib/l10n/app_en.arb` and `app_ta.arb`.
- One new dependency: `flutter_secure_storage`. Everything else already exists
  (`uuid`, `package_info_plus`, `shared_preferences`, `flutter_riverpod`).
- `minSdk` 24 already clears `flutter_secure_storage`'s Android floor.

## Approaches considered

- **A. Lean registry + background resume — chosen.** Modeled on
  `WebSearchController`: persisted list in SharedPreferences, tokens behind a
  seam, enabled servers connect from a background startup step. A dropped
  connection stays failed until retry or relaunch.
- **B. Full connection manager — rejected.** Per-server reconnect/backoff and
  health checks like the foreground HTTP server would add a large state machine
  and test surface, and every behavior would be a guess about Phase 3's needs.
- **C. A plus a foreground-resume keepalive — rejected.** Marginally more alive
  than A for meaningfully more surface, still speculative without Phase 3's
  requirements.

## How it works (decided)

### Data model and persistence

`McpServerConfig{id (uuid), name, endpoint (http/https), enabled, consented}`
in `lib/mcp/mcp_server_config.dart`, with JSON round-trip. The registry list is
persisted as one JSON array under the SharedPreferences key
`mcp_servers_v1`. No secrets are ever part of this record.

### Token storage seam

`McpTokenStore` interface (`read` / `write` / `delete` / `hasToken` by server
id) in `lib/mcp/mcp_token_store.dart`; `FlutterSecureTokenStore` implements it
over `FlutterSecureStorage` under key `mcp_token_<id>` and is the only file
importing the plugin. Tests substitute an in-memory store; production code has
no other way in.

### State and controller

`McpServerRegistryController extends StateNotifier<McpRegistryState>` in
`lib/mcp/mcp_server_registry.dart`. State: `loaded` flag plus an immutable list
of `McpServerEntry{config, runtime, hasToken}`, where `runtime` is
`{idle | connecting | connected(List<McpTool>) | failed(userSafeMessage)}`.
The controller takes a `McpConnectionFactory` (default: real `McpConnection`)
and owns the live connections keyed by server id. Providers are wired in
`lib/state/providers.dart` (`mcpTokenStoreProvider`, `mcpServerRegistryProvider`,
`mcpConnectionFactoryProvider`).

API: `load`, `save(config, {accessToken, clearToken})`, `setEnabled(id,
{consented})` returning `{connected | failed | needsConsent | notFound}`,
`retry(id)`, `delete(id)`, `testConnection(probe)`, `callTool(id, tool,
arguments)`, `connectEnabled()`, and disconnect-all on dispose.

### Startup connection

`appBootstrapProvider` gains step 4: `unawaited(connectMcpServersOnStartup(ref))`
after the server resume, wrapped so any failure is swallowed. It awaits the
registry's load, then connects every enabled server and populates tool lists.

### Consent

Required at first enable and whenever the endpoint is edited (old consent does
not cover a new host). The dialog names the endpoint: "Thinai will connect to
this server now and whenever the app starts." The stored `consented` flag is
the durable record; no re-prompt per launch or on re-enabling an unchanged
server. A "Test connection" button is a one-off explicit act: connect, list
tools, disconnect, persist nothing.

### UI

Settings hub gains an "MCP servers" `_SectionNavTile` → `McpServersPage`: list
of rows (name, status line, enable Switch, retry button when failed; tap →
edit) and an Add action. `McpServerEditPage` (add/edit): name, endpoint, token
field, validation, Test connection with inline result, Save → save then consent
dialog when this is a new server or its endpoint changed, Delete with
confirmation. Editing a token: saved tokens are never displayed; a blank field
means "keep", and an explicit "Remove saved token" clears it.

### Errors

`McpException` subclasses already carry user-safe one-sentence messages; the
registry surfaces them verbatim — no stack traces, no raw SDK errors. Corrupt
registry JSON loads as an empty list rather than crashing.

## Design-review decisions (the five calls)

1. **Tool lists in state:** yes — connected entries carry `List<McpTool>`, and
   `callTool` is exposed. The intent ("Phase 3 reads what tools they expose")
   settles this; count-only would force Phase 3 to reopen the registry.
2. **Consent declined:** never discard typed input. An add is saved disabled
   and unconsented; an endpoint edit is saved with the new endpoint but
   disconnected and disabled. Re-enabling prompts again.
3. **Coverage bar:** 100% is project policy for new files; the CI mechanism is a
   50% aggregate plus a per-file report (verified in `tool/check_coverage.dart`).
   No tooling changes; verification checks the new files' lcov lines directly.
4. **Retry affordance:** a failed-but-enabled server keeps its Switch ON and
   shows a retry button in its row (reconnect attempt). `setEnabled(true)` on an
   already-enabled server is a no-op; no surprise reconnects.
5. **Token field:** stored tokens are never displayed. Blank = keep existing;
   "Remove saved token" is the explicit clear; presence is shown by a helper
   line, not the value.

## Left to the builder

- Exact l10n key names and final EN/TA wording (glossary-checked).
- Widget decomposition; edit page as a subpage (chosen over a sheet).
- Test layout: fake token store and fake connections for controller tests;
  Phase 1 loopback servers (`test/support/mcp_test_server.dart`) for transport
  paths; widget tests for both pages and the consent dialog.
- Disable-during-connect handling detail (generation counter, disconnect on
  completion) and dispose teardown.
