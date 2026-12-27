import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/llm/llm_engine.dart';
import 'package:local_llm/models_repo/model_store.dart';
import 'package:local_llm/thiran/skills/contact_skill.dart';
import 'package:local_llm/thiran/thiran_actions.dart';
import 'package:local_llm/thiran/thiran_catalog.dart';
import 'package:local_llm/thiran/thiran_runner.dart';
import 'package:local_llm/ui/pages/thiran/thiran_check_page.dart';
import 'package:local_llm/ui/pages/thiran/thiran_run_page.dart';
import 'package:local_llm/ui/pages/thiran/thiran_store_page.dart';

final _model = LocalModel(
  id: 'tiny',
  displayName: 'gemma-3-270m.gguf',
  path: '/x/tiny.gguf',
  sizeBytes: 300 << 20,
  modifiedAt: DateTime(2026),
);

/// Answers with the reply registered for the skill whose template the
/// request uses; plain chat gets [chatReply].
const _replies = {
  'Order:':
      'TO | Ravi Traders\nITEM | jute bags | 50 | 40\nITEM | cotton bags | 20 | 65\nGST | 5\n',
  'SMS:': 'TXN | Zomato | Food\n',
  'Chat:': 'TASK | Send the quotation | tomorrow 5pm\nTASK | Think | someday\n',
  'Text:':
      'NAME | R. Meena\nCOMPANY | Kongu Eco Bags\nTITLE | Purchase Head\nCITY | Erode\n',
  'Ask:':
      'KIND | leave\nTO | HM\nFROM | Kavin\nREASON | fever\nDAYS | 2\nSTART | Monday\n',
};
const _chatReply = 'Sure! The total is 3465.';

Stream<LlmToken> _fakeChat(List<ChatMessage> m, GenerationOptions o) async* {
  final last = m.last.content;
  var reply = _chatReply;
  for (final e in _replies.entries) {
    if (last.startsWith(e.key)) reply = e.value;
  }
  yield LlmToken(delta: reply, full: reply, done: true);
}

class _FakeActions extends ThiranActions {
  final calls = <String>[];
  bool succeed = true;

  @override
  Future<bool> addToCalendar(String title, DateTime at) async {
    calls.add('calendar:$title');
    return succeed;
  }

  @override
  Future<bool> saveContact(Contact c) async {
    calls.add('contact:${c.name}');
    return succeed;
  }

  @override
  Future<void> shareText(String name, String content, String mime) async {
    calls.add('text:$name');
  }

  @override
  Future<void> sharePdf(String name, RenderRepaintBoundary boundary) async {
    calls.add('pdf:$name');
  }
}

Widget _app(Widget home, {LocalModel? model, _FakeActions? actions}) =>
    ProviderScope(
      overrides: [
        thiranModelProvider.overrideWith((ref) async => model),
        thiranRunnerProvider.overrideWithValue(
          (m) => ThiranRunner(
            chat: _fakeChat,
            options: ({required maxTokens, required grammar}) async =>
                const GenerationOptions(),
          ),
        ),
        thiranBaselineProvider.overrideWithValue(
          (m) =>
              (chat: _fakeChat, options: () async => const GenerationOptions()),
        ),
        thiranActionsProvider.overrideWithValue(actions ?? _FakeActions()),
      ],
      child: MaterialApp(home: home),
    );

Future<void> _runSkill(
  WidgetTester tester,
  String id,
  _FakeActions actions,
) async {
  // Tall enough that a whole result fits, so buttons are never under the
  // edge of the screen.
  tester.view.physicalSize = const Size(900, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    _app(
      ThiranRunPage(entry: thiranEntry(id)!),
      model: _model,
      actions: actions,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('thiran.example')));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('thiran.run')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('thiran.done')), findsOneWidget);
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('store lists the five skills and opens one', (tester) async {
    await tester.pumpWidget(_app(const ThiranStorePage(), model: _model));
    await tester.pumpAndSettle();
    for (final e in thiranCatalog) {
      expect(find.text(e.title), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('thiran.store.invoice')));
    await tester.pumpAndSettle();
    expect(find.byType(ThiranRunPage), findsOneWidget);
    expect(find.text('Tiny-model mode'), findsOneWidget);
  });

  testWidgets('without a model the page says so and cannot run', (
    tester,
  ) async {
    await tester.pumpWidget(_app(ThiranRunPage(entry: thiranEntry('letter')!)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('thiran.noModel')), findsOneWidget);
    final run = tester.widget<ButtonStyleButton>(
      find.byKey(const ValueKey('thiran.run')),
    );
    expect(run.onPressed, isNull);
  });

  testWidgets('invoice: totals and PDF share', (tester) async {
    final actions = _FakeActions();
    await _runSkill(tester, 'invoice', actions);
    expect(find.textContaining('Ravi Traders'), findsWidgets);
    expect(find.text('3,465.00'), findsOneWidget);
    expect(
      find.textContaining('Three Thousand Four Hundred Sixty Five'),
      findsOneWidget,
    );
    await tester.tap(find.text('jute bags'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '50'), '60');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('2,400.00'), findsOneWidget);
    await _tapKey(tester, 'thiran.invoice.share');
    expect(actions.calls.single, startsWith('pdf:INV-'));
  });

  testWidgets('spend: totals by category and CSV', (tester) async {
    final actions = _FakeActions();
    await _runSkill(tester, 'spend', actions);
    expect(find.byKey(const ValueKey('thiran.spend.spent')), findsOneWidget);
    expect(find.text('₹45,000.00'), findsOneWidget);
    await _tapKey(tester, 'thiran.spend.csv');
    expect(actions.calls, ['text:spends.csv']);
  });

  testWidgets('reminders: calendar, ics, and a failing calendar', (
    tester,
  ) async {
    final actions = _FakeActions();
    await _runSkill(tester, 'reminders', actions);
    // Rows are sorted by date, and which of "tomorrow" and "Monday" comes
    // first depends on the day the test runs.
    final quotation = find.descendant(
      of: find.widgetWithText(ListTile, 'Send the quotation'),
      matching: find.byIcon(Icons.event_rounded),
    );
    expect(find.text('Send the quotation'), findsOneWidget);
    await tester.tap(quotation);
    await tester.pumpAndSettle();
    expect(actions.calls, ['calendar:Send the quotation']);
    actions.succeed = false;
    await tester.tap(quotation);
    await tester.pumpAndSettle();
    expect(find.text('No calendar app found'), findsOneWidget);
    await _tapKey(tester, 'thiran.reminders.ics');
    expect(actions.calls.last, 'text:reminders.ics');
  });

  testWidgets('contact: fields, save and vCard', (tester) async {
    final actions = _FakeActions();
    await _runSkill(tester, 'contact', actions);
    expect(find.text('R. Meena'), findsOneWidget);
    expect(find.text('+919443056789'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('thiran.contact.name')),
      'Meena R',
    );
    await _tapKey(tester, 'thiran.contact.save');
    expect(actions.calls, ['contact:Meena R']);
    actions.succeed = false;
    await _tapKey(tester, 'thiran.contact.save');
    expect(find.text('No contacts app found'), findsOneWidget);
    await tester.tap(find.text('Share vCard'));
    await tester.pumpAndSettle();
    expect(actions.calls.last, 'text:Meena_R.vcf');
  });

  testWidgets('letter: Tamil text, edits and PDF', (tester) async {
    final actions = _FakeActions();
    await _runSkill(tester, 'letter', actions);
    final letter = find.byKey(const ValueKey('thiran.letter.text'));
    expect(tester.widget<Text>(letter).data, contains('காய்ச்சல் காரணமாக'));
    await tester.enterText(find.widgetWithText(TextFormField, '2'), '4');
    await tester.pump();
    expect(tester.widget<Text>(letter).data, contains('4 நாட்கள்'));
    await _tapKey(tester, 'thiran.letter.share');
    expect(actions.calls, ['pdf:letter.pdf']);
    await tester.tap(find.text('Copy text'));
    await tester.pumpAndSettle();
    expect(find.text('Copied'), findsOneWidget);
  });

  testWidgets('skill check scores both ways and shows the gain', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(const ThiranCheckPage(casesPerSkill: 1), model: _model),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('thiran.check.run')));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);
    expect(find.byKey(const ValueKey('thiran.check.table')), findsOneWidget);
    // Plain chat only ever says "3465": one invoice fact, nothing else.
    expect(find.text('Invoice maker (1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('thiran.check.copy')), findsOneWidget);
  });
}
