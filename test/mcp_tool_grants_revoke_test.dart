import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';
import 'package:local_llm/mcp/mcp_server_registry.dart';
import 'package:local_llm/mcp/mcp_token_store.dart';
import 'package:local_llm/mcp/mcp_tool_grants.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final config = McpServerConfig(
    id: 'srv',
    name: 'Weather',
    endpoint: Uri.parse('https://example.com/mcp'),
  );

  late McpToolGrantsController grants;
  late McpServerRegistryController registry;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    grants = McpToolGrantsController(prefs: prefs);
    registry = McpServerRegistryController(
      tokenStore: _MemoryTokenStore(),
      grants: grants,
    );
    await registry.save(config);
    await grants.grant('srv', 'forecast');
    await grants.grant('srv', 'search');
    await grants.grant('other', 'keep');
  });

  test('an endpoint change revokes that server\'s tool grants', () async {
    await registry.save(
      config.copyWith(endpoint: Uri.parse('https://elsewhere.example/mcp')),
    );

    expect(grants.grantsFor('srv'), isEmpty);
    expect(grants.grantsFor('other'), ['keep']);
  });

  test('renaming a server keeps its grants', () async {
    await registry.save(config.copyWith(name: 'Local weather'));

    expect(grants.grantsFor('srv'), ['forecast', 'search']);
  });

  test('deleting a server revokes its grants', () async {
    await registry.delete('srv');

    expect(grants.grantsFor('srv'), isEmpty);
    expect(grants.grantsFor('other'), ['keep']);
  });
}
