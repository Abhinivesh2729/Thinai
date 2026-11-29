import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/mcp/mcp_tool_round.dart';
import 'package:local_llm/ui/widgets/mcp_tool_permission_dialog.dart';

Future<Future<ToolPermission>> _open(
  WidgetTester tester, {
  String toolName = 'forecast',
  String serverName = 'Weather',
  Map<String, Object?> arguments = const {'city': 'Madurai'},
}) async {
  late Future<ToolPermission> result;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () {
                result = showMcpToolPermissionDialog(
                  context,
                  toolName: toolName,
                  serverName: serverName,
                  arguments: arguments,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return result;
}

void main() {
  testWidgets('names the tool, the server and the arguments', (tester) async {
    await _open(tester);

    expect(find.text('Allow this tool?'), findsOneWidget);
    expect(find.textContaining('forecast'), findsWidgets);
    expect(find.textContaining('Weather'), findsWidgets);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      contains('"city": "Madurai"'),
    );
  });

  testWidgets('each action returns its permission', (tester) async {
    var result = await _open(tester);
    await tester.tap(find.text('Deny'));
    await tester.pumpAndSettle();
    expect(await result, ToolPermission.deny);

    result = await _open(tester);
    await tester.tap(find.text('Allow once'));
    await tester.pumpAndSettle();
    expect(await result, ToolPermission.allowOnce);

    result = await _open(tester);
    await tester.tap(find.text('Always allow'));
    await tester.pumpAndSettle();
    expect(await result, ToolPermission.alwaysAllow);
  });

  testWidgets('dismissing the dialog denies', (tester) async {
    final result = await _open(tester);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(await result, ToolPermission.deny);
  });

  testWidgets('a huge argument payload is cut short', (tester) async {
    await _open(tester, arguments: {'text': 'x' * 4000});

    final shown = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .data!;
    expect(shown.length, lessThanOrEqualTo(1201));
    expect(shown, endsWith('…'));
  });
}
