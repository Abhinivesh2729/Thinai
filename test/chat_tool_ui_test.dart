import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:local_llm/llm/generation_settings.dart';
import 'package:local_llm/llm/llm_engine.dart';
import 'package:local_llm/mcp/mcp_connection.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';
import 'package:local_llm/mcp/mcp_server_registry.dart';
import 'package:local_llm/mcp/mcp_token_store.dart';
import 'package:local_llm/mcp/mcp_tool_grants.dart';
import 'package:local_llm/mcp/mcp_types.dart';
import 'package:local_llm/models_repo/model_store.dart';
import 'package:local_llm/state/providers.dart';
import 'package:local_llm/ui/pages/chat_page.dart';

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

class _FakeConnection extends McpConnection {
  _FakeConnection({required super.config, required this.tools, this.gate});

  final List<McpTool> tools;
  final Future<void>? gate;
  final calls = <String>[];

  @override
  Future<void> connect() async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<List<McpTool>> listTools() async => tools;

  @override
  Future<McpToolResult> callTool(
    String name, {
    Map<String, Object?>? arguments,
  }) async {
    calls.add(name);
    if (gate != null) await gate;
    return const McpToolResult(
      content: [McpContent(type: McpContentType.text, text: 'Sunny, 31°C')],
    );
  }
}

class _FakeEngine implements LlmEngine {
  _FakeEngine(this.script);

  final List<Stream<LlmToken> Function()> script;
  var _next = 0;
  final toolsSeen = <List<ToolSpec>>[];
  final choices = <String?>[];

  @override
  Stream<LlmToken> chat(
    List<ChatMessage> messages, {
    String? modelPath,
    GenerationOptions options = const GenerationOptions(),
    List<ToolSpec> tools = const [],
    String? toolChoice,
    String? mmprojPath,
  }) {
    toolsSeen.add(tools);
    choices.add(toolChoice);
    return script[_next++]();
  }

  @override
  void cancelCurrent() {}

  @override
  void setActiveModel(String? path, {String? projectorPath}) {}

  @override
  bool get visionReady => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeModelStore implements ModelStore {
  _FakeModelStore(this.model);

  final LocalModel model;

  @override
  Future<List<LocalModel>> list() async => [model];

  @override
  Future<LocalModel?> findById(String id) async =>
      model.id == id ? model : null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _tool = McpTool(
  name: 'forecast',
  description: 'Weather for a city',
  inputSchema: {
    'type': 'object',
    'properties': {
      'city': {'type': 'string'},
    },
  },
);

LlmToken _final(
  String full, {
  String? finishReason,
  List<Map<String, dynamic>>? toolCalls,
}) => LlmToken(
  delta: full,
  full: full,
  done: true,
  finishReason: finishReason,
  toolCalls: toolCalls,
);

Stream<LlmToken> _callsForecast() => _callsForecastSaying('Checking.');

Stream<LlmToken> _callsForecastSaying(String preamble) => Stream.value(
  _final(
    preamble,
    finishReason: 'tool_calls',
    toolCalls: [
      {
        'id': 'call_1',
        'type': 'function',
        'function': {
          'name': 'weather__forecast',
          'arguments': '{"city":"Madurai"}',
        },
      },
    ],
  ),
);

Stream<LlmToken> _answers() =>
    Stream.value(_final('It is sunny.', finishReason: 'stop'));

Future<
  ({
    ProviderContainer container,
    _FakeEngine engine,
    _FakeConnection connection,
  })
>
_pump(
  WidgetTester tester, {
  required List<Stream<LlmToken> Function()> script,
  required LocalModel model,
  bool connected = true,
  bool supportsTools = false,
  Future<void>? callGate,
}) async {
  SharedPreferences.setMockInitialValues({'web_search_enabled': false});
  GenerationSettingsStore.instance.resetLoadingForTesting();
  final prefs = await SharedPreferences.getInstance();
  final tokens = _MemoryTokenStore()..values['srv'] = 'token';
  late _FakeConnection connection;
  final registry = McpServerRegistryController(
    tokenStore: tokens,
    connectionFactory: (config) {
      connection = _FakeConnection(
        config: config,
        tools: const [_tool],
        gate: callGate,
      );
      return connection;
    },
  );
  await registry.save(_config, accessToken: 'token');
  if (connected) await registry.setEnabled('srv', consented: true);

  final grants = McpToolGrantsController(prefs: prefs);
  final engine = _FakeEngine(script);
  final container = ProviderContainer(
    overrides: [
      llmEngineProvider.overrideWithValue(engine),
      modelStoreProvider.overrideWithValue(_FakeModelStore(model)),
      mcpServerRegistryProvider.overrideWith((ref) => registry),
      mcpToolGrantsProvider.overrideWith((ref) => grants),
      modelSupportsToolsProvider.overrideWithValue((_) async => supportsTools),
    ],
  );
  addTearDown(container.dispose);
  await container.read(activeModelIdProvider.notifier).set(model);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: ChatPage()),
    ),
  );
  await tester.pump();
  await tester.pump();
  return (container: container, engine: engine, connection: connection);
}

final _config = McpServerConfig(
  id: 'srv',
  name: 'Weather',
  endpoint: Uri.parse('http://127.0.0.1:9999/mcp'),
);

Future<void> _send(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
  await tester.tap(find.byTooltip('Send'));
  await tester.pump();
}

/// Lets the turn's real file reads and streams advance, pumping as it goes.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

/// Waits for the permission dialog to appear.
Future<void> _waitForPermission(WidgetTester tester) async {
  for (var i = 0; i < 100 && find.byType(AlertDialog).evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

void main() {
  testWidgets('a model whose template cannot render tools gets none', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final model = LocalModel(
      id: 'm',
      displayName: 'M',
      path: '/nowhere/m.gguf',
      sizeBytes: 1,
      modifiedAt: DateTime(2026, 1, 1),
    );
    final fake = await _pump(tester, script: [_answers], model: model);

    await _send(tester, 'weather?');
    await _settle(tester);

    expect(fake.engine.toolsSeen.single, isEmpty);
    expect(fake.engine.choices.single, isNull);
    expect(find.textContaining('It is sunny.'), findsOneWidget);
  });

  testWidgets('connected tools run behind the permission dialog', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final model = LocalModel(
      id: 'm',
      displayName: 'M',
      path: '/nowhere/m.gguf',
      sizeBytes: 1,
      modifiedAt: DateTime(2026, 1, 1),
    );
    final gate = Completer<void>();
    final fake = await _pump(
      tester,
      script: [_callsForecast, _answers],
      model: model,
      supportsTools: true,
      callGate: gate.future,
    );

    await _send(tester, 'weather in Madurai?');
    // Let the template be read and the first round start.
    for (var i = 0; i < 300 && fake.engine.toolsSeen.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pump();
    await _waitForPermission(tester);
    expect(find.byType(AlertDialog), findsOneWidget);

    expect(fake.engine.toolsSeen.single.map((s) => s.name), [
      'weather__forecast',
    ]);
    expect(fake.engine.choices.single, 'auto');

    await tester.tap(find.text('Allow once'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Calling forecast on Weather'), findsOneWidget);

    gate.complete();
    await _settle(tester);

    expect(find.textContaining('It is sunny.'), findsOneWidget);
    expect(find.textContaining('Used Weather · forecast'), findsOneWidget);
    expect(fake.engine.toolsSeen, hasLength(2));
  });

  testWidgets('denying a tool runs no call and still answers', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final model = LocalModel(
      id: 'm',
      displayName: 'M',
      path: '/nowhere/m.gguf',
      sizeBytes: 1,
      modifiedAt: DateTime(2026, 1, 1),
    );
    final fake = await _pump(
      tester,
      script: [_callsForecast, _answers],
      model: model,
      supportsTools: true,
    );

    await _send(tester, 'weather in Madurai?');
    for (var i = 0; i < 300 && fake.engine.toolsSeen.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pump();
    await _waitForPermission(tester);
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.text('Deny'));
    await tester.pump();
    await _settle(tester);

    expect(find.textContaining('It is sunny.'), findsOneWidget);
    expect(find.textContaining('Used Weather'), findsNothing);
    expect(fake.engine.toolsSeen, hasLength(2));
  });

  testWidgets('stopping while a tool call is in flight skips the next chat', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final model = LocalModel(
      id: 'm',
      displayName: 'M',
      path: '/nowhere/m.gguf',
      sizeBytes: 1,
      modifiedAt: DateTime(2026, 1, 1),
    );
    final gate = Completer<void>();
    final fake = await _pump(
      tester,
      script: [_callsForecast, _answers],
      model: model,
      supportsTools: true,
      callGate: gate.future,
    );

    await _send(tester, 'weather in Madurai?');
    for (var i = 0; i < 300 && fake.engine.toolsSeen.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pump();
    await _waitForPermission(tester);
    await tester.tap(find.text('Allow once'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Calling forecast on Weather'), findsOneWidget);

    await tester.tap(find.byTooltip('Stop'));
    await tester.pump();

    gate.complete();
    await _settle(tester);

    expect(fake.engine.toolsSeen, hasLength(1));
    expect(fake.connection.calls, ['forecast']);
    expect(find.textContaining('It is sunny.'), findsNothing);
    expect(find.textContaining('Used Weather'), findsNothing);
  });

  testWidgets('stopping while the permission dialog is open closes it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final model = LocalModel(
      id: 'm',
      displayName: 'M',
      path: '/nowhere/m.gguf',
      sizeBytes: 1,
      modifiedAt: DateTime(2026, 1, 1),
    );
    final fake = await _pump(
      tester,
      script: [_callsForecast, _answers],
      model: model,
      supportsTools: true,
    );

    await _send(tester, 'weather in Madurai?');
    for (var i = 0; i < 300 && fake.engine.toolsSeen.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pump();
    await _waitForPermission(tester);
    expect(find.byType(AlertDialog), findsOneWidget);

    final stopButton = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.stop_rounded),
        matching: find.byType(IconButton),
      ),
    );
    stopButton.onPressed!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(AlertDialog), findsNothing);
    await _settle(tester);
    expect(fake.connection.calls, isEmpty);
    expect(fake.engine.toolsSeen, hasLength(1));
  });

  testWidgets('text from every tool round stays in the bubble', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final model = LocalModel(
      id: 'm',
      displayName: 'M',
      path: '/nowhere/m.gguf',
      sizeBytes: 1,
      modifiedAt: DateTime(2026, 1, 1),
    );
    final fake = await _pump(
      tester,
      script: [
        () => _callsForecastSaying('Let me check.'),
        () => _callsForecastSaying('Still checking.'),
        _answers,
      ],
      model: model,
      supportsTools: true,
    );
    await fake.container
        .read(mcpToolGrantsProvider.notifier)
        .grant('srv', 'forecast');

    await _send(tester, 'weather in Madurai?');
    await _settle(tester);

    final content = fake.container
        .read(chatSessionsProvider)
        .activeTurns
        .last
        .content;
    expect(content, 'Let me check.\n\nStill checking.\n\nIt is sunny.');
    expect(find.textContaining('It is sunny.'), findsOneWidget);
  });
}
