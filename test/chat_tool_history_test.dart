import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/chat/chat_tool_call.dart';
import 'package:local_llm/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

ChatToolCall _call({String result = 'ok'}) => ChatToolCall(
  serverId: 's1',
  serverName: 'Docs',
  toolName: 'search',
  exposedName: 'docs__search',
  arguments: {'query': 'dart'},
  resultText: result,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a turn round-trips its tool calls', () {
    final turn = ChatTurn(
      role: 'assistant',
      content: 'It is sunny.',
      toolRound: [_call()],
    );

    final decoded = ChatTurn.fromJson(turn.toJson());

    expect(decoded, isNotNull);
    expect(decoded!.toolRound, hasLength(1));
    expect(decoded.toolRound.single.toolName, 'search');
    expect(decoded.toolRound.single.arguments, {'query': 'dart'});
    expect(decoded.content, 'It is sunny.');
  });

  test('a turn without tools omits the key', () {
    const turn = ChatTurn(role: 'user', content: 'hi');

    expect(turn.toJson().containsKey('toolRound'), isFalse);
    expect(ChatTurn.fromJson(turn.toJson())!.toolRound, isEmpty);
  });

  test('malformed tool records are skipped, the turn is kept', () {
    final decoded = ChatTurn.fromJson({
      'role': 'assistant',
      'content': 'answer',
      'toolRound': [
        {'serverId': 1},
        _call().toJson(),
      ],
    });

    expect(decoded, isNotNull);
    expect(decoded!.toolRound, hasLength(1));
  });

  test('withContent and withSources keep the tool round', () {
    final turn = ChatTurn(
      role: 'assistant',
      content: 'a',
      toolRound: [_call()],
    );

    expect(turn.withContent('b').toolRound, hasLength(1));
    expect(turn.withSources(const []).toolRound, hasLength(1));
    expect(turn.withToolRound(const []).toolRound, isEmpty);
  });

  test('attaching a round replaces the reply turn\'s records', () {
    final controller = ChatSessionsController();
    controller.startExchange('weather?');
    controller.updateLast('It is sunny.');

    controller.attachToolRound([_call()]);

    final turn = controller.state.active!.turns.last;
    expect(turn.content, 'It is sunny.');
    expect(turn.toolRound, hasLength(1));
  });

  test('attaching with no exchange does nothing', () {
    final controller = ChatSessionsController();

    controller.attachToolRound([_call()]);

    expect(controller.state.active, isNull);
  });

  test('tool result text counts toward the history budget', () async {
    final longResult = 'x' * 130000;
    final conversation = ChatConversation(
      id: 'c1',
      updatedAt: DateTime(2026),
      turns: [
        const ChatTurn(role: 'user', content: 'old question'),
        ChatTurn(
          role: 'assistant',
          content: 'answer',
          toolRound: [_call(result: longResult)],
        ),
      ],
    );
    SharedPreferences.setMockInitialValues({
      'chat_sessions_v1': jsonEncode({
        'conversations': [conversation.toJson()],
      }),
    });

    final controller = ChatSessionsController();
    await Future<void>.delayed(Duration.zero);
    // Let the async load finish.
    await Future<void>.delayed(const Duration(milliseconds: 10));

    final turns = controller.state.conversations.single.turns;
    // The oversized turn is kept (it is the newest), the older one is not.
    expect(turns, hasLength(1));
    expect(turns.single.toolRound, hasLength(1));
  });
}
