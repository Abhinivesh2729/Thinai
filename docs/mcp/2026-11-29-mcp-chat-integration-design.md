# MCP Phase 3 — Chat Tool Integration

**Status:** approved design (Phase 3 of issue #15)
**Date:** 2026-11-29
**Builds on:** Phase 2 server registry (PR #109), which builds on Phase 1
(`docs/mcp/client-protocol-core-design.md`)

## Intent and why

Phase 1 shipped the MCP protocol core, Phase 2 made configured servers durable
and connectable with a one-time consent, and the registry now exposes each
connected server's `List<McpTool>` plus `callTool`. Phase 3 is the payoff: the
model in Thinai's own chat can *use* those tools.

Today the app's chat sends a flat prompt to `LlmEngine.chat` and never passes
`tools`, while the engine already supports tool calling end to end — llama.cpp
constrains sampling to the template's tool syntax, streams `toolCalls` with
`finishReason: 'tool_calls'`, and the `/v1/chat/completions` route already
serves external clients this way. `ChatMessage` already models assistant
`toolCalls` replay and `role: 'tool'` messages; the persisted `ChatTurn` does
not. Web search is a pre-model heuristic folded into the prompt, not a model
tool, so this is the first real tool loop in the app.

## Goals

1. When any registry server is connected with tools **and the active model's
   chat template supports tools** (read from the GGUF the same way
   `supportsThinkingToggle` reads `enable_thinking`), `_send` passes their
   schemas to `LlmEngine.chat(tools:, toolChoice: 'auto')` alongside the
   existing prompt. A model without tool support chats exactly as today.
2. On `finishReason: 'tool_calls'`, execute each requested call through
   `McpServerRegistryController.callTool`, append the assistant call and one
   `role: 'tool'` message per result, and re-chat. Loop until `'stop'` or a cap
   of five rounds, then one final chat with no tools so the turn still ends in
   an answer.
3. First use of each server+tool prompts: **Allow once / Always allow / Deny**
   (naming the tool, its server, and its arguments). "Always allow" persists a
   grant; "Deny" feeds a declined result back so the model answers without the
   tool. Grants are revocable per server in Settings.
4. Each round persists on the turn, so follow-ups replay what the tools
   returned — the same fidelity `sources` gives web answers today. Tool records
   are never rendered as message text; the bubble shows a muted "tools used"
   line instead.
5. While a round runs the reply bubble shows a status line ("Calling *tool* on
   *server*…"). Tool failures and dead servers become user-safe tool results
   fed to the model, not aborts.
6. Bilingual English + Tamil; new `lib/` files at 100% line coverage; `dart
   format` + `flutter analyze` clean; existing tests untouched and green.

## Non-goals

- Reconnect/backoff/health checks (deferred again from Phase 2; a dead server
  yields a tool-result error and the user can retry in Settings).
- Thinai acting as an MCP server (Phase 4).
- OAuth; stdio transport; resources/prompts.
- External API routes — they already accept tools from their callers.
- Streaming partial tool arguments in the UI; only complete calls are used.
- Changing web search, or unifying it with MCP tools.

## Anti-goals

- Executing a tool call without the per-tool gate (server-level consent covers
  *connecting*, not *acting*).
- Tool arguments, results, or grants in logs, error messages, or the persisted
  registry JSON (Phase 2's no-secrets rule stands).
- `mcp_dart` imported anywhere outside `lib/mcp/mcp_connection.dart`.
- Blocking or crashing the chat when a server has vanished mid-round.

## Constraints

- **Template alternation.** Gemma-style templates `raise_exception` on
  non-alternating roles. `_promptFrom` currently merges same-role neighbours
  and drops empty content; tool replay needs assistant(`toolCalls`) → tool →
  … sequences that survive that logic. An assistant message carrying
  `toolCalls` must be kept even with empty content, and consecutive `tool`
  messages must not be merged.
- **Final-token only.** `LlmToken.toolCalls` is populated only on the final
  token of a stream, together with `finishReason`.
- **Native-free units.** `ToolSpec` and other value types used by the bridge must
  not pull `package:fllama` into unit tests. `ToolSpec` currently lives in
  `lib/llm/llm_engine.dart`, which imports `fllama` and Flutter.
- **Persistence idiom.** SharedPreferences JSON arrays, `StateNotifier`
  controllers, providers centralized in `lib/state/providers.dart`.
- **Tool output is untrusted text.** A server's result — and an exception
  message that quotes one — can spell control tokens or forge instructions.
  It takes the same `neutralizeUntrusted` + `fenceUntrusted('TOOL_RESULT', …)`
  treatment web results already get, plus a model-facing system line saying
  fenced blocks are data. Raw text is persisted; fencing happens at prompt
  build so replay stays consistent.
- **Coverage and l10n** as in Phases 1–2; no tooling changes.

## Approaches considered

- **A. A dedicated runner class — chosen.** A pure-Dart bridge + round runner
  in `lib/mcp/` with injected UI callbacks (permission, status). Unit tests
  drive rounds with a fake registry and canned permission answers; the page
  only owns the dialog and the bubble. This mirrors how Phase 2 kept the
  registry testable behind `McpConnectionFactory`.
- **B. Inline in `chat_page._send` — rejected.** Web search is a single
  pre-model await; this is a multi-round state machine interleaved with stream
  listening, inside an ~800-line widget with no unit-testable surface. The
  100% bar would mean enormous widget tests.
- **C. Inside `LlmEngine` — rejected.** The engine also serves external API
  clients that supply their own tools; teaching it about the registry and
  permission state couples layers and narrows its reuse.

## How it works (decided)

### Tool exposure — `lib/mcp/mcp_tool_bridge.dart`

Built per send from `registry.state.servers`, filtered to entries whose
runtime is `connected` with a non-empty tool list. Each becomes an
`ExposedTool{serverId, serverName, McpTool tool, String exposedName}`.

`exposedName` is namespaced and model-safe: `<serverSlug>__<toolSlug>`, both
slugged to `[a-z0-9_]`, server slug uniquified with `_2`, `_3` on collision,
whole name truncated to a template-safe length. `bridge.specs` yields
`List<ToolSpec>` (description, `parameters: tool.inputSchema`) and
`bridge.resolve(exposedName)` routes a returned call back to its server and
original tool name. Schema tokens ride outside `messages`, so the page adds
their estimate to the context budget through a new optional `extraTokens`
argument on `fitToContext`. The bridge is only built when
`GenerationSettingsStore.supportsToolCalling(model)` is true.

`ToolSpec` moves from `lib/llm/llm_engine.dart` to `lib/llm/chat_message.dart`
(the engine-free value-type file), still re-exported by `llm_engine.dart`, so
no call site changes and the bridge has no plugin imports.

### Permission gate — `lib/mcp/mcp_tool_grants.dart`

`McpToolGrantsController extends StateNotifier<Set<String>>`, keys
`<serverId>:<toolName>`, persisted as a JSON array under the prefs key
`mcp_tool_grants_v1`; `isGranted / grant / revoke / grantsFor(serverId)`;
provider `mcpToolGrantsProvider` in `lib/state/providers.dart`.

`McpToolPermissionDialog` shows tool name, server name, and the call's
arguments (pretty-printed, truncated if huge) with **Deny / Allow once /
Always allow**. "Always allow" writes the grant; "Allow once" executes without
persisting; "Deny" executes nothing and returns a declined outcome.

An endpoint change revokes that server's grants (the same reasoning as
Phase 2's consent reset: the new host was never approved), and deleting a
server revokes them too — `revokeFor(serverId)`, hooked into the registry's
`save`/`delete`. The server edit page gains a **Tool permissions** section
listing this server's granted tools with a revoke action.

### Round runner — `lib/mcp/mcp_tool_round.dart`

`McpToolRoundRunner` takes the registry, the bridge, a grant lookup, and an
`askPermission` callback; `run(List<Map<String, dynamic>> toolCalls)` returns
one outcome per call: `{ExposedTool, arguments, resultText, isError, denied}`.

Per call: parse `function.arguments` (malformed JSON → empty map, noted in the
result), resolve the exposed name (unknown → "unknown tool" result, guarding
model hallucination), check the gate, execute
`registry.callTool(serverId, tool.name, arguments:)`, and map
`McpToolResult` to text (`.text`, falling back to compact structured content,
then a placeholder), truncated to 4,000 characters with a marker. Exceptions —
`McpException`, a server that disconnected mid-round — become user-safe result
text with `isError`, fed back to the model as valid tool output per Phase 1's
rule. All of it reaches the model only after neutralize + fence.

### Chat page integration — `lib/ui/pages/chat_page.dart`

`_send` builds the bridge before chatting and passes `tools`/`toolChoice`
only when `specs` is non-empty. It retains each stream's final `LlmToken`, and
after the current listen completes runs rounds while the final token carries
tool calls and rounds remain; each round appends the assistant call message
and tool results to the in-memory message list and re-chats into the same
bubble, with committed round text kept separately so a new stream does not
overwrite it. Status goes to the bubble through the injected callback. Stop
during a round cancels like stop during generation (partial text persists).
At the cap, a final tool-less chat forces a plain answer.

### History and replay

`ChatTurn` gains `toolRound: List<ChatToolCall>` (server, tool, exposed name,
arguments, result text, error/denied flags), serialized beside `content` like
`sources`. `ChatSessionsController._trimTurns` counts result and argument text
toward its character budget, so tool output cannot grow history without
bound. `_promptFrom` moves to `lib/chat/chat_prompt.dart` as a public,
unit-testable `promptFrom(...)` (existing helpers move with it). For a turn
with a round it appends one assistant message carrying the turn's text and
OpenAI-shaped `toolCalls` (stable synthesized ids), then one `role: 'tool'`
message per record — appended directly, bypassing same-role merging — and
keeps tool-calling assistant messages even when their content is empty.
`fitToContext` must not orphan a `tool` message by trimming away its call: the
budget trim drops such orphans as a unit.

### Strings

New EN/TA keys for everything a person reads: dialog title/body/actions,
arguments label, status line, tools-used line, grants section. Text the *model*
sees — declined, unknown tool, failure, truncation markers, the fenced-data
system line — stays English, engine-free constants like
`kWebSearchSystemLine`; the UI language never changes what the model is told.

## Rulings (marked, correctable)

1. **Replay shape:** one assistant message holding the turn's full text plus
   `toolCalls`, followed by the tool results — not a temporally split
   preamble → results → continuation replay. Cost if wrong: replayed context
   is slightly reordered; small local models tolerate it, and the split costs
   schema and alternation edge cases.
2. **Cap escape:** at five rounds, one final chat with tools omitted rather
   than dead-ending the turn.
3. **No per-chat MCP toggle:** tools are passed whenever connected servers
   have them. The servers were added deliberately and the per-tool gate covers
   safety; a toggle is a later refinement if context bloat bites.
4. **Deny is a tool result, not an abort:** the model sees the decline and can
   answer without the tool.

### Builder-check decisions

5. **Untrusted tool output** is neutralized and fenced as `TOOL_RESULT` at
   prompt build, raw text persisted; a system line declares fenced blocks data.
6. **Result cap** is 4,000 characters each with a truncation marker; schema
   tokens go into the budget via `extraTokens`; session trimming counts stored
   results and arguments.
7. **Tool support is gated on the model's template**; unsupported templates
   pass no tools and behave exactly as before. Cost if wrong: an unusually
   templated tool-capable model simply misses out until the check widens.
8. **Endpoint changes and server deletion revoke grants**, matching the
   consent reset.
9. **Model-facing result strings stay English**; only UI copy is bilingual.

## Risks

- **Template support varies.** A model whose template lacks tool syntax may
  ignore the schemas or emit junk; the unknown-tool guard and round cap bound
  the damage. This risk already exists on the API route.
- **Context bloat.** Every connected server's schemas ride in every prompt;
  small models pay for it. Mitigated by connected-only filtering; a per-chat
  toggle is the documented follow-up.
- **Stream/replay complexity.** Multiple chats per turn is the subtlest change
  to `_send`; the runner keeps the model-facing logic unit-tested while the
  page keeps the stream handling close to its current shape.

## Left to the builder

- Exact file/type/key names, slug truncation length, dialog and grants-section
  layout.
- Argument pretty-print formatting and truncation.
- Test layout: fake registry + fake grants for runner tests, canned permission
  answers, `promptFrom` unit tests, widget tests for dialog/status/grants,
  loopback servers only where transport paths are involved.
- Stop-while-dialog-open handling detail.
