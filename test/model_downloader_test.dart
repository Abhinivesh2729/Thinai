import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/models_repo/downloader.dart';
import 'package:local_llm/models_repo/model_store.dart';

/// Serves one response per request: a body of [content], a status, or a
/// stream that fails or never ends.
class _Server implements HttpClientAdapter {
  _Server(this.content);

  List<int> content;
  int status = 200;

  /// Fail the body after the first chunk, as a socket reset does.
  bool errorMidway = false;

  /// Send the first chunk and then nothing, as a stalled connection does.
  bool stall = false;

  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (status != 200) {
      throw DioException.badResponse(
        statusCode: status,
        requestOptions: options,
        response: Response(requestOptions: options, statusCode: status),
      );
    }
    final controller = StreamController<Uint8List>();
    () async {
      final half = content.length ~/ 2;
      controller.add(Uint8List.fromList(content.sublist(0, half)));
      await Future<void>.delayed(Duration.zero);
      if (stall) return;
      if (errorMidway) {
        controller.addError(const SocketException('Connection reset by peer'));
        await controller.close();
        return;
      }
      controller.add(Uint8List.fromList(content.sublist(half)));
      await controller.close();
    }();
    return ResponseBody(
      controller.stream,
      200,
      headers: {
        Headers.contentLengthHeader: ['${content.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

List<int> _bytes(int n) => List.generate(n, (i) => (i * 13) % 256);

DioException _dio(DioExceptionType type, {int? status, Object? error}) {
  final options = RequestOptions(path: 'https://example.test/m.gguf');
  return DioException(
    requestOptions: options,
    type: type,
    error: error,
    response: status == null
        ? null
        : Response(requestOptions: options, statusCode: status),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory base;
  late Directory models;

  setUpAll(() async {
    base = await Directory.systemTemp.createTemp('thinai_downloader_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => base.path,
        );
    models = await ModelStore.instance.modelsDir();
  });

  setUp(() {
    // The foreground service is Android only; off Android every call is a
    // no-op, which keeps the notification plugin out of these tests.
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    for (final entry in models.listSync()) {
      entry.deleteSync(recursive: true);
    }
  });

  tearDownAll(() async {
    if (await base.exists()) await base.delete(recursive: true);
  });

  ModelDownloader downloader(_Server server) =>
      ModelDownloader(dio: Dio()..httpClientAdapter = server);

  group('ModelDownloader.start', () {
    test('rejects a URL that is not a .gguf file', () async {
      final server = _Server(_bytes(10));
      await expectLater(
        downloader(server).start('https://example.test/readme.md'),
        throwsA(isA<FormatException>()),
      );
      expect(server.requests, isEmpty);
    });

    test('downloads into the models folder and reports done', () async {
      final server = _Server(_bytes(64));
      final changed = ModelStore.instance.changes.first;

      final handle = await downloader(
        server,
      ).start('https://example.test/org/repo/resolve/main/Tiny-Q4.gguf');
      final events = await handle.progress.toList();

      expect(handle.destPath, '${models.path}/Tiny-Q4.gguf');
      expect(handle.label, 'Tiny-Q4');
      expect(events.last.done, isTrue);
      expect(events.last.error, isNull);
      expect(events.last.received, 64);
      expect(events.last.total, 64);
      expect(events.last.fraction, 1.0);
      expect(events.where((e) => !e.done), isNotEmpty);
      expect(await File(handle.destPath).readAsBytes(), server.content);
      // The part and its record are gone once the file is in place.
      expect(await File('${handle.destPath}.part').exists(), isFalse);
      expect(
        await File(partialMetaPath('${handle.destPath}.part')).exists(),
        isFalse,
      );
      await changed.timeout(const Duration(seconds: 1));
    });

    test('labels by the display name, trimmed, when one is given', () async {
      final handle = await downloader(_Server(_bytes(8))).start(
        'https://example.test/a.gguf',
        filename: 'custom.gguf',
        displayName: '  Qwen 3 1.7B  ',
      );
      await handle.progress.drain<void>();
      expect(handle.label, 'Qwen 3 1.7B');
      expect(handle.destPath, endsWith('/custom.gguf'));
    });

    test('a blank display name falls back to the file name', () async {
      final handle = await downloader(_Server(_bytes(8))).start(
        'https://example.test/a.gguf',
        filename: 'Phi-Mini.GGUF',
        displayName: '   ',
      );
      await handle.progress.drain<void>();
      expect(handle.label, 'Phi-Mini');
    });

    test('a URL with no path is named model.gguf', () async {
      final handle = await downloader(
        _Server(_bytes(8)),
      ).start('https://example.test/');
      await handle.progress.drain<void>().catchError((_) {});
      expect(handle.destPath, endsWith('/model.gguf'));
    });

    test('a pause is reported as cancelled, not as an error', () async {
      final server = _Server(_bytes(40))..stall = true;
      final handle = await downloader(
        server,
      ).start('https://example.test/stalled.gguf');
      final events = <DownloadProgress>[];
      final finished = handle.progress.listen(events.add).asFuture<void>();

      await Future<void>.delayed(const Duration(milliseconds: 20));
      handle.cancel();
      handle.cancel(); // A second tap is harmless.
      await finished;

      final last = events.last;
      expect(last.done, isTrue);
      expect(last.cancelled, isTrue);
      expect(last.error, isNull);
      expect(last.received, 20);
      // The bytes already on the phone stay for a resume.
      expect(await File('${handle.destPath}.part').length(), 20);
      expect(await File(handle.destPath).exists(), isFalse);
    });

    test('a server error ends with a readable message', () async {
      final server = _Server(_bytes(8))..status = 404;
      final handle = await downloader(
        server,
      ).start('https://example.test/gone.gguf');
      final last = await handle.progress.last;

      expect(last.done, isTrue);
      expect(last.cancelled, isFalse);
      expect(last.error, 'That model is no longer available');
    });

    test('a connection reset mid-body keeps the part', () async {
      final server = _Server(_bytes(30))..errorMidway = true;
      final handle = await downloader(
        server,
      ).start('https://example.test/reset.gguf');
      final last = await handle.progress.last;

      expect(last.done, isTrue);
      expect(last.error, 'No internet connection');
      expect(last.received, 15);
      expect(await File('${handle.destPath}.part').length(), 15);
    });
  });

  group('describeDownloadError', () {
    test('names what the user can do for each Dio failure', () {
      expect(describeDownloadError(_dio(DioExceptionType.cancel)), 'Cancelled');
      expect(
        describeDownloadError(_dio(DioExceptionType.connectionError)),
        'No internet connection',
      );
      for (final type in [
        DioExceptionType.connectionTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.transformTimeout,
      ]) {
        expect(
          describeDownloadError(_dio(type)),
          'Connection timed out - check your signal and try again',
        );
      }
      expect(
        describeDownloadError(_dio(DioExceptionType.badCertificate)),
        'Could not verify the download server',
      );
    });

    test('maps HTTP statuses', () {
      String status(int? code) => describeDownloadError(
        _dio(DioExceptionType.badResponse, status: code),
      );
      expect(status(404), 'That model is no longer available');
      expect(status(401), 'That model needs sign-in to download');
      expect(status(403), 'That model needs sign-in to download');
      expect(status(500), 'Download server error (500)');
      expect(status(null), 'Download server error');
    });

    test('looks through an unknown Dio error to its cause', () {
      expect(
        describeDownloadError(
          _dio(
            DioExceptionType.unknown,
            error: const FileSystemException('write failed'),
          ),
        ),
        'Not enough storage on this phone',
      );
      expect(
        describeDownloadError(
          _dio(
            DioExceptionType.unknown,
            error: const SocketException('Failed host lookup'),
          ),
        ),
        'No internet connection',
      );
    });

    test('reads plain errors', () {
      expect(
        describeDownloadError(Exception('No space left on device')),
        'Not enough storage on this phone',
      );
      expect(
        describeDownloadError(
          const HttpException('Connection closed before the download'),
        ),
        'No internet connection',
      );
      // The class prefix is dropped, and only the first line is kept.
      expect(
        describeDownloadError(StateError('disk is busy\nstack')),
        'disk is busy',
      );
      // A colon far into the text is part of the message, not a prefix.
      final long = '${'x' * 50}: tail';
      expect(describeDownloadError(long), long);
    });
  });
}
