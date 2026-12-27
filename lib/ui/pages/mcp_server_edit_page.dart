import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../l10n/l10n.dart';
import '../../mcp/mcp_exceptions.dart';
import '../../mcp/mcp_server_config.dart';
import '../../mcp/mcp_server_registry.dart';
import '../../state/providers.dart';
import '../widgets/mcp_consent_dialog.dart';

/// Adds a new MCP server, or edits one passed as [existing].
class McpServerEditPage extends ConsumerStatefulWidget {
  const McpServerEditPage({super.key, this.existing});

  /// The server to edit; null adds a new one.
  final McpServerEntry? existing;

  @override
  ConsumerState<McpServerEditPage> createState() => _McpServerEditPageState();
}

class _McpServerEditPageState extends ConsumerState<McpServerEditPage> {
  late final _name = TextEditingController(text: widget.existing?.config.name);
  late final _endpoint = TextEditingController(
    text: widget.existing?.config.endpoint.toString(),
  );
  final _token = TextEditingController();
  final _nameFocus = FocusNode();

  var _removeToken = false;
  var _endpointError = false;
  var _endpointRemoteHttp = false;
  var _testing = false;
  var _testResult = '';
  var _testFailed = false;
  var _saving = false;
  var _deleting = false;
  var _error = '';

  @override
  void initState() {
    super.initState();
    if (widget.existing != null) {
      // Background read; the section shows its empty state until it lands.
      unawaited(ref.read(mcpToolGrantsProvider.notifier).ensureLoaded());
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _endpoint.dispose();
    _token.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  /// Parses the endpoint field, or null when it is not a usable address.
  ///
  /// Plain http is only accepted for local hosts (loopback, LAN, `.local`);
  /// remote http addresses return null so the form shows the local-only error.
  Uri? _parseEndpoint() {
    final uri = Uri.tryParse(_endpoint.text.trim());
    if (uri == null) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (uri.host.isEmpty) return null;
    if (!isAllowedMcpEndpoint(uri)) return null;
    return uri;
  }

  /// Whether the endpoint field holds a well-formed remote http address.
  bool _isRemoteHttpEndpoint() {
    final uri = Uri.tryParse(_endpoint.text.trim());
    if (uri == null) return false;
    if (uri.scheme != 'http' || uri.host.isEmpty) return false;
    return !isLocalMcpHost(uri.host);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final endpoint = _parseEndpoint();
    if (name.isEmpty || endpoint == null) {
      setState(() {
        _endpointError = endpoint == null;
        _endpointRemoteHttp = endpoint == null && _isRemoteHttpEndpoint();
      });
      if (name.isEmpty) _nameFocus.requestFocus();
      return;
    }

    setState(() {
      _saving = true;
      _endpointError = false;
      _endpointRemoteHttp = false;
      _error = '';
    });

    final existing = widget.existing;
    final config = McpServerConfig(
      id: existing?.config.id ?? const Uuid().v4(),
      name: name,
      endpoint: endpoint,
      enabled: existing?.config.enabled ?? false,
      consented: existing?.config.consented ?? false,
    );
    final trimmedToken = _token.text.trim();
    final controller = ref.read(mcpServerRegistryProvider.notifier);
    try {
      await controller.save(
        config,
        accessToken: trimmedToken.isEmpty ? null : trimmedToken,
        clearToken: _removeToken && trimmedToken.isEmpty,
      );

      if (!mounted) return;
      final needsConsent =
          existing == null ||
          (existing.config.endpoint != endpoint && existing.config.enabled);
      if (needsConsent) {
        final hasToken =
            (existing?.hasToken ?? false) || trimmedToken.isNotEmpty;
        final consented = await showMcpConsentDialog(
          context,
          name: name,
          endpoint: endpoint,
          hasToken: hasToken,
        );
        if (consented) {
          await controller.setEnabled(config.id, consented: true);
        }
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = context.l10n.mcpSaveFailed;
      });
      return;
    }
    if (!mounted) return;
    Navigator.pop(context);
  }

  Future<void> _test() async {
    final endpoint = _parseEndpoint();
    if (endpoint == null) {
      setState(() {
        _endpointError = true;
        _endpointRemoteHttp = _isRemoteHttpEndpoint();
      });
      return;
    }

    setState(() {
      _testing = true;
      _endpointError = false;
      _endpointRemoteHttp = false;
      _testResult = '';
      _testFailed = false;
    });

    final trimmedToken = _token.text.trim();
    try {
      final tools = await ref
          .read(mcpServerRegistryProvider.notifier)
          .testConnection(
            endpoint,
            accessToken: trimmedToken.isEmpty ? null : trimmedToken,
            existingId: widget.existing?.config.id,
          );
      if (!mounted) return;
      setState(() {
        _testResult = context.l10n.mcpConnectedTools(tools.length);
        _testing = false;
      });
    } on McpException catch (error) {
      if (!mounted) return;
      setState(() {
        _testResult = error.message;
        _testFailed = true;
        _testing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _testResult = 'Could not reach the MCP server.';
        _testFailed = true;
        _testing = false;
      });
    }
  }

  Future<void> _delete() async {
    final existing = widget.existing;
    if (existing == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.mcpDeleteServer),
        content: Text(context.l10n.mcpDeleteConfirm(existing.config.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.commonDelete),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _deleting = true;
      _error = '';
    });
    try {
      await ref
          .read(mcpServerRegistryProvider.notifier)
          .delete(existing.config.id);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _deleting = false;
        _error = context.l10n.mcpDeleteFailed;
      });
      return;
    }
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final existing = widget.existing;
    final hasToken = existing?.hasToken ?? false;
    final grants = ref.watch(mcpToolGrantsProvider);
    final grantedTools = existing == null
        ? const <String>[]
        : (<String>[
            for (final key in grants)
              if (key.startsWith('${existing.config.id}:'))
                key.substring(existing.config.id.length + 1),
          ]..sort());

    return Scaffold(
      appBar: AppBar(
        title: Text(existing == null ? l10n.mcpAddServer : l10n.mcpEditServer),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          TextField(
            key: const ValueKey('mcpServer.edit.name'),
            controller: _name,
            focusNode: _nameFocus,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: l10n.mcpServerName,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('mcpServer.edit.endpoint'),
            controller: _endpoint,
            keyboardType: TextInputType.url,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            onChanged: (_) {
              if (_endpointError) {
                setState(() {
                  _endpointError = false;
                  _endpointRemoteHttp = false;
                });
              }
            },
            decoration: InputDecoration(
              labelText: l10n.mcpServerEndpoint,
              errorText: _endpointError
                  ? (_endpointRemoteHttp
                        ? l10n.mcpEndpointRemoteHttp
                        : l10n.mcpEndpointInvalid)
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('mcpServer.edit.token'),
            controller: _token,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: l10n.mcpServerToken,
              helperText: hasToken && !_removeToken ? l10n.mcpTokenSaved : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
          if (hasToken && !_removeToken)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey('mcpServer.edit.removeToken'),
                onPressed: () => setState(() => _removeToken = true),
                child: Text(l10n.mcpTokenRemove),
              ),
            ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('mcpServer.edit.test'),
              onPressed: _testing ? null : _test,
              icon: const Icon(Icons.wifi_tethering_rounded),
              label: Text(l10n.mcpTestConnection),
            ),
          ),
          if (_testResult.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _testResult,
                style: TextStyle(
                  color: _testFailed
                      ? Theme.of(context).colorScheme.error
                      : Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 24),
          FilledButton(
            key: const ValueKey('mcpServer.edit.save'),
            onPressed: _saving ? null : _save,
            child: Text(l10n.commonSave),
          ),
          if (existing != null) ...[
            const SizedBox(height: 24),
            Text(
              l10n.mcpToolPermissions,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              l10n.mcpToolPermissionsHint,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            if (grantedTools.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  l10n.mcpNoToolGrants,
                  key: const ValueKey('mcpServer.grants.empty'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              for (final tool in grantedTools)
                ListTile(
                  key: ValueKey('mcpServer.grant.$tool'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(tool),
                  trailing: IconButton(
                    key: ValueKey('mcpServer.revoke.$tool'),
                    tooltip: l10n.mcpRevokeGrant,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => ref
                        .read(mcpToolGrantsProvider.notifier)
                        .revoke(existing.config.id, tool),
                  ),
                ),
            const SizedBox(height: 8),
            TextButton(
              key: const ValueKey('mcpServer.edit.delete'),
              onPressed: _deleting ? null : _delete,
              child: Text(l10n.commonDelete),
            ),
          ],
        ],
      ),
    );
  }
}
