import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models_repo/model_store.dart';
import '../../../state/providers.dart';
import '../../../thiran/thiran_actions.dart';
import '../../../thiran/thiran_catalog.dart';
import '../../../thiran/thiran_format.dart';
import '../../../thiran/thiran_runner.dart';
import '../../../thiran/thiran_service.dart';
import 'thiran_results.dart';
import 'thiran_text.dart';

/// Builds the runner a skill page uses. Overridden in tests with a fake
/// model.
final thiranRunnerProvider = Provider<ThiranRunner Function(LocalModel)>(
  (ref) =>
      (model) => runnerFor(ref.read(llmEngineProvider), model),
);

/// The loaded model, which a skill runs on. Null when none is loaded.
final thiranModelProvider = FutureProvider<LocalModel?>((ref) async {
  final id = ref.watch(activeModelIdProvider);
  if (id == null) return null;
  return ref.read(modelStoreProvider).findById(id);
});

/// What results do in the world. Overridden in tests.
final thiranActionsProvider = Provider<ThiranActions>(
  (ref) => const ThiranActions(),
);

class ThiranRunPage extends ConsumerStatefulWidget {
  const ThiranRunPage({super.key, required this.entry});

  final ThiranEntry entry;

  @override
  ConsumerState<ThiranRunPage> createState() => _ThiranRunPageState();
}

class _ThiranRunPageState extends ConsumerState<ThiranRunPage> {
  final _input = TextEditingController();
  bool _running = false;
  ThiranResult? _result;
  String? _error;
  LocalModel? get _model => ref.read(thiranModelProvider).valueOrNull;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final model = _model;
    final text = _input.text.trim();
    if (model == null || text.isEmpty || _running) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _running = true;
      _error = null;
      _result = null;
    });
    try {
      final runner = ref.read(thiranRunnerProvider)(model);
      final result = await runEntry(
        runner,
        widget.entry,
        text,
        tier: tierForModelBytes(model.sizeBytes),
      );
      if (mounted) setState(() => _result = result);
    } on Object catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final theme = Theme.of(context);
    final model = ref.watch(thiranModelProvider).valueOrNull;
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, entry.title, entry.titleTa))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _ModelLine(model: model),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('thiran.input'),
            controller: _input,
            minLines: 3,
            maxLines: 10,
            decoration: InputDecoration(
              hintText: tr(context, entry.inputHint, entry.inputHintTa),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton.icon(
                key: const ValueKey('thiran.example'),
                onPressed: _running
                    ? null
                    : () => setState(() => _input.text = entry.example),
                icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                label: Text(tr(context, 'Try an example', 'உதாரணம்')),
              ),
              const Spacer(),
              FilledButton.icon(
                key: const ValueKey('thiran.run'),
                onPressed: model == null || _running ? null : _run,
                icon: _running
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(entry.icon, size: 18),
                label: Text(
                  _running
                      ? tr(context, 'Working…', 'செயல்படுகிறது…')
                      : tr(context, 'Run skill', 'இயக்கு'),
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          if (result != null) ...[
            const SizedBox(height: 16),
            Text(
              tr(
                context,
                'Done in ${(result.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s · ${result.tier.name} tier',
                '${(result.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} வினாடியில் முடிந்தது · ${result.tier.name}',
              ),
              key: const ValueKey('thiran.done'),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            ThiranResultView(
              outcome: result.outcome,
              actions: ref.read(thiranActionsProvider),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModelLine extends StatelessWidget {
  const _ModelLine({required this.model});

  final LocalModel? model;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = model;
    if (m == null) {
      return Card(
        color: theme.colorScheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            tr(
              context,
              'Load a model on the Models tab first. Any model works, even a 300M one.',
              'முதலில் Models பக்கத்தில் ஒரு மாடலை ஏற்றுங்கள். 300M மாடலும் போதும்.',
            ),
            key: const ValueKey('thiran.noModel'),
          ),
        ),
      );
    }
    final tier = tierForModelBytes(m.sizeBytes);
    return Row(
      children: [
        Icon(Icons.memory_rounded, size: 16, color: theme.colorScheme.primary),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            m.displayName,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelLarge,
          ),
        ),
        Chip(
          visualDensity: VisualDensity.compact,
          label: Text(
            tier == ThiranTierKind.tiny
                ? tr(context, 'Tiny-model mode', 'சிறு மாடல் முறை')
                : tr(context, 'Full mode', 'முழு முறை'),
          ),
        ),
      ],
    );
  }
}
