import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/llm/chat_message.dart';

void main() {
  test('a tool spec carries a name, description and JSON schema', () {
    const spec = ToolSpec(
      name: 'get_weather',
      description: 'Current weather for a city',
      parameters: {
        'type': 'object',
        'properties': {
          'city': {'type': 'string'},
        },
      },
    );

    expect(spec.name, 'get_weather');
    expect(spec.description, 'Current weather for a city');
    expect(spec.parameters['type'], 'object');
  });

  test('description and parameters have safe defaults', () {
    const spec = ToolSpec(name: 'ping');

    expect(spec.description, '');
    expect(spec.parameters, {'type': 'object', 'properties': {}});
  });
}
