import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:local_llm/state/providers.dart';
import 'package:local_llm/ui/pages/chat_history_page.dart';

import 'helpers/fonts.dart';

/// One stored conversation: id, minutes since it was last touched, and turns.
typedef _Chat = (String, int, List<(String, String)>);

String _stored(List<_Chat> chats) {
  final now = DateTime.now();
  return jsonEncode({
    'activeId': null,
    'conversations': [
      for (final c in chats)
        {
          'id': c.$1,
          'updatedAt': now
              .subtract(Duration(minutes: c.$2))
              .millisecondsSinceEpoch,
          'turns': [
            for (final t in c.$3) {'role': t.$1, 'content': t.$2},
          ],
        },
    ],
  });
}

Future<ProviderContainer> _pump(WidgetTester tester, List<_Chat> chats) async {
  SharedPreferences.setMockInitialValues({'chat_sessions_v1': _stored(chats)});
  final container = ProviderContainer();
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: ChatHistoryPage()),
    ),
  );
  // Let the controller read its stored conversations.
  await tester.pump();
  await tester.pump();
  return container;
}

String? _titleOf(ProviderContainer c, String id) => c
    .read(chatSessionsProvider)
    .conversations
    .firstWhere((e) => e.id == id)
    .customTitle;

void main() {
  setUpAll(loadRoboto);

  const day = 24 * 60;

  group('date sections', () {
    testWidgets('chats are grouped by how long ago they were touched', (
      tester,
    ) async {
      // Tall enough that the lazy list builds every section.
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(tester, [
        ('t', 1, [('user', 'Just now')]),
        ('y', 1 * day, [('user', 'A day ago')]),
        ('w', 4 * day, [('user', 'This week')]),
        ('m', 20 * day, [('user', 'This month chat')]),
        ('o', 90 * day, [('user', 'Long ago')]),
      ]);

      // Headers are drawn upper-case.
      expect(find.text('TODAY'), findsOneWidget);
      expect(find.text('YESTERDAY'), findsOneWidget);
      expect(find.text('PREVIOUS 7 DAYS'), findsOneWidget);
      expect(find.text('THIS MONTH'), findsOneWidget);
      expect(find.text('OLDER'), findsOneWidget);
    });

    testWidgets('a section with no chats has no header', (tester) async {
      await _pump(tester, [
        ('t', 1, [('user', 'Just now')]),
      ]);

      expect(find.text('TODAY'), findsOneWidget);
      expect(find.text('YESTERDAY'), findsNothing);
      expect(find.text('OLDER'), findsNothing);
    });

    testWidgets('each row shows its message count', (tester) async {
      await _pump(tester, [
        ('a', 1, [('user', 'Hi'), ('assistant', 'Hello')]),
        ('b', 2, [('user', 'Solo')]),
      ]);

      expect(find.textContaining('2 messages'), findsOneWidget);
      expect(find.textContaining('1 message'), findsOneWidget);
    });
  });

  group('search', () {
    final chats = <_Chat>[
      ('a', 1, [('user', 'What is a GGUF?'), ('assistant', 'A file format')]),
      ('b', 2, [('user', 'Explain embeddings')]),
    ];

    testWidgets('filters by title, ignoring case', (tester) async {
      await _pump(tester, chats);

      await tester.enterText(find.byType(TextField), 'EMBED');
      await tester.pump();

      expect(find.text('Explain embeddings'), findsOneWidget);
      expect(find.text('What is a GGUF?'), findsNothing);
    });

    testWidgets('also matches the preview line', (tester) async {
      await _pump(tester, chats);

      await tester.enterText(find.byType(TextField), 'file format');
      await tester.pump();

      expect(find.text('What is a GGUF?'), findsOneWidget);
      expect(find.text('Explain embeddings'), findsNothing);
    });

    testWidgets('says so when nothing matches', (tester) async {
      await _pump(tester, chats);

      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pump();

      expect(find.text('No chats for "zzz"'), findsOneWidget);
      expect(find.text('What is a GGUF?'), findsNothing);
    });

    testWidgets('the clear button brings every chat back', (tester) async {
      await _pump(tester, chats);
      expect(
        find.byIcon(Icons.close_rounded),
        findsNothing,
        reason: 'nothing to clear yet',
      );

      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump();

      expect(find.text('What is a GGUF?'), findsOneWidget);
      expect(find.text('Explain embeddings'), findsOneWidget);
      expect(find.byIcon(Icons.close_rounded), findsNothing);
    });
  });

  group('rename', () {
    final chats = <_Chat>[
      ('a', 1, [('user', 'Alpha')]),
      ('b', 2, [('user', 'Beta')]),
    ];

    testWidgets('the pencil opens a dialog holding the current title', (
      tester,
    ) async {
      await _pump(tester, chats);

      await tester.tap(find.byIcon(Icons.edit_outlined).first);
      await tester.pumpAndSettle();

      expect(find.text('Rename chat'), findsWidgets);
      expect(find.widgetWithText(TextField, 'Alpha'), findsOneWidget);
    });

    testWidgets('saving stores the new title and shows it', (tester) async {
      final container = await _pump(tester, chats);

      await tester.tap(find.byIcon(Icons.edit_outlined).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '  Renamed  ');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(_titleOf(container, 'a'), 'Renamed');
      expect(find.text('Renamed'), findsOneWidget);
      expect(find.text('Alpha'), findsNothing);
    });

    testWidgets('long-pressing a row renames it too', (tester) async {
      final container = await _pump(tester, chats);

      await tester.longPress(find.text('Beta'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Second');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(_titleOf(container, 'b'), 'Second');
    });

    testWidgets('an empty title is ignored', (tester) async {
      final container = await _pump(tester, chats);

      await tester.tap(find.byIcon(Icons.edit_outlined).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '   ');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(_titleOf(container, 'a'), isNull);
      expect(find.text('Alpha'), findsOneWidget);
    });

    testWidgets('cancel leaves the title alone', (tester) async {
      final container = await _pump(tester, chats);

      await tester.tap(find.byIcon(Icons.edit_outlined).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Nope');
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(_titleOf(container, 'a'), isNull);
      expect(find.text('Alpha'), findsOneWidget);
    });
  });

  group('delete', () {
    final chats = <_Chat>[
      ('a', 1, [('user', 'Alpha')]),
      ('b', 2, [('user', 'Beta')]),
    ];

    testWidgets('cancelling the confirmation keeps the chat', (tester) async {
      final container = await _pump(tester, chats);

      await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(container.read(chatSessionsProvider).conversations, hasLength(2));
    });

    testWidgets('swiping a row away asks first', (tester) async {
      await _pump(tester, chats);

      await tester.drag(find.text('Alpha'), const Offset(-600, 0));
      await tester.pumpAndSettle();

      expect(find.text('Delete this chat?'), findsOneWidget);
    });

    testWidgets('a swipe deletes after one confirmation', (tester) async {
      final container = await _pump(tester, chats);

      await tester.drag(find.text('Alpha'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(
        find.text('Delete this chat?'),
        findsNothing,
        reason: 'no second prompt',
      );
      final left = container.read(chatSessionsProvider).conversations;
      expect(left.map((c) => c.id), ['b']);
    });

    testWidgets('declining a swipe puts the row back', (tester) async {
      final container = await _pump(tester, chats);

      await tester.drag(find.text('Alpha'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(container.read(chatSessionsProvider).conversations, hasLength(2));
      expect(find.text('Alpha'), findsOneWidget);
    });

    testWidgets('Delete all asks first, then clears the list', (tester) async {
      final container = await _pump(tester, chats);

      await tester.tap(find.byIcon(Icons.delete_sweep_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Delete all chats?'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Delete all'));
      await tester.pumpAndSettle();

      expect(container.read(chatSessionsProvider).conversations, isEmpty);
      expect(find.text('No chats yet'), findsOneWidget);
    });

    testWidgets('cancelling Delete all keeps every chat', (tester) async {
      final container = await _pump(tester, chats);

      await tester.tap(find.byIcon(Icons.delete_sweep_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(container.read(chatSessionsProvider).conversations, hasLength(2));
    });
  });
}
