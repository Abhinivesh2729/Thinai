# MCP Server Registry Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Persist MCP servers with tokens in platform secure storage, connect enabled servers in the background at startup, and manage them (add / edit / enable / disable / delete) from a new Settings section with explicit consent.

**Architecture:** A `StateNotifier` registry controller (modeled on `WebSearchController`) owns `McpServerConfig` records persisted as JSON in SharedPreferences, tokens behind a `McpTokenStore` seam over `flutter_secure_storage`, and live `McpConnection`s for enabled servers. `appBootstrapProvider` gains a background step that connects enabled servers; a new Settings section opens a list page and an add/edit page.

**Tech Stack:** Flutter, Riverpod 2.5.1, shared_preferences, flutter_secure_storage, mcp_dart (wrapped in `lib/mcp/mcp_connection.dart`), gen-l10n (EN + TA).

**Spec:** `docs/superpowers/specs/2026-11-29-mcp-server-registry-design.md`

## Global Constraints

- `flutter_secure_storage` is the only new dependency. `mcp_dart` is imported only in `lib/mcp/mcp_connection.dart`; tokens never appear in SharedPreferences, logs, error messages, or UI state.
- Every new UI string goes in `lib/l10n/app_en.arb` **and** `app_ta.arb` (gen-l10n); reuse `commonCancel`, `commonSave`, `commonDelete` where they fit. Tamil wording is glossary-checked and consistent with existing settings terms (`settingsLocalServer` = "லோக்கல் சேவகம்").
- Coverage policy: 100% line coverage on every new `lib/` file. The CI script `tool/check_coverage.dart` enforces a 50% aggregate floor and reports per-file gaps — do not modify it; verify new files' `LH`/`LF` directly in `coverage/lcov.info`.
- `dart format` and `flutter analyze` clean on changed files before every commit.
- Tests talk to loopback only (`127.0.0.1`); never the public internet.
- Commit style: `type(scope): imperative subject`; branch `feature/mcp-server-registry`.

## Review Focus

Five failure modes the design implies but no task's default tests exercise; each is pinned by a test in the named task.

1. **Corrupt registry JSON in SharedPreferences** — the app must start with an empty server list, never crash. (Task 3)
2. **Secure-storage failure** (keystore/keychain reset, plugin error) — `hasToken` reads as false and connect proceeds tokenless or fails with a user-safe message; no crash. (Tasks 1 and 3)
3. **Server exposing zero tools** — status reads "Connected · 0 tools", not failed or blank. (State: Task 4; rendering: Task 8)
4. **Disable while connecting** — the final state is idle and the connection is closed, not connected after the user turned it off. (Task 4)
5. **Long or Tamil names/endpoints** — rows ellipsize without overflow exceptions. (Task 8)

---

### Task 0: Baseline and branch

**Files:** none (git only)

- [ ] **Step 1: Create the feature branch**

```bash
git checkout -b feature/mcp-server-registry
```

- [ ] **Step 2: Verify the baseline is green**

Run: `flutter test --exclude-tags native`
Expected: all tests pass (Phase 1 left 757+ passing).

- [ ] **Step 3: Commit the design and plan documents**

```bash
git add docs/superpowers/specs/2026-11-29-mcp-server-registry-design.md docs/superpowers/plans/2026-11-29-mcp-server-registry.md
git commit -m "docs(mcp): add phase 2 design and plan"
```

---

### Task 1: Secure token store seam

**Files:**
- Modify: `pubspec.yaml`
- Create: `lib/mcp/mcp_token_store.dart`
- Test: `test/mcp_token_store_test.dart`

**Interfaces:**
- Produces:

```dart
abstract class McpTokenStore {
  Future<String?> read(String serverId);
  Future<void> write(String serverId, String token);
  Future<void> delete(String serverId);
  Future<bool> hasToken(String serverId);
}

class FlutterSecureTokenStore implements McpTokenStore {
  FlutterSecureTokenStore([FlutterSecureStorage? storage]);
  static String keyFor(String serverId); // 'mcp_token_<serverId>'
}
```

- [ ] **Step 1: Add the dependency**

Run: `flutter pub add flutter_secure_storage`
Expected: resolves and writes the version into `pubspec.yaml`. Keep only this new dependency.

- [ ] **Step 2: Write the failing test**

In `test/mcp_token_store_test.dart`, define a `_FakeStorage extends FlutterSecureStorage` backed by a `Map<String, String>` that overrides `read`, `write`, `delete`, and `containsKey` (match the exact parameter lists of the resolved plugin's methods). Tests:

```dart
test('write stores the value under the prefixed key', () async {
  await store.write('abc', 'secret');
  expect(storage.values[FlutterSecureTokenStore.keyFor('abc')], 'secret');
});

test('read returns the stored token and null when absent', () async {
  await store.write('abc', 'secret');
  expect(await store.read('abc'), 'secret');
  expect(await store.read('missing'), isNull);
});

test('delete removes the token and hasToken follows', () async {
  await store.write('abc', 'secret');
  await store.delete('abc');
  expect(await store.hasToken('abc'), isFalse);
  expect(await store.read('abc'), isNull);
});

test('storage failures propagate from read and write', () async {
  // Fake throws PlatformException on the configured operation.
  expect(store.read('abc'), throwsA(isA<PlatformException>()));
});

test('the default constructor builds a store', () {
  expect(FlutterSecureTokenStore(), isA<McpTokenStore>());
});
```

- [ ] **Step 3: Run the test to verify it fails**

Run: `flutter test test/mcp_token_store_test.dart`
Expected: FAIL — `McpTokenStore` / `FlutterSecureTokenStore` undefined.

- [ ] **Step 4: Implement the seam**

`lib/mcp/mcp_token_store.dart`: the abstract class above plus `FlutterSecureTokenStore` delegating to `_storage` (default `const FlutterSecureStorage()`), reading/writing/deleting `FlutterSecureTokenStore.keyFor(id)`; `hasToken` uses `containsKey`. This file is the only one importing `flutter_secure_storage`.

- [ ] **Step 5: Run the test to verify it passes**

Run: `flutter test test/mcp_token_store_test.dart`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add pubspec.yaml pubspec.lock lib/mcp/mcp_token_store.dart test/mcp_token_store_test.dart
git commit -m "feat(mcp): add token store seam over secure storage"
```

---

### Task 2: Server config model and JSON codec

**Files:**
- Create: `lib/mcp/mcp_server_config.dart`
- Test: `test/mcp_server_config_test.dart`

**Interfaces:**
- Produces:

```dart
class McpServerConfig {
  final String id;
  final String name;
  final Uri endpoint;
  final bool enabled;   // default false
  final bool consented; // default false
  const McpServerConfig({
    required this.id, required this.name, required this.endpoint,
    this.enabled = false, this.consented = false,
  });
  McpServerConfig copyWith({String? name, Uri? endpoint, bool? enabled, bool? consented});
  Map<String, Object?> toJson();          // id, name, endpoint (string), enabled, consented
  factory McpServerConfig.fromJson(Map<String, Object?> json);
}
```

- [ ] **Step 1: Write the failing test**

Tests in `test/mcp_server_config_test.dart`:

```dart
test('JSON round-trips every field', () {
  final config = McpServerConfig(id: 'a', name: 'Tools', endpoint: Uri.parse('https://example.com/mcp'), enabled: true, consented: true);
  expect(McpServerConfig.fromJson(config.toJson()).toJson(), config.toJson());
});

test('missing flags default to false', () {
  final parsed = McpServerConfig.fromJson({'id': 'a', 'name': 'n', 'endpoint': 'http://127.0.0.1:9/mcp'});
  expect(parsed.enabled, isFalse);
  expect(parsed.consented, isFalse);
});

test('a non-http(s) endpoint is rejected', () {
  expect(() => McpServerConfig.fromJson({'id': 'a', 'name': 'n', 'endpoint': 'ftp://x'}), throwsFormatException);
});

test('missing required fields are rejected', () {
  expect(() => McpServerConfig.fromJson({'name': 'n', 'endpoint': 'https://x/mcp'}), throwsFormatException);
});

test('copyWith replaces only the given fields', () {
  final config = McpServerConfig(id: 'a', name: 'n', endpoint: Uri.parse('https://x/mcp'));
  expect(config.copyWith(name: 'other').endpoint, config.endpoint);
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `flutter test test/mcp_server_config_test.dart`
Expected: FAIL — file does not exist.

- [ ] **Step 3: Implement the model**

`fromJson` throws `FormatException` when `id`/`name`/`endpoint` are missing, not strings, or the endpoint does not parse to an absolute http/https URI with a host. Unknown keys are ignored.

- [ ] **Step 4: Run the test to verify it passes**

Run: `flutter test test/mcp_server_config_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/mcp/mcp_server_config.dart test/mcp_server_config_test.dart
git commit -m "feat(mcp): add MCP server config model"
```

---

### Task 3: Registry state and persistence/CRUD

**Files:**
- Create: `lib/mcp/mcp_server_registry.dart`
- Test: `test/mcp_server_registry_test.dart`

**Interfaces:**
- Consumes: `McpTokenStore` (Task 1), `McpServerConfig` (Task 2), `McpConnection` / `McpConnectionConfig` / `McpException` (Phase 1).
- Produces (Task 4 extends the same class):

```dart
typedef McpConnectionFactory = McpConnection Function(McpConnectionConfig config);

enum McpServerConnectionState { idle, connecting, connected, failed }

class McpServerRuntime {
  final McpServerConnectionState state;
  final List<McpTool> tools;
  final String? error;
  const McpServerRuntime({this.state = McpServerConnectionState.idle, this.tools = const [], this.error});
  const McpServerRuntime.idle() : this();
  McpServerRuntime copyWith({McpServerConnectionState? state, List<McpTool>? tools, String? error});
}

class McpServerEntry {
  final McpServerConfig config;
  final McpServerRuntime runtime;
  final bool hasToken;
  const McpServerEntry({required this.config, this.runtime = const McpServerRuntime.idle(), this.hasToken = false});
  McpServerEntry copyWith({McpServerConfig? config, McpServerRuntime? runtime, bool? hasToken});
}

class McpRegistryState {
  final bool loaded;
  final List<McpServerEntry> servers;
  const McpRegistryState({this.loaded = false, this.servers = const []});
  McpRegistryState copyWith({bool? loaded, List<McpServerEntry>? servers});
}

class McpServerRegistryController extends StateNotifier<McpRegistryState> {
  static const prefsKey = 'mcp_servers_v1';
  McpServerRegistryController({required McpTokenStore tokenStore, McpConnectionFactory? connectionFactory});
  Future<void> get ready;
  Future<void> load();
  Future<void> save(McpServerConfig config, {String? accessToken, bool clearToken = false});
  Future<void> delete(String id);
}
```

- [ ] **Step 1: Write the failing tests**

`test/mcp_server_registry_test.dart` uses `SharedPreferences.setMockInitialValues({})` in `setUp` and an in-memory `McpTokenStore` fake. Tests:

```dart
test('loads an empty registry', () async {
  final controller = McpServerRegistryController(tokenStore: tokens);
  await controller.ready;
  expect(controller.state.loaded, isTrue);
  expect(controller.state.servers, isEmpty);
});

test('corrupt JSON loads as an empty registry instead of crashing', () async {
  SharedPreferences.setMockInitialValues({McpServerRegistryController.prefsKey: '{not json'});
  final controller = McpServerRegistryController(tokenStore: tokens);
  await controller.ready; // must not throw
  expect(controller.state.loaded, isTrue);
  expect(controller.state.servers, isEmpty);
});

test('save persists configs without secrets and marks hasToken', () async {
  await controller.save(config, accessToken: 'secret');
  final prefs = await SharedPreferences.getInstance();
  expect(prefs.getString(McpServerRegistryController.prefsKey), isNot(contains('secret')));
  expect(controller.state.servers.single.hasToken, isTrue);
  expect(await tokens.read(config.id), 'secret');
});

test('editing the endpoint of an enabled server disables and un-consents it', () async {
  await controller.save(config.copyWith(enabled: true, consented: true));
  await controller.save(config.copyWith(endpoint: Uri.parse('https://new.example/mcp'), enabled: true, consented: true));
  final saved = controller.state.servers.single.config;
  expect(saved.endpoint.host, 'new.example');
  expect(saved.enabled, isFalse);
  expect(saved.consented, isFalse);
});

test('a blank token keeps the stored one; clearToken removes it', () async {
  await controller.save(config, accessToken: 'secret');
  await controller.save(config);
  expect(await tokens.read(config.id), 'secret');
  await controller.save(config, clearToken: true);
  expect(await tokens.read(config.id), isNull);
});

test('delete removes the config and its token', () async {
  await controller.save(config, accessToken: 'secret');
  await controller.delete(config.id);
  expect(controller.state.servers, isEmpty);
  expect(await tokens.read(config.id), isNull);
});

test('a failing token store reads as hasToken false without throwing', () async {
  // Seeds a config in prefs first; load must not throw on hasToken (Review Focus 2).
  final controller = McpServerRegistryController(tokenStore: _FailingTokenStore());
  await controller.ready;
  expect(controller.state.servers.single.hasToken, isFalse);
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/mcp_server_registry_test.dart`
Expected: FAIL — registry types undefined.

- [ ] **Step 3: Implement load / save / delete**

Details that are easy to get wrong:
- Constructor starts `load()` immediately (WebSearchController pattern) and `ready` completes when it finishes; `load()` is idempotent. `save()`, `delete()`, and every later mutator `await ready` first, so a write raced with the startup load cannot clobber it.
- `load()` decodes `prefs.getString(prefsKey)`; any decode/format error means empty list. `hasToken` is fetched per server and wrapped in try/catch → false (Review Focus 2).
- `save()` upserts by `id`. Determine `previous` first: if `previous != null && previous.endpoint != config.endpoint` → force `enabled: false, consented: false` before persisting. Persist `jsonEncode(servers.map((e) => e.config.toJson()).toList())`.
- Token updates: `clearToken` → `delete`; `accessToken != null && accessToken.isNotEmpty` → `write`; otherwise untouched.
- `delete()` removes the entry, deletes the token, persists.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/mcp_server_registry_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/mcp/mcp_server_registry.dart test/mcp_server_registry_test.dart
git commit -m "feat(mcp): add server registry persistence"
```

---

### Task 4: Registry connection lifecycle

**Files:**
- Modify: `lib/mcp/mcp_server_registry.dart`
- Test: `test/mcp_server_registry_connection_test.dart` (new file)

**Interfaces:**
- Consumes: everything from Task 3.
- Produces:

```dart
enum McpEnableOutcome { connected, failed, needsConsent, notFound }

// Added to McpServerRegistryController:
Future<McpEnableOutcome> setEnabled(String id, {bool consented = false});
Future<void> retry(String id);
Future<List<McpTool>> testConnection(Uri endpoint, {String? accessToken, String? existingId});
Future<McpToolResult> callTool(String id, String toolName, {Map<String, Object?>? arguments});
Future<void> connectEnabled();
// dispose(): disconnects every live connection.
```

- [ ] **Step 1: Write the failing tests**

Use a `FakeConnection extends McpConnection` (overrides `connect`, `listTools`, `callTool`, `disconnect`; records calls, optionally throws `McpConnectionException('nope')` or waits on a `Completer`). Tests:

```dart
test('enabling without consent reports needsConsent and changes nothing', () async {
  await controller.save(config);
  expect(await controller.setEnabled(config.id), McpEnableOutcome.needsConsent);
  expect(controller.state.servers.single.config.enabled, isFalse);
  expect(factory.created, isEmpty);
});

test('consented enable connects, lists tools, and exposes them in state', () async {
  await controller.save(config);
  factory.next = FakeConnection(config: probe, tools: [tool('echo')]);
  expect(await controller.setEnabled(config.id, consented: true), McpEnableOutcome.connected);
  final entry = controller.state.servers.single;
  expect(entry.config.enabled, isTrue);
  expect(entry.runtime.state, McpServerConnectionState.connected);
  expect(entry.runtime.tools.map((t) => t.name), ['echo']);
});

test('a server with zero tools is connected with an empty tool list', () async {
  // Review Focus 3
  factory.next = FakeConnection(config: probe, tools: const []);
  await controller.setEnabled(config.id, consented: true);
  final runtime = controller.state.servers.single.runtime;
  expect(runtime.state, McpServerConnectionState.connected);
  expect(runtime.tools, isEmpty);
});

test('a failed connect surfaces the exception message and a failed outcome', () async {
  factory.next = FakeConnection(config: probe, connectError: const McpConnectionException('Could not reach the MCP server.'));
  expect(await controller.setEnabled(config.id, consented: true), McpEnableOutcome.failed);
  expect(controller.state.servers.single.runtime.error, 'Could not reach the MCP server.');
});

test('disabling disconnects and returns to idle', () async {
  // Enable with a fake, then setEnabled(id) again; expect disconnected and idle, enabled false.
});

test('disabling while connecting leaves the server idle and closes the late connection', () async {
  // Review Focus 4: fake.connect waits on a Completer; disable; complete; assert idle + disconnected.
});

test('retry reconnects an enabled server', () async { ... });

test('connectEnabled connects only enabled servers and never throws', () async {
  // Two configs: enabled + disabled. Fake factory returns fakes; function completes.
});

test('testConnection lists tools and persists nothing', () async {
  // expect(controller.state.servers, isEmpty); expect(fake.disconnected, isTrue);
});

test('testConnection with existingId uses the stored token', () async {
  // fake sees config.accessToken == 'secret' when accessToken is not passed.
});

test('callTool delegates to the live connection and throws when not connected', () async {
  expect(controller.callTool('missing', 'x'), throwsA(isA<McpConnectionException>()));
});

test('dispose disconnects every live connection', () async { ... });
```

Plus one real-transport test: `test('an unreachable server fails with the user-safe message', () async { ... Uri.parse('http://127.0.0.1:1/mcp') ... })` using the real factory (no fake) — expects `failed` and the Phase 1 message, not an exception.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/mcp_server_registry_connection_test.dart`
Expected: FAIL — methods undefined.

- [ ] **Step 3: Implement the lifecycle**

Details that are easy to get wrong:
- `setEnabled`: `await ready`; not found → `notFound`. Enabling with `!consented && !config.consented` → `needsConsent`. Enabling with consent persists `enabled: true, consented: true`, then `_connect`. Disabling persists `enabled: false`, bumps the id's generation counter, disconnects the live connection, sets runtime idle.
- `_connect(id)`: set runtime `connecting`; read the token; build `McpConnectionConfig(endpoint:, accessToken:)`; call `connectionFactory`; `await connect()`; `await listTools()`; if the generation changed meanwhile → `disconnect()` and stay idle (Review Focus 4); else store the connection in `_connections[id]` and set `connected(tools)`.
- Map `McpException` → `failed(exception.message)`; any other error → `failed('Could not reach the MCP server.')`.
- `retry(id)`: only when enabled; disconnect any live connection, bump generation, `_connect`.
- `connectEnabled()`: `await ready`; for each enabled entry not in `_connections`, `_connect` inside try/catch that swallows.
- `testConnection(endpoint, {accessToken, existingId})`: resolve token (`accessToken` if non-empty, else the stored token of `existingId`); connect with a fresh factory-built connection; `listTools`; `disconnect` in `finally`; return tools; rethrow `McpException`.
- `callTool`: no live connection → `throw const McpConnectionException('Not connected to an MCP server.')`; else delegate.
- `dispose()`: `for (final c in _connections.values) unawaited(c.disconnect());` then `super.dispose()`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/mcp_server_registry_connection_test.dart test/mcp_server_registry_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/mcp/mcp_server_registry.dart test/mcp_server_registry_connection_test.dart
git commit -m "feat(mcp): connect enabled servers and expose live tools"
```

---

### Task 5: Providers and startup hook

**Files:**
- Modify: `lib/state/providers.dart` (startup section, ~line 1349–1434)
- Test: `test/mcp_startup_test.dart`

**Interfaces:**
- Consumes: `McpTokenStore`, `McpServerRegistryController` (Tasks 1–4).
- Produces:

```dart
final mcpTokenStoreProvider = Provider<McpTokenStore>((ref) => FlutterSecureTokenStore());
final mcpConnectionFactoryProvider = Provider<McpConnectionFactory>((ref) => (config) => McpConnection(config: config));
final mcpServerRegistryProvider = StateNotifierProvider<McpServerRegistryController, McpRegistryState>(
  (ref) => McpServerRegistryController(
    tokenStore: ref.watch(mcpTokenStoreProvider),
    connectionFactory: ref.watch(mcpConnectionFactoryProvider),
  ),
);

/// Connects every enabled MCP server in the background at launch. Never throws.
Future<void> connectMcpServersOnStartup(Ref ref) async;
```

- [ ] **Step 1: Write the failing test**

`test/mcp_startup_test.dart` seeds `SharedPreferences.setMockInitialValues({prefsKey: '[<enabled config JSON>]'})`, builds a `ProviderContainer` overriding the token store (in-memory) and factory (fake). Because `connectMcpServersOnStartup` takes a `Ref`, drive it through a one-line probe provider:

```dart
final probe = Provider<Future<void>>((ref) => connectMcpServersOnStartup(ref));

test('startup connects enabled servers', () async {
  await container.read(probe);
  final state = container.read(mcpServerRegistryProvider);
  expect(state.servers.single.runtime.state, McpServerConnectionState.connected);
});

test('startup swallows connection failures', () async {
  // factory throws; expect(container.read(probe), completes);
});
```

- [ ] **Step 2: Run the test to verify it fails**

Run: `flutter test test/mcp_startup_test.dart`
Expected: FAIL — providers undefined.

- [ ] **Step 3: Wire the providers and the bootstrap step**

Add the three providers before the startup section. In `appBootstrapProvider`, after the server resume step (`unawaited(_resumeServerIfConfigured(ref, prefs));`), add:

```dart
  // 4. MCP servers: connect enabled ones in the background.
  unawaited(connectMcpServersOnStartup(ref));
```

and implement `connectMcpServersOnStartup` as a try/catch around `ref.read(mcpServerRegistryProvider.notifier).connectEnabled()` with an empty catch and a comment explaining startup must never crash.

- [ ] **Step 4: Run the test to verify it passes**

Run: `flutter test test/mcp_startup_test.dart`
Expected: PASS. Also run: `flutter test test/widget_test.dart` — still passes (it overrides `appBootstrapProvider`).

- [ ] **Step 5: Commit**

```bash
git add lib/state/providers.dart test/mcp_startup_test.dart
git commit -m "feat(mcp): connect enabled servers on startup"
```

---

### Task 6: English and Tamil strings

**Files:**
- Modify: `lib/l10n/app_en.arb`, `lib/l10n/app_ta.arb`
- Generated (do not hand-edit): `lib/l10n/app_localizations*.dart`

Add these keys, with placeholder metadata (`count`: `num`; `name`, `endpoint`: `String`):

| Key | English | Tamil |
|---|---|---|
| `settingsMcpServers` | MCP servers | MCP சேவகங்கள் |
| `mcpServersEmpty` | No MCP servers yet. Add one to give the model tools. | இன்னும் MCP சேவகங்கள் இல்லை. மாடலுக்குக் கருவிகள் வழங்க ஒன்றைச் சேர்க்கவும். |
| `mcpAddServer` | Add server | சேவகம் சேர் |
| `mcpEditServer` | Edit server | சேவகத்தைத் திருத்து |
| `mcpServerName` | Name | பெயர் |
| `mcpServerEndpoint` | Endpoint URL | முகவரி URL |
| `mcpEndpointInvalid` | Enter a full http:// or https:// address. | முழு http:// அல்லது https:// முகவரியை உள்ளிடவும். |
| `mcpServerToken` | Access token (optional) | அணுகல் டோக்கன் (விருப்பம்) |
| `mcpTokenSaved` | A token is saved. Leave empty to keep it. | டோக்கன் சேமிக்கப்பட்டுள்ளது. தக்கவைக்க காலியாக விடவும். |
| `mcpTokenRemove` | Remove saved token | சேமித்த டோக்கனை நீக்கு |
| `mcpTestConnection` | Test connection | இணைப்பைச் சோதி |
| `mcpStatusIdle` | Not connected | இணைக்கப்படவில்லை |
| `mcpStatusConnecting` | Connecting… | இணைக்கிறது… |
| `mcpConnectedTools` | Connected · {count, plural, =1{1 tool} other{{count} tools}} | இணைக்கப்பட்டது · {count, plural, =1{1 கருவி} other{{count} கருவிகள்}} |
| `mcpRetry` | Retry | மீண்டும் முயற்சி |
| `mcpConsentTitle` | Connect to {name}? | {name} சேவகத்துடன் இணைக்கவா? |
| `mcpConsentBody` | Thinai will connect to {endpoint} now and whenever the app starts, so its tools can be used. You can turn this off any time. | Thinai இப்போதும், ஒவ்வொரு முறை செயலி தொடங்கும்போதும் {endpoint} சேவகத்துடன் இணைந்து அதன் கருவிகளைப் பயன்படுத்தும். எப்போது வேண்டுமானாலும் இதை நிறுத்தலாம். |
| `mcpConsentConnect` | Connect | இணை |
| `mcpDeleteServer` | Delete server | சேவகத்தை நீக்கு |
| `mcpDeleteConfirm` | Delete {name}? Its saved token is removed too. | {name} சேவகத்தை நீக்கவா? சேமித்த டோக்கனும் நீக்கப்படும். |

- [ ] **Step 1: Add the keys to both ARB files** with `@key` blocks for the placeholder-bearing strings. Check every term against `docs/TAMIL_GLOSSARY.md` and existing keys (`settingsLocalServer`, `settingsAppearance`); adjust wording for grammar, keeping the meaning.
- [ ] **Step 2: Regenerate** — Run: `flutter gen-l10n` (or `flutter pub get` with `generate: true`), Expected: `app_localizations*.dart` gain the getters; no analyzer errors.
- [ ] **Step 3: Run the localization tests**

Run: `flutter test test/l10n_settings_test.dart test/tamil_glossary_test.dart`
Expected: PASS (EN/TA parity is enforced by generation).

- [ ] **Step 4: Commit**

```bash
git add lib/l10n
git commit -m "feat(mcp): add English and Tamil strings for MCP servers"
```

---

### Task 7: Add/edit server form and consent dialog

**Files:**
- Create: `lib/ui/widgets/mcp_consent_dialog.dart`, `lib/ui/pages/mcp_server_edit_page.dart`
- Test: `test/mcp_server_edit_page_test.dart`

**Interfaces:**
- Consumes: registry controller (`save`, `testConnection`, `delete`, `setEnabled`), l10n keys, `McpServerConfig`, `McpServerEntry`.
- Produces (Task 8 consumes both):

```dart
// lib/ui/widgets/mcp_consent_dialog.dart
Future<bool> showMcpConsentDialog(BuildContext context, {required String name, required Uri endpoint});

// lib/ui/pages/mcp_server_edit_page.dart
class McpServerEditPage extends ConsumerStatefulWidget {
  const McpServerEditPage({super.key, this.existing});
  final McpServerEntry? existing; // null = add
}
```

- [ ] **Step 1: Write the failing widget tests**

`test/mcp_server_edit_page_test.dart` pumps the page in a `ProviderScope` with `SharedPreferences.setMockInitialValues`, an in-memory token store override, and a fake connection factory:

```dart
testWidgets('rejects an empty name and a non-http endpoint', ...); // mcpEndpointInvalid shown
testWidgets('saving a new server stores it, then asks for consent', ...); // save called; dialog appears
testWidgets('confirming consent enables and connects', ...); // setEnabled(consented: true)
testWidgets('editing the endpoint of an enabled server asks for consent again', ...);
testWidgets('editing a disabled server\'s endpoint does not ask for consent', ...);
testWidgets('editing only the name leaves the stored token untouched', ...); // save(accessToken: null, clearToken: false)
testWidgets('Remove saved token makes save clear it', ...); // save(clearToken: true)
testWidgets('Test connection shows the tool count on success', ...); // testConnection(endpoint, existingId: ...) → 'Connected · 2 tools'
testWidgets('Test connection shows the user-safe message on failure', ...);
testWidgets('delete asks for confirmation and removes the server', ...);
testWidgets('consent dialog returns false on cancel and true on connect', ...);
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/mcp_server_edit_page_test.dart`
Expected: FAIL — pages undefined.

- [ ] **Step 3: Implement the form and dialog**

Details that are easy to get wrong:
- `showMcpConsentDialog`: `AlertDialog(title: mcpConsentTitle(name), content: mcpConsentBody(endpoint.toString()), actions: [commonCancel → false, mcpConsentConnect → true])`; returns whether Connect was tapped.
- Endpoint validation: `Uri.tryParse(text)` with scheme `http`/`https` and a non-empty host, else show `mcpEndpointInvalid` and do not parse further.
- Token field: `obscureText`, never pre-filled. When `existing?.hasToken == true`, show `mcpTokenSaved` under the field and a `TextButton(mcpTokenRemove)` that sets `_removeToken = true` (helper switches to a "will be removed" state or hides).
- Save flow: build the config (`id`: existing id or `const Uuid().v4()`), `await controller.save(config, accessToken: trimmed.isEmpty ? null : trimmed, clearToken: _removeToken)`. Then ask consent only when `existing == null || (existing!.config.endpoint != endpoint && existing!.config.enabled)` — `final ok = await showMcpConsentDialog(...); if (ok) await controller.setEnabled(config.id, consented: true);`. Finally `if (mounted) Navigator.pop(context)`.
- Test connection: `await controller.testConnection(parsedEndpoint, accessToken: trimmed.isEmpty ? null : trimmed, existingId: existing?.config.id)`; show `mcpConnectedTools(tools.length)` on success or `e.message` on `McpException`; disable the button while running.
- Delete (existing only): confirm dialog with `mcpDeleteConfirm(name)`, `commonCancel` / `commonDelete`; then `await controller.delete(id)` and pop.
- Save/Delete buttons use `commonSave` / `commonDelete`; the AppBar title is `mcpAddServer` or `mcpEditServer`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/mcp_server_edit_page_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/ui/widgets/mcp_consent_dialog.dart lib/ui/pages/mcp_server_edit_page.dart test/mcp_server_edit_page_test.dart
git commit -m "feat(mcp): add add/edit server flow"
```

---

### Task 8: MCP servers list page and Settings tile

**Files:**
- Create: `lib/ui/pages/mcp_servers_page.dart`
- Modify: `lib/ui/pages/settings_page.dart` (hub list)
- Test: `test/mcp_servers_page_test.dart`, `test/settings_page_test.dart`, `test/l10n_settings_test.dart`

**Interfaces:**
- Consumes: `mcpServerRegistryProvider`, `McpServerEditPage`, `showMcpConsentDialog` (Tasks 4–7), l10n keys (Task 6).
- Produces:

```dart
class McpServersPage extends ConsumerWidget { const McpServersPage({super.key}); }
```

- [ ] **Step 1: Write the failing widget tests**

`test/mcp_servers_page_test.dart` pumps the page inside `ProviderScope` with `SharedPreferences.setMockInitialValues`, an in-memory token store override, and a fake connection factory. Tests:

```dart
testWidgets('shows the empty state and Add action', ...);
testWidgets('renders idle, connecting, connected, and failed rows', ...); // connected: 'Connected · 2 tools'
testWidgets('zero tools renders Connected · 0 tools without error', ...); // Review Focus 3 rendering
testWidgets('toggling on an unconsented server opens the consent dialog; cancel leaves it off', ...);
testWidgets('confirming consent enables and connects', ...);
testWidgets('a failed row shows a retry button that calls retry', ...);
testWidgets('long Tamil names ellipsize without overflow', () { // Review Focus 5
  // 80-char Tamil name; expect(tester.takeException(), isNull);
});
```

`test/settings_page_test.dart`: add "MCP servers tile opens McpServersPage" (tap `settingsMcpServers`, expect the page's AppBar).
`test/l10n_settings_test.dart`: in the Tamil hub test, expect `find.text('MCP சேவகங்கள்')`.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `flutter test test/mcp_servers_page_test.dart`
Expected: FAIL — page undefined.

- [ ] **Step 3: Implement the page and tile**

Details that are easy to get wrong:
- Hub tile: `_SectionNavTile(icon: Icons.hub_rounded, title: context.l10n.settingsMcpServers, onTap: Navigator.push(MaterialPageRoute(builder: (_) => const McpServersPage())))`, inserted directly after the Local Server tile (search `settingsLocalServer`).
- Page body: `!state.loaded` → `CircularProgressIndicator`; empty → centered `mcpServersEmpty` + `FilledButton.icon(mcpAddServer)`; otherwise `ListView.separated` of rows.
- Row: `ListTile(title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis), subtitle: status, onTap: open edit page, trailing: Row(mainAxisSize: MainAxisSize.min, children: [if failed IconButton(Icons.refresh_rounded, tooltip: mcpRetry, onPressed: retry), Switch(value: enabled, onChanged: toggle)]))`.
- Status text: idle → `mcpStatusIdle`; connecting → `mcpStatusConnecting`; connected → `mcpConnectedTools(tools.length)`; failed → `runtime.error!` verbatim.
- Toggle on: `final outcome = await controller.setEnabled(id);` if `needsConsent` → `showMcpConsentDialog`; confirmed → `setEnabled(id, consented: true)`. Toggle off → `setEnabled(id)`.
- AppBar action `IconButton(Icons.add_rounded)` pushes `McpServerEditPage()`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `flutter test test/mcp_servers_page_test.dart test/settings_page_test.dart test/l10n_settings_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/ui/pages/mcp_servers_page.dart lib/ui/pages/settings_page.dart test/mcp_servers_page_test.dart test/settings_page_test.dart test/l10n_settings_test.dart
git commit -m "feat(mcp): add MCP servers settings page"
```

---

### Task 9: Full verification

**Files:** none (verification only)

- [ ] **Step 1: Format and analyze**

```bash
dart format lib/mcp lib/ui/pages/mcp_servers_page.dart lib/ui/pages/mcp_server_edit_page.dart lib/ui/widgets/mcp_consent_dialog.dart lib/state/providers.dart lib/l10n test
flutter analyze
```
Expected: no changes from format (or commit them), no analyzer issues.

- [ ] **Step 2: Run the full suite with coverage**

```bash
flutter test --exclude-tags native --coverage
```
Expected: all tests pass.

- [ ] **Step 3: Verify the aggregate gate and the new files at 100%**

```bash
dart tool/check_coverage.dart
awk '/^SF:/{f=$0} /^LH:/{hit=$0} /^LF:/{found=$0} /^end_of_record/{if (f ~ /mcp_token_store|mcp_server_config|mcp_server_registry|mcp_servers_page|mcp_server_edit_page|mcp_consent_dialog/) print f, hit, found}' coverage/lcov.info
```
Expected: `PASS`, and for every printed file `LH` equals `LF` (support files may differ; the six new files must match).

- [ ] **Step 4: Commit any format fixes**

```bash
git add -A && git commit -m "chore(mcp): format and verify phase 2"
```
(Only if Step 1 produced changes; otherwise skip.)
