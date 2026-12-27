# MCP Phase 4 — Thinai as an MCP Server

**Status:** implemented design (Phase 4 of issue #15)
**Date:** 2026-12-22
**Builds on:** Phase 3 chat tool integration
(`docs/mcp/2026-11-29-mcp-chat-integration-design.md`) and the existing local
API server (`lib/server/api_server.dart`)

## Intent and why

Phases 1–3 made Thinai an MCP **client**: the app can connect to remote MCP
servers and let its own chat use their tools. Issue #15 also asks for the
mirror image: let external MCP clients run Thinai's on-device model.

Thinai already serves the model to external callers over OpenAI-compatible and
Ollama-compatible HTTP routes on the local API server. Those routes work for
clients that speak those protocols, but MCP clients expect tool discovery and
tool calls over the MCP transport. Phase 4 adds an MCP endpoint on the **same
API server port and sharing the same bearer/LAN/tunnel auth**, exposing the
installed models as two tools: `list_models` and `chat`.

## Goals

1. Start a Streamable HTTP MCP server when the API server starts, bound to an
   internal loopback ephemeral port, and expose it publicly at `${base}/mcp`
   through the existing API server listener.
2. Register two MCP tools:
   - `list_models` — returns the installed models as JSON.
   - `chat` — runs a prompt against the selected installed model (or the first
     installed model by default) and returns the reply text. Optional `system`
     and `model` inputs.
3. Reuse the existing server auth middleware unchanged: loopback works without
   a token, LAN and public tunnel require a valid API bearer token. No new
   token system or MCP-specific auth path.
4. Preserve MCP's streaming/SSE behaviour through the shelf API server proxy
   (including session headers, `GET`/`POST`/`DELETE`, and CORS preflight).
5. Surface the endpoint in the Server page: an MCP quick-start snippet, an
   endpoint row in API Endpoints, and English + Tamil copy.
6. Keep the model/tool logic testable without native llama.cpp by putting it
   behind an injectable `McpModelBackend`.

## Non-goals

- MCP resources, prompts, sampling, elicitation, or OAuth.
- Exposing chat tool-calling/multi-round agent loops through this MCP `chat`
  tool; it is a single model completion.
- Per-caller model selection settings beyond an explicit `model` tool input.
- A separate public port, TLS termination, or a standalone MCP-only server
  process.
- Changing the OpenAI/Ollama routes or their request/response shapes.

## Anti-goals

- Binding another port that LAN/firewall/tunnel setup would have to learn.
- Bypassing the API server's existing auth checks for `/mcp`.
- Blocking the API server event loop while proxying SSE responses or buffering
  streamed MCP bodies.
- Requiring native llama.cpp for unit tests of the MCP tool contract.
- Putting secrets (bearer tokens) into the UI's displayed snippets or persisted
  server state.

## Constraints

- `mcp_dart`'s high-level `StreamableMcpServer` owns its own `dart:io`
  `HttpServer` and request/response objects, while `ApiServer` is a
  `shelf` handler. Shelf `Request` cannot be turned back into a raw
  `HttpRequest`, so low-level transport reuse from the shelf handler is not
  practical without a custom transport bridge.
- Phase 3's anti-goal "`mcp_dart` imported only in `mcp_connection.dart`" is
  intentionally revised for Phase 4: `lib/mcp/mcp_model_server.dart` is the
  second and only other production import, because this phase is the MCP
  server.
- The OpenAI route's pattern is the reference for model resolution and
  generation: first installed model when no model is named; case-insensitive
  `findById` otherwise; `setActiveModel`, `GenerationSettingsStore.optionsFor`,
  then consume `LlmEngine.chat` tokens until done/error.
- The generated l10n Dart files are tracked; ARB changes must be followed by
  `flutter gen-l10n`.
- Existing server endpoint ordering matters to tests: the MCP row sits before
  `/v1/models`, keeping `/v1/models` as the last endpoint.

## Approaches considered

1. **Separate MCP port.** Start `StreamableMcpServer` directly on another LAN
   port (for example `11435`) and let it handle auth itself.
   - Simple inside `StreamableMcpServer`, but users would need to share a second
     port, tunnel configuration would need another origin, and auth/consent UI
     would diverge from the existing API server. Rejected.

2. **Low-level MCP transport bridged into shelf.** Use
   `StreamableHTTPServerTransport` with a custom adapter between shelf and raw
   `HttpRequest`.
   - One listener and full control, but a large, fragile protocol adapter around
     private HTTP stream/session details. Rejected.

3. **Same-port streaming reverse proxy (chosen).** Run the public-facing
   `StreamableMcpServer` on `127.0.0.1:0` (hidden loopback, no DNS-rebinding
   check because it is internal), and add a `/mcp` route to the shelf
   `ApiServer` that proxies each request to that internal port with
   `dart:io HttpClient`. Existing auth middleware stays in front; request and
   response streams are forwarded without buffering.
   - Keeps one public port, one auth path, and all existing LAN/tunnel wiring,
     while using `mcp_dart`'s supported high-level server API. The cost is a
     small proxy layer and careful hop-by-hop header handling.

## Decisions

### Server lifecycle and proxy

- `ApiServer({McpModelBackend? mcpBackend})` defaults to the production
  `ThinaiMcpModelBackend`; tests inject a fake backend.
- `ApiServer.start` starts the internal `ThinaiMcpServer` before binding the
  outer shelf server. If the outer bind fails, the internal server is stopped
  before rethrowing. `stop` closes the outer server and then stops the internal
  server; restarting with a new port works.
- `handler` routes `POST/GET/DELETE /mcp` to `_proxyMcp`.
- `_proxyMcp` returns `503` (`Thinai MCP server is not running.`) if the
  handler is exercised before `start`.
- Request headers are copied except hop-by-hop headers, `Host`,
  `Content-Length`, and `Accept-Encoding`; `Host` is rewritten to the internal
  loopback authority. Request bodies are streamed for methods with bodies.
- Response headers are copied except hop-by-hop headers and `Content-Length`.
  The response body is returned as a shelf stream, so SSE bytes pass through as
  they arrive. The per-request `HttpClient` closes on stream completion, error,
  or cancellation.
- CORS allows `GET, POST, DELETE, OPTIONS` and the headers MCP clients send:
  `Content-Type`, `Authorization`, `Accept`, `mcp-session-id`,
  `MCP-Protocol-Version`, `Last-Event-ID`.

### MCP server and tools

- `ThinaiMcpServer` wraps `mcp_dart`'s `StreamableMcpServer` on
  `127.0.0.1:0`, path `/mcp`, protocol stable. It advertises the `tools`
  capability and identifies itself as `Thinai` (`2.6.2`).
- Tool registration happens per session in the `serverFactory` before the
  server connects, following `mcp_dart`'s requirement.
- `chat` input schema:
  - `prompt` (string, required): prompt sent to the model.
  - `system` (string, optional): system instruction prepended when non-empty.
  - `model` (string, optional): installed model id/name; case-insensitive;
    defaults to the first installed model.
  - Empty/whitespace prompt returns a tool error (`isError: true`) without
    calling the backend. Backend errors (no models, model not found, native
    generation error) are returned as tool error results, not transport
    crashes.
- `list_models` takes an empty object and returns JSON:
  `{"models":[{"id":"…","name":"…"}]}`.
- `ThinaiMcpModelBackend` mirrors the OpenAI route: default first model or
  lowercased named lookup, `GenerationSettingsStore.optionsFor`, set the active
  engine model, feed optional system + user messages, consume `LlmEngine.chat`
  deltas, treat `isError` tokens as `McpModelException`, and stop at `done`.
  Its callbacks (`listModels`, `findModel`, `optionsFor`, `setActiveModel`,
  `runChat`) are injectable for tests.

### UI and localization

- The Server page Quick start tabs gain an **MCP** tab with a client config
  snippet (`mcp.json`) showing `${base}/mcp`; on LAN/tunnel it includes the
  masked bearer token on screen and the real token on copy.
- API Endpoints gains a `POST /mcp` row with an `initialize` cURL/request and
  example response, placed before `/v1/models`.
- New strings: `serverEndpointMcp` in English (`MCP server`) and Tamil
  (`MCP சேவகம்`), regenerated into tracked localization files.

## Tests

- `test/mcp_model_server_test.dart` — real `StreamableMcpServer` +
  `McpConnection` over loopback with a fake backend: server identity, tool
  discovery/schema, list models JSON, chat argument forwarding, validation
  error, backend error as tool error; backend model selection, message
  mapping, streaming assembly, named-model lookup, native error mapping.
- `test/api_server_mcp_test.dart` — real `ApiServer` on port `0` with fake
  backend: MCP connection through `/mcp`, tool list/call, LAN bearer auth
  rejection/acceptance, `/mcp` before start returns 503, CORS includes DELETE
  and MCP headers, stop/restart lifecycle.
- `test/l10n_server_test.dart` — Tamil server page includes the MCP title and
  `/mcp` path.
- `test/server_lan_auth_test.dart` — MCP quick-start tab shows masked token and
  copies the real token/endpoint.
- Existing server/auth tests remain green; full `flutter analyze` and
  `flutter test` verify the suite.

## Follow-ups

- Add an MCP initialization/quick-start example with `tools/call` as well as
  `initialize` if user feedback asks for it.
- Consider exposing the same tool bridge to clients that want streaming token
  callbacks via MCP progress/notifications (currently tool result is one text
  reply).
- Keep `McpConnection` client version in sync with the app version in a later
  cleanup.
