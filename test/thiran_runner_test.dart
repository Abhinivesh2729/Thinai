import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/llm/llm_engine.dart';
import 'package:local_llm/thiran/thiran_format.dart';
import 'package:local_llm/thiran/thiran_runner.dart';

const _skill = ThiranSkill(
  id: 't',
  records: [
    ThiranRecord('A', [ThiranField.text('v')]),
  ],
  tiny: ThiranTier(
    system: 's',
    template: '{input}',
    examples: [],
    chunkChars: 12,
    maxTokens: 7,
  ),
  full: ThiranTier(system: 'S', template: '{input}', examples: []),
);

/// A model that answers each request from [replies] in turn.
class _Fake {
  _Fake(this.replies);
  final List<String> replies;
  final inputs = <String>[];
  final opts = <GenerationOptions>[];

  Stream<LlmToken> chat(List<ChatMessage> m, GenerationOptions o) async* {
    inputs.add(m.last.content);
    opts.add(o);
    final r = replies.isEmpty ? '' : replies.removeAt(0);
    if (r == '!error') {
      yield const LlmToken(delta: '', full: 'boom', done: true, isError: true);
      return;
    }
    if (r.isNotEmpty) {
      yield LlmToken(
        delta: r.substring(0, 1),
        full: r.substring(0, 1),
        done: false,
      );
    }
    yield LlmToken(delta: '', full: r, done: true);
  }

  ThiranRunner get runner => ThiranRunner(
    chat: chat,
    options: ({required maxTokens, required grammar}) async =>
        GenerationOptions(
          maxTokens: maxTokens,
          grammar: grammar,
          temperature: 0,
        ),
  );
}

void main() {
  test('chunk splits at lines, then at spaces, keeping order', () {
    expect(ThiranRunner.chunk(' short ', 20), ['short']);
    expect(ThiranRunner.chunk('aaa\nbbb\nccc', 8), ['aaa\nbbb', 'ccc']);
    expect(ThiranRunner.chunk('one two three four', 9), [
      'one two',
      'three',
      'four',
    ]);
    expect(ThiranRunner.chunk('abcdefghij', 4), ['abcd', 'efgh', 'ij']);
  });

  test('runs each chunk with the grammar and gathers lines', () async {
    final fake = _Fake(['A | first\n', 'A | second\nA | line\n']);
    final run = await fake.runner.run(
      _skill,
      'first line\nsecond line',
      tier: ThiranTierKind.tiny,
    );
    expect(fake.inputs, ['first line', 'second line']);
    expect(run.lines.map((l) => l['v']), ['first', 'second', 'line']);
    expect(run.raw, hasLength(2));
    expect(fake.opts.first.grammar, _skill.grammar);
    expect(fake.opts.first.maxTokens, 7);
    expect(run.first('A')?['v'], 'first');
    expect(run.first('B'), isNull);
    expect(run.tagged('A'), hasLength(3));
  });

  test(
    'retries once, without examples, when nothing usable comes back',
    () async {
      final fake = _Fake(['nothing', 'A | okay\n']);
      final run = await fake.runner.run(
        _skill,
        'okay then',
        tier: ThiranTierKind.tiny,
      );
      expect(fake.inputs, hasLength(2));
      expect(run.lines.single['v'], 'okay');
    },
  );

  test('a line not drawn from the input is dropped', () async {
    final fake = _Fake(['A | elephant\n', 'A | elephant\n']);
    final run = await fake.runner.run(
      _skill,
      'tiger',
      tier: ThiranTierKind.tiny,
    );
    expect(run.lines, isEmpty);
  });

  test('keeps only finished lines of a reply cut short', () async {
    final fake = _Fake(['A | done\nA | half']);
    final run = await fake.runner.run(
      _skill,
      'done half',
      tier: ThiranTierKind.full,
    );
    expect(run.lines.map((l) => l['v']), ['done']);
  });

  test('explicit pieces replace chunking and blanks are skipped', () async {
    final fake = _Fake(['A | p1\n', 'A | p2\n']);
    final run = await fake.runner.run(
      _skill,
      'ignored',
      tier: ThiranTierKind.tiny,
      pieces: ['p1', ' ', 'p2'],
    );
    expect(fake.inputs, ['p1', 'p2']);
    expect(run.lines, hasLength(2));
  });

  test('an engine error surfaces as an exception', () async {
    final fake = _Fake(['!error']);
    expect(
      () => fake.runner.run(_skill, 'x', tier: ThiranTierKind.tiny),
      throwsStateError,
    );
  });
}
