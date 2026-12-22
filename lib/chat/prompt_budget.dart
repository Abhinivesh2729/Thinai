/// Keeps a conversation inside the context window it is about to be sent to.
///
/// llama.cpp refuses a prompt longer than the window outright ("request
/// exceeds the available context size"), so a chat that has grown past it —
/// or one that just had its window turned down — would fail every message
/// from then on. Trimming here keeps it answering: the oldest exchanges go
/// first, since they matter least to the next reply, and what the model is
/// being asked right now, with whatever it was given to answer from, stays.
library;

import 'dart:convert';

import '../llm/chat_message.dart';

/// Characters per token assumed when estimating. Deliberately low — English
/// runs nearer 4, but code, numbers and non-Latin scripts such as Tamil run
/// far lower, and an estimate that reads long only trims a little early.
const double kCharsPerToken = 3.2;

/// Tokens held back for the reply, and for the chat template's own markup.
const int kMinReplyReserve = 512;

/// Rough token count for [text].
int estimateTokens(String text) => (text.length / kCharsPerToken).ceil();

/// Messages that fit in [contextSize] tokens with room left for a reply.
///
/// In order of what gives way: whole earlier turns, oldest first; then the
/// system message and the final user turn are shortened from the end of their
/// bodies, the system message first. The final user turn always survives in
/// some form, since without it there is nothing to answer.
List<ChatMessage> fitToContext(
  List<ChatMessage> messages,
  int contextSize, {
  int? replyReserve,
  int extraTokens = 0,
}) {
  if (messages.isEmpty) return messages;
  final reserve =
      replyReserve ??
      (contextSize ~/ 4 > kMinReplyReserve
          ? contextSize ~/ 4
          : kMinReplyReserve);
  final budget = contextSize - reserve - extraTokens;
  if (budget <= 0) {
    final lastUser = messages.lastIndexWhere((m) => m.role == 'user');
    return [lastUser < 0 ? messages.last : messages[lastUser]];
  }

  int cost(List<ChatMessage> list) => list.fold(
    0,
    (sum, m) =>
        sum +
        estimateTokens(m.content) +
        (m.toolCalls == null ? 0 : estimateTokens(jsonEncode(m.toolCalls))) +
        8,
  );

  final result = [...messages];
  bool over() => cost(result) > budget;
  if (!over()) return result;

  int firstDroppable() => result.first.role == 'system' ? 1 : 0;

  // A call message and the results that answer it are one unit: a template
  // renders a tool message only against the assistant turn that asked for it,
  // so half of the pair is worse than neither.
  void removeAt(int index) {
    final message = result.removeAt(index);
    if (message.toolCalls == null) return;
    while (index < result.length && result[index].role == 'tool') {
      result.removeAt(index);
    }
  }

  // 1. Earlier turns, oldest first, stopping before the last user message so
  //    the question being answered is never dropped. The leading system
  //    message and the final message are never dropped here.
  while (over()) {
    final start = firstDroppable();
    final lastUser = result.lastIndexWhere((m) => m.role == 'user');
    final boundary = lastUser < 0 ? result.length - 1 : lastUser;
    if (start >= boundary) break;
    removeAt(start);
    // A reply left without the question it answered reads to the model as
    // the start of the conversation; drop it too.
    final next = firstDroppable();
    final pinned = result.lastIndexWhere((m) => m.role == 'user');
    final nextBoundary = pinned < 0 ? result.length - 1 : pinned;
    if (next < nextBoundary &&
        next < result.length &&
        result[next].role == 'assistant') {
      removeAt(next);
    }
  }
  if (!over()) return result;

  // 2. Tool rounds in the current turn, oldest first, keeping the newest one
  //    paired with the question still on the table.
  while (over()) {
    final lastUser = result.lastIndexWhere((m) => m.role == 'user');
    final from = lastUser < 0 ? 0 : lastUser + 1;
    final rounds = <int>[
      for (var i = from; i < result.length; i++)
        if (result[i].role == 'assistant' && result[i].toolCalls != null) i,
    ];
    if (rounds.length <= 1) break;
    removeAt(rounds.first);
  }
  if (!over()) return result;

  // 3. Shorten what is left, system message first, then trailing messages
  //    from the end while keeping the last user question intact as long as
  //    possible.
  void shortenAt(int index, {required bool canRemove}) {
    final excess = cost(result) - budget;
    if (excess <= 0 || index < 0 || index >= result.length) return;
    final message = result[index];
    final keepChars =
        message.content.length - (excess * kCharsPerToken).ceil() - 1;
    if (keepChars <= 0 && canRemove && result.length > 1) {
      result.removeAt(index);
      return;
    }
    result[index] = ChatMessage(
      role: message.role,
      content: _shorten(message.content, keepChars),
      toolCalls: message.toolCalls,
      toolName: message.toolName,
    );
  }

  if (over() && result.first.role == 'system') {
    shortenAt(0, canRemove: result.length > 1);
  }
  if (!over()) return result;

  final lastUser = result.lastIndexWhere((m) => m.role == 'user');
  final pinned = lastUser < 0 ? result.length - 1 : lastUser;
  for (var i = result.length - 1; i > pinned && over(); i--) {
    shortenAt(i, canRemove: false);
  }
  if (!over()) return result;

  // If the question alone fits, drop trailing tool data — whose call payload
  // cannot be shortened — before trimming the question itself.
  if (pinned < result.length - 1) {
    final withoutTrailing = result.sublist(0, pinned + 1);
    if (cost(withoutTrailing) <= budget) return withoutTrailing;
  }

  shortenAt(pinned, canRemove: false);
  if (!over()) return result;

  // Still over: a trailing call payload is too large to shorten, so drop
  // whole calls and their results from the tail, never the question.
  while (over() && pinned < result.length - 1) {
    final last = result.length - 1;
    if (result[last].role == 'tool') {
      final call = result.lastIndexWhere(
        (m) => m.role == 'assistant' && m.toolCalls != null,
        last - 1,
      );
      if (call > pinned) {
        removeAt(call);
        continue;
      }
    }
    result.removeAt(last);
  }
  return result;
}

/// Cuts from the middle of a long user turn rather than its end: a prompt
/// built from reference material followed by the question keeps the question.
String _shorten(String text, int keep) {
  if (keep >= text.length) return text;
  if (keep < 64) return text.substring(text.length - (keep < 0 ? 0 : keep));
  const marker = '\n…[trimmed to fit the context window]…\n';
  final tail = keep ~/ 3;
  final head = keep - tail - marker.length;
  if (head <= 0) return text.substring(text.length - keep);
  return text.substring(0, head) + marker + text.substring(text.length - tail);
}
