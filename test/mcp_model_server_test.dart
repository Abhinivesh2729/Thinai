import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/llm/llm_engine.dart';
import 'package:local_llm/mcp/mcp_connection.dart';
import 'package:local_llm/mcp/mcp_exceptions.dart';
import 'package:local_llm/mcp/mcp_model_server.dart';
import 'package:local_llm/models_repo/model_store.dart';

class _FakeBackend implements McpModelBackend {
  List<McpModelInfo> models = const [
    McpModelInfo(id: 'qwen', displayName: 'Qwen'),
  ];
  final List<Map<String, Object?>> chats = [];
  Object? error;
  String reply = 'hello from model';

  @override
  Future<List<McpModelInfo>> listModels() async {
    if (error case final error?) throw error;
    return models;
  }

  @override
  Future<String> chat({
    required String prompt,
    String? system,
    String? model,
  }) async {
    if (error case final error?) throw error;
    chats.add({'prompt': prompt, 'system': system, 'model': model});
    return reply;
  }
}

LocalModel _model(String id) => LocalModel(
  id: id,
  displayName: id.toUpperCase(),
  path: '/models/$id.gguf',
  sizeBytes: 1,
  modifiedAt: DateTime(2026, 1, 1),
);

void main() {
  group('ThinaiMcpServer', () {
    late _FakeBackend backend;
    late ThinaiMcpServer server;
    late McpConnection connection;

    setUp(() async {
      backend = _FakeBackend();
      server = ThinaiMcpServer(backend: backend);
      await server.start();
      connection = McpConnection(
        config: McpConnectionConfig(
          endpoint: Uri.parse('http://127.0.0.1:${server.port}/mcp'),
          accessToken: server.proxySecret,
        ),
      );
      await connection.connect();
    });

    tearDown(() async {
      await connection.disconnect();
      await server.stop();
    });

    test('rejects callers that bypass the API server', () async {
      for (final token in [null, 'wrong']) {
        final direct = McpConnection(
          config: McpConnectionConfig(
            endpoint: Uri.parse('http://127.0.0.1:${server.port}/mcp'),
            accessToken: token,
          ),
        );
        addTearDown(direct.disconnect);
        await expectLater(
          direct.connect(),
          throwsA(isA<McpConnectionException>()),
        );
      }
      expect(backend.chats, isEmpty);
    });

    test(
      'identifies itself and exposes chat and list_models schemas',
      () async {
        expect(connection.serverName, 'Thinai');

        final tools = await connection.listTools();
        expect(
          tools.map((tool) => tool.name),
          containsAll(<String>['chat', 'list_models']),
        );

        final chat = tools.firstWhere((tool) => tool.name == 'chat');
        expect(chat.description, isNotEmpty);
        expect(chat.inputSchema['required'], contains('prompt'));
        final properties = chat.inputSchema['properties'] as Map;
        expect(
          properties.keys,
          containsAll(<String>['prompt', 'system', 'model']),
        );
      },
    );

    test('list_models returns the backend models as JSON', () async {
      final result = await connection.callTool('list_models');

      expect(result.isError, isFalse);
      expect(jsonDecode(result.text), {
        'models': [
          {'id': 'qwen', 'name': 'Qwen'},
        ],
      });
    });

    test('chat forwards prompt, system and model to the backend', () async {
      final result = await connection.callTool(
        'chat',
        arguments: {
          'prompt': 'Hi there',
          'system': 'Be brief.',
          'model': 'qwen',
        },
      );

      expect(result.isError, isFalse);
      expect(result.text, 'hello from model');
      expect(backend.chats.single, {
        'prompt': 'Hi there',
        'system': 'Be brief.',
        'model': 'qwen',
      });
    });

    test('chat rejects an empty prompt without calling the backend', () async {
      final result = await connection.callTool(
        'chat',
        arguments: {'prompt': '   '},
      );

      expect(result.isError, isTrue);
      expect(result.text, contains('prompt'));
      expect(backend.chats, isEmpty);
    });

    test('a backend failure becomes a tool error result', () async {
      backend.error = const McpModelException('No models are downloaded.');

      final result = await connection.callTool(
        'chat',
        arguments: {'prompt': 'Hi'},
      );

      expect(result.isError, isTrue);
      expect(result.text, contains('No models are downloaded.'));
    });
  });

  group('ThinaiMcpModelBackend', () {
    test('maps installed models to ids and display names', () async {
      final backend = ThinaiMcpModelBackend(
        listModels: () async => [_model('qwen'), _model('llama')],
      );

      final models = await backend.listModels();

      expect(models.map((model) => model.id), ['qwen', 'llama']);
      expect(models.map((model) => model.displayName), ['QWEN', 'LLAMA']);
    });

    test(
      'defaults to the first model and forwards system plus prompt',
      () async {
        final model = _model('qwen');
        String? active;
        List<ChatMessage>? seen;
        final backend = ThinaiMcpModelBackend(
          listModels: () async => [model],
          optionsFor: (_) async => const GenerationOptions(),
          setActiveModel: (path) => active = path,
          runChat: (messages, path, options) {
            seen = messages;
            return Stream.fromIterable(const [
              LlmToken(delta: 'Hel', full: 'Hel', done: false),
              LlmToken(delta: 'lo', full: 'Hello', done: true),
            ]);
          },
        );

        final reply = await backend.chat(prompt: 'Hi', system: 'Be brief.');

        expect(reply, 'Hello');
        expect(active, model.path);
        expect(seen!.map((message) => message.role), ['system', 'user']);
        expect(seen!.first.content, 'Be brief.');
        expect(seen!.last.content, 'Hi');
      },
    );

    test(
      'resolves a named model and turns native errors into exceptions',
      () async {
        final model = _model('qwen');
        final backend = ThinaiMcpModelBackend(
          findModel: (id) async => id == 'qwen' ? model : null,
          optionsFor: (_) async => const GenerationOptions(),
          setActiveModel: (_) {},
          runChat: (_, _, _) => Stream.value(
            const LlmToken(
              delta: '',
              full: 'request exceeds the available context size',
              done: true,
              isError: true,
            ),
          ),
        );

        await expectLater(
          backend.chat(prompt: 'Hi', model: 'Qwen'),
          throwsA(
            isA<McpModelException>().having(
              (error) => error.message,
              'message',
              contains('context size'),
            ),
          ),
        );
        await expectLater(
          backend.chat(prompt: 'Hi', model: 'missing'),
          throwsA(isA<McpModelException>()),
        );
      },
    );
  });
}
