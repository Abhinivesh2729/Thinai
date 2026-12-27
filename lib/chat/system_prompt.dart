/// The system prompt every chat opens with, as the user wrote it.
///
/// Chat only. API clients send their own system message, and one of ours
/// slipped in ahead of it would change answers a laptop script was tuned
/// against.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/providers.dart';

/// What chats are told when nobody has changed it. Short on purpose: the
/// small models this app runs follow a line or two well and drift on a page.
const String kDefaultSystemPrompt =
    'You are Thinai, a helpful AI assistant that runs privately on the '
    "user's phone. Answer clearly and concisely, and say so when you are not "
    'sure.';

/// The default while the app is in Tamil. The instruction itself stays in
/// English: the small models this app runs follow an English instruction to
/// answer in Tamil more reliably than the same instruction written in Tamil.
const String kDefaultSystemPromptTamil =
    'You are Thinai, a helpful AI assistant that runs privately on the '
    "user's phone. Always reply in Tamil (தமிழ்) unless the user asks for "
    'another language. Answer clearly and concisely, and say so when you are '
    'not sure.';

/// The language chat replies in. [app] follows the UI: Tamil UI, Tamil replies.
enum ReplyLanguage {
  app(null),
  english('Always reply in English unless the user asks for another language.'),
  tamil(
    'Always reply in Tamil (தமிழ்) unless the user asks for another language.',
  );

  const ReplyLanguage(this.instruction);

  /// Added after the system prompt when the user picked this language. In
  /// English for the same reason as [kDefaultSystemPromptTamil].
  final String? instruction;

  /// [prompt] with [instruction], so the choice also holds for a prompt the
  /// user wrote.
  String applyTo(String prompt) =>
      [if (prompt.trim().isNotEmpty) prompt, ?instruction].join('\n\n');
}

/// Persists the reply language picked in Settings.
class ReplyLanguageController extends StateNotifier<ReplyLanguage> {
  ReplyLanguageController() : super(ReplyLanguage.app) {
    _loading = _load();
  }

  static const _key = 'chat_reply_language';

  late final Future<void> _loading;

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state =
        ReplyLanguage.values.asNameMap()[prefs.getString(_key)] ??
        ReplyLanguage.app;
  }

  /// The choice once the stored one has been read.
  Future<ReplyLanguage> current() async {
    await _loading;
    return state;
  }

  Future<void> set(ReplyLanguage language) async {
    await _loading;
    state = language;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, language.name);
  }
}

final replyLanguageProvider =
    StateNotifierProvider<ReplyLanguageController, ReplyLanguage>(
      (ref) => ReplyLanguageController(),
    );

/// The default for the UI language in use.
String defaultSystemPromptFor({required bool tamil}) =>
    tamil ? kDefaultSystemPromptTamil : kDefaultSystemPrompt;

const _kSystemPromptKey = 'chat_system_prompt_v1';

/// Holds the prompt. An empty prompt is allowed and means "send none", which
/// leaves the model's own template default in charge.
class SystemPromptController extends StateNotifier<String> {
  SystemPromptController({bool tamil = false})
    : defaultPrompt = defaultSystemPromptFor(tamil: tamil),
      super(defaultSystemPromptFor(tamil: tamil)) {
    _loading = _load();
  }

  /// What [reset] goes back to. Follows the UI language, so a user who never
  /// touched the prompt gets Tamil replies once the app is in Tamil.
  final String defaultPrompt;

  late final Future<void> _loading;

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    // Absent means never changed, so the default applies and follows any
    // later change to it rather than being frozen at first launch.
    final stored = prefs.getString(_kSystemPromptKey);
    if (stored != null) state = stored;
  }

  /// The prompt once the stored one has been read. A message sent in the
  /// first moments after launch must not go out with the default in place of
  /// the user's own.
  Future<String> current() async {
    await _loading;
    return state;
  }

  bool get isDefault => state == defaultPrompt;

  Future<void> set(String value) async {
    await _loading;
    if (value == defaultPrompt) return reset();
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSystemPromptKey, value);
  }

  Future<void> reset() async {
    await _loading;
    state = defaultPrompt;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kSystemPromptKey);
  }
}

final systemPromptProvider =
    StateNotifierProvider<SystemPromptController, String>(
      (ref) => SystemPromptController(
        // A picked reply language brings its own instruction, which the Tamil
        // default would repeat or contradict.
        tamil:
            ref.watch(isTamilUiProvider) &&
            ref.watch(replyLanguageProvider) == ReplyLanguage.app,
      ),
    );

/// The system prompt a chat is sent: the user's prompt plus the reply language.
final chatSystemPromptProvider = Provider<Future<String> Function()>(
  (ref) => () async {
    // Read the language first: it decides which default prompt applies.
    final language = await ref.read(replyLanguageProvider.notifier).current();
    final prompt = await ref.read(systemPromptProvider.notifier).current();
    return language.applyTo(prompt);
  },
);
