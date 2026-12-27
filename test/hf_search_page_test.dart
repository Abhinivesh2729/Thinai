import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:local_llm/models_repo/device_profile.dart';
import 'package:local_llm/models_repo/hf_hub.dart';
import 'package:local_llm/models_repo/model_store.dart';
import 'package:local_llm/state/providers.dart';
import 'package:local_llm/ui/pages/models_page.dart';

import 'helpers/fonts.dart';

const _gib = 1024 * 1024 * 1024;

/// Answers Hub requests from [handle] and records each search query.
class _FakeHub implements HttpClientAdapter {
  _FakeHub(this.handle);

  ResponseBody Function(RequestOptions options) handle;
  final queries = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path == '/api/models') {
      queries.add(options.uri.queryParameters['search'] ?? '');
    }
    return handle(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, {int status = 200}) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

final _results = [
  {
    'id': 'acme/Tiny-GGUF',
    'downloads': 4200,
    'likes': 7,
    'gated': false,
    'lastModified': DateTime.now()
        .subtract(const Duration(days: 3))
        .toIso8601String(),
  },
  {'id': 'bolt/Small-GGUF', 'downloads': 12, 'likes': 0, 'gated': false},
  // Gated and private repos need a sign-in, so search hides them.
  {'id': 'lock/Gated-GGUF', 'downloads': 99, 'gated': 'manual'},
  {'id': 'lock/Private-GGUF', 'downloads': 99, 'private': true},
];

ResponseBody _serveResults(RequestOptions o) {
  if (o.uri.path == '/api/models') return _json(_results);
  if (o.uri.path.endsWith('README.md')) {
    return ResponseBody.fromString('A tiny model.', 200);
  }
  return _json({
    'id': 'acme/Tiny-GGUF',
    'sha': 'abc',
    'siblings': [
      {'rfilename': 'Tiny-Q4_K_M.gguf', 'size': 900 * 1024 * 1024},
    ],
  });
}

Future<void> _pump(
  WidgetTester tester,
  _FakeHub hub, {
  String initialQuery = '',
}) async {
  tester.view.physicalSize = const Size(420 * 2, 2000 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        hfHubProvider.overrideWithValue(
          HfHub(dio: Dio()..httpClientAdapter = hub),
        ),
        modelListProvider.overrideWith((ref) async => const <LocalModel>[]),
        partialDownloadsProvider.overrideWith(
          (ref) async => const <PartialDownload>[],
        ),
        deviceProfileProvider.overrideWith(
          (ref) async => const DeviceProfile(
            totalRamBytes: 4 * _gib,
            availableRamBytes: 2 * _gib,
            cores: 8,
          ),
        ),
      ],
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
        home: HfSearchPage(initialQuery: initialQuery),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  // Past the 450 ms debounce.
  await tester.pump(const Duration(milliseconds: 500));
  await _settle(tester);
}

void main() {
  setUpAll(loadRoboto);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('starts with the empty prompt and the network notice', (
    tester,
  ) async {
    final hub = _FakeHub(_serveResults);
    await _pump(tester, hub);

    expect(find.text('Hugging Face'), findsOneWidget);
    expect(find.text('Find any GGUF model'), findsOneWidget);
    expect(
      find.text('Search uses the internet. Chats stay private.'),
      findsOneWidget,
    );
    expect(hub.queries, isEmpty);
  });

  testWidgets('an initial query searches right away and lists open repos', (
    tester,
  ) async {
    final hub = _FakeHub(_serveResults);
    await _pump(tester, hub, initialQuery: 'tiny');

    expect(hub.queries, ['tiny']);
    expect(find.text('Results (2)'), findsOneWidget);
    expect(find.text('Most downloaded first'), findsOneWidget);
    expect(find.text('Tiny-GGUF'), findsOneWidget);
    expect(find.text('acme'), findsOneWidget);
    expect(find.text('4.2K'), findsOneWidget);
    expect(find.text('Small-GGUF'), findsOneWidget);
    expect(find.text('Gated-GGUF'), findsNothing);
    expect(find.text('Private-GGUF'), findsNothing);
  });

  testWidgets('typing waits for a pause and skips one-letter queries', (
    tester,
  ) async {
    final hub = _FakeHub(_serveResults);
    await _pump(tester, hub);

    await tester.enterText(find.byType(TextField), 'g');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField), 'ge');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.enterText(find.byType(TextField), 'gem');
    await tester.pump(const Duration(milliseconds: 100));
    expect(hub.queries, isEmpty);

    await tester.pump(const Duration(milliseconds: 500));
    await _settle(tester);
    expect(hub.queries, ['gem']);

    await _type(tester, 'g');
    expect(hub.queries, ['gem']);
    expect(find.text('Find any GGUF model'), findsOneWidget);
  });

  testWidgets('submitting searches at once and the same query only once', (
    tester,
  ) async {
    final hub = _FakeHub(_serveResults);
    await _pump(tester, hub);

    await tester.enterText(find.byType(TextField), 'tiny');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);
    expect(hub.queries, ['tiny']);
    expect(find.text('Results (2)'), findsOneWidget);

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settle(tester);
    expect(hub.queries, ['tiny']);
  });

  testWidgets('no match shows the query and a hint', (tester) async {
    final hub = _FakeHub((o) => _json(const []));
    await _pump(tester, hub);

    await _type(tester, 'zzzz');
    expect(find.text('No GGUF models match "zzzz"'), findsOneWidget);
    expect(find.text('Try a shorter name.'), findsOneWidget);
  });

  testWidgets('a failed search explains why and can be retried', (
    tester,
  ) async {
    final hub = _FakeHub((o) => _json({'error': 'busy'}, status: 503));
    await _pump(tester, hub);

    await _type(tester, 'tiny');
    expect(find.text('Search did not work'), findsOneWidget);
    expect(
      find.text('Hugging Face had a problem (503). Try again later.'),
      findsOneWidget,
    );

    hub.handle = _serveResults;
    await tester.tap(find.text('Try again'));
    await _settle(tester);
    expect(hub.queries, ['tiny', 'tiny']);
    expect(find.text('Results (2)'), findsOneWidget);
  });

  testWidgets('rate limiting says how long to wait', (tester) async {
    final hub = _FakeHub(
      (o) => ResponseBody.fromString(
        '{}',
        429,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
          'retry-after': ['120'],
        },
      ),
    );
    await _pump(tester, hub);

    await _type(tester, 'tiny');
    expect(
      find.text('Too many searches for now. Try again in 2 minutes.'),
      findsOneWidget,
    );
  });

  testWidgets('clear empties the field and the results', (tester) async {
    final hub = _FakeHub(_serveResults);
    await _pump(tester, hub, initialQuery: 'tiny');
    expect(find.text('Results (2)'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await _settle(tester);
    expect(find.text('Find any GGUF model'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('tapping a result opens its repo page', (tester) async {
    final hub = _FakeHub(_serveResults);
    await _pump(tester, hub, initialQuery: 'tiny');

    await tester.tap(find.text('Tiny-GGUF'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.byType(HfRepoPage), findsOneWidget);
    expect(find.text('GGUF files (1)'), findsOneWidget);
  });
}
