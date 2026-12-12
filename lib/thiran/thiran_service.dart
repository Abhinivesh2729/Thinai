/// Runs a store entry end to end: the model's lines, then the app's own work
/// on them, into a result a page can show.
library;

import '../llm/generation_settings.dart';
import '../llm/llm_engine.dart';
import '../models_repo/model_store.dart';
import 'skills/contact_skill.dart';
import 'skills/invoice_skill.dart';
import 'skills/letter_skill.dart';
import 'skills/reminder_skill.dart';
import 'skills/spend_skill.dart';
import 'thiran_catalog.dart';
import 'thiran_format.dart';
import 'thiran_runner.dart';

sealed class ThiranOutcome {
  const ThiranOutcome();
}

class InvoiceOutcome extends ThiranOutcome {
  final Invoice invoice;
  const InvoiceOutcome(this.invoice);
}

class SpendOutcome extends ThiranOutcome {
  final List<Txn> txns;
  const SpendOutcome(this.txns);
}

class RemindersOutcome extends ThiranOutcome {
  final List<Reminder> reminders;
  const RemindersOutcome(this.reminders);
}

class ContactOutcome extends ThiranOutcome {
  final Contact contact;
  const ContactOutcome(this.contact);
}

class LetterOutcome extends ThiranOutcome {
  final Letter letter;
  const LetterOutcome(this.letter);
}

class ThiranResult {
  final ThiranOutcome outcome;
  final ThiranTierKind tier;
  final Duration elapsed;

  const ThiranResult(this.outcome, this.tier, this.elapsed);
}

/// A runner on the engine, for [model], with the settings a skill wants:
/// greedy decoding (a skill should answer the same way twice), thinking off,
/// and the user's GPU choice.
ThiranRunner runnerFor(LlmEngine engine, LocalModel model) => ThiranRunner(
  chat: (messages, options) =>
      engine.chat(messages, modelPath: model.path, options: options),
  options: ({required int maxTokens, required String grammar}) =>
      GenerationSettingsStore.instance.optionsFor(
        model,
        requestedContext: kThiranContextSize,
        requestedTemperature: 0,
        requestedThinking: false,
        maxTokens: maxTokens,
        grammar: grammar,
      ),
);

Future<ThiranResult> runEntry(
  ThiranRunner runner,
  ThiranEntry entry,
  String input, {
  required ThiranTierKind tier,
  DateTime? now,
}) async {
  final started = DateTime.now();
  final ThiranOutcome outcome;
  switch (entry.id) {
    case 'spend':
      outcome = SpendOutcome(await runSpend(runner, input, tier: tier));
    case 'invoice':
      final run = await runInvoice(runner, input, tier: tier);
      outcome = InvoiceOutcome(invoiceFrom(run, input, now: now));
    case 'reminders':
      outcome = RemindersOutcome(
        await runReminders(runner, input, tier: tier, now: now),
      );
    default:
      final run = await runner.run(entry.skill, input, tier: tier);
      outcome = switch (entry.id) {
        'contact' => ContactOutcome(contactFrom(run.first, input)),
        'letter' => LetterOutcome(letterFrom(run.first)),
        _ => throw ArgumentError('Unknown skill ${entry.id}'),
      };
  }
  return ThiranResult(outcome, tier, DateTime.now().difference(started));
}
