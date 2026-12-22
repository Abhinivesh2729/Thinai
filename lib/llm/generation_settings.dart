/// How each model generates: its context window and sampling settings, as the
/// user set them, applied the same way in the Chat tab and by the API server.
///
/// One store behind both on purpose. A model tuned in chat and then served to
/// a laptop should behave the same on the laptop; two settings screens that
/// could disagree would make "why is the API answer different" unanswerable.
///
/// A plain singleton rather than only a Riverpod notifier because the HTTP
/// routes live outside the widget tree and already reach the engine and the
/// model store the same way.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../models_repo/catalog.dart';
import '../models_repo/device_profile.dart';
import '../models_repo/gguf_metadata.dart';
import '../models_repo/model_store.dart';
import 'context_limits.dart';
import 'llm_engine.dart';

/// Temperature when nobody has chosen one: enough variety to read naturally,
/// low enough that the small models this app runs stay on topic.
const double kDefaultTemperature = 0.7;

/// Highest temperature offered. Past 2 every model this app runs produces
/// noise.
const double kMaxTemperature = 2.0;

/// Top-K when nobody has chosen one: llama.cpp's own default.
const int kDefaultTopK = 40;

/// Highest Top-K offered. Past this the cut stops removing anything a model
/// this size would plausibly pick; 0 turns it off altogether.
const int kMaxTopK = 100;

/// Top-P when nobody has chosen one: llama.cpp's own default, which trims the
/// long tail of unlikely tokens without flattening the reply.
const double kDefaultTopP = 0.95;

/// Lowest Top-P offered. Below this the model is all but greedy, which
/// temperature 0 already says more plainly.
const double kMinTopP = 0.05;

/// "All layers", as Ollama and llama.cpp spell it.
const int kAllGpuLayers = 999;

final _jinjaTag = RegExp(r'\{\{.*?\}\}|\{%.*?%\}', dotAll: true);
final _toolsVariable = RegExp(r'\btools\b');

/// Whether [template] reads `tools` inside a Jinja expression or statement.
///
/// Plain text or a Jinja comment mentioning "tools" is not enough: the
/// template has to use the variable to render the schemas and calls.
bool _templateUsesTools(String template) => _jinjaTag
    .allMatches(template)
    .any((tag) => _toolsVariable.hasMatch(tag.group(0)!));

/// One model's settings. Null fields mean "never set": the default applies,
/// and follows any change to the default rather than freezing it.
class ModelGenerationSettings {
  final int? contextSize;
  final double? temperature;
  final int? topK;
  final double? topP;

  /// Whether a model with a thinking mode reasons before answering. Only
  /// stored once switched off or back on; never set means the template's
  /// default, which for every such model this app runs is on.
  final bool? thinking;

  const ModelGenerationSettings({
    this.contextSize,
    this.temperature,
    this.topK,
    this.topP,
    this.thinking,
  });

  bool get isDefault =>
      contextSize == null &&
      temperature == null &&
      topK == null &&
      topP == null &&
      thinking == null;

  Map<String, dynamic> toJson() => {
    if (contextSize != null) 'contextSize': contextSize,
    if (temperature != null) 'temperature': temperature,
    if (topK != null) 'topK': topK,
    if (topP != null) 'topP': topP,
    if (thinking != null) 'thinking': thinking,
  };

  factory ModelGenerationSettings.fromJson(Map<String, dynamic> json) =>
      ModelGenerationSettings(
        contextSize: (json['contextSize'] as num?)?.toInt(),
        temperature: (json['temperature'] as num?)?.toDouble(),
        topK: (json['topK'] as num?)?.toInt(),
        topP: (json['topP'] as num?)?.toDouble(),
        thinking: json['thinking'] as bool?,
      );
}

/// Everything the store holds. Immutable, so a Riverpod listener sees a new
/// value on every change.
class GenerationSettings {
  final Map<String, ModelGenerationSettings> perModel;

  /// GPU acceleration, for every model. Off unless chosen: a phone's GPU
  /// driver is the least tested code on it, and for small models the CPU is
  /// often just as fast.
  final GpuBackend gpu;

  const GenerationSettings({
    this.perModel = const {},
    this.gpu = GpuBackend.none,
  });

  ModelGenerationSettings forModel(String id) =>
      perModel[id] ?? const ModelGenerationSettings();

  Map<String, dynamic> toJson() => {
    'gpu': gpu.storageKey,
    'perModel': {
      for (final e in perModel.entries)
        if (!e.value.isDefault) e.key: e.value.toJson(),
    },
  };

  factory GenerationSettings.fromJson(Map<String, dynamic> json) {
    final raw = json['perModel'];
    return GenerationSettings(
      gpu: GpuBackend.fromStorageKey(json['gpu'] as String?) ?? GpuBackend.none,
      perModel: {
        if (raw is Map)
          for (final e in raw.entries)
            if (e.value is Map)
              e.key as String: ModelGenerationSettings.fromJson(
                (e.value as Map).cast<String, dynamic>(),
              ),
      },
    );
  }
}

/// What a model is running with, resolved against its limits — what the
/// settings sheet shows and what a request is sent with.
class ResolvedGeneration {
  final ContextLimit limit;
  final int contextSize;
  final double temperature;
  final int topK;
  final double topP;

  /// Whether thinking is on. Meaningful only for a model whose template has a
  /// thinking mode; the rest ignore it.
  final bool thinking;

  const ResolvedGeneration({
    required this.limit,
    required this.contextSize,
    required this.temperature,
    this.topK = kDefaultTopK,
    this.topP = kDefaultTopP,
    this.thinking = true,
  });
}

class GenerationSettingsStore {
  GenerationSettingsStore._();
  static final GenerationSettingsStore instance = GenerationSettingsStore._();

  static const _key = 'generation_settings_v1';

  GenerationSettings _settings = const GenerationSettings();
  GenerationSettings get settings => _settings;

  final _changes = StreamController<GenerationSettings>.broadcast();
  Stream<GenerationSettings> get changes => _changes.stream;

  Future<void>? _loading;
  DeviceProfile? _device;

  /// Pins the phone the context cap is worked out for. Without it the cap
  /// follows the RAM of whatever machine runs the tests.
  @visibleForTesting
  set deviceForTesting(DeviceProfile? device) => _device = device;

  /// Reads how much memory is free right now (`MemAvailable`), or null where
  /// that cannot be read. Swappable for tests.
  @visibleForTesting
  Future<int?> Function() readAvailableBytes = _readAvailableBytes;

  static Future<int?> _readAvailableBytes() async =>
      (await DeviceProfile.read()).availableRamBytes;

  /// [contextSize] capped to what fits beside [model] in memory free right
  /// now, counting the weights, the KV cache and the compute buffers.
  ///
  /// The cap in [limitFor] is a share of total RAM: what this phone could run,
  /// not what it can run with everything else it has open. A model already
  /// loaded from a recent request keeps its window, since its own footprint
  /// is missing from free memory and sizing it again would only force a
  /// reload. Otherwise every idle model is unloaded first, so the reading
  /// counts other apps and not a model about to be replaced.
  Future<int> fitToFreeMemory(LocalModel model, int contextSize) async {
    final engine = LlmEngine.instance;
    final loaded = engine.residentContext(model.path);
    if (loaded != null) return contextSize < loaded ? contextSize : loaded;
    // Off a phone (tests, a desktop without /proc/meminfo) there is nothing
    // to measure against.
    if (await readAvailableBytes() == null) return contextSize;
    await engine.releaseIdle();
    final available = await readAvailableBytes();
    if (available == null) return contextSize;
    final info = await readGgufInfo(model.path);
    final cap = freeMemoryContextCap(
      availableBytes: available,
      fileBytes: model.sizeBytes,
      kvBytesPerToken: info?.kvBytesPerToken,
    );
    return cap == null || cap >= contextSize ? contextSize : cap;
  }

  /// Loads the saved settings once. Safe to call from anywhere, any number of
  /// times; later calls wait on the first.
  Future<void> ensureLoaded() => _loading ??= _load();

  /// Forgets the memoised settings read.
  ///
  /// Widget tests share this singleton while each `testWidgets` runs in its own
  /// fake-async zone; a future completed in one zone does not resume in the
  /// next, so a second test would wait forever on the cached one.
  @visibleForTesting
  void resetLoadingForTesting() => _loading = null;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw != null) {
        _settings = GenerationSettings.fromJson(
          (jsonDecode(raw) as Map).cast<String, dynamic>(),
        );
        _changes.add(_settings);
      }
    } on Object {
      // Corrupt settings are not worth a crash: defaults apply.
    }
  }

  Future<void> _save(GenerationSettings next) async {
    _settings = next;
    _changes.add(next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(next.toJson()));
  }

  Future<void> update(
    String modelId, {
    int? contextSize,
    double? temperature,
    int? topK,
    double? topP,
    bool? thinking,
  }) async {
    await ensureLoaded();
    final current = _settings.forModel(modelId);
    final next = ModelGenerationSettings(
      contextSize: contextSize ?? current.contextSize,
      temperature: temperature ?? current.temperature,
      topK: topK ?? current.topK,
      topP: topP ?? current.topP,
      thinking: thinking ?? current.thinking,
    );
    await _save(
      GenerationSettings(
        gpu: _settings.gpu,
        perModel: {..._settings.perModel, modelId: next},
      ),
    );
  }

  Future<void> reset(String modelId) async {
    await ensureLoaded();
    await _save(
      GenerationSettings(
        gpu: _settings.gpu,
        perModel: {..._settings.perModel}..remove(modelId),
      ),
    );
  }

  Future<void> setGpu(GpuBackend gpu) async {
    await ensureLoaded();
    await _save(GenerationSettings(gpu: gpu, perModel: _settings.perModel));
  }

  /// Whether [model] has a thinking mode that can be switched off: its chat
  /// template reads `enable_thinking` (Qwen3, Qwen3.5, SmolLM3, ...).
  ///
  /// Read from the file rather than the catalogue so a model imported or
  /// downloaded by URL gets the switch too, and a reasoning model that cannot
  /// stop thinking does not get one that does nothing.
  Future<bool> supportsThinkingToggle(LocalModel model) async {
    final template = await readGgufChatTemplate(model.path);
    return template != null && template.contains('enable_thinking');
  }

  /// Whether [model]'s chat template can render tool definitions and calls.
  ///
  /// Templates opt in by reading `tools` as a Jinja variable or by spelling a
  /// `tool_call` marker; without one there is nowhere to put the schemas and
  /// no way for the model to answer with a call, so those models keep the
  /// plain chat path.
  Future<bool> supportsToolCalling(LocalModel model) async {
    final template = await readGgufChatTemplate(model.path);
    return template != null &&
        (template.contains('tool_call') || _templateUsesTools(template));
  }

  /// The context cap for [model] on this phone.
  Future<ContextLimit> limitFor(LocalModel model) async {
    final device = _device ??= await DeviceProfile.read();
    final info = await readGgufInfo(model.path);
    int? catalogTrained;
    for (final entry in modelCatalog) {
      if (entry.servedId == model.id) {
        catalogTrained = entry.contextTokens;
        break;
      }
    }
    return contextLimitFor(
      info: info,
      catalogTrained: catalogTrained,
      fileBytes: model.sizeBytes,
      device: device,
    );
  }

  /// [model]'s settings, with any per-request values layered on top and the
  /// window clamped to what the model and phone can take.
  ///
  /// A request naming its own temperature, Top-K, Top-P, thinking switch or
  /// `num_ctx` wins over the saved setting — that is what an API client
  /// expects — but never past the cap.
  Future<ResolvedGeneration> resolve(
    LocalModel model, {
    int? requestedContext,
    double? requestedTemperature,
    int? requestedTopK,
    double? requestedTopP,
    bool? requestedThinking,
  }) async {
    await ensureLoaded();
    final limit = await limitFor(model);
    final saved = _settings.forModel(model.id);

    final wanted =
        requestedContext ??
        saved.contextSize ??
        (kDefaultContextSize < limit.cap ? kDefaultContextSize : limit.cap);
    final temperature =
        (requestedTemperature ?? saved.temperature ?? kDefaultTemperature)
            .clamp(0.0, kMaxTemperature)
            .toDouble();

    final topK = (requestedTopK ?? saved.topK ?? kDefaultTopK)
        .clamp(0, 1 << 20)
        .toInt();
    final topP = (requestedTopP ?? saved.topP ?? kDefaultTopP)
        .clamp(0.0, 1.0)
        .toDouble();

    return ResolvedGeneration(
      limit: limit,
      contextSize: limit.clamp(wanted),
      temperature: temperature,
      topK: topK,
      topP: topP,
      thinking: requestedThinking ?? saved.thinking ?? true,
    );
  }

  /// [GenerationOptions] for [model], ready to hand to the engine.
  ///
  /// [gpu] overrides the saved GPU choice for this request, e.g. the speed
  /// test running the same prompt on CPU and GPU.
  Future<GenerationOptions> optionsFor(
    LocalModel model, {
    int? requestedContext,
    double? requestedTemperature,
    int? requestedTopK,
    double? requestedTopP,
    bool? requestedThinking,
    int maxTokens = -1,
    List<String> stop = const [],
    String? grammar,
    GpuBackend? gpu,
  }) async {
    final resolved = await resolve(
      model,
      requestedContext: requestedContext,
      requestedTemperature: requestedTemperature,
      requestedTopK: requestedTopK,
      requestedTopP: requestedTopP,
      requestedThinking: requestedThinking,
    );
    var backend = gpu ?? _settings.gpu;
    // A backend that keeps failing loads is rested and the request runs on
    // the CPU; an explicit `gpu` argument (the speed test) still tries it.
    if (gpu == null &&
        backend != GpuBackend.none &&
        LlmEngine.instance.gpuFailures.isRested(backend)) {
      backend = GpuBackend.none;
    }
    return GenerationOptions(
      temperature: resolved.temperature,
      topP: resolved.topP,
      topK: resolved.topK,
      // Sent only to turn thinking off: on is every template's default, and
      // leaving the field out keeps requests to other models unchanged.
      enableThinking: resolved.thinking ? null : false,
      maxTokens: maxTokens,
      contextSize: await fitToFreeMemory(model, resolved.contextSize),
      // Every layer: llama.cpp caps this at the model's layer count, and a
      // partial offload on a phone's shared memory only adds copying.
      numGpuLayers: backend == GpuBackend.none ? 0 : kAllGpuLayers,
      gpuBackend: backend,
      stop: stop,
      grammar: grammar,
    );
  }
}
