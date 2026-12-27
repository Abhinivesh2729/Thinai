import 'dart:convert';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../mcp/mcp_tool_round.dart';

/// Longest argument payload shown before the rest is cut off.
const int kToolArgumentsPreviewLimit = 1200;

/// Asks whether [toolName] on [serverName] may run with [arguments].
///
/// A dialog dismissed without a choice counts as a denial: nothing executes
/// unless the user picked one of the buttons.
Future<ToolPermission> showMcpToolPermissionDialog(
  BuildContext context, {
  required String toolName,
  required String serverName,
  required Map<String, Object?> arguments,
}) async {
  final l10n = context.l10n;
  final scheme = Theme.of(context).colorScheme;
  final formatted = const JsonEncoder.withIndent('  ').convert(arguments);
  final shown = formatted.length > kToolArgumentsPreviewLimit
      ? '${formatted.substring(0, kToolArgumentsPreviewLimit)}…'
      : formatted;

  final choice = await showDialog<ToolPermission>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.mcpToolPermissionTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.mcpToolPermissionBody(toolName, serverName)),
          const SizedBox(height: 12),
          Text(
            l10n.mcpToolPermissionArguments,
            style: Theme.of(context).textTheme.labelMedium,
          ),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(
                child: SelectableText(
                  shown,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, ToolPermission.deny),
          child: Text(l10n.mcpToolPermissionDeny),
        ),
        OutlinedButton(
          onPressed: () => Navigator.pop(context, ToolPermission.allowOnce),
          child: Text(l10n.mcpToolPermissionAllowOnce),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, ToolPermission.alwaysAllow),
          child: Text(l10n.mcpToolPermissionAlwaysAllow),
        ),
      ],
    ),
  );
  return choice ?? ToolPermission.deny;
}
