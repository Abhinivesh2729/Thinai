/// Runs one chat turn, including any tool rounds it needs.
///
/// The page owns the bubble and the dialog; this owns the state machine:
/// chat, see a `tool_calls` finish, execute the calls, append them, chat
/// again, until the model answers or the round cap is reached.
library;

import 'dart:async';

import '../llm/chat_message.dart';
import '../llm/llm_engine.dart';
import '../mcp/mcp_tool_round.dart';
import 'chat_tool_call.dart';

/// Starts one chat. Matches the subset of `LlmEngine.chat` this driver uses.
typedef ChatStreamFn =
    Stream<LlmToken> Function(
      List<ChatMessage> messages, {
      List<ToolSpec> tools,
      String? toolChoice,
    });

/// What a turn produced, for persistence beside the reply.
class ChatToolTurnResult {
  const ChatToolTurnResult({
    required this.calls,
    required this.text,
    this.cancelled = false,
  });

  final List<ChatToolCall> calls;
  final String text;
  final bool cancelled;
}

class ChatToolTurn {
  ChatToolTurn({
    required ChatStreamFn chat,
    required McpToolRoundRunner runner,
    this.maxRounds = 5,
  }) : _chat = chat,
       _runner = runner;

  final ChatStreamFn _chat;
  final McpToolRoundRunner _runner;

  /// Tool rounds allowed before one final chat without tools.
  final int maxRounds;

  /// Runs the turn over [messages], which is mutated in place so a caller can
  /// keep using it for the rest of the conversation.
  Future<ChatToolTurnResult> run(
    List<ChatMessage> messages, {
    List<ToolSpec> specs = const [],
    void Function(String fullText)? onText,
    bool Function()? cancelled,
  }) async {
    bool stopped() => cancelled?.call() ?? false;

    final calls = <ChatToolCall>[];
    var rounds = 0;
    var tools = specs;
    String? choice = specs.isEmpty ? null : 'auto';
    var last = await _chatOnce(
      messages,
      tools: tools,
      toolChoice: choice,
      onText: onText,
    );

    while (!stopped()) {
      final requested = last.toolCalls;
      final wantsTools =
          last.finishReason == 'tool_calls' &&
          requested != null &&
          requested.isNotEmpty;
      if (!wantsTools) break;

      if (rounds >= maxRounds) {
        // The model kept calling tools. Ask once more with none, so the turn
        // still ends in an answer.
        last = await _chatOnce(
          messages,
          tools: const [],
          toolChoice: null,
          onText: onText,
        );
        break;
      }

      messages.add(
        ChatMessage(
          role: 'assistant',
          content: last.full,
          toolCalls: requested,
        ),
      );
      final outcomes = await _runner.run(requested);
      calls.addAll(outcomes);
      for (final outcome in outcomes) {
        messages.add(
          ChatMessage(
            role: 'tool',
            content: outcome.resultText,
            toolName: outcome.exposedName,
          ),
        );
      }
      rounds++;

      if (stopped()) break;
      last = await _chatOnce(
        messages,
        tools: tools,
        toolChoice: choice,
        onText: onText,
      );
    }

    return ChatToolTurnResult(
      calls: calls,
      text: last.full,
      cancelled: stopped(),
    );
  }

  /// Streams one chat, forwarding cumulative text, and returns its last token.
  Future<LlmToken> _chatOnce(
    List<ChatMessage> messages, {
    required List<ToolSpec> tools,
    required String? toolChoice,
    void Function(String fullText)? onText,
  }) async {
    var last = const LlmToken(delta: '', full: '', done: true);
    await for (final token in _chat(
      messages,
      tools: tools,
      toolChoice: toolChoice,
    )) {
      last = token;
      if (token.full.isNotEmpty) onText?.call(token.full);
    }
    return last;
  }
}
