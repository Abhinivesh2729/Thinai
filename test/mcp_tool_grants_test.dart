import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/mcp/mcp_tool_grants.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('starts with no grants', () async {
    final grants = McpToolGrantsController();

    await grants.ensureLoaded();

    expect(grants.state, isEmpty);
    expect(grants.isGranted('server', 'tool'), isFalse);
  });

  test('loads grants saved by an earlier run', () async {
    SharedPreferences.setMockInitialValues({
      McpToolGrantsController.prefsKey: jsonEncode(['s1:search', 's2:read']),
    });

    final grants = McpToolGrantsController();
    await grants.ensureLoaded();

    expect(grants.isGranted('s1', 'search'), isTrue);
    expect(grants.isGranted('s2', 'read'), isTrue);
    expect(grants.isGranted('s1', 'read'), isFalse);
  });

  test('a malformed store reads as no grants', () async {
    SharedPreferences.setMockInitialValues({
      McpToolGrantsController.prefsKey: 'not json',
    });

    final grants = McpToolGrantsController();
    await grants.ensureLoaded();

    expect(grants.state, isEmpty);
  });

  test('grant persists and notifies', () async {
    final grants = McpToolGrantsController();
    await grants.ensureLoaded();
    final seen = <Set<String>>[];
    grants.addListener(seen.add);

    await grants.grant('s1', 'search');

    expect(grants.isGranted('s1', 'search'), isTrue);
    expect(seen.last, {'s1:search'});
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString(McpToolGrantsController.prefsKey)!), [
      's1:search',
    ]);
  });

  test('granting twice keeps one entry', () async {
    final grants = McpToolGrantsController();
    await grants.ensureLoaded();

    await grants.grant('s1', 'search');
    await grants.grant('s1', 'search');

    expect(grants.state, {'s1:search'});
  });

  test('revoke removes only that tool', () async {
    final grants = McpToolGrantsController();
    await grants.ensureLoaded();
    await grants.grant('s1', 'search');
    await grants.grant('s1', 'read');

    await grants.revoke('s1', 'search');

    expect(grants.isGranted('s1', 'search'), isFalse);
    expect(grants.isGranted('s1', 'read'), isTrue);
  });

  test('revokeFor drops a server without touching others', () async {
    final grants = McpToolGrantsController();
    await grants.ensureLoaded();
    await grants.grant('s1', 'search');
    await grants.grant('s1', 'read');
    await grants.grant('s2', 'search');

    await grants.revokeFor('s1');

    expect(grants.grantsFor('s1'), isEmpty);
    expect(grants.isGranted('s2', 'search'), isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString(McpToolGrantsController.prefsKey)!), [
      's2:search',
    ]);
  });

  test('grantsFor lists a server\'s tools in sorted order', () async {
    final grants = McpToolGrantsController();
    await grants.ensureLoaded();
    await grants.grant('s1', 'read');
    await grants.grant('s1', 'search');
    await grants.grant('s2', 'other');

    expect(grants.grantsFor('s1'), ['read', 'search']);
    expect(grants.grantsFor('s2'), ['other']);
    expect(grants.grantsFor('missing'), isEmpty);
  });

  test('a supplied prefs instance is ready immediately', () {
    SharedPreferences.setMockInitialValues({
      McpToolGrantsController.prefsKey: jsonEncode(['s1:search']),
    });

    // Note: the instance is fetched asynchronously by the caller in production.
    return SharedPreferences.getInstance().then((prefs) {
      final grants = McpToolGrantsController(prefs: prefs);
      expect(grants.isGranted('s1', 'search'), isTrue);
    });
  });
}
