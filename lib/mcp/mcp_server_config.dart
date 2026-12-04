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
        uri.host.isEmpty) {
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
