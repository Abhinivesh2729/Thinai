import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/mcp/mcp_connection.dart';
import 'package:local_llm/mcp/mcp_exceptions.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';
import 'package:local_llm/mcp/mcp_server_registry.dart';
import 'package:local_llm/mcp/mcp_token_store.dart';
import 'package:local_llm/mcp/mcp_types.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryTokenStore implements McpTokenStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String serverId) async => values[serverId];

  @override
  Future<void> write(String serverId, String token) async {
    values[serverId] = token;
  }

  @override
  Future<void> delete(String serverId) async {
    values.remove(serverId);
  }

  @override
  Future<bool> hasToken(String serverId) async => values.containsKey(serverId);

  @override
  Future<Set<String>> serverIds() async => values.keys.toSet();
}

class _FailingTokenStore implements McpTokenStore {
  @override
  Future<String?> read(String serverId) async =>
      throw StateError('keystore unavailable');

  @override
  Future<void> write(String serverId, String token) async =>
      throw StateError('keystore unavailable');

  @override
  Future<void> delete(String serverId) async =>
      throw StateError('keystore unavailable');

  @override
  Future<bool> hasToken(String serverId) async =>
      throw StateError('keystore unavailable');

  @override
  Future<Set<String>> serverIds() async =>
      throw StateError('keystore unavailable');
}

class FakeConnection extends McpConnection {
  FakeConnection({
    required super.config,
    this.tools = const [],
    this.connectError,
    this.connectGate,
    this.callResult = const McpToolResult(),
  });

  final List<McpTool> tools;
  final Object? connectError;
  final Completer<void>? connectGate;
  final McpToolResult callResult;

  bool connected = false;
  bool disconnected = false;
  String? lastTool;

  @override
  Future<void> connect() async {
    if (connectGate != null) await connectGate!.future;
    if (connectError != null) throw connectError!;
    connected = true;
  }

  @override
  Future<void> disconnect() async {
    disconnected = true;
    connected = false;
  }

  @override
  Future<List<McpTool>> listTools() async => tools;

  @override
  Future<McpToolResult> callTool(
    String name, {
    Map<String, Object?>? arguments,
  }) async {
    lastTool = name;
    return callResult;
  }
}

class FakeFactory {
  final List<McpConnectionConfig> configs = [];
  final List<FakeConnection> connections = [];

  FakeConnection Function(McpConnectionConfig config) create = (config) =>
      FakeConnection(config: config);

  McpConnection build(McpConnectionConfig config) {
    configs.add(config);
    final connection = create(config);
    connections.add(connection);
    return connection;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final config = McpServerConfig(
    id: 'server-1',
    name: 'Tools',
    endpoint: Uri.parse('https://example.com/mcp'),
  );

  late _MemoryTokenStore tokens;
  late FakeFactory factory;
  late McpServerRegistryController controller;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tokens = _MemoryTokenStore();
    factory = FakeFactory();
    controller = McpServerRegistryController(
      tokenStore: tokens,
      connectionFactory: factory.build,
    );
  });

  test(
    'enabling without consent reports needsConsent and changes nothing',
    () async {
      await controller.save(config);
      expect(
        await controller.setEnabled(config.id),
        McpEnableOutcome.needsConsent,
      );
      expect(controller.state.servers.single.config.enabled, isFalse);
      expect(factory.configs, isEmpty);
    },
  );

  test('registry state copyWith keeps unreplaced fields', () {
    const state = McpRegistryState(loaded: true);
    expect(state.copyWith(servers: const []).loaded, isTrue);
    expect(state.copyWith(loaded: true).servers, isEmpty);
  });

  test('enabling an unknown server reports notFound', () async {
    expect(
      await controller.setEnabled('missing', consented: true),
      McpEnableOutcome.notFound,
    );
  });

  test(
    'consented enable connects, lists tools, and exposes them in state',
    () async {
      await controller.save(config);
      factory.create = (config) => FakeConnection(
        config: config,
        tools: const [McpTool(name: 'echo')],
      );

      expect(
        await controller.setEnabled(config.id, consented: true),
        McpEnableOutcome.connected,
      );
      final entry = controller.state.servers.single;
      expect(entry.config.enabled, isTrue);
      expect(entry.config.consented, isTrue);
      expect(entry.runtime.state, McpServerConnectionState.connected);
      expect(entry.runtime.tools.map((tool) => tool.name), ['echo']);
      expect(factory.configs.single.endpoint, config.endpoint);
    },
  );

  test(
    'a server with zero tools is connected with an empty tool list',
    () async {
      await controller.save(config);
      await controller.setEnabled(config.id, consented: true);
      final runtime = controller.state.servers.single.runtime;
      expect(runtime.state, McpServerConnectionState.connected);
      expect(runtime.tools, isEmpty);
    },
  );

  test('a failed connect surfaces the exception message', () async {
    await controller.save(config);
    factory.create = (config) => FakeConnection(
      config: config,
      connectError: const McpConnectionException(
        'Could not reach the MCP server.',
      ),
    );

    expect(
      await controller.setEnabled(config.id, consented: true),
      McpEnableOutcome.failed,
    );
    expect(
      controller.state.servers.single.runtime.error,
      'Could not reach the MCP server.',
    );
  });

  test('an unexpected error becomes the generic user-safe message', () async {
    await controller.save(config);
    factory.create = (config) =>
        FakeConnection(config: config, connectError: StateError('boom'));

    expect(
      await controller.setEnabled(config.id, consented: true),
      McpEnableOutcome.failed,
    );
    expect(
      controller.state.servers.single.runtime.error,
      'Could not reach the MCP server.',
    );
  });

  test('disabling disconnects and returns to idle', () async {
    await controller.save(config);
    await controller.setEnabled(config.id, consented: true);

    expect(await controller.setEnabled(config.id), McpEnableOutcome.disabled);
    final entry = controller.state.servers.single;
    expect(entry.config.enabled, isFalse);
    expect(entry.runtime.state, McpServerConnectionState.idle);
    expect(factory.connections.single.disconnected, isTrue);
  });

  test('disabling while connecting leaves the server idle and closes the '
      'late connection', () async {
    await controller.save(config);
    final gate = Completer<void>();
    factory.create = (config) =>
        FakeConnection(config: config, connectGate: gate);

    final pending = controller.setEnabled(config.id, consented: true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(
      controller.state.servers.single.runtime.state,
      McpServerConnectionState.connecting,
    );

    expect(await controller.setEnabled(config.id), McpEnableOutcome.disabled);
    gate.complete();

    expect(await pending, McpEnableOutcome.disabled);
    final entry = controller.state.servers.single;
    expect(entry.config.enabled, isFalse);
    expect(entry.runtime.state, McpServerConnectionState.idle);
    expect(factory.connections.single.disconnected, isTrue);
  });

  test('retry reconnects a failed enabled server', () async {
    await controller.save(config);
    factory.create = (config) => FakeConnection(
      config: config,
      connectError: const McpConnectionException('nope'),
    );
    await controller.setEnabled(config.id, consented: true);

    factory.create = (config) => FakeConnection(
      config: config,
      tools: const [McpTool(name: 'echo')],
    );
    await controller.retry(config.id);

    final entry = controller.state.servers.single;
    expect(entry.config.enabled, isTrue);
    expect(entry.runtime.state, McpServerConnectionState.connected);
  });

  test('retry replaces a live connection', () async {
    await controller.save(config);
    await controller.setEnabled(config.id, consented: true);

    await controller.retry(config.id);

    expect(factory.connections.first.disconnected, isTrue);
    expect(factory.connections.last.connected, isTrue);
    expect(
      controller.state.servers.single.runtime.state,
      McpServerConnectionState.connected,
    );
  });

  test('retry is a no-op for unknown or disabled servers', () async {
    await controller.save(config);
    await controller.retry('missing');
    await controller.retry(config.id);
    expect(factory.configs, isEmpty);
  });

  test('connectEnabled connects only enabled servers', () async {
    await controller.save(config.copyWith(enabled: true, consented: true));
    await controller.save(
      McpServerConfig(
        id: 'other',
        name: 'Other',
        endpoint: Uri.parse('https://other.example/mcp'),
      ),
    );

    await controller.connectEnabled();

    expect(factory.configs.single.endpoint, config.endpoint);
    final entries = controller.state.servers;
    expect(
      entries.firstWhere((e) => e.config.id == config.id).runtime.state,
      McpServerConnectionState.connected,
    );
    expect(
      entries.firstWhere((e) => e.config.id == 'other').runtime.state,
      McpServerConnectionState.idle,
    );
  });

  test(
    'testConnection lists tools, persists nothing, and disconnects',
    () async {
      factory.create = (config) => FakeConnection(
        config: config,
        tools: const [McpTool(name: 'echo')],
      );

      final tools = await controller.testConnection(
        config.endpoint,
        accessToken: 'secret',
      );

      expect(tools.single.name, 'echo');
      expect(factory.configs.single.accessToken, 'secret');
      expect(factory.connections.single.disconnected, isTrue);
      expect(controller.state.servers, isEmpty);
    },
  );

  test('testConnection with existingId uses the stored token', () async {
    await controller.save(config, accessToken: 'secret');
    factory.configs.clear();

    await controller.testConnection(config.endpoint, existingId: config.id);

    expect(factory.configs.single.accessToken, 'secret');
  });

  test('callTool delegates to the live connection', () async {
    await controller.save(config);
    factory.create = (config) => FakeConnection(
      config: config,
      callResult: const McpToolResult(
        content: [McpContent(type: McpContentType.text, text: 'ok')],
      ),
    );
    await controller.setEnabled(config.id, consented: true);

    final result = await controller.callTool(config.id, 'echo');

    expect(result.text, 'ok');
    expect(factory.connections.single.lastTool, 'echo');
  });

  test('callTool on a server without a connection throws', () async {
    await expectLater(
      controller.callTool('missing', 'echo'),
      throwsA(isA<McpConnectionException>()),
    );
  });

  test('editing the endpoint of a connected server disconnects it', () async {
    await controller.save(config);
    await controller.setEnabled(config.id, consented: true);

    await controller.save(
      config.copyWith(endpoint: Uri.parse('https://new.example/mcp')),
    );

    expect(factory.connections.single.disconnected, isTrue);
    final entry = controller.state.servers.single;
    expect(entry.config.enabled, isFalse);
    expect(entry.runtime.state, McpServerConnectionState.idle);
  });

  test('delete disconnects a live connection', () async {
    await controller.save(config);
    await controller.setEnabled(config.id, consented: true);

    await controller.delete(config.id);

    expect(factory.connections.single.disconnected, isTrue);
    expect(controller.state.servers, isEmpty);
  });

  test('deleting while connecting leaves the registry empty and closes the '
      'late connection', () async {
    await controller.save(config);
    final gate = Completer<void>();
    factory.create = (config) =>
        FakeConnection(config: config, connectGate: gate);

    final pending = controller.setEnabled(config.id, consented: true);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    await controller.delete(config.id);
    gate.complete();

    expect(await pending, McpEnableOutcome.disabled);
    expect(controller.state.servers, isEmpty);
    expect(factory.connections.single.disconnected, isTrue);
  });

  test('dispose disconnects every live connection', () async {
    await controller.save(config);
    await controller.setEnabled(config.id, consented: true);

    controller.dispose();
    await Future<void>.delayed(Duration.zero);

    expect(factory.connections.single.disconnected, isTrue);
  });

  test('an unreachable real server fails with the user-safe message', () async {
    final real = McpServerRegistryController(tokenStore: _MemoryTokenStore());
    await real.save(
      config.copyWith(
        endpoint: Uri.parse('http://127.0.0.1:1/mcp'),
        enabled: true,
        consented: true,
      ),
    );

    await real.connectEnabled();

    final runtime = real.state.servers.single.runtime;
    expect(runtime.state, McpServerConnectionState.failed);
    expect(runtime.error, isNotEmpty);
  });

  test(
    'a failing token store connects tokenless instead of throwing',
    () async {
      final failing = McpServerRegistryController(
        tokenStore: _FailingTokenStore(),
        connectionFactory: factory.build,
      );
      await failing.save(config.copyWith(enabled: true, consented: true));

      await failing.connectEnabled();

      expect(factory.configs.single.accessToken, isNull);
      expect(
        failing.state.servers.single.runtime.state,
        McpServerConnectionState.connected,
      );
    },
  );

  test('a disable issued during enable leaves the server off and '
      'disconnected', () async {
    await controller.save(config);

    final enabling = controller.setEnabled(config.id, consented: true);
    final disabling = controller.setEnabled(config.id);
    await Future.wait([enabling, disabling]);

    final entry = controller.state.servers.single;
    expect(entry.config.enabled, isFalse);
    expect(entry.runtime.state, McpServerConnectionState.idle);
    expect(entry.runtime.tools, isEmpty);
    expect(factory.connections.where((c) => c.connected), isEmpty);
  });

  test('a delete issued during enable closes the connection and empties '
      'the registry', () async {
    await controller.save(config);

    final enabling = controller.setEnabled(config.id, consented: true);
    final deleting = controller.delete(config.id);
    await Future.wait([enabling, deleting]);

    expect(controller.state.servers, isEmpty);
    expect(
      factory.connections.every((connection) => connection.connected == false),
      isTrue,
    );
  });

  test('renaming a connected server keeps its live tools', () async {
    await controller.save(config);
    factory.create = (config) => FakeConnection(
      config: config,
      tools: const [McpTool(name: 'echo')],
    );
    await controller.setEnabled(config.id, consented: true);

    await controller.save(
      controller.state.servers.single.config.copyWith(name: 'Renamed'),
    );

    final entry = controller.state.servers.single;
    expect(entry.config.name, 'Renamed');
    expect(entry.runtime.state, McpServerConnectionState.connected);
    expect(entry.runtime.tools.map((tool) => tool.name), ['echo']);
    expect(factory.connections.single.connected, isTrue);
  });
}
