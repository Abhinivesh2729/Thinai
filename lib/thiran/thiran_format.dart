/// Thiran (திறன், "ability"): Thinai's skill format for very small models.
///
/// An instruction-style skill (a SKILL.md of prose) assumes a model that can
/// read a page of rules and follow them. The models most people run in Thinai
/// have 200M to 500M parameters and a context window of one or two thousand
/// tokens per request: they cannot spare the room, and they do not follow
/// rules they are told, only patterns they are shown.
///
/// So a Thiran skill is a small program rather than a page of instructions:
///
/// * **Records, not prose.** The model's whole job is to write a few short
///   lines such as `ITEM | jute bag | 50 | 40`. Each skill declares its
///   record types ([ThiranRecord]); the line protocol is the same for all.
/// * **Grammar from the schema.** [ThiranSkill.grammar] turns those records
///   into a GBNF grammar, so every sampled token must fit a declared line.
///   The model cannot drift into chat, apologise, or invent a field.
/// * **Shown, not told.** Each tier carries one or two worked examples, sent
///   as earlier user/assistant turns. A 270M model copies a pattern far more
///   reliably than it obeys an instruction.
/// * **Tiers by model size.** [ThiranTier] `tiny` is for models of about 1B
///   parameters or less, `full` for the rest. The app picks; the user never
///   has to.
/// * **The app does the hard part.** Arithmetic, dates, phone numbers, PDF
///   layout and Tamil wording are done in Dart around the model, never asked
///   of it. The model only reads the messy text and names what it sees.
///
/// A skill is plain data, so it serialises to JSON ([ThiranSkill.toJson]) and
/// the format can be shipped as files later; for now the store is the
/// built-in list in `thiran_catalog.dart`. See docs/THIRAN.md.
library;

/// What one field of a record may hold.
enum ThiranFieldType {
  /// Free text without `|` or a line break.
  text,

  /// A plain decimal number, digits with an optional fraction.
  number,

  /// One of [ThiranField.values], exactly.
  choice,
}

class ThiranField {
  final String name;
  final ThiranFieldType type;

  /// The allowed words for a [ThiranFieldType.choice] field.
  final List<String> values;

  const ThiranField.text(this.name)
    : type = ThiranFieldType.text,
      values = const [];
  const ThiranField.number(this.name)
    : type = ThiranFieldType.number,
      values = const [];
  const ThiranField.choice(this.name, this.values)
    : type = ThiranFieldType.choice;

  Map<String, dynamic> toJson() => {
    'name': name,
    'type': type.name,
    if (values.isNotEmpty) 'values': values,
  };

  factory ThiranField.fromJson(Map<String, dynamic> json) {
    final name = json['name'] as String;
    return switch (json['type']) {
      'number' => ThiranField.number(name),
      'choice' => ThiranField.choice(
        name,
        (json['values'] as List).cast<String>(),
      ),
      _ => ThiranField.text(name),
    };
  }
}

/// One kind of line the model may write: a tag, then its fields.
///
/// `ITEM | jute bag | 50 | 40` is the record `ITEM` with fields name, qty
/// and price.
class ThiranRecord {
  /// Upper-case tag that opens the line, e.g. `ITEM`.
  final String tag;
  final List<ThiranField> fields;

  const ThiranRecord(this.tag, this.fields);

  Map<String, dynamic> toJson() => {
    'tag': tag,
    'fields': [for (final f in fields) f.toJson()],
  };

  factory ThiranRecord.fromJson(Map<String, dynamic> json) =>
      ThiranRecord(json['tag'] as String, [
        for (final f in json['fields'] as List)
          ThiranField.fromJson((f as Map).cast<String, dynamic>()),
      ]);
}

/// A worked example: an input and the lines the model should answer with.
class ThiranExample {
  final String input;
  final String output;

  const ThiranExample(this.input, this.output);

  Map<String, dynamic> toJson() => {'input': input, 'output': output};

  factory ThiranExample.fromJson(Map<String, dynamic> json) =>
      ThiranExample(json['input'] as String, json['output'] as String);
}

/// Which variant of a skill runs.
enum ThiranTierKind { tiny, full }

/// One variant of a skill, sized for a class of model.
class ThiranTier {
  /// A line or two that frames the task. Kept short on purpose: a tiny model
  /// learns the task from [examples], not from this.
  final String system;

  /// The user turn, with `{input}` where the text goes.
  final String template;

  final List<ThiranExample> examples;

  /// Upper bound on the reply, in tokens.
  final int maxTokens;

  /// Longest piece of input sent in one request, in characters. Longer input
  /// is split at line breaks and each piece runs on its own.
  final int chunkChars;

  const ThiranTier({
    required this.system,
    required this.template,
    required this.examples,
    this.maxTokens = 160,
    this.chunkChars = 900,
  });

  Map<String, dynamic> toJson() => {
    'system': system,
    'template': template,
    'examples': [for (final e in examples) e.toJson()],
    'max_tokens': maxTokens,
    'chunk_chars': chunkChars,
  };

  factory ThiranTier.fromJson(Map<String, dynamic> json) => ThiranTier(
    system: json['system'] as String,
    template: json['template'] as String,
    examples: [
      for (final e in json['examples'] as List)
        ThiranExample.fromJson((e as Map).cast<String, dynamic>()),
    ],
    maxTokens: json['max_tokens'] as int? ?? 160,
    chunkChars: json['chunk_chars'] as int? ?? 900,
  );
}

/// A Thiran skill: records the model may write, and the tiers that teach it.
class ThiranSkill {
  /// Format version, bumped on an incompatible change.
  static const formatVersion = 1;

  final String id;
  final List<ThiranRecord> records;
  final ThiranTier tiny;
  final ThiranTier full;

  /// Most lines one request may produce. Caps a model stuck repeating.
  final int maxLines;

  /// Drop lines whose text fields share no word with the input. A very small
  /// model will sometimes copy a worked example instead of reading the input;
  /// this throws the copy away. Off for skills whose text is rewritten, not
  /// copied.
  final bool grounded;

  const ThiranSkill({
    required this.id,
    required this.records,
    required this.tiny,
    required this.full,
    this.maxLines = 16,
    this.grounded = true,
  });

  /// Whether [line] is drawn from [input]: in each of its text fields, at
  /// least half the words of three or more letters appear in the input. A
  /// copied example shares a word or two by chance, not half of each field.
  /// Fields with no such words, and lines with no text field, pass.
  bool isGrounded(ThiranLine line, String input) {
    final record = records.firstWhere((r) => r.tag == line.tag);
    final source = input.toLowerCase();
    for (final f in record.fields) {
      if (f.type != ThiranFieldType.text) continue;
      var words = 0, found = 0;
      for (final w in line[f.name].toLowerCase().split(
        RegExp(r'[^\p{L}\p{N}]+', unicode: true),
      )) {
        if (w.length < 3) continue;
        words++;
        if (source.contains(w)) found++;
      }
      if (words > 0 && found * 2 < words) return false;
    }
    return true;
  }

  ThiranTier tier(ThiranTierKind kind) =>
      kind == ThiranTierKind.tiny ? tiny : full;

  /// GBNF that admits exactly the declared lines, one or more of them.
  ///
  /// Every line ends in a newline so the parser never has to guess where a
  /// half-written field stops.
  String get grammar {
    final b = StringBuffer();
    b.writeln('root ::= line+');
    b.writeln(
      'line ::= ${[for (var i = 0; i < records.length; i++) 'r$i'].join(' | ')}',
    );
    for (var i = 0; i < records.length; i++) {
      final r = records[i];
      final parts = <String>['"${_gbnfEscape(r.tag)}"'];
      for (var j = 0; j < r.fields.length; j++) {
        parts.add('" | "');
        parts.add('r${i}f$j');
      }
      parts.add(r'"\n"');
      b.writeln('r$i ::= ${parts.join(' ')}');
      for (var j = 0; j < r.fields.length; j++) {
        final f = r.fields[j];
        final rule = switch (f.type) {
          ThiranFieldType.text => 'txt',
          ThiranFieldType.number => 'num',
          ThiranFieldType.choice => [
            for (final v in f.values) '"${_gbnfEscape(v)}"',
          ].join(' | '),
        };
        b.writeln('r${i}f$j ::= $rule');
      }
    }
    // A text field starts with something visible, so " | " never leaves an
    // empty slot that a parser would read as missing.
    b.writeln(r'txt ::= [^|\n ] [^|\n]*');
    b.writeln(r'num ::= [0-9]+ ("." [0-9]+)?');
    return b.toString();
  }

  /// The tags in [text]'s lines, as records. Lines that do not parse against
  /// a declared record are skipped, so a reply from an unconstrained model
  /// (the baseline in the skill check) can be read the same way.
  List<ThiranLine> parse(String text) {
    final byTag = {for (final r in records) r.tag: r};
    final out = <ThiranLine>[];
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final parts = line.split('|').map((p) => p.trim()).toList();
      final record = byTag[parts.first.toUpperCase()];
      if (record == null) continue;
      if (parts.length - 1 < record.fields.length) continue;
      final values = <String, String>{};
      var ok = true;
      for (var i = 0; i < record.fields.length; i++) {
        final field = record.fields[i];
        // A text field that is last soaks up any stray `|`.
        var value = i == record.fields.length - 1
            ? parts.sublist(i + 1).join(' | ')
            : parts[i + 1];
        value = value.trim();
        if (value.isEmpty) {
          ok = false;
          break;
        }
        if (field.type == ThiranFieldType.number) {
          final n = parseLooseNumber(value);
          if (n == null) {
            ok = false;
            break;
          }
          value = _trimNumber(n);
        } else if (field.type == ThiranFieldType.choice) {
          final match = field.values.firstWhere(
            (v) => v.toLowerCase() == value.toLowerCase(),
            orElse: () => '',
          );
          if (match.isEmpty) {
            ok = false;
            break;
          }
          value = match;
        }
        values[field.name] = value;
      }
      if (ok) out.add(ThiranLine(record.tag, values));
      if (out.length >= maxLines) break;
    }
    return out;
  }

  Map<String, dynamic> toJson() => {
    'thiran': formatVersion,
    'id': id,
    'max_lines': maxLines,
    'records': [for (final r in records) r.toJson()],
    'tiers': {'tiny': tiny.toJson(), 'full': full.toJson()},
  };

  factory ThiranSkill.fromJson(Map<String, dynamic> json) {
    final version = json['thiran'];
    if (version != formatVersion) {
      throw FormatException('Unsupported Thiran format version: $version');
    }
    final tiers = (json['tiers'] as Map).cast<String, dynamic>();
    return ThiranSkill(
      id: json['id'] as String,
      maxLines: json['max_lines'] as int? ?? 16,
      records: [
        for (final r in json['records'] as List)
          ThiranRecord.fromJson((r as Map).cast<String, dynamic>()),
      ],
      tiny: ThiranTier.fromJson((tiers['tiny'] as Map).cast<String, dynamic>()),
      full: ThiranTier.fromJson((tiers['full'] as Map).cast<String, dynamic>()),
    );
  }
}

/// One parsed line: its tag and its fields by name.
class ThiranLine {
  final String tag;
  final Map<String, String> values;

  const ThiranLine(this.tag, this.values);

  String operator [](String field) => values[field] ?? '';

  double? number(String field) => parseLooseNumber(values[field] ?? '');

  @override
  String toString() => '$tag ${values.values.join(' | ')}';
}

/// Reads "1,250.50", "₹40", "Rs. 40/-" and "40" as numbers.
double? parseLooseNumber(String text) {
  final m = RegExp(r'\d[\d,]*(\.\d+)?').firstMatch(text);
  if (m == null) return null;
  return double.tryParse(m.group(0)!.replaceAll(',', ''));
}

String _trimNumber(double n) =>
    n == n.roundToDouble() ? n.toInt().toString() : n.toString();

String _gbnfEscape(String s) =>
    s.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
