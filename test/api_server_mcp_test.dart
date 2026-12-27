import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shelf/shelf.dart';

import 'package:local_llm/mcp/mcp_connection.dart';
import 'package:local_llm/mcp/mcp_exceptions.dart';
import 'package:local_llm/mcp/mcp_model_server.dart';
import 'package:local_llm/server/api_server.dart';

class _FakeBackend implements McpModelBackend {
  final List<Map<String, Object?>> chats = [];

  @override
  Future<List<McpModelInfo>> listModels() async => const [
    McpModelInfo(id: 'qwen', displayName: 'Qwen'),
  ];

  @override
  Future<String> chat({
    required String prompt,
    String? system,
    String? model,
  }) async {
    chats.add({'prompt': prompt, 'system': system, 'model': model});
    return 'reply to $prompt';
  }
}

McpConnection _connection(ApiServer server, {String? token}) => McpConnection(
  config: McpConnectionConfig(
    endpoint: Uri.parse('http://127.0.0.1:${server.port}/mcp'),
    accessToken: token,
  ),
);

void main() {
  test('serves MCP over the API port through the proxy', () async {
    final backend = _FakeBackend();
    final server = ApiServer(mcpBackend: backend);
    await server.start(const ApiServerConfig(port: 0));
    addTearDown(server.stop);

    final connection = _connection(server);
    await connection.connect();
    addTearDown(connection.disconnect);

    final tools = await connection.listTools();
    expect(
      tools.map((tool) => tool.name),
      containsAll(<String>['chat', 'list_models']),
    );

    final models = await connection.callTool('list_models');
    expect(models.isError, isFalse);
    expect(jsonDecode(models.text), {
      'models': [
        {'id': 'qwen', 'name': 'Qwen'},
      ],
    });

    final reply = await connection.callTool(
      'chat',
      arguments: {'prompt': 'Hi'},
    );
    expect(reply.isError, isFalse);
    expect(reply.text, 'reply to Hi');
    expect(backend.chats.single['prompt'], 'Hi');
  });

  test('MCP on the API port is protected by the LAN token', () async {
    final server = ApiServer(mcpBackend: _FakeBackend());
    await server.start(
      const ApiServerConfig(port: 0, lanMode: true, tokens: {'secret'}),
    );
    addTearDown(server.stop);

    final rejected = _connection(server, token: 'wrong');
    await expectLater(rejected.connect(), throwsA(isA<McpAuthException>()));

    final accepted = _connection(server, token: 'secret');
    await accepted.connect();
    addTearDown(accepted.disconnect);
    expect(
      (await accepted.listTools()).map((tool) => tool.name),
      contains('chat'),
    );
  });

  test('POST /mcp is not served before the API server starts', () async {
    final server = ApiServer(mcpBackend: _FakeBackend());
    final response = await server.handler(
      Request(
        'POST',
        Uri.parse('http://127.0.0.1:11434/mcp'),
        headers: {'content-type': 'application/json'},
        body: '{}',
      ),
    );

    expect(response.statusCode, 503);
    expect(await response.readAsString(), contains('not running'));
  });

  test('CORS preflight allows MCP methods and headers', () async {
    final response = await ApiServer(
      mcpBackend: _FakeBackend(),
    ).handler(Request('OPTIONS', Uri.parse('http://127.0.0.1:11434/mcp')));

    expect(response.statusCode, 200);
    expect(
      response.headers['access-control-allow-methods'],
      contains('DELETE'),
    );
    expect(
      response.headers['access-control-allow-headers'],
      contains('mcp-session-id'),
    );
  });

  test('stopping the API server stops the internal MCP server', () async {
    final server = ApiServer(mcpBackend: _FakeBackend());
    await server.start(const ApiServerConfig(port: 0));
    final port = server.port!;
    await server.stop();

    await expectLater(server.start(ApiServerConfig(port: port)), completes);
    await server.stop();
  });
}
