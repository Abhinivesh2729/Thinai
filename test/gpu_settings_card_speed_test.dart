import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:local_llm/llm/generation_settings.dart';
import 'package:local_llm/llm/gpu_support.dart';
import 'package:local_llm/llm/llm_engine.dart';
import 'package:local_llm/models_repo/model_store.dart';
import 'package:local_llm/state/providers.dart';
import 'package:local_llm/ui/widgets/gpu_settings_card.dart';

/// Engine that answers each `generate` with a scripted run per backend.
class _FakeEngine implements LlmEngine {
  /// Builds the stream for a run on [backend].
  Stream<LlmToken> Function(GpuBackend backend) script = (_) =>
      Stream.fromIterable([_run(tokens: 5, decodeMs: 1000, done: true)]);

  final backends = <GpuBackend>[];
  final prompts = <String>[];
  final paths = <String?>[];

  @override
  Stream<LlmToken> generate(
    String prompt, {
    String? modelPath,
    GenerationOptions options = const GenerationOptions(),
  }) {
    prompts.add(prompt);
    paths.add(modelPath);
    backends.add(options.gpuBackend);
    return script(options.gpuBackend);
  }

  @override
  void setActiveModel(String? path, {String? projectorPath}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Model store that knows exactly one installed model.
class _FakeStore implements ModelStore {
  _FakeStore(this.model);
  final LocalModel model;

  @override
  Future<LocalModel?> findById(String id) async =>
      id == model.id ? model : null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Active-model controller that starts with [id] already loaded.
class _Active extends ActiveModelController {
  _Active(super.engine, super.store, String? id) {
    state = id;
  }
}

final _model = LocalModel(
  id: 'tiny',
  displayName: 'tiny.gguf',
  path: '/nowhere/tiny.gguf',
  sizeBytes: 1 << 30,
  modifiedAt: DateTime(2026, 1, 1),
);

/// One finished run: [tokens] decoded over [decodeMs], [promptTokens] read in
/// [ttftMs]. 5 tokens over a second is 4 tok/s; 20 prompt tokens in half a
/// second is 40 tok/s.
LlmToken _run({
  int tokens = 5,
  int decodeMs = 1000,
  int promptTokens = 20,
  int ttftMs = 500,
  bool done = true,
}) => LlmToken(
  delta: '',
  full: 'blue',
  done: done,
  stats: LlmStats(
    tokens: tokens,
    timeToFirstToken: Duration(milliseconds: ttftMs),
    decodeTime: Duration(milliseconds: decodeMs),
    elapsed: Duration(milliseconds: ttftMs + decodeMs),
    promptTokens: promptTokens,
  ),
);

const _adreno = GpuDevice(
  backend: GpuBackend.opencl,
  name: 'QUALCOMM Adreno(TM) 732',
  totalBytes: 0,
  freeBytes: 0,
);
const _mali = GpuDevice(
  backend: GpuBackend.vulkan,
  name: 'Mali-G68',
  totalBytes: 0,
  freeBytes: 0,
);

Future<_FakeEngine> _pump(
  WidgetTester tester, {
  List<GpuDevice> devices = const [_mali],
  String? activeId = 'tiny',
  _FakeEngine? engine,
  void Function()? onProbe,
}) async {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final fake = engine ?? _FakeEngine();
  final store = _FakeStore(_model);
  final container = ProviderContainer(
    overrides: [
      gpuCrashNoticeProvider.overrideWith((ref) => null),
      llmEngineProvider.overrideWithValue(fake),
      modelStoreProvider.overrideWithValue(store),
      activeModelIdProvider.overrideWith(
        (ref) => _Active(fake, store, activeId),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GpuSettingsCard(
              probe: () async {
                onProbe?.call();
                return devices;
              },
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return fake;
}

Future<void> _findGpu(WidgetTester tester) async {
  await tester.tap(find.text('Find GPU'));
  await tester.pump();
  await tester.pump();
}

/// Lets a speed test finish. Building the options reads the model file with
/// real I/O, so real time has to pass between frames.
Future<void> _letTestFinish(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 400 && find.text('Testing…').evaluate().isNotEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(find.text('Testing…'), findsNothing, reason: 'the test never ended');
}

Future<void> _setGpu(WidgetTester tester, GpuBackend gpu) async {
  await tester.runAsync(() => GenerationSettingsStore.instance.setGpu(gpu));
}

void main() {
  setUpAll(() async {
    // Load the settings store once in the real zone; a Future cached inside
    // one test's fake-async zone never delivers in the next.
    SharedPreferences.setMockInitialValues({});
    await GenerationSettingsStore.instance.ensureLoaded();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await GenerationSettingsStore.instance.setGpu(GpuBackend.none);
  });

  testWidgets('says so when the phone has no usable GPU', (tester) async {
    await _pump(tester, devices: const []);
    await _findGpu(tester);

    expect(find.text('No usable GPU. Using the CPU.'), findsOneWidget);
    expect(find.text('Find GPU'), findsNothing);
    expect(find.text('Speed test'), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);
  });

  testWidgets('lists found GPUs and offers only their backends', (
    tester,
  ) async {
    await _pump(tester, devices: const [_mali]);
    await _findGpu(tester);

    expect(find.text('Found: Mali-G68 (Vulkan)'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNWidgets(3));
    expect(find.text('Auto (Vulkan)'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Vulkan'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'OpenCL'), findsNothing);
  });

  testWidgets('auto prefers OpenCL on an Adreno phone', (tester) async {
    await _pump(tester, devices: const [_mali, _adreno]);
    await _findGpu(tester);

    expect(find.text('Auto (OpenCL)'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNWidgets(4));
  });

  testWidgets('picking a backend saves it', (tester) async {
    await _pump(tester, devices: const [_mali]);
    await _findGpu(tester);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Vulkan'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    expect(GenerationSettingsStore.instance.settings.gpu, GpuBackend.vulkan);
    final chip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'Vulkan'),
    );
    expect(chip.selected, isTrue);
  });

  testWidgets('probes on open when the GPU is already on', (tester) async {
    await _setGpu(tester, GpuBackend.opencl);
    var probes = 0;
    await _pump(tester, devices: const [], onProbe: () => probes++);
    await tester.pump();

    expect(probes, 1, reason: 'the driver was already accepted');
    expect(find.text('Find GPU'), findsNothing);
    expect(find.text('No usable GPU. Using the CPU.'), findsOneWidget);
  });

  testWidgets('a saved GPU the probe no longer finds can still be turned off', (
    tester,
  ) async {
    await _setGpu(tester, GpuBackend.opencl);
    await _pump(tester, devices: const []);
    await tester.pump();

    expect(find.text('No usable GPU. Using the CPU.'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNWidgets(2));
    expect(find.widgetWithText(ChoiceChip, 'OpenCL'), findsOneWidget);
    final speedTest = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text('Speed test'),
        matching: find.bySubtype<ButtonStyleButton>(),
      ),
    );
    expect(speedTest.onPressed, isNull, reason: 'no GPU to test');

    await tester.tap(find.widgetWithText(ChoiceChip, 'Off'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();

    expect(GenerationSettingsStore.instance.settings.gpu, GpuBackend.none);
    expect(find.byType(ChoiceChip), findsNothing);
  });

  testWidgets('asks for a model before a speed test', (tester) async {
    final engine = await _pump(tester, activeId: null);
    await _findGpu(tester);

    await tester.tap(find.text('Speed test'));
    await tester.pump();
    await tester.pump();

    expect(find.text('Load a model first.'), findsOneWidget);
    expect(engine.backends, isEmpty);
  });

  testWidgets('runs each backend twice and says the GPU is faster', (
    tester,
  ) async {
    final engine = _FakeEngine()
      ..script = (backend) => Stream.fromIterable([
        _run(done: false, tokens: 1),
        // CPU 4 tok/s, GPU 8 tok/s.
        _run(decodeMs: backend == GpuBackend.none ? 1000 : 500),
      ]);
    await _pump(tester, engine: engine);
    await _findGpu(tester);

    await tester.tap(find.text('Speed test'));
    await _letTestFinish(tester);

    expect(engine.backends, [
      GpuBackend.none,
      GpuBackend.none,
      GpuBackend.vulkan,
      GpuBackend.vulkan,
    ], reason: 'the first run of each pays for loading the model');
    expect(engine.paths, everyElement('/nowhere/tiny.gguf'));
    expect(find.text('CPU'), findsOneWidget);
    expect(find.text('40.0 tok/s'), findsNWidgets(2));
    expect(find.text('4.0 tok/s'), findsOneWidget);
    expect(find.text('8.0 tok/s'), findsOneWidget);
    expect(find.text('GPU is faster here.'), findsOneWidget);
    expect(find.text('Speed test'), findsOneWidget);
  });

  testWidgets('tests the saved backend and says when the CPU wins', (
    tester,
  ) async {
    await _setGpu(tester, GpuBackend.opencl);
    final engine = _FakeEngine()
      ..script = (backend) => Stream.fromIterable([
        _run(decodeMs: backend == GpuBackend.none ? 500 : 1000),
      ]);
    await _pump(tester, engine: engine, devices: const [_adreno, _mali]);
    await tester.pump();

    await tester.tap(find.text('Speed test'));
    await _letTestFinish(tester);

    expect(engine.backends.toSet(), {GpuBackend.none, GpuBackend.opencl});
    expect(find.text('CPU is faster here. Keep the GPU off.'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(Table), matching: find.text('OpenCL')),
      findsOneWidget,
    );
  });

  testWidgets('calls a close race even and shows no prompt rate without one', (
    tester,
  ) async {
    final engine = _FakeEngine()
      ..script = (backend) => Stream.fromIterable([
        _run(
          promptTokens: 0,
          decodeMs: backend == GpuBackend.none ? 1000 : 1050,
        ),
      ]);
    await _pump(tester, engine: engine);
    await _findGpu(tester);

    await tester.tap(find.text('Speed test'));
    await _letTestFinish(tester);

    expect(find.text('About the same.'), findsOneWidget);
    expect(find.text('-'), findsNWidgets(2));
  });

  testWidgets('reports an engine error instead of numbers', (tester) async {
    final engine = _FakeEngine()
      ..script = (backend) => Stream.fromIterable([
        const LlmToken(
          delta: '',
          full: 'out of memory',
          done: true,
          isError: true,
        ),
      ]);
    await _pump(tester, engine: engine);
    await _findGpu(tester);

    await tester.tap(find.text('Speed test'));
    await _letTestFinish(tester);

    expect(find.textContaining('Test failed:'), findsOneWidget);
    expect(find.textContaining('out of memory'), findsOneWidget);
    expect(find.byType(Table), findsNothing);
    expect(engine.backends, [GpuBackend.none]);
  });
}
