/// Exposes Thinai's on-device model to other apps as an MCP server.
///
/// The server speaks Streamable HTTP on an internal loopback port; the API
/// server owns the public port and proxies `/mcp` to it. Keeping this layer
/// behind [McpModelBackend] lets tests exercise the protocol without loading
/// a model.
library;

import 'dart:convert';
import 'dart:math';

import 'package:mcp_dart/mcp_dart.dart' as mcp;

import '../llm/generation_settings.dart';
import '../llm/llm_engine.dart';
import '../models_repo/model_store.dart';

/// A model offered through the `list_models` tool.
class McpModelInfo {
  final String id;
  final String displayName;

  const McpModelInfo({required this.id, required this.displayName});
}

/// A failure to run a model request, safe to show to an MCP client.
class McpModelException implements Exception {
  final String message;

  const McpModelException(this.message);

  @override
  String toString() => message;
}

/// The model operations the MCP tools perform.
abstract class McpModelBackend {
  Future<List<McpModelInfo>> listModels();

  Future<String> chat({required String prompt, String? system, String? model});
}

typedef McpListModels = Future<List<LocalModel>> Function();
typedef McpFindModel = Future<LocalModel?> Function(String id);
typedef McpOptionsFor = Future<GenerationOptions> Function(LocalModel model);
typedef McpSetActiveModel = void Function(String path);
typedef McpRunChat =
    Stream<LlmToken> Function(
      List<ChatMessage> messages,
      String path,
      GenerationOptions options,
    );

/// [McpModelBackend] backed by Thinai's installed models and LLM engine.
class ThinaiMcpModelBackend implements McpModelBackend {
  ThinaiMcpModelBackend({
    McpListModels? listModels,
    McpFindModel? findModel,
    McpOptionsFor? optionsFor,
    McpSetActiveModel? setActiveModel,
    McpRunChat? runChat,
  }) : _listModels = listModels ?? ModelStore.instance.list,
       _findModel = findModel ?? ModelStore.instance.findById,
       _optionsFor =
           optionsFor ??
           ((model) => GenerationSettingsStore.instance.optionsFor(model)),
       _setActiveModel = setActiveModel ?? LlmEngine.instance.setActiveModel,
       _runChat = runChat ?? _defaultRunChat;

  final McpListModels _listModels;
  final McpFindModel _findModel;
  final McpOptionsFor _optionsFor;
  final McpSetActiveModel _setActiveModel;
  final McpRunChat _runChat;

  static Stream<LlmToken> _defaultRunChat(
    List<ChatMessage> messages,
    String path,
    GenerationOptions options,
  ) => LlmEngine.instance.chat(messages, modelPath: path, options: options);

  @override
  Future<List<McpModelInfo>> listModels() async {
    final models = await _listModels();
    return [
      for (final model in models)
        McpModelInfo(id: model.id, displayName: model.displayName),
    ];
  }

  @override
  Future<String> chat({
    required String prompt,
    String? system,
    String? model,
  }) async {
    final LocalModel selected;
    if (model == null || model.trim().isEmpty) {
      final models = await _listModels();
      if (models.isEmpty) {
        throw const McpModelException('No models are downloaded.');
      }
      selected = models.first;
    } else {
      final found = await _findModel(model.trim().toLowerCase());
      if (found == null) {
        throw McpModelException('Model not found: $model');
      }
      selected = found;
    }

    final options = await _optionsFor(selected);
    _setActiveModel(selected.path);

    final messages = <ChatMessage>[
      if (system != null && system.trim().isNotEmpty)
        ChatMessage(role: 'system', content: system),
      ChatMessage(role: 'user', content: prompt),
    ];

    final reply = StringBuffer();
    await for (final token in _runChat(messages, selected.path, options)) {
      if (token.isError) throw McpModelException(token.full);
      reply.write(token.delta);
      if (token.done) break;
    }
    return reply.toString();
  }
}

/// Hosts the Thinai MCP server on a loopback port.
///
/// Every app on the phone can reach a loopback port, so requests must carry
/// [proxySecret] as their bearer token. Without it another app could skip the
/// API server's token check by calling this port directly.
class ThinaiMcpServer {
  ThinaiMcpServer({
    McpModelBackend? backend,
    String host = '127.0.0.1',
    int port = 0,
  }) : _backend = backend ?? ThinaiMcpModelBackend() {
    _server = mcp.StreamableMcpServer(
      serverFactory: _build,
      host: host,
      port: port,
      path: '/mcp',
      // Only the API server talks to this socket; it enforces auth and
      // controls which hosts can reach Thinai.
      enableDnsRebindingProtection: false,
      authenticator: (request) =>
          request.headers.value('authorization') == 'Bearer $proxySecret',
      protocol: mcp.McpProtocol.stable,
    );
  }

  final McpModelBackend _backend;

  /// Random per instance and never leaves the process.
  final String proxySecret = _newSecret();

  static String _newSecret() {
    final random = Random.secure();
    return base64UrlEncode(List.generate(32, (_) => random.nextInt(256)));
  }

  late final mcp.StreamableMcpServer _server;
  bool _started = false;

  /// The loopback port actually bound by [start].
  int get port => _server.boundPort;

  Future<void> start() async {
    if (_started) return;
    await _server.start();
    _started = true;
  }

  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    await _server.stop();
  }

  mcp.McpServer _build(String sessionId) {
    final server = mcp.McpServer(
      const mcp.Implementation(name: 'Thinai', version: '2.6.2'),
      options: const mcp.McpServerOptions(
        capabilities: mcp.ServerCapabilities(
          tools: mcp.ServerCapabilitiesTools(),
        ),
        instructions:
            'Run Thinai\'s on-device model. Use chat to ask it something '
            'and list_models to see installed model ids.',
        protocol: mcp.McpProtocol.stable,
      ),
    );

    server.registerTool(
      'chat',
      description:
          'Ask the on-device model a question and return its text reply.',
      inputSchema: mcp.JsonSchema.object(
        properties: {
          'prompt': mcp.JsonSchema.string(
            description: 'The message to send to the model.',
          ),
          'system': mcp.JsonSchema.string(
            description: 'Optional system instructions for the model.',
          ),
          'model': mcp.JsonSchema.string(
            description:
                'Installed model id. Defaults to the first installed model.',
          ),
        },
        required: ['prompt'],
      ),
      callback: (args, extra) async {
        final prompt = args['prompt'];
        if (prompt is! String || prompt.trim().isEmpty) {
          return _toolError('The prompt is required.');
        }
        final system = args['system'];
        if (system != null && system is! String) {
          return _toolError('The system field must be a string.');
        }
        final model = args['model'];
        if (model != null && model is! String) {
          return _toolError('The model field must be a string.');
        }
        try {
          final reply = await _backend.chat(
            prompt: prompt,
            system: system as String?,
            model: model as String?,
          );
          return mcp.CallToolResult.fromContent([mcp.TextContent(text: reply)]);
        } catch (error) {
          return _toolError(_messageFor(error));
        }
      },
    );

    server.registerTool(
      'list_models',
      description: 'List the models installed in Thinai.',
      inputSchema: mcp.JsonSchema.object(properties: {}),
      callback: (args, extra) async {
        try {
          final models = await _backend.listModels();
          return mcp.CallToolResult.fromContent([
            mcp.TextContent(
              text: jsonEncode({
                'models': [
                  for (final model in models)
                    {'id': model.id, 'name': model.displayName},
                ],
              }),
            ),
          ]);
        } catch (error) {
          return _toolError(_messageFor(error));
        }
      },
    );

    return server;
  }
}

mcp.CallToolResult _toolError(String message) => mcp.CallToolResult(
  isError: true,
  content: [mcp.TextContent(text: message)],
);

String _messageFor(Object error) =>
    error is McpModelException ? error.message : error.toString();
