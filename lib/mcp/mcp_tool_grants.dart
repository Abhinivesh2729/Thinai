/// Remembers which MCP tools the user has approved "Always allow" for.
///
/// A grant key is `<serverId>:<toolName>`. Grants are per tool, not per
/// server: connecting to a server is one consent, letting it act is another.
/// They persist in SharedPreferences and never contain arguments or results.
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class McpToolGrantsController extends StateNotifier<Set<String>> {
  /// When [prefs] is supplied the saved grants are read synchronously; tests
  /// use this. Production constructs without one and awaits [ensureLoaded].
  McpToolGrantsController({SharedPreferences? prefs}) : super(_decode(prefs)) {
    _prefs = prefs;
    _loaded = prefs != null;
  }

  /// SharedPreferences key holding the JSON array of grant keys.
  static const prefsKey = 'mcp_tool_grants_v1';

  SharedPreferences? _prefs;
  bool _loaded = false;

  /// Resolves the store and reads grants once.
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _prefs ??= await SharedPreferences.getInstance();
    state = _decode(_prefs);
    _loaded = true;
  }

  /// Whether [toolName] on [serverId] has a persistent grant.
  ///
  /// Only meaningful after [ensureLoaded]; before that it reports no grant,
  /// which errs toward asking.
  bool isGranted(String serverId, String toolName) =>
      state.contains(_key(serverId, toolName));

  /// Persists a grant for [toolName] on [serverId].
  Future<void> grant(String serverId, String toolName) async {
    await ensureLoaded();
    final key = _key(serverId, toolName);
    if (state.contains(key)) return;
    await _save({...state, key});
  }

  /// Removes the grant for one tool.
  Future<void> revoke(String serverId, String toolName) async {
    await ensureLoaded();
    final key = _key(serverId, toolName);
    if (!state.contains(key)) return;
    await _save({...state}..remove(key));
  }

  /// Removes every grant belonging to [serverId].
  ///
  /// Called when the server's endpoint changes or the server is deleted: the
  /// new host was never approved, and a deleted server has no tools to trust.
  Future<void> revokeFor(String serverId) async {
    await ensureLoaded();
    final prefix = '$serverId:';
    final kept = {
      for (final key in state)
        if (!key.startsWith(prefix)) key,
    };
    if (kept.length == state.length) return;
    await _save(kept);
  }

  /// Tool names granted on [serverId], sorted.
  List<String> grantsFor(String serverId) {
    final prefix = '$serverId:';
    return state
        .where((key) => key.startsWith(prefix))
        .map((key) => key.substring(prefix.length))
        .toList()
      ..sort();
  }

  Future<void> _save(Set<String> next) async {
    _prefs ??= await SharedPreferences.getInstance();
    state = next;
    await _prefs!.setString(prefsKey, jsonEncode(next.toList()..sort()));
  }

  static String _key(String serverId, String toolName) => '$serverId:$toolName';

  static Set<String> _decode(SharedPreferences? prefs) {
    final raw = prefs?.getString(prefsKey);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return {};
      return decoded.whereType<String>().toSet();
    } on FormatException {
      return {};
    }
  }
}
