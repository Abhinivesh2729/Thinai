import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';

/// Asks whether the app may connect to [name] at [endpoint] from now on.
///
/// Returns true when the user tapped Connect.
Future<bool> showMcpConsentDialog(
  BuildContext context, {
  required String name,
  required Uri endpoint,
}) async {
  final connect = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.l10n.mcpConsentTitle(name)),
      content: Text(context.l10n.mcpConsentBody(endpoint.toString())),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(context.l10n.mcpConsentConnect),
        ),
      ],
    ),
  );
  return connect ?? false;
}
