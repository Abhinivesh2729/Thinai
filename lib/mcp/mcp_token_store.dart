import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Persists MCP access tokens by server id.
///
/// Tokens must never be written to SharedPreferences, logs, or UI state.
abstract class McpTokenStore {
  Future<String?> read(String serverId);
  Future<void> write(String serverId, String token);
  Future<void> delete(String serverId);
  Future<bool> hasToken(String serverId);
}

/// [McpTokenStore] backed by the platform keystore (Android) or keychain (iOS).
///
/// Storage failures (for example a reset keystore) propagate as
/// [PlatformException]; callers decide how to degrade.
class FlutterSecureTokenStore implements McpTokenStore {
  FlutterSecureTokenStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// Key under which [serverId]'s token is stored.
  static String keyFor(String serverId) => 'mcp_token_$serverId';

  @override
  Future<String?> read(String serverId) =>
      _storage.read(key: keyFor(serverId));

  @override
  Future<void> write(String serverId, String token) =>
      _storage.write(key: keyFor(serverId), value: token);

  @override
  Future<void> delete(String serverId) =>
      _storage.delete(key: keyFor(serverId));

  @override
  Future<bool> hasToken(String serverId) =>
      _storage.containsKey(key: keyFor(serverId));
}
