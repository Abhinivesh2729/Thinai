import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/mcp/mcp_token_store.dart';

class _ThrowingPlatform extends TestFlutterSecureStoragePlatform {
  _ThrowingPlatform(super.data);

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async {
    throw PlatformException(code: 'read_failed');
  }

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    throw PlatformException(code: 'write_failed');
  }

  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async {
    throw PlatformException(code: 'read_failed');
  }
}

void main() {
  late Map<String, String> data;
  late FlutterSecureTokenStore store;

  setUp(() {
    data = {};
    FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform(
      data,
    );
    store = FlutterSecureTokenStore();
  });

  test('write stores the value under the prefixed key', () async {
    await store.write('abc', 'secret');
    expect(data[FlutterSecureTokenStore.keyFor('abc')], 'secret');
    expect(FlutterSecureTokenStore.keyFor('abc'), 'mcp_token_abc');
  });

  test('read returns the stored token and null when absent', () async {
    await store.write('abc', 'secret');
    expect(await store.read('abc'), 'secret');
    expect(await store.read('missing'), isNull);
  });

  test('delete removes the token and hasToken follows', () async {
    await store.write('abc', 'secret');
    expect(await store.hasToken('abc'), isTrue);
    await store.delete('abc');
    expect(await store.hasToken('abc'), isFalse);
    expect(await store.read('abc'), isNull);
  });

  test('storage failures propagate from read and write', () async {
    FlutterSecureStoragePlatform.instance = _ThrowingPlatform({});
    expect(store.read('abc'), throwsA(isA<PlatformException>()));
    expect(store.write('abc', 'secret'), throwsA(isA<PlatformException>()));
  });

  test('serverIds returns unprefixed ids and ignores other keys', () async {
    await store.write('abc', 'secret');
    await store.write('def', 'secret2');
    data['api_token_xyz'] = 'other-secret';
    expect(await store.serverIds(), {'abc', 'def'});
    expect(data['api_token_xyz'], 'other-secret');
  });

  test('serverIds propagates storage failures', () async {
    FlutterSecureStoragePlatform.instance = _ThrowingPlatform({});
    expect(store.serverIds(), throwsA(isA<PlatformException>()));
  });

  test('the default constructor builds a store', () {
    expect(FlutterSecureTokenStore(), isA<McpTokenStore>());
  });
}
