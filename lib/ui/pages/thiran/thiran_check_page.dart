import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../llm/generation_settings.dart';
import '../../../llm/llm_engine.dart';
import '../../../models_repo/model_store.dart';
import '../../../state/providers.dart';
import '../../../thiran/thiran_catalog.dart';
import '../../../thiran/thiran_eval.dart';
import '../../../thiran/thiran_eval_cases.dart';
import '../../../thiran/thiran_runner.dart';
import 'thiran_run_page.dart';
import 'thiran_text.dart';

/// Plain chat for the skill check: the loaded model, asked in words. Greedy
/// so a run repeats, capped so a rambling reply cannot stall the check.
final thiranBaselineProvider =
    Provider<
      ({ThiranChat chat, Future<GenerationOptions> Function() options})
      Function(LocalModel)
    >(
      (ref) =>
          (model) => (
            chat: (messages, options) => ref
                .read(llmEngineProvider)
                .chat(messages, modelPath: model.path, options: options),
            options: () => GenerationSettingsStore.instance.optionsFor(
              model,
              requestedContext: kThiranContextSize,
              requestedTemperature: 0,
              requestedThinking: false,
              maxTokens: 256,
            ),
          ),
    );

/// Runs every eval case with and without its skill on the loaded model and
/// shows the gap. The proof that a skill earns its place.
class ThiranCheckPage extends ConsumerStatefulWidget {
  const ThiranCheckPage({super.key, this.casesPerSkill});

  /// Limits the run, for a quick look or a test. Null runs all.
  final int? casesPerSkill;

  @override
  ConsumerState<ThiranCheckPage> createState() => _ThiranCheckPageState();
}

class _Row {
  ThiranScore baseline = const ThiranScore(0, 0);
  ThiranScore skill = const ThiranScore(0, 0);
  Duration baselineTime = Duration.zero;
  Duration skillTime = Duration.zero;
  int cases = 0;
}

class _ThiranCheckPageState extends ConsumerState<ThiranCheckPage> {
  final _rows = <String, _Row>{};
  bool _running = false;
  bool _stop = false;
  String _status = '';
  String? _modelName;

  Future<void> _run() async {
    final model = await ref.read(thiranModelProvider.future);
    if (model == null || _running) return;
    final runner = ref.read(thiranRunnerProvider)(model);
    final base = ref.read(thiranBaselineProvider)(model);
    final baseOptions = await base.options();
    final tier = tierForModelBytes(model.sizeBytes);
    setState(() {
      _running = true;
      _stop = false;
      _rows.clear();
      _modelName = model.displayName;
    });
    try {
      for (final entry in thiranCatalog) {
        final cases = thiranEvalCases[entry.id] ?? const [];
        final n = widget.casesPerSkill ?? cases.length;
        final row = _rows[entry.id] = _Row();
        for (var i = 0; i < n && i < cases.length; i++) {
          if (_stop || !mounted) return;
          setState(() => _status = '${entry.title}: ${i + 1}/$n');
          final r = await evalCase(
            entry,
            cases[i],
            runner: runner,
            chat: base.chat,
            baselineOptions: baseOptions,
            tier: tier,
          );
          if (!mounted) return;
          setState(() {
            row.baseline += r.baseline;
            row.skill += r.skill;
            row.baselineTime += r.baselineTime;
            row.skillTime += r.skillTime;
            row.cases++;
          });
        }
      }
      if (mounted) setState(() => _status = tr(context, 'Done', 'முடிந்தது'));
    } on Object catch (e) {
      if (mounted) setState(() => _status = '$e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  String _markdown() {
    final b = StringBuffer()
      ..writeln('Model: ${_modelName ?? '-'}')
      ..writeln()
      ..writeln(
        '| Skill | Cases | Plain chat | With skill | Gain | Chat s/case | Skill s/case |',
      )
      ..writeln('|---|---|---|---|---|---|---|');
    var allBase = const ThiranScore(0, 0), allSkill = const ThiranScore(0, 0);
    for (final e in thiranCatalog) {
      final r = _rows[e.id];
      if (r == null || r.cases == 0) continue;
      allBase += r.baseline;
      allSkill += r.skill;
      b.writeln(
        '| ${e.title} | ${r.cases} | ${r.baseline.pct.toStringAsFixed(0)}% '
        '| ${r.skill.pct.toStringAsFixed(0)}% '
        '| ${(r.skill.pct - r.baseline.pct) >= 0 ? '+' : ''}${(r.skill.pct - r.baseline.pct).toStringAsFixed(0)} '
        '| ${(r.baselineTime.inMilliseconds / 1000 / r.cases).toStringAsFixed(1)} '
        '| ${(r.skillTime.inMilliseconds / 1000 / r.cases).toStringAsFixed(1)} |',
      );
    }
    b.writeln(
      '| **All** | | **${allBase.pct.toStringAsFixed(0)}%** | **${allSkill.pct.toStringAsFixed(0)}%** '
      '| **+${(allSkill.pct - allBase.pct).toStringAsFixed(0)}** | | |',
    );
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final model = ref.watch(thiranModelProvider).valueOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(context, 'Skill check', 'திறன் சோதனை')),
        actions: [
          if (_rows.isNotEmpty && !_running)
            IconButton(
              key: const ValueKey('thiran.check.copy'),
              tooltip: tr(context, 'Copy table', 'அட்டவணையை நகலெடு'),
              icon: const Icon(Icons.copy_rounded),
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: _markdown())),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            tr(
              context,
              'Runs each skill\'s test cases twice on ${model?.displayName ?? 'the loaded model'}: '
                  'once as plain chat, once with the skill. Scores are the share of '
                  'facts each gets right.',
              'ஒவ்வொரு திறனின் சோதனைகளையும் இரண்டு முறை இயக்கும்: சாதாரண '
                  'சாட்டாக, பிறகு திறனுடன். மதிப்பெண் = சரியான தகவல்களின் சதவீதம்.',
            ),
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              FilledButton.icon(
                key: const ValueKey('thiran.check.run'),
                onPressed: model == null || _running ? null : _run,
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(tr(context, 'Run check', 'சோதனை இயக்கு')),
              ),
              const SizedBox(width: 8),
              if (_running)
                OutlinedButton(
                  onPressed: () => setState(() => _stop = true),
                  child: Text(tr(context, 'Stop', 'நிறுத்து')),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(_status, key: const ValueKey('thiran.check.status')),
          const SizedBox(height: 12),
          if (_rows.isNotEmpty)
            Table(
              key: const ValueKey('thiran.check.table'),
              columnWidths: const {0: FlexColumnWidth(3)},
              children: [
                TableRow(
                  children: [
                    Text(
                      tr(context, 'Skill', 'திறன்'),
                      style: theme.textTheme.labelLarge,
                    ),
                    Text(
                      tr(context, 'Chat', 'சாட்'),
                      style: theme.textTheme.labelLarge,
                    ),
                    Text(
                      tr(context, 'Skill', 'திறன்'),
                      style: theme.textTheme.labelLarge,
                    ),
                    Text(
                      tr(context, 'Gain', 'உயர்வு'),
                      style: theme.textTheme.labelLarge,
                    ),
                  ],
                ),
                for (final e in thiranCatalog)
                  if (_rows[e.id] case final r? when r.cases > 0)
                    TableRow(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            '${tr(context, e.title, e.titleTa)} (${r.cases})',
                          ),
                        ),
                        Text('${r.baseline.pct.toStringAsFixed(0)}%'),
                        Text(
                          '${r.skill.pct.toStringAsFixed(0)}%',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${r.skill.pct >= r.baseline.pct ? '+' : ''}${(r.skill.pct - r.baseline.pct).toStringAsFixed(0)}',
                          style: TextStyle(
                            color: r.skill.pct >= r.baseline.pct
                                ? Colors.green.shade700
                                : theme.colorScheme.error,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
              ],
            ),
        ],
      ),
    );
  }
}
