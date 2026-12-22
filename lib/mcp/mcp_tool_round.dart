/// Runs the tool calls from one model round, behind the per-tool permission
/// gate, and turns each into a result the model can read.
///
/// Every requested call gets an outcome, even when it was denied or the server
/// vanished: a chat template expects one `tool` message per call it sees.
library;

import 'dart:convert';

import '../chat/chat_tool_call.dart';
import 'mcp_exceptions.dart';
import 'mcp_server_registry.dart';
import 'mcp_tool_bridge.dart';
import 'mcp_tool_grants.dart';
import 'mcp_types.dart';

/// What the user chose for one call.
enum ToolPermission { deny, allowOnce, alwaysAllow }

/// Longest result handed back to the model, in characters.
const int kToolResultLimit = 4000;

/// Appended to a result cut at [kToolResultLimit].
const String kToolTruncatedMarker = '\n…[tool result truncated]…';

/// Result text the model sees when the user declined the call.
const String kToolDeniedText = 'The user declined this tool call.';

/// Result text the model sees when it called a name the bridge does not know.
const String kToolUnknownText = 'Unknown tool.';

/// Prefix for a result that failed before the server could answer.
const String kToolFailedPrefix = 'Tool failed: ';

/// Result text when a tool returned nothing at all.
const String kToolEmptyResultText = '(no output)';

/// Prefix noting that the model's arguments could not be parsed.
const String kToolBadArgumentsNote =
    '[arguments were not valid JSON; an empty object was used]';

class McpToolRoundRunner {
  McpToolRoundRunner({
    required McpServerRegistryController registry,
    required McpToolBridge bridge,
    required McpToolGrantsController grants,
    required Future<ToolPermission> Function(
      ExposedTool tool,
      Map<String, Object?> arguments,
    )
    askPermission,
    bool Function()? isCancelled,
    void Function(ExposedTool tool)? onCalling,
  }) : _registry = registry,
       _bridge = bridge,
       _grants = grants,
       _askPermission = askPermission,
       _isCancelled = isCancelled ?? (() => false),
       _onCalling = onCalling;

  final McpServerRegistryController _registry;
  final McpToolBridge _bridge;
  final McpToolGrantsController _grants;
  final Future<ToolPermission> Function(
    ExposedTool tool,
    Map<String, Object?> arguments,
  )
  _askPermission;
  final bool Function() _isCancelled;
  final void Function(ExposedTool tool)? _onCalling;

  /// Executes [toolCalls] in order. A cancelled run answers every remaining
  /// call as declined without touching the server.
  Future<List<ChatToolCall>> run(List<Map<String, dynamic>> toolCalls) async {
    await _grants.ensureLoaded();
    final outcomes = <ChatToolCall>[];
    for (final raw in toolCalls) {
      if (_isCancelled()) {
        outcomes.add(_denied(raw));
        continue;
      }
      outcomes.add(await _runOne(raw));
    }
    return outcomes;
  }

  Future<ChatToolCall> _runOne(Map<String, dynamic> raw) async {
    final function = raw['function'];
    final name = function is Map ? function['name'] : null;
    final exposedName = name is String ? name : '';
    final (arguments, badArguments) = _parseArguments(
      function is Map ? function['arguments'] : null,
    );

    final tool = _bridge.resolve(exposedName);
    if (tool == null) {
      return ChatToolCall(
        serverId: '',
        serverName: '',
        toolName: exposedName,
        exposedName: exposedName,
        arguments: arguments,
        resultText: kToolUnknownText,
        isError: true,
      );
    }

    var permission = ToolPermission.allowOnce;
    if (!_grants.isGranted(tool.serverId, tool.tool.name)) {
      permission = await _askPermission(tool, arguments);
    }
    if (_isCancelled()) {
      return _denied(raw, tool: tool, arguments: arguments);
    }
    if (permission == ToolPermission.deny) {
      return _denied(raw, tool: tool, arguments: arguments);
    }
    if (permission == ToolPermission.alwaysAllow) {
      await _grants.grant(tool.serverId, tool.tool.name);
    }
    if (_isCancelled()) {
      return _denied(raw, tool: tool, arguments: arguments);
    }

    var text = '';
    var isError = false;
    _onCalling?.call(tool);
    try {
      final result = await _registry.callTool(
        tool.serverId,
        tool.tool.name,
        arguments: arguments,
      );
      text = _resultText(result);
      isError = result.isError;
    } catch (error) {
      text = '$kToolFailedPrefix${_message(error)}';
      isError = true;
    }
    if (badArguments) text = '$kToolBadArgumentsNote\n$text';

    return ChatToolCall(
      serverId: tool.serverId,
      serverName: tool.serverName,
      toolName: tool.tool.name,
      exposedName: tool.exposedName,
      arguments: arguments,
      resultText: _truncate(text),
      isError: isError,
    );
  }

  ChatToolCall _denied(
    Map<String, dynamic> raw, {
    ExposedTool? tool,
    Map<String, Object?> arguments = const {},
  }) {
    final function = raw['function'];
    final name = function is Map ? function['name'] : null;
    final exposedName = name is String ? name : '';
    return ChatToolCall(
      serverId: tool?.serverId ?? '',
      serverName: tool?.serverName ?? '',
      toolName: tool?.tool.name ?? exposedName,
      exposedName: exposedName,
      arguments: arguments,
      resultText: kToolDeniedText,
      denied: true,
    );
  }

  static (Map<String, Object?>, bool) _parseArguments(Object? raw) {
    if (raw == null) return (const {}, false);
    if (raw is Map) {
      return (
        {
          for (final entry in raw.entries)
            if (entry.key is String) entry.key as String: entry.value,
        },
        false,
      );
    }
    if (raw is! String || raw.trim().isEmpty) return (const {}, false);
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return (const {}, true);
      return (
        {
          for (final entry in decoded.entries)
            if (entry.key is String) entry.key as String: entry.value,
        },
        false,
      );
    } on FormatException {
      return (const {}, true);
    }
  }

  static String _resultText(McpToolResult result) {
    if (result.text.isNotEmpty) return result.text;
    final structured = result.structuredContent;
    if (structured != null && structured.isNotEmpty) {
      return jsonEncode(structured);
    }
    return kToolEmptyResultText;
  }

  static String _message(Object error) =>
      error is McpException ? error.message : error.toString();

  static String _truncate(String text) {
    if (text.length <= kToolResultLimit) return text;
    final keep = kToolResultLimit - kToolTruncatedMarker.length;
    return '${text.substring(0, keep)}$kToolTruncatedMarker';
  }
}
