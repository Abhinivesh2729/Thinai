import 'package:flutter/material.dart';

import '../../../thiran/thiran_catalog.dart';
import 'thiran_check_page.dart';
import 'thiran_run_page.dart';
import 'thiran_text.dart';

/// The skill store: Thinai's built-in Thiran skills, all offline.
class ThiranStorePage extends StatelessWidget {
  const ThiranStorePage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(context, 'Skills', 'திறன்கள்')),
        actions: [
          IconButton(
            key: const ValueKey('thiran.store.check'),
            tooltip: tr(context, 'Skill check', 'திறன் சோதனை'),
            icon: const Icon(Icons.fact_check_outlined),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const ThiranCheckPage())),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            tr(
              context,
              'Real work from tiny models. Each skill runs on your phone, '
                  'offline, and works even with 300M models.',
              'சிறிய மாடல்களிலிருந்து உண்மையான வேலை. ஒவ்வொரு திறனும் '
                  'உங்கள் போனிலேயே, இணையம் இல்லாமல் இயங்கும்.',
            ),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          for (final entry in thiranCatalog) ...[
            _SkillCard(entry: entry),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

class _SkillCard extends StatelessWidget {
  const _SkillCard({required this.entry});

  final ThiranEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: ValueKey('thiran.store.${entry.id}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => ThiranRunPage(entry: entry))),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: entry.color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(entry.icon, color: entry.color),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr(context, entry.title, entry.titleTa),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tr(context, entry.tagline, entry.taglineTa),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}
