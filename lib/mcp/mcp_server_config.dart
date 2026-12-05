/// Whether [host] is a local address where plain-http MCP traffic stays on
/// the user's own machine or LAN: loopback, RFC 1918 private ranges, or
/// mDNS `.local` names.
///
/// Pure string parsing (no `dart:io`) so the check works everywhere the
/// config type is used, including tests.
bool isLocalMcpHost(String host) {
  var h = host.toLowerCase();
  // Defensive: Uri.host already strips IPv6 brackets, but accept them anyway.
  if (h.startsWith('[') && h.endsWith(']')) {
    h = h.substring(1, h.length - 1);
  }
  if (h == 'localhost' || h == '::1') return true;
  if (h.endsWith('.local')) return true;
  final parts = h.split('.');
  if (parts.length == 4) {
    final octets = parts.map(int.tryParse).toList();
    if (octets.any((o) => o == null || o < 0 || o > 255)) return false;
    final a = octets[0]!;
    final b = octets[1]!;
    if (a == 127) return true;
    if (a == 10) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= 16 && b <= 31) return true;
  }
  return false;
}

/// Whether [uri] may be used as an MCP server endpoint: https anywhere,
/// http only on local hosts (see [isLocalMcpHost]).
bool isAllowedMcpEndpoint(Uri uri) {
  if (uri.scheme == 'https') return true;
  if (uri.scheme != 'http') return false;
  return isLocalMcpHost(uri.host);
}

/// One user-configured MCP server.
///
/// The record is persisted as JSON in SharedPreferences and never contains a
/// token; tokens live in [McpTokenStore].
class McpServerConfig {
  const McpServerConfig({
    required this.id,
    required this.name,
    required this.endpoint,
    this.enabled = false,
    this.consented = false,
  });

  final String id;
  final String name;
  final Uri endpoint;
  final bool enabled;
  final bool consented;

  McpServerConfig copyWith({
    String? name,
    Uri? endpoint,
    bool? enabled,
    bool? consented,
  }) {
    return McpServerConfig(
      id: id,
      name: name ?? this.name,
      endpoint: endpoint ?? this.endpoint,
      enabled: enabled ?? this.enabled,
      consented: consented ?? this.consented,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'endpoint': endpoint.toString(),
    'enabled': enabled,
    'consented': consented,
  };

  /// Decodes a persisted record, throwing [FormatException] when it is invalid.
  factory McpServerConfig.fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final name = json['name'];
    final endpoint = json['endpoint'];
    if (id is! String || name is! String || endpoint is! String) {
      throw const FormatException('Invalid MCP server config');
    }
    final uri = Uri.tryParse(endpoint);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        !isAllowedMcpEndpoint(uri)) {
      throw const FormatException('Invalid MCP server endpoint');
    }
    return McpServerConfig(
      id: id,
      name: name,
      endpoint: uri,
      enabled: json['enabled'] == true,
      consented: json['consented'] == true,
    );
  }
}
