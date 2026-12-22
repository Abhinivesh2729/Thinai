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
      () =>
          McpServerConfig.fromJson({'name': 'n', 'endpoint': 'https://x/mcp'}),
      throwsFormatException,
    );
  });

  test('an http endpoint on a remote host is rejected', () {
    expect(
      () => McpServerConfig.fromJson({
        'id': 'a',
        'name': 'n',
        'endpoint': 'http://example.com/mcp',
      }),
      throwsFormatException,
    );
  });

  test('http is allowed for local hosts', () {
    for (final endpoint in [
      'http://localhost:9999/mcp',
      'http://127.0.0.1:9999/mcp',
      'http://127.12.34.56:9999/mcp',
      'http://10.0.0.5:9999/mcp',
      'http://172.16.0.2:9999/mcp',
      'http://172.31.255.255:9999/mcp',
      'http://192.168.1.10:9999/mcp',
      'http://[::1]:9999/mcp',
      'http://myserver.local:9999/mcp',
    ]) {
      expect(
        McpServerConfig.fromJson({
          'id': 'a',
          'name': 'n',
          'endpoint': endpoint,
        }).endpoint.toString(),
        endpoint,
        reason: endpoint,
      );
    }
  });

  test('http on 172.32.x is remote and rejected', () {
    expect(
      () => McpServerConfig.fromJson({
        'id': 'a',
        'name': 'n',
        'endpoint': 'http://172.32.0.1:9999/mcp',
      }),
      throwsFormatException,
    );
  });

  test('isLocalMcpHost classifies loopback, private, and remote hosts', () {
    expect(isLocalMcpHost('localhost'), isTrue);
    expect(isLocalMcpHost('127.0.0.1'), isTrue);
    expect(isLocalMcpHost('10.1.2.3'), isTrue);
    expect(isLocalMcpHost('172.16.5.4'), isTrue);
    expect(isLocalMcpHost('172.31.0.1'), isTrue);
    expect(isLocalMcpHost('192.168.0.1'), isTrue);
    expect(isLocalMcpHost('::1'), isTrue);
    expect(isLocalMcpHost('printer.local'), isTrue);
    expect(isLocalMcpHost('example.com'), isFalse);
    expect(isLocalMcpHost('172.32.0.1'), isFalse);
    expect(isLocalMcpHost('172.15.0.1'), isFalse);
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
