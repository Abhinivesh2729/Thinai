import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/mcp/mcp_connection.dart';
import 'package:local_llm/mcp/mcp_exceptions.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';
import 'package:local_llm/mcp/mcp_server_registry.dart';
import 'package:local_llm/mcp/mcp_token_store.dart';
import 'package:local_llm/mcp/mcp_types.dart';
import 'package:local_llm/state/providers.dart';
import 'package:local_llm/ui/pages/mcp_server_edit_page.dart';
import 'package:local_llm/ui/pages/mcp_servers_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  _FakeConnection({required super.config, this.tools = const [], this.error});

  final List<McpTool> tools;
  final Object? error;

  @override
  Future<void> connect() async {
    if (error != null) throw error!;
  }

  @override
  Future<void> disconnect() async {}

  @override
  Future<List<McpTool>> listTools() async => tools;
}

class _GatedConnection extends _FakeConnection {
  _GatedConnection({required super.config, required this.gate});

  final Completer<void> gate;

  @override
  Future<void> connect() => gate.future;
}

McpServerConfig _server(
  String id,
  String name, {
  bool enabled = false,
  bool consented = false,
  String endpoint = 'http://127.0.0.1:9999/mcp',
}) {
  return McpServerConfig(
    id: id,
    name: name,
    endpoint: Uri.parse(endpoint),
    enabled: enabled,
    consented: consented,
  );
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  List<McpServerConfig> servers = const [],
  McpConnectionFactory? factory,
}) async {
  SharedPreferences.setMockInitialValues({
    if (servers.isNotEmpty)
      McpServerRegistryController.prefsKey: jsonEncode(
        servers.map((server) => server.toJson()).toList(),
      ),
  });
  final container = ProviderContainer(
    overrides: [
      mcpTokenStoreProvider.overrideWithValue(_MemoryTokenStore()),
      mcpConnectionFactoryProvider.overrideWithValue(
        factory ??
            (config) => _FakeConnection(
              config: config,
              tools: const [
                McpTool(name: 'echo'),
                McpTool(name: 'add'),
              ],
            ),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: McpServersPage()),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('shows the empty state and Add action', (tester) async {
    await _pump(tester);

    expect(
      find.text('No MCP servers yet. Add one to give the model tools.'),
      findsOneWidget,
    );
    expect(find.text('Add server'), findsOneWidget);
  });

  testWidgets('renders idle, connecting, connected, and failed rows', (
    tester,
  ) async {
    final gate = Completer<void>();
    final container = await _pump(
      tester,
      servers: [
        _server('idle', 'Idle'),
        _server('live', 'Live', endpoint: 'http://127.0.0.1:9101/live'),
        _server('broken', 'Broken', endpoint: 'http://127.0.0.1:9102/broken'),
        _server('busy', 'Busy', endpoint: 'http://127.0.0.1:9103/busy'),
      ],
      factory: (config) {
        final endpoint = config.endpoint.toString();
        if (endpoint.contains('broken')) {
          return _FakeConnection(
            config: config,
            error: const McpConnectionException('Server unreachable.'),
          );
        }
        if (endpoint.contains('busy')) {
          return _GatedConnection(config: config, gate: gate);
        }
        return _FakeConnection(
          config: config,
          tools: const [
            McpTool(name: 'echo'),
            McpTool(name: 'add'),
          ],
        );
      },
    );

    final controller = container.read(mcpServerRegistryProvider.notifier);
    await controller.setEnabled('live', consented: true);
    await controller.setEnabled('broken', consented: true);
    unawaited(controller.setEnabled('busy', consented: true));
    await tester.pumpAndSettle();
    await tester.pump();

    expect(find.text('Not connected'), findsOneWidget);
    expect(find.text('Connecting…'), findsOneWidget);
    expect(find.text('Connected · 2 tools'), findsOneWidget);
    expect(find.text('Server unreachable.'), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('zero tools renders Connected · 0 tools without error', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      servers: [_server('empty', 'Empty')],
      factory: (config) => _FakeConnection(config: config),
    );

    await container
        .read(mcpServerRegistryProvider.notifier)
        .setEnabled('empty', consented: true);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Connected · 0 tools'), findsOneWidget);
  });

  testWidgets('toggling on an unconsented server opens the consent dialog; '
      'cancel leaves it off', (tester) async {
    final container = await _pump(tester, servers: [_server('demo', 'Demo')]);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('Connect to Demo?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    final server = container.read(mcpServerRegistryProvider).servers.single;
    expect(server.config.enabled, isFalse);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
  });

  testWidgets('confirming consent enables and connects', (tester) async {
    final container = await _pump(tester, servers: [_server('demo', 'Demo')]);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();

    final server = container.read(mcpServerRegistryProvider).servers.single;
    expect(server.config.enabled, isTrue);
    expect(server.config.consented, isTrue);
    expect(server.runtime.state, McpServerConnectionState.connected);
  });

  testWidgets('a failed row shows a retry button that calls retry', (
    tester,
  ) async {
    var builds = 0;
    final container = await _pump(
      tester,
      servers: [_server('demo', 'Demo')],
      factory: (config) {
        builds++;
        if (builds == 1) {
          return _FakeConnection(
            config: config,
            error: const McpConnectionException('Server unreachable.'),
          );
        }
        return _FakeConnection(
          config: config,
          tools: const [McpTool(name: 'echo')],
        );
      },
    );

    await container
        .read(mcpServerRegistryProvider.notifier)
        .setEnabled('demo', consented: true);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Retry'), findsOneWidget);

    await tester.tap(find.byTooltip('Retry'));
    await tester.pumpAndSettle();

    expect(builds, 2);
    expect(find.text('Connected · 1 tool'), findsOneWidget);
    expect(find.byTooltip('Retry'), findsNothing);
  });

  testWidgets('long Tamil names ellipsize without overflow', (tester) async {
    final name = 'தமிழ் சேவகம் ' * 8;
    await _pump(tester, servers: [_server('demo', name)]);

    expect(tester.takeException(), isNull);
    expect(find.text(name), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
  });

  testWidgets('the AppBar Add action opens the edit form', (tester) async {
    await _pump(tester, servers: [_server('demo', 'Demo')]);

    await tester.tap(find.byTooltip('Add server'));
    await tester.pumpAndSettle();

    expect(find.byType(McpServerEditPage), findsOneWidget);
  });

  testWidgets('tapping a server row opens its edit form', (tester) async {
    await _pump(tester, servers: [_server('demo', 'Demo')]);

    await tester.tap(find.text('Demo'));
    await tester.pumpAndSettle();

    expect(find.byType(McpServerEditPage), findsOneWidget);
    expect(find.text('Edit server'), findsOneWidget);
  });
}
