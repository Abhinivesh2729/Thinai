import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_llm/mcp/mcp_connection.dart';
import 'package:local_llm/mcp/mcp_exceptions.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';
import 'package:local_llm/mcp/mcp_token_store.dart';
import 'package:local_llm/mcp/mcp_tool_grants.dart';
import 'package:local_llm/mcp/mcp_types.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Builds a connection for [config]; tests substitute fakes.
typedef McpConnectionFactory =
    McpConnection Function(McpConnectionConfig config);

/// What [McpServerRegistryController.setEnabled] did.
enum McpEnableOutcome { connected, failed, needsConsent, notFound, disabled }

/// Connection state of one configured server.
enum McpServerConnectionState { idle, connecting, connected, failed }

/// Live, non-persisted state of one server.
class McpServerRuntime {
  const McpServerRuntime({
    this.state = McpServerConnectionState.idle,
    this.tools = const [],
    this.error,
  });

  const McpServerRuntime.idle() : this();

  final McpServerConnectionState state;
  final List<McpTool> tools;
  final String? error;
}

/// Persisted config plus its live runtime state.
class McpServerEntry {
  const McpServerEntry({
    required this.config,
    this.runtime = const McpServerRuntime.idle(),
    this.hasToken = false,
  });

  final McpServerConfig config;
  final McpServerRuntime runtime;
  final bool hasToken;

  McpServerEntry copyWith({
    McpServerConfig? config,
    McpServerRuntime? runtime,
    bool? hasToken,
  }) {
    return McpServerEntry(
      config: config ?? this.config,
      runtime: runtime ?? this.runtime,
      hasToken: hasToken ?? this.hasToken,
    );
  }
}

/// Registry state exposed to the UI.
class McpRegistryState {
  const McpRegistryState({this.loaded = false, this.servers = const []});

  final bool loaded;
  final List<McpServerEntry> servers;

  McpRegistryState copyWith({bool? loaded, List<McpServerEntry>? servers}) {
    return McpRegistryState(
      loaded: loaded ?? this.loaded,
      servers: servers ?? this.servers,
    );
  }
}

/// Owns configured MCP servers, their tokens' presence, and their live
/// connections.
class McpServerRegistryController extends StateNotifier<McpRegistryState> {
  McpServerRegistryController({
    required McpTokenStore tokenStore,
    McpConnectionFactory? connectionFactory,
    McpToolGrantsController? grants,
  }) : _tokenStore = tokenStore,
       _connectionFactory =
           connectionFactory ?? ((config) => McpConnection(config: config)),
       _grants = grants,
       super(const McpRegistryState()) {
    _ready = load();
  }

  /// SharedPreferences key holding the JSON array of configs.
  static const prefsKey = 'mcp_servers_v1';

  final McpTokenStore _tokenStore;
  final McpConnectionFactory _connectionFactory;
  final McpToolGrantsController? _grants;
  final Map<String, McpConnection> _connections = {};
  final Map<String, int> _generations = {};
  late final Future<void> _ready;

  /// Completes when the initial [load] finishes.
  Future<void> get ready => _ready;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    var configs = <McpServerConfig>[];
    var trustedList = false;
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          trustedList = true;
          for (final item in decoded) {
            if (item is! Map<String, Object?>) continue;
            try {
              configs.add(McpServerConfig.fromJson(item));
            } on FormatException {
              continue;
            }
          }
        }
      } on FormatException {
        configs = [];
      }
    }

    if (trustedList) {
      try {
        final known = {for (final config in configs) config.id};
        for (final id in await _tokenStore.serverIds()) {
          if (!known.contains(id)) await _tokenStore.delete(id);
        }
      } catch (_) {
        // Best effort: a locked or reset keystore leaves orphans behind but
        // must never stop the registry from loading.
      }
    }

    final servers = <McpServerEntry>[];
    for (final config in configs) {
      servers.add(
        McpServerEntry(config: config, hasToken: await _hasToken(config.id)),
      );
    }
    state = McpRegistryState(loaded: true, servers: servers);
  }

  /// Upserts [config]. An endpoint change resets enabled/consented because the
  /// old consent does not cover a new host.
  Future<void> save(
    McpServerConfig config, {
    String? accessToken,
    bool clearToken = false,
  }) async {
    await ready;
    final servers = [...state.servers];
    final index = servers.indexWhere((e) => e.config.id == config.id);
    final endpointChanged =
        index >= 0 && servers[index].config.endpoint != config.endpoint;

    var next = config;
    if (endpointChanged) {
      next = config.copyWith(enabled: false, consented: false);
      _nextGeneration(config.id);
      final connection = _connections.remove(config.id);
      if (connection != null) await connection.disconnect();
      // The new host was never approved for anything the old one could do.
      await _grants?.revokeFor(config.id);
    }

    if (clearToken) {
      await _tokenStore.delete(config.id);
    } else if (accessToken != null && accessToken.isNotEmpty) {
      await _tokenStore.write(config.id, accessToken);
    }

    final hasToken = clearToken ? false : await _hasToken(config.id);
    final McpServerEntry entry;
    if (endpointChanged || index < 0) {
      entry = McpServerEntry(config: next, hasToken: hasToken);
    } else {
      entry = servers[index].copyWith(config: next, hasToken: hasToken);
    }
    if (index >= 0) {
      servers[index] = entry;
    } else {
      servers.add(entry);
    }

    await _persist(servers);
    state = state.copyWith(servers: servers);
  }

  Future<void> delete(String id) async {
    await ready;
    _nextGeneration(id);
    final connection = _connections.remove(id);
    final servers = state.servers.where((e) => e.config.id != id).toList();
    await _tokenStore.delete(id);
    await _grants?.revokeFor(id);
    await _persist(servers);
    state = state.copyWith(servers: servers);
    if (connection != null) await connection.disconnect();
  }

  /// Enables a server (requiring consent the first time) or disables it.
  ///
  /// Returns [McpEnableOutcome.disabled] when the server was turned off.
  Future<McpEnableOutcome> setEnabled(
    String id, {
    bool consented = false,
  }) async {
    await ready;
    final index = state.servers.indexWhere((e) => e.config.id == id);
    if (index < 0) return McpEnableOutcome.notFound;
    final entry = state.servers[index];

    if (!entry.config.enabled) {
      if (!entry.config.consented && !consented) {
        return McpEnableOutcome.needsConsent;
      }
      final config = entry.config.copyWith(enabled: true, consented: true);
      final servers = [...state.servers]
        ..[index] = entry.copyWith(config: config);
      state = state.copyWith(servers: servers);
      await _persist(servers);
      // A disable or delete may have landed while persisting; do not connect
      // a server the user has since turned off or removed.
      final current = state.servers.indexWhere((e) => e.config.id == id);
      if (current < 0 || !state.servers[current].config.enabled) {
        return McpEnableOutcome.disabled;
      }
      return _connect(id);
    }

    _nextGeneration(id);
    final connection = _connections.remove(id);
    final servers = [...state.servers]
      ..[index] = entry.copyWith(
        config: entry.config.copyWith(enabled: false),
        runtime: const McpServerRuntime.idle(),
      );
    state = state.copyWith(servers: servers);
    await _persist(servers);
    if (connection != null) await connection.disconnect();
    return McpEnableOutcome.disabled;
  }

  /// Reconnects an enabled server whose last attempt failed.
  Future<void> retry(String id) async {
    await ready;
    final index = state.servers.indexWhere((e) => e.config.id == id);
    if (index < 0 || !state.servers[index].config.enabled) return;
    _nextGeneration(id);
    final connection = _connections.remove(id);
    if (connection != null) await connection.disconnect();
    await _connect(id);
  }

  /// Connects every enabled server that has no live connection.
  ///
  /// Never throws: a failed server is recorded in its runtime state.
  Future<void> connectEnabled() async {
    await ready;
    for (final entry in [...state.servers]) {
      if (!entry.config.enabled || _connections.containsKey(entry.config.id)) {
        continue;
      }
      await _connect(entry.config.id);
    }
  }

  /// One-off connection check: connects, lists tools, and disconnects.
  ///
  /// Persists nothing. Uses [accessToken] when non-empty, otherwise the stored
  /// token of [existingId].
  Future<List<McpTool>> testConnection(
    Uri endpoint, {
    String? accessToken,
    String? existingId,
  }) async {
    await ready;
    var token = accessToken;
    if ((token == null || token.isEmpty) && existingId != null) {
      token = await _readTokenSafe(existingId);
    }
    final connection = _connectionFactory(
      McpConnectionConfig(endpoint: endpoint, accessToken: token),
    );
    try {
      await connection.connect();
      return await connection.listTools();
    } finally {
      await connection.disconnect();
    }
  }

  /// Calls [toolName] on the live connection of [id]. Phase 3 uses this.
  Future<McpToolResult> callTool(
    String id,
    String toolName, {
    Map<String, Object?>? arguments,
  }) async {
    await ready;
    final connection = _connections[id];
    if (connection == null) {
      throw const McpConnectionException('Not connected to an MCP server.');
    }
    return connection.callTool(toolName, arguments: arguments);
  }

  Future<McpEnableOutcome> _connect(String id) async {
    final index = state.servers.indexWhere((e) => e.config.id == id);
    if (index < 0) return McpEnableOutcome.notFound;
    final entry = state.servers[index];
    final generation = _nextGeneration(id);
    _updateRuntime(
      id,
      const McpServerRuntime(state: McpServerConnectionState.connecting),
    );

    final token = await _readTokenSafe(id);
    McpConnection? connection;

    try {
      connection = _connectionFactory(
        McpConnectionConfig(
          endpoint: entry.config.endpoint,
          accessToken: token,
        ),
      );
      await connection.connect();
      final tools = await connection.listTools();
      if (_generations[id] != generation || !_isEnabled(id)) {
        await connection.disconnect();
        return McpEnableOutcome.disabled;
      }
      _connections[id] = connection;
      _updateRuntime(
        id,
        McpServerRuntime(
          state: McpServerConnectionState.connected,
          tools: tools,
        ),
      );
      return McpEnableOutcome.connected;
    } on McpException catch (error) {
      await connection?.disconnect();
      if (_generations[id] != generation) return McpEnableOutcome.disabled;
      _updateRuntime(
        id,
        McpServerRuntime(
          state: McpServerConnectionState.failed,
          error: error.message,
        ),
      );
      return McpEnableOutcome.failed;
    } catch (_) {
      await connection?.disconnect();
      if (_generations[id] != generation) return McpEnableOutcome.disabled;
      _updateRuntime(
        id,
        const McpServerRuntime(
          state: McpServerConnectionState.failed,
          error: 'Could not reach the MCP server.',
        ),
      );
      return McpEnableOutcome.failed;
    }
  }

  void _updateRuntime(String id, McpServerRuntime runtime) {
    final servers = [...state.servers];
    final index = servers.indexWhere((e) => e.config.id == id);
    if (index < 0) return;
    servers[index] = servers[index].copyWith(runtime: runtime);
    state = state.copyWith(servers: servers);
  }

  bool _isEnabled(String id) =>
      state.servers.any((e) => e.config.id == id && e.config.enabled);

  int _nextGeneration(String id) {
    final next = (_generations[id] ?? 0) + 1;
    _generations[id] = next;
    return next;
  }

  Future<String?> _readTokenSafe(String id) async {
    try {
      return await _tokenStore.read(id);
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    for (final connection in _connections.values) {
      unawaited(connection.disconnect());
    }
    _connections.clear();
    super.dispose();
  }

  Future<bool> _hasToken(String serverId) async {
    try {
      return await _tokenStore.hasToken(serverId);
    } catch (_) {
      return false;
    }
  }

  Future<void> _persist(List<McpServerEntry> servers) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      prefsKey,
      jsonEncode(servers.map((e) => e.config.toJson()).toList()),
    );
  }
}
