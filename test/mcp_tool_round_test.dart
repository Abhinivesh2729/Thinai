import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/chat/chat_tool_call.dart';
import 'package:local_llm/mcp/mcp_exceptions.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';
import 'package:local_llm/mcp/mcp_server_registry.dart';
import 'package:local_llm/mcp/mcp_token_store.dart';
import 'package:local_llm/mcp/mcp_tool_bridge.dart';
import 'package:local_llm/mcp/mcp_tool_grants.dart';
import 'package:local_llm/mcp/mcp_tool_round.dart';
import 'package:local_llm/mcp/mcp_types.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoTokens implements McpTokenStore {
  @override
  Future<void> delete(String serverId) async {}
  @override
  Future<bool> hasToken(String serverId) async => false;
  @override
  Future<String?> read(String serverId) async => null;
  @override
  Future<void> write(String serverId, String token) async {}
  @override
  Future<Set<String>> serverIds() async => {};
}

class _FakeRegistry extends McpServerRegistryController {
  _FakeRegistry() : super(tokenStore: _NoTokens());

  final calls =
      <({String serverId, String tool, Map<String, Object?>? args})>[];
  Object? error;
  McpToolResult result = const McpToolResult(
    content: [McpContent(type: McpContentType.text, text: 'sunny')],
  );

  @override
  Future<McpToolResult> callTool(
    String id,
    String toolName, {
    Map<String, Object?>? arguments,
  }) async {
    if (error != null) throw error!;
    calls.add((serverId: id, tool: toolName, args: arguments));
    return result;
  }
}

McpServerEntry _server() => McpServerEntry(
  config: McpServerConfig(
    id: 's1',
    name: 'Docs',
    endpoint: Uri.parse('https://docs.example'),
  ),
  runtime: const McpServerRuntime(
    state: McpServerConnectionState.connected,
    tools: [McpTool(name: 'search', description: 'Search the docs')],
  ),
);

Map<String, dynamic> _call(String name, [Object? arguments]) => {
  'function': {'name': name, 'arguments': arguments},
};

void main() {
  late _FakeRegistry registry;
  late McpToolBridge bridge;
  late McpToolGrantsController grants;
  late List<({ExposedTool tool, Map<String, Object?> args})> asked;
  var answer = ToolPermission.allowOnce;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    registry = _FakeRegistry();
    bridge = McpToolBridge.fromServers([_server()]);
    grants = McpToolGrantsController(
      prefs: await SharedPreferences.getInstance(),
    );
    asked = [];
    answer = ToolPermission.allowOnce;
  });

  McpToolRoundRunner runner({bool Function()? isCancelled}) =>
      McpToolRoundRunner(
        registry: registry,
        bridge: bridge,
        grants: grants,
        askPermission: (tool, args) async {
          asked.add((tool: tool, args: args));
          return answer;
        },
        isCancelled: isCancelled,
      );

  test('allow once executes without persisting a grant', () async {
    final outcomes = await runner().run([
      _call('docs__search', '{"query":"dart"}'),
    ]);

    expect(registry.calls.single.tool, 'search');
    expect(registry.calls.single.args, {'query': 'dart'});
    expect(outcomes.single.resultText, 'sunny');
    expect(outcomes.single.isError, isFalse);
    expect(outcomes.single.denied, isFalse);
    expect(grants.isGranted('s1', 'search'), isFalse);
  });

  test('always allow persists a grant', () async {
    answer = ToolPermission.alwaysAllow;

    await runner().run([_call('docs__search', '{}')]);

    expect(grants.isGranted('s1', 'search'), isTrue);
  });

  test('a granted tool does not ask again', () async {
    await grants.grant('s1', 'search');

    await runner().run([_call('docs__search', '{}')]);

    expect(asked, isEmpty);
    expect(registry.calls, hasLength(1));
  });

  test('deny executes nothing and reports a decline', () async {
    answer = ToolPermission.deny;

    final outcomes = await runner().run([_call('docs__search', '{}')]);

    expect(registry.calls, isEmpty);
    expect(outcomes.single.denied, isTrue);
    expect(outcomes.single.isError, isFalse);
    expect(outcomes.single.resultText, kToolDeniedText);
  });

  test('an unknown tool is guarded without asking or calling', () async {
    final outcomes = await runner().run([_call('docs__nope', '{}')]);

    expect(asked, isEmpty);
    expect(registry.calls, isEmpty);
    expect(outcomes.single.isError, isTrue);
    expect(outcomes.single.resultText, kToolUnknownText);
    expect(outcomes.single.exposedName, 'docs__nope');
  });

  test('malformed arguments run with an empty object and a note', () async {
    final outcomes = await runner().run([_call('docs__search', 'not json')]);

    expect(registry.calls.single.args, {});
    expect(outcomes.single.resultText, contains(kToolBadArgumentsNote));
    expect(outcomes.single.resultText, contains('sunny'));
  });

  test('a missing arguments object runs with an empty object', () async {
    await runner().run([_call('docs__search')]);

    expect(registry.calls.single.args, {});
  });

  test('a server failure becomes a result the model can read', () async {
    registry.error = const McpConnectionException('Not connected.');

    final outcomes = await runner().run([_call('docs__search', '{}')]);

    expect(outcomes.single.isError, isTrue);
    expect(outcomes.single.resultText, 'Tool failed: Not connected.');
  });

  test('a stop after the prompt still runs nothing', () async {
    var cancelled = false;
    final outcomes = await McpToolRoundRunner(
      registry: registry,
      bridge: bridge,
      grants: grants,
      askPermission: (tool, args) async {
        cancelled = true;
        return ToolPermission.allowOnce;
      },
      isCancelled: () => cancelled,
    ).run([_call('docs__search', '{}')]);

    expect(registry.calls, isEmpty);
    expect(outcomes.single.denied, isTrue);
  });

  test('a stop during an always-allow prompt grants nothing', () async {
    var cancelled = false;
    final outcomes = await McpToolRoundRunner(
      registry: registry,
      bridge: bridge,
      grants: grants,
      askPermission: (tool, args) async {
        cancelled = true;
        return ToolPermission.alwaysAllow;
      },
      isCancelled: () => cancelled,
    ).run([_call('docs__search', '{}')]);

    expect(registry.calls, isEmpty);
    expect(outcomes.single.denied, isTrue);
    expect(grants.isGranted('s1', 'search'), isFalse);
  });

  test('arguments already decoded to a map are accepted', () async {
    final outcomes = await runner().run([
      _call('docs__search', {'query': 'dart'}),
    ]);

    expect(registry.calls.single.args, {'query': 'dart'});
    expect(outcomes.single.isError, isFalse);
  });

  test('structured content is used when there is no text block', () async {
    registry.result = const McpToolResult(structuredContent: {'answer': 42});

    final outcomes = await runner().run([_call('docs__search', '{}')]);

    expect(outcomes.single.resultText, contains('"answer":42'));
  });

  test('an empty result still answers the call', () async {
    registry.result = const McpToolResult();

    final outcomes = await runner().run([_call('docs__search', '{}')]);

    expect(outcomes.single.resultText, kToolEmptyResultText);
  });

  test('a huge result is truncated with a marker', () async {
    registry.result = McpToolResult(
      content: [McpContent(type: McpContentType.text, text: 'x' * 10000)],
    );

    final outcomes = await runner().run([_call('docs__search', '{}')]);

    expect(outcomes.single.resultText.length, lessThanOrEqualTo(4000));
    expect(outcomes.single.resultText, contains(kToolTruncatedMarker.trim()));
  });

  test('cancelling denies every remaining call without executing', () async {
    final outcomes = await runner(
      isCancelled: () => true,
    ).run([_call('docs__search', '{}'), _call('docs__search', '{}')]);

    expect(registry.calls, isEmpty);
    expect(outcomes, hasLength(2));
    expect(outcomes.every((o) => o.denied), isTrue);
  });

  test('a persisted call round-trips its arguments', () {
    const call = ChatToolCall(
      serverId: 's1',
      serverName: 'Docs',
      toolName: 'search',
      exposedName: 'docs__search',
      arguments: {'query': 'dart', 'limit': 3},
      resultText: 'ok',
      isError: true,
      denied: true,
    );

    final decoded = ChatToolCall.fromJson(call.toJson());

    expect(decoded, isNotNull);
    expect(decoded!.arguments, {'query': 'dart', 'limit': 3});
    expect(decoded.isError, isTrue);
    expect(decoded.denied, isTrue);
    expect(jsonDecode(jsonEncode(call.toJson()))['toolName'], 'search');
  });

  test('a malformed persisted call decodes as null', () {
    expect(ChatToolCall.fromJson({'serverId': 1}), isNull);
    expect(ChatToolCall.fromJson('nope'), isNull);
  });
}
