import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../mcp/mcp_server_registry.dart';
import '../../state/providers.dart';
import '../widgets/mcp_consent_dialog.dart';
import 'mcp_server_edit_page.dart';

/// Lists configured MCP servers with their connection state.
class McpServersPage extends ConsumerWidget {
  const McpServersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(mcpServerRegistryProvider);
    final l10n = context.l10n;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.settingsMcpServers),
        actions: [
          IconButton(
            tooltip: l10n.mcpAddServer,
            icon: const Icon(Icons.add_rounded),
            onPressed: () => _openEditor(context),
          ),
        ],
      ),
      body: !state.loaded
          ? const Center(child: CircularProgressIndicator())
          : state.servers.isEmpty
          ? _EmptyState(onAdd: () => _openEditor(context))
          : ListView.separated(
              padding: const EdgeInsets.only(top: 8, bottom: 28),
              itemCount: state.servers.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final entry = state.servers[index];
                return _ServerTile(entry: entry);
              },
            ),
    );
  }

  void _openEditor(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const McpServerEditPage()));
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.mcpServersEmpty,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add_rounded),
              label: Text(l10n.mcpAddServer),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServerTile extends ConsumerWidget {
  const _ServerTile({required this.entry});

  final McpServerEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final runtime = entry.runtime;
    final failed = runtime.state == McpServerConnectionState.failed;

    return ListTile(
      title: Text(
        entry.config.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        _statusText(context, runtime),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => McpServerEditPage(existing: entry)),
        );
      },
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (failed)
            IconButton(
              tooltip: l10n.mcpRetry,
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => ref
                  .read(mcpServerRegistryProvider.notifier)
                  .retry(entry.config.id),
            ),
          Switch(
            value: entry.config.enabled,
            onChanged: (_) => _toggle(context, ref),
          ),
        ],
      ),
    );
  }

  String _statusText(BuildContext context, McpServerRuntime runtime) {
    final l10n = context.l10n;
    return switch (runtime.state) {
      McpServerConnectionState.idle => l10n.mcpStatusIdle,
      McpServerConnectionState.connecting => l10n.mcpStatusConnecting,
      McpServerConnectionState.connected => l10n.mcpConnectedTools(
        runtime.tools.length,
      ),
      McpServerConnectionState.failed => runtime.error ?? l10n.mcpStatusIdle,
    };
  }

  Future<void> _toggle(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(mcpServerRegistryProvider.notifier);
    final outcome = await controller.setEnabled(entry.config.id);
    if (outcome != McpEnableOutcome.needsConsent || !context.mounted) return;
    final consented = await showMcpConsentDialog(
      context,
      name: entry.config.name,
      endpoint: entry.config.endpoint,
      hasToken: entry.hasToken,
    );
    if (consented) {
      await controller.setEnabled(entry.config.id, consented: true);
    }
  }
}
