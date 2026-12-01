import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';

/// Asks whether the app may connect to [name] at [endpoint] from now on.
///
/// When [hasToken] is true and [endpoint] uses plain http, the dialog also
/// warns that the connection is not encrypted.
///
/// Returns true when the user tapped Connect.
Future<bool> showMcpConsentDialog(
  BuildContext context, {
  required String name,
  required Uri endpoint,
  bool hasToken = false,
}) async {
  final connect = await showDialog<bool>(
    context: context,
    builder: (context) {
      final l10n = context.l10n;
      final showCleartextWarning =
          hasToken && endpoint.scheme == 'http';
      return AlertDialog(
        title: Text(l10n.mcpConsentTitle(name)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.mcpConsentBody(endpoint.toString())),
            if (showCleartextWarning) ...[
              const SizedBox(height: 12),
              Text(
                l10n.mcpConsentCleartextWarning,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.mcpConsentConnect),
          ),
        ],
      );
    },
  );
  return connect ?? false;
}
