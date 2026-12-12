import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/llm/llm_engine.dart';
import 'package:local_llm/thiran/thiran_catalog.dart';
import 'package:local_llm/thiran/thiran_format.dart';
import 'package:local_llm/thiran/thiran_runner.dart';

const _skill = ThiranSkill(
  id: 't',
  maxLines: 3,
  records: [
    ThiranRecord('ITEM', [ThiranField.text('name'), ThiranField.number('qty')]),
    ThiranRecord('KIND', [
      ThiranField.choice('value', ['a', 'b']),
    ]),
  ],
  tiny: ThiranTier(
    system: 's',
    template: 'In: {input}',
    examples: [ThiranExample('x', 'ITEM | x | 1\n')],
    chunkChars: 20,
  ),
  full: ThiranTier(system: 'S', template: '{input}', examples: []),
);

void main() {
  group('grammar', () {
    test('declares one rule per record and field', () {
      final g = _skill.grammar;
      expect(g, contains('root ::= line+'));
      expect(g, contains('line ::= r0 | r1'));
      expect(g, contains(r'r0 ::= "ITEM" " | " r0f0 " | " r0f1 "\n"'));
      expect(g, contains('r0f0 ::= txt'));
      expect(g, contains('r0f1 ::= num'));
      expect(g, contains('r1f0 ::= "a" | "b"'));
      expect(g, contains('txt ::='));
      expect(g, contains('num ::='));
    });

    test('every shipped skill has a grammar for each record', () {
      for (final e in thiranCatalog) {
        final g = e.skill.grammar;
        for (var i = 0; i < e.skill.records.length; i++) {
          expect(g, contains('r$i ::='), reason: e.id);
        }
      }
    });

    test('every shipped example parses against its own skill', () {
      for (final e in thiranCatalog) {
        for (final tier in [e.skill.tiny, e.skill.full]) {
          for (final ex in tier.examples) {
            final lines = e.skill.parse(ex.output);
            expect(
              lines.length,
              ex.output.trim().split('\n').length,
              reason: '${e.id}: ${ex.output}',
            );
          }
        }
      }
    });

    test('tiny tier prompts stay small', () {
      for (final e in thiranCatalog) {
        final msgs = ThiranRunner.messagesFor(e.skill.tiny, 'x');
        final chars = msgs.fold<int>(0, (s, m) => s + m.content.length);
        // About 200 tokens of frame and examples at most.
        expect(chars, lessThan(700), reason: e.id);
      }
    });
  });

  group('parse', () {
    test('reads declared lines and skips the rest', () {
      final lines = _skill.parse(
        'Sure! Here you go:\nITEM | rice | 3\nkind | B\nNOPE | x\nITEM | soap | two\n',
      );
      expect(lines.map((l) => l.toString()), ['ITEM rice | 3', 'KIND b']);
      expect(lines.first['name'], 'rice');
      expect(lines.first.number('qty'), 3);
      expect(lines.first['missing'], '');
    });

    test('reads loose numbers and a last field holding a pipe', () {
      const s = ThiranSkill(
        id: 'p',
        records: [
          ThiranRecord('X', [
            ThiranField.number('n'),
            ThiranField.text('rest'),
          ]),
        ],
        tiny: ThiranTier(system: '', template: '', examples: []),
        full: ThiranTier(system: '', template: '', examples: []),
      );
      final l = s.parse('X | ₹1,250.50 | a | b').single;
      expect(l['n'], '1250.5');
      expect(l['rest'], 'a | b');
      expect(s.parse('X | 40.0 | y').single['n'], '40');
    });

    test('drops lines with empty fields and stops at maxLines', () {
      expect(_skill.parse('ITEM |  | 3'), isEmpty);
      expect(_skill.parse('ITEM | a'), isEmpty);
      final many = List.filled(6, 'ITEM | a | 1').join('\n');
      expect(_skill.parse(many), hasLength(3));
    });

    test('parseLooseNumber', () {
      expect(parseLooseNumber('Rs. 40/-'), 40);
      expect(parseLooseNumber('none'), isNull);
    });
  });

  group('json', () {
    test('round-trips every shipped skill', () {
      for (final e in thiranCatalog) {
        final json = jsonDecode(jsonEncode(e.skill.toJson()));
        final back = ThiranSkill.fromJson(json as Map<String, dynamic>);
        expect(back.grammar, e.skill.grammar, reason: e.id);
        expect(back.tiny.examples.length, e.skill.tiny.examples.length);
        expect(back.full.template, e.skill.full.template);
        expect(back.maxLines, e.skill.maxLines);
      }
    });

    test('rejects another format version', () {
      expect(() => ThiranSkill.fromJson({'thiran': 99}), throwsFormatException);
    });

    test('field defaults', () {
      final f = ThiranField.fromJson({'name': 'n', 'type': 'weird'});
      expect(f.type, ThiranFieldType.text);
      final t = ThiranTier.fromJson({
        'system': 's',
        'template': 't',
        'examples': [],
      });
      expect(t.maxTokens, 160);
      expect(t.chunkChars, 900);
    });
  });

  test('thiranEntry finds by id', () {
    expect(thiranEntry('invoice')?.title, 'Invoice maker');
    expect(thiranEntry('nope'), isNull);
    expect(thiranCatalog, hasLength(5));
  });

  test('tier follows model size', () {
    expect(tierForModelBytes(300 << 20), ThiranTierKind.tiny);
    expect(tierForModelBytes(2500 << 20), ThiranTierKind.full);
    expect(_skill.tier(ThiranTierKind.full).system, 'S');
  });

  test('messagesFor sends examples as earlier turns', () {
    final m = ThiranRunner.messagesFor(_skill.tiny, ' hi ');
    expect(m.map((e) => e.role), ['system', 'user', 'assistant', 'user']);
    expect(m.last.content, 'In: hi');
    expect(m[1].content, 'In: x');
    expect(m, isA<List<ChatMessage>>());
  });
}
