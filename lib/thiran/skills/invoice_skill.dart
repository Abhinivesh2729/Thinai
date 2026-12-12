/// Invoice maker: an order in plain words → a GST invoice.
library;

import '../money.dart';
import '../thiran_format.dart';
import '../thiran_runner.dart';

const invoiceSkill = ThiranSkill(
  id: 'invoice',
  maxLines: 24,
  records: [
    ThiranRecord('TO', [ThiranField.text('buyer')]),
    ThiranRecord('ITEM', [
      ThiranField.text('name'),
      ThiranField.number('qty'),
      ThiranField.number('price'),
    ]),
    ThiranRecord('GST', [ThiranField.number('percent')]),
  ],
  tiny: ThiranTier(
    system: 'Copy the order into lines.',
    template: 'Order: {input}',
    maxTokens: 220,
    chunkChars: 700,
    examples: [
      ThiranExample(
        '3 kg rice at 60, 2 soap 35 each for Kumar Stores, gst 5%',
        'TO | Kumar Stores\nITEM | rice | 3 | 60\nITEM | soap | 2 | 35\nGST | 5\n',
      ),
      ThiranExample(
        'Bill to Anu Textiles: 50 jute bags ₹40, 10 cotton bags ₹65',
        'TO | Anu Textiles\nITEM | jute bags | 50 | 40\nITEM | cotton bags | 10 | 65\n',
      ),
    ],
  ),
  full: ThiranTier(
    system:
        'You turn an order written in plain words into invoice lines. '
        'TO is the buyer. ITEM is name | quantity | price of one unit. '
        'GST is the percent, only if the order gives one.',
    template: 'Order: {input}',
    maxTokens: 320,
    chunkChars: 1400,
    examples: [
      ThiranExample(
        '3 kg rice at 60, 2 soap 35 each for Kumar Stores, gst 5%',
        'TO | Kumar Stores\nITEM | rice | 3 | 60\nITEM | soap | 2 | 35\nGST | 5\n',
      ),
    ],
  ),
);

class InvoiceItem {
  String name;
  double qty;
  double price;

  InvoiceItem(this.name, this.qty, this.price);

  double get amount => qty * price;
}

class Invoice {
  String buyer;
  final List<InvoiceItem> items;
  double gstPercent;
  final DateTime date;
  final String number;

  Invoice({
    required this.buyer,
    required this.items,
    required this.gstPercent,
    required this.date,
    required this.number,
  });

  double get subtotal => items.fold(0, (s, i) => s + i.amount);

  /// Intra-state supply: GST splits evenly into CGST and SGST.
  double get cgst => _round(subtotal * gstPercent / 200);
  double get sgst => cgst;
  double get total => _round(subtotal + cgst + sgst);
  String get totalInWords => rupeesInWords(total);

  static double _round(double v) => (v * 100).roundToDouble() / 100;
}

/// GST percent written in [order], read directly: "gst 5%", "5% GST",
/// "GST @ 18". More reliable than anything a model copies.
double? gstFromText(String order) {
  final a = RegExp(
    r'gst\s*(?:@|at|of|:)?\s*(\d{1,2}(?:\.\d+)?)\s*%?',
    caseSensitive: false,
  ).firstMatch(order);
  if (a != null) return double.parse(a.group(1)!);
  final b = RegExp(
    r'(\d{1,2}(?:\.\d+)?)\s*%\s*gst',
    caseSensitive: false,
  ).firstMatch(order);
  if (b != null) return double.parse(b.group(1)!);
  return null;
}

Invoice invoiceFrom(ThiranRun run, String order, {DateTime? now}) {
  final when = now ?? DateTime.now();
  final items = [
    for (final l in run.tagged('ITEM'))
      if ((l.number('qty') ?? 0) > 0)
        InvoiceItem(l['name'], l.number('qty')!, l.number('price') ?? 0),
  ];
  final gst = gstFromText(order) ?? run.first('GST')?.number('percent') ?? 0;
  return Invoice(
    buyer: run.first('TO')?['buyer'] ?? '',
    items: items,
    gstPercent: gst <= 28 ? gst : 0,
    date: when,
    number:
        'INV-${when.year % 100}${_two(when.month)}${_two(when.day)}-'
        '${_two(when.hour)}${_two(when.minute)}',
  );
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Pieces of an order that each name one line item: split at commas,
/// semicolons, line breaks and "and", keeping only pieces with at least two
/// numbers (a quantity and a rate) that are not the GST.
List<String> orderSegments(String order) => [
  for (final part in order.split(
    RegExp(r'[,;\n]|\band\b', caseSensitive: false),
  ))
    if (!RegExp(r'gst', caseSensitive: false).hasMatch(part) &&
        RegExp(r'\d+(?:\.\d+)?').allMatches(part).length >= 2)
      part.trim(),
];

/// Whether some line in [lines] accounts for [segment]: its quantity and
/// rate both appear among the segment's numbers.
bool segmentCovered(String segment, Iterable<ThiranLine> lines) {
  final nums = {
    for (final m in RegExp(r'\d[\d,]*(?:\.\d+)?').allMatches(segment))
      double.parse(m.group(0)!.replaceAll(',', '')),
  };
  return lines.any(
    (l) => nums.contains(l.number('qty')) && nums.contains(l.number('price')),
  );
}

/// Runs the invoice skill, then asks again about each order segment that no
/// item covers. A 270M model copies the shape of its examples, so an order
/// with more items than an example tends to lose the tail; the app notices
/// and fills the gap one segment at a time.
Future<ThiranRun> runInvoice(
  ThiranRunner runner,
  String order, {
  required ThiranTierKind tier,
}) async {
  final first = await runner.run(invoiceSkill, order, tier: tier);
  final lines = [...first.lines];
  final raw = [...first.raw];
  final missing = [
    for (final seg in orderSegments(order))
      if (!segmentCovered(seg, lines.where((l) => l.tag == 'ITEM'))) seg,
  ];
  if (missing.isNotEmpty) {
    final more = await runner.run(
      invoiceSkill,
      '',
      tier: tier,
      pieces: missing,
    );
    lines.addAll(more.lines.where((l) => l.tag == 'ITEM'));
    raw.addAll(more.raw);
  }
  return ThiranRun(
    tier: tier,
    lines: [for (final l in lines) repairItem(l, order)],
    raw: raw,
    elapsed: first.elapsed,
  );
}

List<double> _numbersIn(String text) => [
  for (final m in RegExp(r'\d[\d,]*(?:\.\d+)?').allMatches(text))
    double.parse(m.group(0)!.replaceAll(',', '')),
];

/// An item whose quantity or rate is not in its own part of the order is a
/// small model's invention; the order itself says what they are. Its part is
/// the segment that names the item, and in an order such as "5 gift pouches
/// 120" the first number is the quantity and the last the rate.
ThiranLine repairItem(ThiranLine line, String order) {
  if (line.tag != 'ITEM') return line;
  final name = line['name'].toLowerCase();
  final word = name
      .split(RegExp(r'\s+'))
      .firstWhere((w) => w.length >= 3, orElse: () => name);
  for (final seg in orderSegments(order)) {
    if (!seg.toLowerCase().contains(word)) continue;
    final nums = _numbersIn(seg);
    final qty = line.number('qty'), price = line.number('price');
    if (nums.contains(qty) && nums.contains(price) && qty != price) return line;
    String fmt(double v) =>
        v == v.roundToDouble() ? v.toInt().toString() : v.toString();
    return ThiranLine('ITEM', {
      'name': line['name'],
      'qty': fmt(nums.first),
      'price': fmt(nums.last),
    });
  }
  return line;
}
