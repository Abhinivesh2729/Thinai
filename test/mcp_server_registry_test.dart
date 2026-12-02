import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';
import 'package:local_llm/mcp/mcp_server_registry.dart';
import 'package:local_llm/mcp/mcp_token_store.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final config = McpServerConfig(
    id: 'server-1',
    name: 'Tools',
    endpoint: Uri.parse('https://example.com/mcp'),
  );

  late _MemoryTokenStore tokens;
  late McpServerRegistryController controller;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tokens = _MemoryTokenStore();
    controller = McpServerRegistryController(tokenStore: tokens);
  });

  test('loads an empty registry', () async {
    await controller.ready;
    expect(controller.state.loaded, isTrue);
    expect(controller.state.servers, isEmpty);
  });

  test('corrupt JSON loads as an empty registry instead of crashing', () async {
    SharedPreferences.setMockInitialValues({
      McpServerRegistryController.prefsKey: '{not json',
    });
    final broken = McpServerRegistryController(tokenStore: tokens);
    await broken.ready; // must not throw
    expect(broken.state.loaded, isTrue);
    expect(broken.state.servers, isEmpty);
  });

  test('non-list JSON loads as an empty registry', () async {
    SharedPreferences.setMockInitialValues({
      McpServerRegistryController.prefsKey: '{"not": "a list"}',
    });
    final broken = McpServerRegistryController(tokenStore: tokens);
    await broken.ready;
    expect(broken.state.servers, isEmpty);
  });

  test('one bad record is skipped instead of wiping the registry', () async {
    final good2 = McpServerConfig(
      id: 'server-2',
      name: 'Other',
      endpoint: Uri.parse('https://other.example/mcp'),
    );
    SharedPreferences.setMockInitialValues({
      McpServerRegistryController.prefsKey: jsonEncode([
        config.toJson(),
        {'id': 'broken', 'name': 42, 'endpoint': 'http://x/mcp'},
        good2.toJson(),
      ]),
    });
    final mixed = McpServerRegistryController(tokenStore: tokens);
    await mixed.ready; // must not throw
    expect(mixed.state.servers.map((e) => e.config.id), [
      'server-1',
      'server-2',
    ]);
  });

  test('save persists configs without secrets and marks hasToken', () async {
    await controller.save(config, accessToken: 'secret');

    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString(McpServerRegistryController.prefsKey),
      isNot(contains('secret')),
    );
    expect(controller.state.servers.single.hasToken, isTrue);
    expect(await tokens.read(config.id), 'secret');
  });

  test('save restores persisted servers on a fresh controller', () async {
    await controller.save(config);
    final fresh = McpServerRegistryController(tokenStore: tokens);
    await fresh.ready;
    expect(fresh.state.servers.single.config.name, 'Tools');
  });

  test('editing the endpoint of an enabled server disables and '
      'un-consents it', () async {
    await controller.save(config.copyWith(enabled: true, consented: true));
    await controller.save(
      config.copyWith(
        endpoint: Uri.parse('https://new.example/mcp'),
        enabled: true,
        consented: true,
      ),
    );

    final saved = controller.state.servers.single.config;
    expect(saved.endpoint.host, 'new.example');
    expect(saved.enabled, isFalse);
    expect(saved.consented, isFalse);
  });

  test('a blank token keeps the stored one; clearToken removes it', () async {
    await controller.save(config, accessToken: 'secret');

    await controller.save(config);
    expect(await tokens.read(config.id), 'secret');
    expect(controller.state.servers.single.hasToken, isTrue);

    await controller.save(config, clearToken: true);
    expect(await tokens.read(config.id), isNull);
    expect(controller.state.servers.single.hasToken, isFalse);
  });

  test('delete removes the config and its token', () async {
    await controller.save(config, accessToken: 'secret');
    await controller.delete(config.id);
    expect(controller.state.servers, isEmpty);
    expect(await tokens.read(config.id), isNull);
  });

  test(
    'a failing token store reads as hasToken false without throwing',
    () async {
      SharedPreferences.setMockInitialValues({
        McpServerRegistryController.prefsKey: jsonEncode([config.toJson()]),
      });
      final broken = McpServerRegistryController(
        tokenStore: _FailingTokenStore(),
      );
      await broken.ready;
      expect(broken.state.servers.single.hasToken, isFalse);
    },
  );
}
