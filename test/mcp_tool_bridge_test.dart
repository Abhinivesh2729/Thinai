import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';
import 'package:local_llm/mcp/mcp_server_registry.dart';
import 'package:local_llm/mcp/mcp_tool_bridge.dart';
import 'package:local_llm/mcp/mcp_types.dart';

McpServerEntry _server(
  String id,
  String name,
  List<McpTool> tools, {
  McpServerConnectionState state = McpServerConnectionState.connected,
}) {
  return McpServerEntry(
    config: McpServerConfig(
      id: id,
      name: name,
      endpoint: Uri.parse('https://$id.example'),
    ),
    runtime: McpServerRuntime(state: state, tools: tools),
  );
}

McpTool _tool(
  String name, {
  String? description,
  Map<String, Object?>? schema,
}) {
  return McpTool(
    name: name,
    description: description,
    inputSchema: schema ?? const {},
  );
}

void main() {
  test('names are namespaced by server and slugged for the model', () {
    final bridge = McpToolBridge.fromServers([
      _server('1', 'My Server!', [_tool('Get Weather')]),
    ]);

    expect(bridge.tools.single.exposedName, 'my_server__get_weather');
    expect(bridge.specs.single.name, 'my_server__get_weather');
  });

  test('servers with the same slug get a numeric suffix', () {
    final bridge = McpToolBridge.fromServers([
      _server('1', 'Docs', [_tool('search')]),
      _server('2', 'Docs', [_tool('search')]),
      _server('3', 'Docs', [_tool('search')]),
    ]);

    expect(bridge.tools.map((t) => t.exposedName), [
      'docs__search',
      'docs_2__search',
      'docs_3__search',
    ]);
  });

  test('tools with the same name get a numeric suffix', () {
    final bridge = McpToolBridge.fromServers([
      _server('1', 'Docs', [_tool('search'), _tool('search')]),
    ]);

    expect(bridge.tools.map((t) => t.exposedName), [
      'docs__search',
      'docs__search_2',
    ]);
  });

  test('exposed names never exceed the template-safe length', () {
    final bridge = McpToolBridge.fromServers([
      _server('1', 'A very long server name indeed', [
        _tool('A very long tool name that keeps going and going and going'),
      ]),
    ]);

    expect(bridge.tools.single.exposedName.length, lessThanOrEqualTo(64));
  });

  test('a long duplicated name is still unique and within the limit', () {
    final longName = 's' * 80;
    final bridge = McpToolBridge.fromServers([
      _server('1', longName, [_tool('t' * 80), _tool('t' * 80)]),
    ]);

    final names = bridge.tools.map((t) => t.exposedName).toList();
    expect(names.toSet().length, 2);
    expect(names.every((n) => n.length <= 64), isTrue);
  });

  test('specs carry the tool description and JSON schema', () {
    final bridge = McpToolBridge.fromServers([
      _server('1', 'Docs', [
        _tool(
          'search',
          description: 'Search the docs',
          schema: {
            'type': 'object',
            'properties': {
              'query': {'type': 'string'},
            },
          },
        ),
      ]),
    ]);

    final spec = bridge.specs.single;
    expect(spec.description, 'Search the docs');
    expect(spec.parameters['properties']['query']['type'], 'string');
  });

  test('a missing or unusable schema falls back to an object', () {
    final bridge = McpToolBridge.fromServers([
      _server('1', 'Docs', [
        _tool('no_schema'),
        _tool('bad_schema', schema: {'properties': 1}),
      ]),
    ]);

    for (final spec in bridge.specs) {
      expect(spec.parameters, {'type': 'object', 'properties': {}});
    }
  });

  test('resolve routes an exposed name back to its server and tool', () {
    final bridge = McpToolBridge.fromServers([
      _server('1', 'Docs', [_tool('search')]),
    ]);

    final resolved = bridge.resolve('docs__search');
    expect(resolved, isNotNull);
    expect(resolved!.serverId, '1');
    expect(resolved.serverName, 'Docs');
    expect(resolved.tool.name, 'search');
  });

  test('resolve returns null for an unknown name', () {
    final bridge = McpToolBridge.fromServers([
      _server('1', 'Docs', [_tool('search')]),
    ]);

    expect(bridge.resolve('nope__search'), isNull);
  });

  test('only connected servers with tools are exposed', () {
    final bridge = McpToolBridge.fromServers([
      _server('1', 'Idle', [_tool('a')], state: McpServerConnectionState.idle),
      _server('2', 'Failed', [
        _tool('b'),
      ], state: McpServerConnectionState.failed),
      _server('3', 'Empty', []),
      _server('4', 'Live', [_tool('c')]),
    ]);

    expect(bridge.tools.map((t) => t.serverId), ['4']);
    expect(bridge.specs, hasLength(1));
  });

  test('no connected tools yields an empty bridge', () {
    final bridge = McpToolBridge.fromServers([]);

    expect(bridge.tools, isEmpty);
    expect(bridge.specs, isEmpty);
  });
}
