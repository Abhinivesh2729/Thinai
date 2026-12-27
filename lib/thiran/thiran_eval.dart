/// The skill check: does a skill beat plain chat on the same model?
///
/// Each case is a real-looking input and the facts a correct result holds.
/// Both ways are scored on those facts:
///
/// * **Plain chat**: the same model, asked in words to do the job, with no
///   grammar or examples. Scored generously: a fact counts if it appears
///   anywhere in the reply, in any reasonable form.
/// * **Skill**: the Thiran skill end to end. Scored strictly: the fact must
///   be in the result's own field, as the app would use it.
///
/// The gap between the two is the skill's worth. The time "now" is fixed so
/// date facts repeat.
library;

import '../llm/llm_engine.dart';
import 'money.dart';
import 'thiran_catalog.dart';
import 'thiran_format.dart';
import 'thiran_runner.dart';
import 'thiran_service.dart';
import 'skills/letter_skill.dart';

/// "Now" for every eval run: Saturday 12 Dec 2026, 10:00.
final kEvalNow = DateTime(2026, 12, 12, 10);

class ThiranCase {
  final String input;

  /// Fact name → expected value.
  final Map<String, String> facts;

  const ThiranCase(this.input, this.facts);
}

class ThiranScore {
  final int hit;
  final int total;
  const ThiranScore(this.hit, this.total);

  double get pct => total == 0 ? 0 : 100 * hit / total;

  ThiranScore operator +(ThiranScore o) =>
      ThiranScore(hit + o.hit, total + o.total);
}

class ThiranCaseResult {
  final ThiranScore baseline;
  final ThiranScore skill;
  final Duration baselineTime;
  final Duration skillTime;

  const ThiranCaseResult(
    this.baseline,
    this.skill,
    this.baselineTime,
    this.skillTime,
  );
}

/// The words plain chat is given for each skill, as someone would ask.
const baselineAsk = {
  'invoice':
      'Make a GST invoice for this order. Give the buyer, each item with '
      'quantity, rate and amount, and the grand total including GST.',
  'spend':
      'These are my bank SMS messages. For each one give the merchant and a '
      'category (Food, Groceries, Shopping, Travel, Fuel, Bills, Rent, Health, '
      'Education, Entertainment, Transfer, Salary, Other), then the total '
      'amount I spent.',
  'reminders':
      'Today is Saturday 12 December 2026, 10:00 am. List every task in this '
      'chat with its exact date and time.',
  'contact':
      'Make a phone contact from this text: name, company, job title, '
      'phone number and email.',
  'letter': 'Write this as a formal letter in Tamil.',
};

String _norm(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[\s,₹]+'), ' ').trim();

/// Generous match for plain chat: the expected value anywhere in [reply].
/// Numbers also match with Indian or plain grouping; dates match in the
/// common written shapes.
bool baselineHas(String reply, String fact, String expected) {
  final r = _norm(reply);
  final e = _norm(expected);
  if (r.contains(e)) return true;
  final n = double.tryParse(expected);
  if (n != null) {
    final forms = {
      formatInr(n),
      formatInr(n).replaceAll('.00', ''),
      n.toStringAsFixed(2),
      n == n.roundToDouble() ? n.toInt().toString() : n.toString(),
    };
    final digits = reply.replaceAll(',', '');
    for (final f in forms) {
      if (digits.contains(f.replaceAll(',', ''))) return true;
    }
  }
  final dt = DateTime.tryParse(expected);
  if (dt != null) {
    const months = [
      'jan',
      'feb',
      'mar',
      'apr',
      'may',
      'jun',
      'jul',
      'aug',
      'sep',
      'oct',
      'nov',
      'dec',
    ];
    final day = dt.day;
    final mon = months[dt.month - 1];
    final hasDay = RegExp(
      '\\b$day(st|nd|rd|th)?\\s+$mon|$mon[a-z]*\\s+$day\\b|\\b$day[/-]${dt.month}\\b|${dt.year}-${dt.month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}',
    ).hasMatch(r);
    return hasDay;
  }
  return false;
}

/// The facts the skill's result actually holds, as strings.
Map<String, String> skillFacts(ThiranOutcome outcome) {
  String num(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
  String iso(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}'
      'T${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  switch (outcome) {
    case InvoiceOutcome(:final invoice):
      return {
        'buyer': invoice.buyer,
        'total': num(invoice.total),
        for (final i in invoice.items) 'item:${_norm(i.name)}': num(i.amount),
      };
    case SpendOutcome(:final txns):
      final spent = txns
          .where((t) => !t.credit)
          .fold<double>(0, (s, t) => s + t.amount);
      return {
        'spent': num(spent),
        for (final t in txns) 'cat:${_norm(t.merchant)}': t.category,
      };
    case RemindersOutcome(:final reminders):
      return {
        for (final r in reminders)
          if (r.at != null) 'task:${_norm(r.title)}': iso(r.at!),
      };
    case ContactOutcome(:final contact):
      return {
        'name': contact.name,
        'company': contact.company,
        'title': contact.title,
        'phone': contact.phones.isEmpty ? '' : contact.phones.first,
        'email': contact.emails.isEmpty ? '' : contact.emails.first,
      };
    case LetterOutcome(:final letter):
      return {'letter': letterDocument(letter, now: kEvalNow)};
  }
}

/// Strict match for the skill: the named field holds the expected value.
/// Facts named `item:`, `cat:` and `task:` match any result key that
/// contains the expected key's words, since a merchant or task may be
/// named a little differently.
bool skillHas(Map<String, String> got, String fact, String expected) {
  final e = _norm(expected);
  if (fact.startsWith('letter')) {
    return _norm(got['letter'] ?? '').contains(e);
  }
  final prefix = fact.contains(':')
      ? fact.substring(0, fact.indexOf(':') + 1)
      : null;
  if (prefix != null) {
    final want = fact.substring(prefix.length);
    for (final entry in got.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final k = entry.key.substring(prefix.length);
      if (k.contains(want) || want.contains(k)) {
        if (_norm(entry.value) == e) return true;
      }
    }
    return false;
  }
  final v = _norm(got[fact] ?? '');
  if (v.isEmpty) return false;
  final a = double.tryParse(v), b = double.tryParse(e);
  if (a != null && b != null) return (a - b).abs() < 0.01;
  return v == e || v.contains(e) || (e.contains(v) && v.length >= 3);
}

ThiranScore scoreBaseline(String reply, ThiranCase c) {
  var hit = 0;
  for (final f in c.facts.entries) {
    // A task fact is about its date; a category fact about its word.
    if (baselineHas(reply, f.key, f.value)) hit++;
  }
  return ThiranScore(hit, c.facts.length);
}

ThiranScore scoreSkill(ThiranOutcome outcome, ThiranCase c) {
  final got = skillFacts(outcome);
  var hit = 0;
  for (final f in c.facts.entries) {
    if (skillHas(got, f.key, f.value)) hit++;
  }
  return ThiranScore(hit, c.facts.length);
}

/// Runs one case both ways on the model behind [runner] and [chat].
Future<ThiranCaseResult> evalCase(
  ThiranEntry entry,
  ThiranCase c, {
  required ThiranRunner runner,
  required ThiranChat chat,
  required GenerationOptions baselineOptions,
  required ThiranTierKind tier,
}) async {
  final t0 = DateTime.now();
  var reply = '';
  await for (final token in chat([
    ChatMessage(
      role: 'user',
      content: '${baselineAsk[entry.id]}\n\n${c.input}',
    ),
  ], baselineOptions)) {
    if (token.isError) break;
    reply = token.full;
    if (token.done) break;
  }
  final t1 = DateTime.now();
  final result = await runEntry(
    runner,
    entry,
    c.input,
    tier: tier,
    now: kEvalNow,
  );
  final t2 = DateTime.now();
  return ThiranCaseResult(
    scoreBaseline(reply, c),
    scoreSkill(result.outcome, c),
    t1.difference(t0),
    t2.difference(t1),
  );
}

ThiranTierKind tierKindNamed(String name) =>
    ThiranTierKind.values.firstWhere((t) => t.name == name);
