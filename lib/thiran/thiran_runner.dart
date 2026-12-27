/// Runs a Thiran skill against the on-device model.
library;

import 'dart:async';

import '../llm/llm_engine.dart';
import 'thiran_format.dart';

/// Models at or under this file size get the `tiny` tier. 1.2 GB covers every
/// 1B model at Q8 and every model up to about 2B at Q4, which is where small
/// models stop following a short instruction reliably.
const int kTinyTierMaxBytes = 1200 * 1024 * 1024;

/// Context window asked for when a skill runs. llama.cpp splits `n_ctx`
/// between fllama's parallel slots, so one request sees a quarter of this;
/// every tier's prompt, one chunk of input and the reply fit inside that.
const int kThiranContextSize = 4096;

ThiranTierKind tierForModelBytes(int sizeBytes) =>
    sizeBytes <= kTinyTierMaxBytes ? ThiranTierKind.tiny : ThiranTierKind.full;

/// Sends messages to a model. [LlmEngine.chat] in the app, a fake in tests.
typedef ThiranChat =
    Stream<LlmToken> Function(
      List<ChatMessage> messages,
      GenerationOptions options,
    );

/// Builds the options for one request, given what the skill needs.
typedef ThiranOptions =
    Future<GenerationOptions> Function({
      required int maxTokens,
      required String grammar,
    });

class ThiranRun {
  final ThiranTierKind tier;
  final List<ThiranLine> lines;

  /// The model's raw replies, one per chunk, for the skill check and for
  /// debugging a skill.
  final List<String> raw;
  final Duration elapsed;

  const ThiranRun({
    required this.tier,
    required this.lines,
    required this.raw,
    required this.elapsed,
  });

  Iterable<ThiranLine> tagged(String tag) => lines.where((l) => l.tag == tag);

  /// The first line with [tag], or null.
  ThiranLine? first(String tag) {
    for (final l in lines) {
      if (l.tag == tag) return l;
    }
    return null;
  }
}

class ThiranRunner {
  ThiranRunner({required this.chat, required this.options});

  final ThiranChat chat;
  final ThiranOptions options;

  /// The messages one request sends: the frame, the worked examples as
  /// earlier turns, then [input] in the tier's template.
  static List<ChatMessage> messagesFor(ThiranTier tier, String input) => [
    ChatMessage(role: 'system', content: tier.system),
    for (final e in tier.examples) ...[
      ChatMessage(role: 'user', content: _fill(tier.template, e.input)),
      ChatMessage(role: 'assistant', content: e.output),
    ],
    ChatMessage(role: 'user', content: _fill(tier.template, input)),
  ];

  static String _fill(String template, String input) =>
      template.replaceAll('{input}', input.trim());

  /// Pieces of [input] no longer than [max] characters, split at line breaks
  /// (a line longer than [max] is cut at a space). Order is kept.
  static List<String> chunk(String input, int max) {
    final text = input.trim();
    if (text.length <= max) return [text];
    final out = <String>[];
    final buf = StringBuffer();
    void flush() {
      final s = buf.toString().trim();
      if (s.isNotEmpty) out.add(s);
      buf.clear();
    }

    for (var line in text.split('\n')) {
      while (line.length > max) {
        var cut = line.lastIndexOf(' ', max);
        if (cut <= 0) cut = max;
        flush();
        out.add(line.substring(0, cut).trim());
        line = line.substring(cut).trim();
      }
      if (buf.length + line.length + 1 > max) flush();
      buf.writeln(line);
    }
    flush();
    return out;
  }

  /// Runs [skill] over [input], one request per chunk, and gathers the
  /// lines. [pieces], when given, replaces chunking: each piece runs on its
  /// own (the spend skill sends one SMS per request).
  Future<ThiranRun> run(
    ThiranSkill skill,
    String input, {
    required ThiranTierKind tier,
    List<String>? pieces,
  }) async {
    final started = DateTime.now();
    final t = skill.tier(tier);
    final parts = pieces ?? chunk(input, t.chunkChars);
    final lines = <ThiranLine>[];
    final raw = <String>[];
    for (final part in parts) {
      if (part.trim().isEmpty) continue;
      List<ThiranLine> read(String reply) => [
        for (final l in skill.parse(reply))
          if (!skill.grounded || skill.isGrounded(l, part)) l,
      ];
      var reply = await _ask(skill, t, part);
      var parsed = read(reply);
      // Nothing usable: an engine hiccup, a reply cut short, or only copies
      // of an example. One retry without the examples, then move on.
      if (parsed.isEmpty) {
        reply = await _ask(skill, t, part, examples: false);
        parsed = read(reply);
      }
      raw.add(reply);
      lines.addAll(parsed);
    }
    return ThiranRun(
      tier: tier,
      lines: lines,
      raw: raw,
      elapsed: DateTime.now().difference(started),
    );
  }

  Future<String> _ask(
    ThiranSkill skill,
    ThiranTier tier,
    String input, {
    bool examples = true,
  }) async {
    final opts = await options(
      maxTokens: tier.maxTokens,
      grammar: skill.grammar,
    );
    final messages = examples
        ? messagesFor(tier, input)
        : messagesFor(
            ThiranTier(
              system: tier.system,
              template: tier.template,
              examples: const [],
            ),
            input,
          );
    var full = '';
    await for (final token in chat(messages, opts)) {
      if (token.isError) throw StateError(token.full);
      full = token.full;
      if (token.done) break;
    }
    // A reply cut at maxTokens ends mid-line; keep only finished lines.
    final end = full.lastIndexOf('\n');
    return end < 0 ? full : full.substring(0, end + 1);
  }
}
