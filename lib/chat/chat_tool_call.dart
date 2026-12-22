/// One tool call a turn made, as it is persisted and replayed.
///
/// It keeps the call and its result together so a later turn can rebuild the
/// assistant call and the `tool` message that answered it. It is a chat-history
/// value type, not MCP protocol state, so it stays free of plugin imports.
library;

class ChatToolCall {
  const ChatToolCall({
    required this.serverId,
    required this.serverName,
    required this.toolName,
    required this.exposedName,
    required this.arguments,
    required this.resultText,
    this.isError = false,
    this.denied = false,
  });

  final String serverId;
  final String serverName;

  /// The tool's own name on its server.
  final String toolName;

  /// The namespaced name the model called.
  final String exposedName;

  final Map<String, Object?> arguments;

  /// The result text handed back to the model.
  final String resultText;

  /// The server reported the tool failed, or the call itself did.
  final bool isError;

  /// The user declined this call.
  final bool denied;

  Map<String, Object?> toJson() => {
    'serverId': serverId,
    'serverName': serverName,
    'toolName': toolName,
    'exposedName': exposedName,
    'arguments': arguments,
    'resultText': resultText,
    if (isError) 'isError': true,
    if (denied) 'denied': true,
  };

  /// Decodes a persisted record, or null when it is not one.
  static ChatToolCall? fromJson(Object? value) {
    if (value is! Map) return null;
    final serverId = value['serverId'];
    final serverName = value['serverName'];
    final toolName = value['toolName'];
    final exposedName = value['exposedName'];
    final resultText = value['resultText'];
    if (serverId is! String ||
        serverName is! String ||
        toolName is! String ||
        exposedName is! String ||
        resultText is! String) {
      return null;
    }
    final rawArguments = value['arguments'];
    final arguments = <String, Object?>{};
    if (rawArguments is Map) {
      for (final entry in rawArguments.entries) {
        if (entry.key is String) arguments[entry.key as String] = entry.value;
      }
    }
    return ChatToolCall(
      serverId: serverId,
      serverName: serverName,
      toolName: toolName,
      exposedName: exposedName,
      arguments: arguments,
      resultText: resultText,
      isError: value['isError'] == true,
      denied: value['denied'] == true,
    );
  }
}
