import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';
import 'package:local_llm/mcp/mcp_token_store.dart';
import 'package:local_llm/mcp/mcp_types.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  McpServerRuntime copyWith({
    McpServerConnectionState? state,
    List<McpTool>? tools,
    String? error,
  }) {
    return McpServerRuntime(
      state: state ?? this.state,
      tools: tools ?? this.tools,
      error: error ?? this.error,
    );
  }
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

/// Owns configured MCP servers, their tokens' presence, and (later) their
/// live connections.
class McpServerRegistryController extends StateNotifier<McpRegistryState> {
  McpServerRegistryController({required McpTokenStore tokenStore})
    : _tokenStore = tokenStore,
      super(const McpRegistryState()) {
    _ready = load();
  }

  /// SharedPreferences key holding the JSON array of configs.
  static const prefsKey = 'mcp_servers_v1';

  final McpTokenStore _tokenStore;
  late final Future<void> _ready;

  /// Completes when the initial [load] finishes.
  Future<void> get ready => _ready;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    var configs = <McpServerConfig>[];
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          configs = decoded
              .whereType<Map<String, Object?>>()
              .map(McpServerConfig.fromJson)
              .toList();
        }
      } on FormatException {
        configs = [];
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

    var next = config;
    if (index >= 0 && servers[index].config.endpoint != config.endpoint) {
      next = config.copyWith(enabled: false, consented: false);
    }

    if (clearToken) {
      await _tokenStore.delete(config.id);
    } else if (accessToken != null && accessToken.isNotEmpty) {
      await _tokenStore.write(config.id, accessToken);
    }

    final hasToken = clearToken ? false : await _hasToken(config.id);
    final entry = McpServerEntry(config: next, hasToken: hasToken);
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
    final servers = state.servers.where((e) => e.config.id != id).toList();
    await _tokenStore.delete(id);
    await _persist(servers);
    state = state.copyWith(servers: servers);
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
