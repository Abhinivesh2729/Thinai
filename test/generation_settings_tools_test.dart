import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/llm/generation_settings.dart';
import 'package:local_llm/models_repo/model_store.dart';

Uint8List _ggufHeader(List<(String, int, Object)> kvs) {
  final out = BytesBuilder();
  void u32(int v) => out.add(
    (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List(),
  );
  void u64(int v) => out.add(
    (ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List(),
  );
  void str(String s) {
    final b = utf8.encode(s);
    u64(b.length);
    out.add(b);
  }

  u32(0x46554747);
  u32(3);
  u64(0);
  u64(kvs.length);
  for (final (key, type, value) in kvs) {
    str(key);
    u32(type);
    switch (type) {
      case 4:
        u32(value as int);
      case 8:
        str(value as String);
      case 9:
        u32(8);
        u64((value as List<String>).length);
        value.forEach(str);
      default:
        throw ArgumentError('type $type');
    }
  }
  return out.toBytes();
}

void main() {
  late Directory dir;
  var modelCount = 0;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('thinai-template-');
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  Future<LocalModel> modelWithTemplate(String? template) async {
    final file = File('${dir.path}/model_${modelCount++}.gguf');
    await file.writeAsBytes(
      _ggufHeader([
        ('general.architecture', 8, 'qwen3'),
        ('tokenizer.ggml.tokens', 9, List.generate(100, (i) => 'tok$i')),
        if (template != null) ('tokenizer.chat_template', 8, template),
      ]),
    );
    final stat = await file.stat();
    return LocalModel(
      id: 'test',
      displayName: 'Test',
      path: file.path,
      sizeBytes: stat.size,
      modifiedAt: stat.modified,
    );
  }

  test('a template that reads tools supports tool calling', () async {
    final model = await modelWithTemplate(
      '{%- if tools %}<|tool_call|>{%- endif %}',
    );
    expect(
      await GenerationSettingsStore.instance.supportsToolCalling(model),
      isTrue,
    );
  });

  test('a template that uses tools as a Jinja variable supports tool '
      'calling', () async {
    for (final template in [
      '{% if tools %}<|tool|>{% endif %}',
      '{% for tool in tools %}{{ tool }}{% endfor %}',
      '{% if tools is defined %}<|tool|>{% endif %}',
      '{{ tools | length }}',
    ]) {
      final model = await modelWithTemplate(template);
      expect(
        await GenerationSettingsStore.instance.supportsToolCalling(model),
        isTrue,
        reason: template,
      );
    }
  });

  test('a template with a tool_call marker supports tool calling', () async {
    final model = await modelWithTemplate('<|tool_call|>');
    expect(
      await GenerationSettingsStore.instance.supportsToolCalling(model),
      isTrue,
    );
  });

  test('a template without tools does not', () async {
    final model = await modelWithTemplate(
      '{%- if enable_thinking is defined %}a{%- endif %}',
    );
    expect(
      await GenerationSettingsStore.instance.supportsToolCalling(model),
      isFalse,
    );
  });

  test('prose mentioning tools does not support tool calling', () async {
    final model = await modelWithTemplate(
      'You have access to tools. '
      '{%- if enable_thinking is defined %}a{%- endif %}',
    );
    expect(
      await GenerationSettingsStore.instance.supportsToolCalling(model),
      isFalse,
    );
  });

  test(
    'a Jinja comment mentioning tools does not support tool calling',
    () async {
      final model = await modelWithTemplate(
        '{# tools #}{%- if enable_thinking is defined %}a{%- endif %}',
      );
      expect(
        await GenerationSettingsStore.instance.supportsToolCalling(model),
        isFalse,
      );
    },
  );

  test('a model without a template does not', () async {
    final model = await modelWithTemplate(null);
    expect(
      await GenerationSettingsStore.instance.supportsToolCalling(model),
      isFalse,
    );
  });
}
