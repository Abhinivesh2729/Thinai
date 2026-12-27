import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/mcp/mcp_connection.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';
import 'package:local_llm/mcp/mcp_server_registry.dart';
import 'package:local_llm/mcp/mcp_token_store.dart';
import 'package:local_llm/mcp/mcp_types.dart';
import 'package:local_llm/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _probe = Provider<Future<void>>((ref) => connectMcpServersOnStartup(ref));

class _MemoryTokenStore implements McpTokenStore {
  final _values = <String, String>{};

  @override
  Future<String?> read(String serverId) async => _values[serverId];

  @override
  Future<void> write(String serverId, String token) async {
    _values[serverId] = token;
  }

  @override
  Future<void> delete(String serverId) async {
    _values.remove(serverId);
  }

  @override
  Future<bool> hasToken(String serverId) async => _values.containsKey(serverId);

  @override
  Future<Set<String>> serverIds() async => _values.keys.toSet();
}

class _FakeConnection extends McpConnection {
  _FakeConnection({required super.config, this.tools = const []});

  final List<McpTool> tools;
  bool connected = false;

  @override
  Future<void> connect() async {
    connected = true;
  }

  @override
  Future<void> disconnect() async {
    connected = false;
  }

  @override
  Future<List<McpTool>> listTools() async => tools;
}

final _config = McpServerConfig(
  id: 's1',
  name: 'Demo',
  endpoint: Uri.parse('http://127.0.0.1:9999/mcp'),
  enabled: true,
  consented: true,
);

ProviderContainer _container({
  required McpConnectionFactory factory,
  required McpTokenStore tokenStore,
}) {
  final container = ProviderContainer(
    overrides: [
      mcpTokenStoreProvider.overrideWithValue(tokenStore),
      mcpConnectionFactoryProvider.overrideWithValue(factory),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('startup connects enabled servers and exposes their tools', () async {
    SharedPreferences.setMockInitialValues({
      McpServerRegistryController.prefsKey: jsonEncode([_config.toJson()]),
    });
    final connection = _FakeConnection(
      config: McpConnectionConfig(endpoint: _config.endpoint),
      tools: const [McpTool(name: 'echo')],
    );
    final container = _container(
      factory: (_) => connection,
      tokenStore: _MemoryTokenStore(),
    );

    await container.read(_probe);

    final runtime = container
        .read(mcpServerRegistryProvider)
        .servers
        .single
        .runtime;
    expect(runtime.state, McpServerConnectionState.connected);
    expect(runtime.tools.map((t) => t.name), ['echo']);
    expect(connection.connected, isTrue);
  });

  test('startup leaves disabled servers alone', () async {
    SharedPreferences.setMockInitialValues({
      McpServerRegistryController.prefsKey: jsonEncode([
        _config.copyWith(enabled: false).toJson(),
      ]),
    });
    var built = 0;
    final container = _container(
      factory: (_) {
        built++;
        return _FakeConnection(
          config: McpConnectionConfig(endpoint: _config.endpoint),
        );
      },
      tokenStore: _MemoryTokenStore(),
    );

    await container.read(_probe);

    final runtime = container
        .read(mcpServerRegistryProvider)
        .servers
        .single
        .runtime;
    expect(runtime.state, McpServerConnectionState.idle);
    expect(built, 0);
  });

  test('startup swallows connection failures', () async {
    SharedPreferences.setMockInitialValues({
      McpServerRegistryController.prefsKey: jsonEncode([_config.toJson()]),
    });
    final container = _container(
      factory: (_) => throw StateError('boom'),
      tokenStore: _MemoryTokenStore(),
    );

    await expectLater(container.read(_probe), completes);

    final runtime = container
        .read(mcpServerRegistryProvider)
        .servers
        .single
        .runtime;
    expect(runtime.state, McpServerConnectionState.failed);
    expect(runtime.error, 'Could not reach the MCP server.');
  });
}
