/// Turns the tools of connected MCP servers into the flat, model-facing list
/// `LlmEngine.chat` expects.
///
/// Tool names are global on the wire, so each one is namespaced by its server
/// (`<server>__<tool>`) and slugged to what a chat template can safely carry.
/// [resolve] routes a call the model made back to the server that owns it.
library;

import '../llm/chat_message.dart';
import 'mcp_server_registry.dart';
import 'mcp_types.dart';

/// One connectable tool, with the name the model sees.
class ExposedTool {
  const ExposedTool({
    required this.serverId,
    required this.serverName,
    required this.tool,
    required this.exposedName,
  });

  final String serverId;
  final String serverName;
  final McpTool tool;
  final String exposedName;
}

/// The tools exposed for one send, plus the mapping back to their servers.
class McpToolBridge {
  McpToolBridge._(this._tools);

  /// Builds the exposed set from the registry's current servers.
  ///
  /// Only connected servers with at least one tool contribute; a server that
  /// is connecting, idle, failed or empty simply has nothing to offer.
  factory McpToolBridge.fromServers(List<McpServerEntry> servers) {
    final tools = <ExposedTool>[];
    final serverSlugs = <String>{};
    final exposedNames = <String>{};

    for (final entry in servers) {
      if (entry.runtime.state != McpServerConnectionState.connected) continue;
      if (entry.runtime.tools.isEmpty) continue;

      final serverSlug = _unique(_slug(entry.config.name), serverSlugs);
      serverSlugs.add(serverSlug);
      final toolPrefix = _trim(serverSlug, _kServerSlugMax);

      for (final tool in entry.runtime.tools) {
        final base =
            '$toolPrefix'
            '__${_trim(_slug(tool.name), _kToolSlugMax)}';
        var exposed = _trim(base, _kNameMax);
        var attempt = 2;
        while (exposedNames.contains(exposed)) {
          final suffix = '_$attempt';
          exposed = '${_trim(base, _kNameMax - suffix.length)}$suffix';
          attempt++;
        }
        exposedNames.add(exposed);
        tools.add(
          ExposedTool(
            serverId: entry.config.id,
            serverName: entry.config.name,
            tool: tool,
            exposedName: exposed,
          ),
        );
      }
    }

    return McpToolBridge._(tools);
  }

  static const _kNameMax = 64;
  static const _kServerSlugMax = 20;
  static const _kToolSlugMax = 40;

  final List<ExposedTool> _tools;

  /// Every exposed tool, in registry order.
  List<ExposedTool> get tools => List.unmodifiable(_tools);

  /// The specs to hand to the model.
  List<ToolSpec> get specs => [
    for (final tool in _tools)
      ToolSpec(
        name: tool.exposedName,
        description: tool.tool.description ?? '',
        parameters: _schema(tool.tool),
      ),
  ];

  /// The tool a model-issued [exposedName] refers to, or null when the model
  /// invented a name.
  ExposedTool? resolve(String exposedName) {
    for (final tool in _tools) {
      if (tool.exposedName == exposedName) return tool;
    }
    return null;
  }

  static Map<String, dynamic> _schema(McpTool tool) {
    final schema = tool.inputSchema;
    if (schema.isEmpty || schema['type'] is! String) {
      return const {'type': 'object', 'properties': {}};
    }
    return Map<String, dynamic>.from(schema);
  }

  /// Lowercase, non-alphanumerics collapsed to `_`, no leading/trailing `_`.
  static String _slug(String raw) {
    final slug = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return slug.isEmpty ? 'tool' : slug;
  }

  static String _trim(String value, int max) {
    if (value.length <= max) return value;
    final cut = value.substring(0, max).replaceAll(RegExp(r'_+$'), '');
    return cut.isEmpty ? value.substring(0, max) : cut;
  }

  /// A slug not already taken, suffixed `_2`, `_3`, ... on collision.
  static String _unique(String slug, Set<String> used) {
    if (!used.contains(slug)) return slug;
    var attempt = 2;
    while (used.contains('${slug}_$attempt')) {
      attempt++;
    }
    return '${slug}_$attempt';
  }
}
