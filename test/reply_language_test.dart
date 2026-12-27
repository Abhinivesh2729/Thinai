import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:local_llm/chat/system_prompt.dart';
import 'package:local_llm/state/providers.dart';
import 'package:local_llm/ui/pages/settings_page.dart';

const _tamilLine =
    'Always reply in Tamil (தமிழ்) unless the user asks for another language.';
const _englishLine =
    'Always reply in English unless the user asks for another language.';

/// What a chat is sent with [prefs] stored on a phone set to [phone].
Future<String> _sent(Map<String, Object> prefs, {String phone = 'en'}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final container = ProviderContainer(
    overrides: [systemLanguageCodeProvider.overrideWithValue(phone)],
  );
  addTearDown(container.dispose);
  return container.read(chatSystemPromptProvider)();
}

void main() {
  group('chatSystemPromptProvider', () {
    test(
      'sends the app default untouched until a language is picked',
      () async {
        expect(await _sent({}), kDefaultSystemPrompt);
        expect(await _sent({}, phone: 'ta'), kDefaultSystemPromptTamil);
      },
    );

    test('an English app can reply in Tamil', () async {
      expect(
        await _sent({'chat_reply_language': 'tamil'}),
        '$kDefaultSystemPrompt\n\n$_tamilLine',
      );
    });

    test('a Tamil app can reply in English', () async {
      final sent = await _sent({'chat_reply_language': 'english'}, phone: 'ta');
      expect(sent, '$kDefaultSystemPrompt\n\n$_englishLine');
      expect(sent, isNot(contains('Tamil')));
    });

    test('holds for a prompt the user wrote, or cleared', () async {
      expect(
        await _sent({
          'chat_reply_language': 'tamil',
          'chat_system_prompt_v1': 'Be brief.',
        }),
        'Be brief.\n\n$_tamilLine',
      );
      expect(
        await _sent({
          'chat_reply_language': 'tamil',
          'chat_system_prompt_v1': '',
        }),
        _tamilLine,
      );
    });

    test('an unknown stored value means same as app', () async {
      expect(
        await _sent({'chat_reply_language': 'klingon'}),
        kDefaultSystemPrompt,
      );
    });
  });

  testWidgets('Appearance settings saves the reply language', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppearanceSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reply language'), findsOneWidget);
    await tester.tap(find.text('Same as app'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('தமிழ்').last);
    await tester.pumpAndSettle();

    expect(container.read(replyLanguageProvider), ReplyLanguage.tamil);
    // The app itself stays in English.
    expect(container.read(appLanguageProvider), AppLanguage.system);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('chat_reply_language'), 'tamil');
  });
}
