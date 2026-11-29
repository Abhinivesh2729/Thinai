import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/ui/widgets/markdown_text.dart';

const _base = TextStyle(fontSize: 14, color: Color(0xFF111111));

TextSpan _parse(String source) => buildMarkdownSpan(
  source,
  base: _base,
  codeBackground: const Color(0x11000000),
  muted: const Color(0xFF666666),
);

/// Flattens the span tree to (text, style) pairs, dropping empties, so a test
/// can assert on what the user actually sees.
List<(String, TextStyle?)> _flatten(InlineSpan span) {
  final out = <(String, TextStyle?)>[];
  void walk(InlineSpan s) {
    if (s is! TextSpan) return;
    if (s.text != null && s.text!.isNotEmpty) out.add((s.text!, s.style));
    for (final child in s.children ?? const <InlineSpan>[]) {
      walk(child);
    }
  }

  walk(span);
  return out;
}

String _plain(String source) =>
    _flatten(_parse(source)).map((e) => e.$1).join();

TextStyle? _styleOf(String source, String text) {
  for (final part in _flatten(_parse(source))) {
    if (part.$1 == text) return part.$2;
  }
  return null;
}

void main() {
  group('emphasis', () {
    test('bold loses its asterisks and gains weight', () {
      expect(_plain('a **training** b'), 'a training b');
      expect(
        _styleOf('a **training** b', 'training')?.fontWeight,
        FontWeight.w700,
      );
    });

    test('underscore bold works too', () {
      expect(_plain('__loud__'), 'loud');
      expect(_styleOf('__loud__', 'loud')?.fontWeight, FontWeight.w700);
    });

    test('single asterisks italicise', () {
      expect(_plain('an *aside* here'), 'an aside here');
      expect(_styleOf('an *aside* here', 'aside')?.fontStyle, FontStyle.italic);
    });

    test('bold nests inside italics', () {
      expect(_plain('*soft **hard** soft*'), 'soft hard soft');
      final hard = _styleOf('*soft **hard** soft*', 'hard');
      expect(hard?.fontWeight, FontWeight.w700);
      expect(hard?.fontStyle, FontStyle.italic);
    });

    test('identifiers with underscores are left alone', () {
      expect(_plain('call model_store_path now'), 'call model_store_path now');
      expect(
        _plain('snake_case and file_name.dart'),
        'snake_case and file_name.dart',
      );
    });

    test('an unterminated marker stays literal', () {
      // Happens constantly mid-stream, when only half the bold has arrived.
      expect(_plain('a **partial'), 'a **partial');
    });

    test('bare asterisks are not treated as markup', () {
      expect(_plain('2 * 3 * 4'), '2 * 3 * 4');
    });
  });

  group('code', () {
    test('inline code drops its backticks and goes monospace', () {
      expect(_plain('run `flutter test` now'), 'run flutter test now');
      expect(
        _styleOf('run `flutter test` now', 'flutter test')?.fontFamily,
        'monospace',
      );
    });

    test('markup inside inline code is not interpreted', () {
      expect(_plain('`a **b** c`'), 'a **b** c');
    });

    test('a fenced block keeps its lines and drops the fences', () {
      const source = 'before\n```dart\nvar x = 1;\n```\nafter';
      expect(_plain(source), 'before\nvar x = 1;\nafter');
      expect(_styleOf(source, 'var x = 1;')?.fontFamily, 'monospace');
    });
  });

  group('blocks', () {
    test('headings lose their hashes and get heavier', () {
      expect(_plain('## Training'), 'Training');
      final style = _styleOf('## Training', 'Training');
      expect(style?.fontWeight, FontWeight.w800);
      expect(style!.fontSize!, greaterThan(14));
    });

    test('bullets become real bullets', () {
      expect(_plain('- one\n- two'), '•  one\n•  two');
    });

    test('numbered lists keep their numbers', () {
      expect(_plain('1. first\n2. second'), '1. first\n2. second');
    });

    test('task boxes render as boxes', () {
      expect(_plain('- [x] done\n- [ ] todo'), '☑  done\n☐  todo');
    });

    test('a quote is marked and muted', () {
      expect(_plain('> mind this'), '┃ mind this');
      expect(_styleOf('> mind this', 'mind this')?.fontStyle, FontStyle.italic);
    });

    test('link labels survive, the target does not show', () {
      expect(
        _plain('see [the docs](https://example.invalid/x)'),
        'see the docs',
      );
    });

    test('plain prose is untouched', () {
      const prose = 'Neural networks learn from data.\nThat is all.';
      expect(_plain(prose), prose);
    });

    test('blank lines between paragraphs are preserved', () {
      expect(_plain('one\n\ntwo'), 'one\n\ntwo');
    });
  });

  group('more markup', () {
    test('a rule becomes a line of dashes', () {
      expect(_plain('above\n---\nbelow'), 'above\n${'─' * 12}\nbelow');
      expect(_plain('___'), '─' * 12);
    });

    test('strikethrough keeps the text and strikes it', () {
      expect(_plain('was ~~wrong~~ now'), 'was wrong now');
      expect(
        _styleOf('was ~~wrong~~ now', 'wrong')?.decoration,
        TextDecoration.lineThrough,
      );
    });

    test('a link label is underlined', () {
      expect(
        _styleOf('[docs](https://example.invalid)', 'docs')?.decoration,
        TextDecoration.underline,
      );
    });

    test('heading levels shrink as they go down', () {
      double size(String s, String text) => _styleOf(s, text)!.fontSize!;
      expect(size('# A', 'A'), greaterThan(size('## B', 'B')));
      expect(size('## B', 'B'), greaterThan(size('### C', 'C')));
      expect(size('###### F', 'F'), 14);
    });

    test('indented bullets, tasks and numbers keep their indent', () {
      expect(_plain('  - nested'), '  •  nested');
      expect(_plain('  - [x] nested'), '  ☑  nested');
      expect(_plain('  3) nested'), '  3. nested');
    });

    test('a tilde fence is dropped like a backtick fence', () {
      expect(_plain('a\n~~~\nx\n~~~\nb'), 'a\nx\nb');
    });

    test('strikethrough inside bold inside italics survives', () {
      expect(_plain('*a **b ~~c~~** d*'), 'a b c d');
    });

    test('pathological nesting terminates and keeps the words', () {
      final text = _plain('*${'*a ' * 8}${' a*' * 8}*');
      expect(text.replaceAll('*', '').replaceAll(' ', ''), 'a' * 16);
    });

    test('a streaming cursor adds one widget span at the end', () {
      final span = buildMarkdownSpan(
        'hi',
        base: _base,
        codeBackground: const Color(0x11000000),
        muted: const Color(0xFF666666),
        streamingCursor: true,
        cursorColor: const Color(0xFF00FF00),
      );
      expect(span.children!.last, isA<WidgetSpan>());
    });
  });

  group('code cards', () {
    Future<void> pump(
      WidgetTester tester,
      String data, {
      bool streaming = false,
      bool selectable = true,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MarkdownText(
                data: data,
                style: _base,
                streamingCursor: streaming,
                selectable: selectable,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('a fenced block gets a card with its language and code', (
      tester,
    ) async {
      await pump(tester, 'intro\n```dart\nvar x = 1;\n```\noutro');
      expect(find.text('DART'), findsOneWidget);
      expect(find.text('Copy'), findsOneWidget);
      expect(
        find.textContaining('var x = 1;', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('intro', findRichText: true), findsOneWidget);
      expect(find.textContaining('outro', findRichText: true), findsOneWidget);
    });

    testWidgets('a fence with no language is labelled CODE', (tester) async {
      await pump(tester, '```\nplain\n```');
      expect(find.text('CODE'), findsOneWidget);
    });

    testWidgets('a tilde fence also makes a card', (tester) async {
      await pump(tester, '~~~py\nprint(1)\n~~~');
      expect(find.text('PY'), findsOneWidget);
    });

    testWidgets('an unclosed fence still shows its code', (tester) async {
      await pump(tester, 'text\n```js\nlet a = 1;');
      expect(find.text('JS'), findsOneWidget);
      expect(
        find.textContaining('let a = 1;', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('an unclosed fence shows a cursor while streaming', (
      tester,
    ) async {
      await pump(tester, '```js\nlet a = 1;', streaming: true);
      expect(find.byType(FadeTransition), findsWidgets);
      // The cursor animation repeats, so settle is not an option.
      await tester.pump(const Duration(milliseconds: 700));
    });

    testWidgets('streaming prose renders as plain Text, not selectable', (
      tester,
    ) async {
      await pump(tester, 'typing', streaming: true);
      expect(find.byType(SelectableText), findsNothing);
      await tester.pump(const Duration(milliseconds: 700));
    });

    testWidgets('selectable false renders as plain Text', (tester) async {
      await pump(tester, 'static', selectable: false);
      expect(find.byType(SelectableText), findsNothing);
      expect(find.textContaining('static', findRichText: true), findsOneWidget);
    });

    testWidgets('tapping Copy puts the code on the clipboard, then resets', (
      tester,
    ) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await pump(tester, '```sh\nls -la\n```');
      await tester.tap(find.text('Copy'));
      await tester.pump();
      expect(copied, 'ls -la');
      expect(find.text('Copied!'), findsOneWidget);
      expect(find.text('Copy'), findsNothing);

      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Copy'), findsOneWidget);
      expect(find.text('Copied!'), findsNothing);
    });
  });

  testWidgets('renders selectable text without exploding', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarkdownText(
            data: '# Title\n\nSome **bold** and `code`.\n\n- a\n- b',
            style: _base,
          ),
        ),
      ),
    );
    expect(find.byType(SelectableText), findsOneWidget);
  });
}
