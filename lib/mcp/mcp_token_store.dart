import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Persists MCP access tokens by server id.
///
/// Tokens must never be written to SharedPreferences, logs, or UI state.
abstract class McpTokenStore {
  Future<String?> read(String serverId);
  Future<void> write(String serverId, String token);
  Future<void> delete(String serverId);
  Future<bool> hasToken(String serverId);

  /// Ids that currently have a stored token.
  Future<Set<String>> serverIds();
}

/// [McpTokenStore] backed by the platform keystore (Android) or keychain (iOS).
///
/// Storage failures (for example a reset keystore) propagate as
/// [PlatformException]; callers decide how to degrade.
class FlutterSecureTokenStore implements McpTokenStore {
  FlutterSecureTokenStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const keyPrefix = 'mcp_token_';

  /// Key under which [serverId]'s token is stored.
  static String keyFor(String serverId) => '$keyPrefix$serverId';

  @override
  Future<String?> read(String serverId) => _storage.read(key: keyFor(serverId));

  @override
  Future<void> write(String serverId, String token) =>
      _storage.write(key: keyFor(serverId), value: token);

  @override
  Future<void> delete(String serverId) =>
      _storage.delete(key: keyFor(serverId));

  @override
  Future<bool> hasToken(String serverId) =>
      _storage.containsKey(key: keyFor(serverId));

  @override
  Future<Set<String>> serverIds() async {
    final all = await _storage.readAll();
    return {
      for (final key in all.keys)
        if (key.startsWith(keyPrefix)) key.substring(keyPrefix.length),
    };
  }
}
