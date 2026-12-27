import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/mcp/mcp_connection.dart';
import 'package:local_llm/mcp/mcp_exceptions.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';
import 'package:local_llm/mcp/mcp_server_registry.dart';
import 'package:local_llm/mcp/mcp_token_store.dart';
import 'package:local_llm/mcp/mcp_tool_grants.dart';
import 'package:local_llm/mcp/mcp_types.dart';
import 'package:local_llm/state/providers.dart';
import 'package:local_llm/ui/pages/mcp_server_edit_page.dart';
import 'package:local_llm/ui/widgets/mcp_consent_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _config = McpServerConfig(
  id: 's1',
  name: 'Demo',
  endpoint: Uri.parse('http://127.0.0.1:9999/mcp'),
  enabled: true,
  consented: true,
);

const _nameField = ValueKey('mcpServer.edit.name');
const _endpointField = ValueKey('mcpServer.edit.endpoint');
const _tokenField = ValueKey('mcpServer.edit.token');
const _testButton = ValueKey('mcpServer.edit.test');
const _saveButton = ValueKey('mcpServer.edit.save');
const _deleteButton = ValueKey('mcpServer.edit.delete');
const _removeTokenButton = ValueKey('mcpServer.edit.removeToken');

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

class _ThrowingWriteTokenStore implements McpTokenStore {
  final _values = <String, String>{};

  @override
  Future<String?> read(String serverId) async => _values[serverId];

  @override
  Future<void> write(String serverId, String token) async =>
      throw StateError('keystore unavailable');

  @override
  Future<void> delete(String serverId) async =>
      throw StateError('keystore unavailable');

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

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Widget page, {
  McpTokenStore? tokenStore,
  McpConnectionFactory? factory,
  McpToolGrantsController? grants,
}) async {
  final container = ProviderContainer(
    overrides: [
      mcpTokenStoreProvider.overrideWithValue(
        tokenStore ?? _MemoryTokenStore(),
      ),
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
      if (grants != null) mcpToolGrantsProvider.overrideWith((ref) => grants),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: page),
    ),
  );
  await tester.pump();
  await container.read(mcpServerRegistryProvider.notifier).ready;
  await tester.pump();
  return container;
}

Future<void> _fillNewServer(WidgetTester tester) async {
  await tester.enterText(find.byKey(_nameField), 'Demo');
  await tester.enterText(
    find.byKey(_endpointField),
    'http://127.0.0.1:9999/mcp',
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('rejects a remote http endpoint with the local-only message', (
    tester,
  ) async {
    final container = await _pump(tester, const McpServerEditPage());

    await tester.enterText(find.byKey(_nameField), 'Demo');
    await tester.enterText(
      find.byKey(_endpointField),
      'http://example.com/mcp',
    );
    await tester.tap(find.byKey(_saveButton));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'http:// is only for local servers. Use https:// for remote addresses.',
      ),
      findsOneWidget,
    );
    expect(container.read(mcpServerRegistryProvider).servers, isEmpty);
  });

  testWidgets('rejects an empty name and a non-http endpoint', (tester) async {
    final container = await _pump(tester, const McpServerEditPage());

    await tester.enterText(find.byKey(_endpointField), 'example.com/mcp');
    await tester.tap(find.byKey(_saveButton));
    await tester.pumpAndSettle();

    expect(
      find.text('Enter a full http:// or https:// address.'),
      findsOneWidget,
    );
    expect(container.read(mcpServerRegistryProvider).servers, isEmpty);
  });

  testWidgets('saving a new server stores it, then asks for consent', (
    tester,
  ) async {
    final container = await _pump(tester, const McpServerEditPage());

    await _fillNewServer(tester);
    await tester.tap(find.byKey(_saveButton));
    await tester.pumpAndSettle();

    expect(find.text('Connect to Demo?'), findsOneWidget);
    expect(
      find.text(
        'Thinai will connect to http://127.0.0.1:9999/mcp now and whenever '
        'the app starts, so its tools can be used. You can turn this off any '
        'time.',
      ),
      findsOneWidget,
    );
    final servers = container.read(mcpServerRegistryProvider).servers;
    expect(servers, hasLength(1));
    expect(servers.single.config.enabled, isFalse);
  });

  testWidgets('confirming consent enables and connects', (tester) async {
    final container = await _pump(tester, const McpServerEditPage());

    await _fillNewServer(tester);
    await tester.tap(find.byKey(_saveButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();

    final server = container.read(mcpServerRegistryProvider).servers.single;
    expect(server.config.enabled, isTrue);
    expect(server.config.consented, isTrue);
    expect(server.runtime.state, McpServerConnectionState.connected);
    expect(server.runtime.tools.map((tool) => tool.name), ['echo', 'add']);
  });

  testWidgets(
    'editing the endpoint of an enabled server asks for consent again',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        McpServerRegistryController.prefsKey: jsonEncode([_config.toJson()]),
      });
      final container = await _pump(
        tester,
        McpServerEditPage(existing: McpServerEntry(config: _config)),
      );

      await tester.enterText(
        find.byKey(_endpointField),
        'http://127.0.0.1:8888/mcp',
      );
      await tester.tap(find.byKey(_saveButton));
      await tester.pumpAndSettle();

      expect(find.text('Connect to Demo?'), findsOneWidget);
      final server = container.read(mcpServerRegistryProvider).servers.single;
      expect(server.config.endpoint, Uri.parse('http://127.0.0.1:8888/mcp'));
      expect(server.config.enabled, isFalse);
    },
  );

  testWidgets("editing a disabled server's endpoint does not ask for consent", (
    tester,
  ) async {
    final disabled = _config.copyWith(enabled: false, consented: false);
    SharedPreferences.setMockInitialValues({
      McpServerRegistryController.prefsKey: jsonEncode([disabled.toJson()]),
    });
    final container = await _pump(
      tester,
      McpServerEditPage(existing: McpServerEntry(config: disabled)),
    );

    await tester.enterText(
      find.byKey(_endpointField),
      'http://127.0.0.1:8888/mcp',
    );
    await tester.tap(find.byKey(_saveButton));
    await tester.pumpAndSettle();

    expect(find.text('Connect to Demo?'), findsNothing);
    final server = container.read(mcpServerRegistryProvider).servers.single;
    expect(server.config.endpoint, Uri.parse('http://127.0.0.1:8888/mcp'));
    expect(server.config.enabled, isFalse);
  });

  testWidgets('editing only the name leaves the stored token untouched', (
    tester,
  ) async {
    final tokens = _MemoryTokenStore();
    await tokens.write(_config.id, 'secret');
    final container = await _pump(
      tester,
      McpServerEditPage(
        existing: McpServerEntry(config: _config, hasToken: true),
      ),
      tokenStore: tokens,
    );

    expect(
      tester.widget<TextField>(find.byKey(_tokenField)).controller!.text,
      isEmpty,
    );
    await tester.enterText(find.byKey(_nameField), 'Renamed');
    await tester.tap(find.byKey(_saveButton));
    await tester.pumpAndSettle();

    expect(await tokens.read(_config.id), 'secret');
    final server = container.read(mcpServerRegistryProvider).servers.single;
    expect(server.config.name, 'Renamed');
    expect(server.hasToken, isTrue);
  });

  testWidgets('Remove saved token makes save clear it', (tester) async {
    final tokens = _MemoryTokenStore();
    await tokens.write(_config.id, 'secret');
    final container = await _pump(
      tester,
      McpServerEditPage(
        existing: McpServerEntry(config: _config, hasToken: true),
      ),
      tokenStore: tokens,
    );

    await tester.tap(find.byKey(_removeTokenButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_saveButton));
    await tester.pumpAndSettle();

    expect(await tokens.read(_config.id), isNull);
    final server = container.read(mcpServerRegistryProvider).servers.single;
    expect(server.hasToken, isFalse);
  });

  testWidgets('Test connection shows the tool count on success', (
    tester,
  ) async {
    await _pump(tester, const McpServerEditPage());

    await tester.enterText(
      find.byKey(_endpointField),
      'http://127.0.0.1:9999/mcp',
    );
    await tester.tap(find.byKey(_testButton));
    await tester.pumpAndSettle();

    expect(find.text('Connected · 2 tools'), findsOneWidget);
  });

  testWidgets('Test connection shows the user-safe message on failure', (
    tester,
  ) async {
    await _pump(
      tester,
      const McpServerEditPage(),
      factory: (config) => _FakeConnection(
        config: config,
        error: const McpConnectionException('Invalid access token.'),
      ),
    );

    await tester.enterText(
      find.byKey(_endpointField),
      'http://127.0.0.1:9999/mcp',
    );
    await tester.tap(find.byKey(_testButton));
    await tester.pumpAndSettle();

    expect(find.text('Invalid access token.'), findsOneWidget);
  });

  testWidgets('delete asks for confirmation and removes the server', (
    tester,
  ) async {
    final disabled = _config.copyWith(enabled: false, consented: false);
    SharedPreferences.setMockInitialValues({
      McpServerRegistryController.prefsKey: jsonEncode([disabled.toJson()]),
    });
    final container = await _pump(
      tester,
      McpServerEditPage(existing: McpServerEntry(config: disabled)),
    );

    await tester.tap(find.byKey(_deleteButton));
    await tester.pumpAndSettle();
    expect(
      find.text('Delete Demo? Its saved token is removed too.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();

    expect(container.read(mcpServerRegistryProvider).servers, isEmpty);
  });

  testWidgets('consent dialog returns false on cancel and true on connect', (
    tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showMcpConsentDialog(
                  context,
                  name: 'Demo',
                  endpoint: Uri.parse('http://127.0.0.1:9999/mcp'),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Connect to Demo?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isFalse);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets('consent dialog warns about cleartext http when a token is set', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showMcpConsentDialog(
                context,
                name: 'Demo',
                endpoint: Uri.parse('http://192.168.1.10:9999/mcp'),
                hasToken: true,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'This connection is not encrypted (http). A token sent here could be read on the network.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('consent dialog hides the cleartext warning without a token', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showMcpConsentDialog(
                context,
                name: 'Demo',
                endpoint: Uri.parse('http://192.168.1.10:9999/mcp'),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'This connection is not encrypted (http). A token sent here could be read on the network.',
      ),
      findsNothing,
    );
  });

  testWidgets('Test connection rejects a remote http endpoint', (tester) async {
    var built = 0;
    await _pump(
      tester,
      const McpServerEditPage(),
      factory: (config) {
        built++;
        return _FakeConnection(config: config);
      },
    );

    await tester.enterText(
      find.byKey(_endpointField),
      'http://example.com/mcp',
    );
    await tester.tap(find.byKey(_testButton));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'http:// is only for local servers. Use https:// for remote addresses.',
      ),
      findsOneWidget,
    );
    expect(built, 0);
  });

  testWidgets('Test connection rejects an invalid endpoint', (tester) async {
    var built = 0;
    await _pump(
      tester,
      const McpServerEditPage(),
      factory: (config) {
        built++;
        return _FakeConnection(config: config);
      },
    );

    await tester.enterText(find.byKey(_endpointField), 'not a url');
    await tester.tap(find.byKey(_testButton));
    await tester.pumpAndSettle();

    expect(
      find.text('Enter a full http:// or https:// address.'),
      findsOneWidget,
    );
    expect(built, 0);
  });

  testWidgets(
    'Test connection reports an unreachable server on a generic error',
    (tester) async {
      await _pump(
        tester,
        const McpServerEditPage(),
        factory: (config) => throw StateError('boom'),
      );

      await tester.enterText(
        find.byKey(_endpointField),
        'http://127.0.0.1:9999/mcp',
      );
      await tester.tap(find.byKey(_testButton));
      await tester.pumpAndSettle();

      expect(find.text('Could not reach the MCP server.'), findsOneWidget);
    },
  );

  testWidgets('delete can be cancelled', (tester) async {
    final disabled = _config.copyWith(enabled: false, consented: false);
    SharedPreferences.setMockInitialValues({
      McpServerRegistryController.prefsKey: jsonEncode([disabled.toJson()]),
    });
    final container = await _pump(
      tester,
      McpServerEditPage(existing: McpServerEntry(config: disabled)),
    );

    await tester.tap(find.byKey(_deleteButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(container.read(mcpServerRegistryProvider).servers, hasLength(1));
  });

  testWidgets('saving a new token stores it', (tester) async {
    final tokens = _MemoryTokenStore();
    final container = await _pump(
      tester,
      const McpServerEditPage(),
      tokenStore: tokens,
    );

    await _fillNewServer(tester);
    await tester.enterText(find.byKey(_tokenField), 'secret');
    await tester.tap(find.byKey(_saveButton));
    await tester.pumpAndSettle();

    final server = container.read(mcpServerRegistryProvider).servers.single;
    expect(await tokens.read(server.config.id), 'secret');
    expect(server.hasToken, isTrue);
  });

  testWidgets('a storage failure on save shows an error and keeps the form '
      'usable', (tester) async {
    final container = await _pump(
      tester,
      const McpServerEditPage(),
      tokenStore: _ThrowingWriteTokenStore(),
    );

    await _fillNewServer(tester);
    await tester.enterText(find.byKey(_tokenField), 'secret');
    await tester.tap(find.byKey(_saveButton));
    await tester.pumpAndSettle();

    expect(
      find.text('Could not save changes. Please try again.'),
      findsOneWidget,
    );
    expect(find.byType(McpServerEditPage), findsOneWidget);
    final save = tester.widget<FilledButton>(find.byKey(_saveButton));
    expect(save.onPressed, isNotNull);
    expect(container.read(mcpServerRegistryProvider).servers, isEmpty);
  });

  testWidgets(
    'a storage failure on delete shows an error and keeps the server',
    (tester) async {
      final disabled = _config.copyWith(enabled: false, consented: false);
      SharedPreferences.setMockInitialValues({
        McpServerRegistryController.prefsKey: jsonEncode([disabled.toJson()]),
      });
      final container = await _pump(
        tester,
        McpServerEditPage(existing: McpServerEntry(config: disabled)),
        tokenStore: _ThrowingWriteTokenStore(),
      );

      await tester.tap(find.byKey(_deleteButton));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(
        find.text('Could not delete the server. Please try again.'),
        findsOneWidget,
      );
      expect(find.byType(McpServerEditPage), findsOneWidget);
      expect(container.read(mcpServerRegistryProvider).servers, hasLength(1));
    },
  );

  testWidgets('typing a new token after Remove saved token stores the new '
      'token', (tester) async {
    final tokens = _MemoryTokenStore();
    await tokens.write(_config.id, 'old');
    SharedPreferences.setMockInitialValues({
      McpServerRegistryController.prefsKey: jsonEncode([_config.toJson()]),
    });
    await _pump(
      tester,
      McpServerEditPage(
        existing: McpServerEntry(config: _config, hasToken: true),
      ),
      tokenStore: tokens,
    );

    await tester.tap(find.byKey(_removeTokenButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_tokenField), 'new');
    await tester.tap(find.byKey(_saveButton));
    await tester.pumpAndSettle();

    expect(await tokens.read(_config.id), 'new');
  });

  testWidgets('lists allowed tools and revokes one', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final grants = McpToolGrantsController(prefs: prefs);
    await grants.grant('s1', 'forecast');
    await grants.grant('s1', 'search');
    await _pump(
      tester,
      McpServerEditPage(
        existing: McpServerEntry(config: _config, hasToken: true),
      ),
      grants: grants,
    );

    expect(
      find.byKey(const ValueKey('mcpServer.grant.forecast')),
      findsOneWidget,
    );

    final revoke = find.byKey(const ValueKey('mcpServer.revoke.forecast'));
    await tester.ensureVisible(revoke);
    await tester.pumpAndSettle();
    await tester.tap(revoke);
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();

    expect(grants.grantsFor('s1'), ['search']);
    expect(
      find.byKey(const ValueKey('mcpServer.grant.forecast')),
      findsNothing,
    );
  });

  testWidgets('shows the empty state when nothing is allowed', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    await _pump(
      tester,
      McpServerEditPage(
        existing: McpServerEntry(config: _config, hasToken: true),
      ),
      grants: McpToolGrantsController(prefs: prefs),
    );

    expect(find.text('No tools allowed yet.'), findsOneWidget);
  });

  testWidgets('changing the endpoint revokes allowed tools', (tester) async {
    SharedPreferences.setMockInitialValues({
      McpServerRegistryController.prefsKey: jsonEncode([_config.toJson()]),
    });
    final prefs = await SharedPreferences.getInstance();
    final grants = McpToolGrantsController(prefs: prefs);
    await grants.grant('s1', 'forecast');
    await _pump(
      tester,
      McpServerEditPage(
        existing: McpServerEntry(config: _config, hasToken: true),
      ),
      grants: grants,
    );

    await tester.enterText(
      find.byKey(_endpointField),
      'http://127.0.0.1:9998/mcp',
    );
    await tester.tap(find.byKey(_saveButton));
    await tester.pumpAndSettle();

    expect(grants.grantsFor('s1'), isEmpty);
  });

  testWidgets('deleting the server revokes its grants', (tester) async {
    final prefs = await SharedPreferences.getInstance();
    final grants = McpToolGrantsController(prefs: prefs);
    await grants.grant('s1', 'forecast');
    await _pump(
      tester,
      McpServerEditPage(
        existing: McpServerEntry(config: _config, hasToken: true),
      ),
      grants: grants,
    );

    final delete = find.byKey(_deleteButton);
    await tester.ensureVisible(delete);
    await tester.pumpAndSettle();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(grants.grantsFor('s1'), isEmpty);
  });
}
