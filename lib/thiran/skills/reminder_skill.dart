/// Chat → reminders: a pasted WhatsApp chat → tasks with real dates.
library;

import '../date_resolver.dart';
import '../thiran_format.dart';
import '../thiran_runner.dart';

const reminderSkill = ThiranSkill(
  id: 'reminders',
  maxLines: 12,
  records: [
    ThiranRecord('TASK', [ThiranField.text('what'), ThiranField.text('when')]),
  ],
  tiny: ThiranTier(
    system: 'List each thing to do and when.',
    template: 'Chat:\n{input}',
    maxTokens: 200,
    chunkChars: 800,
    examples: [
      ThiranExample(
        'Ravi: send the quotation by tomorrow 5pm\n'
            'Me: ok\n'
            'Ravi: also call Suresh on Friday about the bags',
        'TASK | Send the quotation to Ravi | tomorrow 5pm\n'
            'TASK | Call Suresh about the bags | Friday\n',
      ),
      ThiranExample(
        'Amma: doctor appointment 15 Dec 10:30 am, dont forget\n'
            'Anu: pay school fees before 20th',
        'TASK | Doctor appointment | 15 Dec 10:30 am\n'
            'TASK | Pay school fees | 20th\n',
      ),
    ],
  ),
  full: ThiranTier(
    system:
        'Read the chat and list every task, meeting or payment someone has '
        'to do. Write what it is as a short action, and when, copied as '
        'written in the chat (for example "tomorrow 5pm" or "Friday").',
    template: 'Chat:\n{input}',
    maxTokens: 300,
    chunkChars: 1600,
    examples: [
      ThiranExample(
        'Ravi: send the quotation by tomorrow 5pm\n'
            'Me: ok\n'
            'Ravi: also call Suresh on Friday about the bags',
        'TASK | Send the quotation to Ravi | tomorrow 5pm\n'
            'TASK | Call Suresh about the bags | Friday\n',
      ),
    ],
  ),
);

/// Chat lines that mention a day or time, each asked about on its own. A
/// tiny model given one short line has nothing to mix up; given a whole chat
/// it may drop tasks or blend two into one. Falls back to the whole chat
/// when no line names a time.
List<String> reminderPieces(String chat, DateTime now) {
  final lines = [
    for (final l in chat.split('\n'))
      if (l.trim().isNotEmpty && resolveWhen(l, now) != null) l.trim(),
  ];
  return lines.isEmpty ? [chat] : lines;
}

/// Runs the skill one chat line at a time and dates each task from its own
/// line. The app chose the line because it names a time, so the whole line
/// ("supplier meeting on Monday 11am") is a better source for the date than
/// the model's copy of it, which a tiny model often shortens to "11am".
Future<List<Reminder>> runReminders(
  ThiranRunner runner,
  String chat, {
  required ThiranTierKind tier,
  DateTime? now,
}) async {
  final at = now ?? DateTime.now();
  final out = <Reminder>[];
  final seen = <String>{};
  for (final piece in reminderPieces(chat, at)) {
    final run = await runner.run(
      reminderSkill,
      piece,
      tier: tier,
      pieces: [piece],
    );
    final lineTime = resolveWhen(piece, at);
    final tasks = run.tagged('TASK').toList();
    for (final l in tasks) {
      if (!seen.add(l['what'].toLowerCase())) continue;
      final when = lineTime ?? resolveWhen(l['when'], at);
      out.add(Reminder(l['what'], l['when'], when, selected: when != null));
    }
    // The line names a time but the model gave nothing usable: keep the line
    // itself, without the sender's name, so no dated task is lost. The user
    // sees it and can shorten the title.
    if (tasks.isEmpty && lineTime != null) {
      final title = piece.replaceFirst(RegExp(r'^[^:]{1,30}:\s*'), '');
      if (seen.add(title.toLowerCase())) {
        out.add(Reminder(title, title, lineTime));
      }
    }
  }
  _sortReminders(out);
  return out;
}

void _sortReminders(List<Reminder> list) => list.sort((a, b) {
  if (a.at == null) return b.at == null ? 0 : 1;
  if (b.at == null) return -1;
  return a.at!.compareTo(b.at!);
});

class Reminder {
  String title;
  String whenText;
  DateTime? at;
  bool selected;

  Reminder(this.title, this.whenText, this.at, {this.selected = true});
}

/// Lines with a time the app could resolve come first, earliest first; tasks
/// with no resolvable time stay, unselected, for the user to date by hand.
List<Reminder> remindersFrom(ThiranRun run, {DateTime? now}) {
  final at = now ?? DateTime.now();
  final seen = <String>{};
  final out = <Reminder>[];
  for (final l in run.tagged('TASK')) {
    final key = l['what'].toLowerCase();
    if (!seen.add(key)) continue;
    final when = resolveWhen(l['when'], at);
    out.add(Reminder(l['what'], l['when'], when, selected: when != null));
  }
  _sortReminders(out);
  return out;
}

String _icsTime(DateTime t) {
  final u = t.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${u.year}${two(u.month)}${two(u.day)}T'
      '${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
}

String _icsText(String s) => s
    .replaceAll(r'\', r'\\')
    .replaceAll(';', r'\;')
    .replaceAll(',', r'\,')
    .replaceAll('\n', r'\n');

/// An iCalendar file with one 30-minute event per dated reminder, each with
/// an alert 15 minutes before.
String remindersIcs(List<Reminder> reminders, {DateTime? now}) {
  final stamp = _icsTime(now ?? DateTime.now());
  final b = StringBuffer()
    ..writeln('BEGIN:VCALENDAR')
    ..writeln('VERSION:2.0')
    ..writeln('PRODID:-//Thinai//Thiran reminders//EN');
  var i = 0;
  for (final r in reminders) {
    final at = r.at;
    if (at == null || !r.selected) continue;
    b
      ..writeln('BEGIN:VEVENT')
      ..writeln('UID:thinai-${at.millisecondsSinceEpoch}-${i++}@thinai.app')
      ..writeln('DTSTAMP:$stamp')
      ..writeln('DTSTART:${_icsTime(at)}')
      ..writeln('DTEND:${_icsTime(at.add(const Duration(minutes: 30)))}')
      ..writeln('SUMMARY:${_icsText(r.title)}')
      ..writeln('BEGIN:VALARM')
      ..writeln('ACTION:DISPLAY')
      ..writeln('DESCRIPTION:${_icsText(r.title)}')
      ..writeln('TRIGGER:-PT15M')
      ..writeln('END:VALARM')
      ..writeln('END:VEVENT');
  }
  b.writeln('END:VCALENDAR');
  return b.toString();
}
