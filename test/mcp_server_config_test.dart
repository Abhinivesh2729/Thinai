import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/mcp/mcp_server_config.dart';

void main() {
  final config = McpServerConfig(
    id: 'a',
    name: 'Tools',
    endpoint: Uri(scheme: 'https', host: 'example.com', path: '/mcp'),
    enabled: true,
    consented: true,
  );

  test('JSON round-trips every field', () {
    final decoded = McpServerConfig.fromJson(config.toJson());
    expect(decoded.toJson(), config.toJson());
    expect(decoded.enabled, isTrue);
    expect(decoded.consented, isTrue);
  });

  test('missing flags default to false', () {
    final parsed = McpServerConfig.fromJson({
      'id': 'a',
      'name': 'n',
      'endpoint': 'http://127.0.0.1:9/mcp',
    });
    expect(parsed.enabled, isFalse);
    expect(parsed.consented, isFalse);
  });

  test('a non-http(s) endpoint is rejected', () {
    expect(
      () => McpServerConfig.fromJson({
        'id': 'a',
        'name': 'n',
        'endpoint': 'ftp://x/mcp',
      }),
      throwsFormatException,
    );
  });

  test('an endpoint without a host is rejected', () {
    expect(
      () => McpServerConfig.fromJson({
        'id': 'a',
        'name': 'n',
        'endpoint': 'http:///mcp',
      }),
      throwsFormatException,
    );
  });

  test('missing required fields are rejected', () {
    expect(
      () => McpServerConfig.fromJson({
        'name': 'n',
        'endpoint': 'https://x/mcp',
      }),
      throwsFormatException,
    );
  });

  test('copyWith replaces only the given fields', () {
    final copy = config.copyWith(name: 'other');
    expect(copy.name, 'other');
    expect(copy.id, config.id);
    expect(copy.endpoint, config.endpoint);
    expect(copy.enabled, isTrue);
    expect(copy.consented, isTrue);
  });
}
