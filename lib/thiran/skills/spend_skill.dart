/// Spend tracker: bank SMS messages → where the money went.
///
/// The amount, direction and date of a bank SMS follow fixed patterns, so the
/// app reads those itself. What a pattern cannot do is say that "SWIGGY8" is
/// food and "IOCL PETRO" is fuel; the model reads the merchant and names the
/// category, one message per request.
library;

import '../thiran_format.dart';
import '../thiran_runner.dart';

const spendCategories = [
  'Food',
  'Groceries',
  'Shopping',
  'Travel',
  'Fuel',
  'Bills',
  'Rent',
  'Health',
  'Education',
  'Entertainment',
  'Transfer',
  'Salary',
  'Other',
];

const spendSkill = ThiranSkill(
  id: 'spend',
  maxLines: 1,
  records: [
    ThiranRecord('TXN', [
      ThiranField.text('merchant'),
      ThiranField.choice('category', spendCategories),
    ]),
  ],
  tiny: ThiranTier(
    system: 'Name the shop and its category.',
    template: 'SMS: {input}',
    maxTokens: 40,
    chunkChars: 600,
    examples: [
      ThiranExample(
        'Rs.349.00 debited from A/c XX1234 to SWIGGY on 02-12-26. UPI Ref 4321',
        'TXN | Swiggy | Food\n',
      ),
      ThiranExample(
        'INR 2,000 spent on HDFC Card at IOCL PETROL BUNK on 03-Dec',
        'TXN | IOCL Petrol Bunk | Fuel\n',
      ),
      ThiranExample(
        'Rs 1500 sent to RAMESH KUMAR via UPI on 04/12. Ref 55',
        'TXN | Ramesh Kumar | Transfer\n',
      ),
    ],
  ),
  full: ThiranTier(
    system:
        'Read one bank SMS. Write the merchant or person the money went to '
        'or came from, and the best category.',
    template: 'SMS: {input}',
    maxTokens: 48,
    chunkChars: 900,
    examples: [
      ThiranExample(
        'Rs.349.00 debited from A/c XX1234 to SWIGGY on 02-12-26. UPI Ref 4321',
        'TXN | Swiggy | Food\n',
      ),
      ThiranExample(
        'Rs 1500 sent to RAMESH KUMAR via UPI on 04/12. Ref 55',
        'TXN | Ramesh Kumar | Transfer\n',
      ),
    ],
  ),
);

class Txn {
  final String sms;
  final double amount;

  /// True for money in (credited, received, refund).
  final bool credit;
  String merchant;
  String category;

  Txn({
    required this.sms,
    required this.amount,
    required this.credit,
    required this.merchant,
    required this.category,
  });
}

/// Splits pasted SMS text into messages: at blank lines when there are any,
/// otherwise one message per line.
List<String> splitSms(String text) {
  final t = text.trim();
  if (t.isEmpty) return const [];
  final blocks = t.split(RegExp(r'\n\s*\n'));
  final parts = blocks.length > 1 ? blocks : t.split('\n');
  return [
    for (final p in parts)
      if (p.trim().isNotEmpty) p.trim().replaceAll('\n', ' '),
  ];
}

/// Amount in a bank SMS, or null if it has none.
double? smsAmount(String sms) {
  final m = RegExp(
    r'(?:rs\.?|inr|₹)\s*([\d,]+(?:\.\d{1,2})?)',
    caseSensitive: false,
  ).firstMatch(sms);
  if (m == null) return null;
  return double.tryParse(m.group(1)!.replaceAll(',', ''));
}

bool smsIsCredit(String sms) => RegExp(
  r'credited|received|refund|deposited|cashback',
  caseSensitive: false,
).hasMatch(sms);

/// Categories the app knows without asking: common Indian merchants and
/// words that only one category uses. Checked before the model's answer, so
/// a small model's guess only decides merchants this list does not know.
const _categoryWords = <String, List<String>>{
  'Food': [
    'zomato',
    'swiggy',
    'dominos',
    'pizza',
    'kfc',
    'mcdonald',
    'bhavan',
    'restaurant',
    ' hotel',
    'cafe',
    'bakery',
    ' mess ',
    'biryani',
  ],
  'Groceries': [
    'bigbasket',
    'big basket',
    'dmart',
    'd mart',
    'reliance smart',
    'reliance fresh',
    'more retail',
    'instamart',
    'zepto',
    'blinkit',
    'grocer',
    'supermarket',
    'nilgiris',
  ],
  'Fuel': [
    'petrol',
    'fuel',
    'iocl',
    'indian oil',
    'bpcl',
    'bharat petroleum',
    'hpcl',
    'hp petrol',
    'shell petrol',
    'diesel',
  ],
  'Bills': [
    'airtel',
    'jio',
    'vodafone',
    ' vi ',
    'bsnl',
    'tneb',
    'electricity',
    'eb bill',
    'broadband',
    'fibernet',
    'recharge',
    'postpaid',
    'prepaid',
    ' gas ',
    'water bill',
    'dth',
    'tata play',
  ],
  'Travel': [
    'redbus',
    'irctc',
    'uber',
    ' ola ',
    'rapido',
    'makemytrip',
    'goibibo',
    'indigo',
    'air india',
    'metro',
    'fastag',
    'toll',
  ],
  'Health': [
    'pharmacy',
    'apollo',
    'medplus',
    'hospital',
    'clinic',
    'diagnostic',
    'lab ',
    'medical',
  ],
  'Shopping': [
    'amazon',
    'flipkart',
    'myntra',
    'ajio',
    'meesho',
    'silks',
    'textiles',
    'trends',
    'nykaa',
    'croma',
    'lifestyle',
  ],
  'Entertainment': [
    'netflix',
    'hotstar',
    'prime video',
    'spotify',
    'bookmyshow',
    'pvr',
    'inox',
    'cinema',
    'movie',
  ],
  'Rent': [' rent', 'rental'],
  'Education': [
    'school',
    'college',
    'fees',
    'tuition',
    'university',
    'academy',
    'course',
  ],
  'Salary': ['salary', 'payroll'],
};

/// The category [sms] names outright, or null when only a guess would do.
String? knownCategory(String sms) {
  final t = ' ${sms.toLowerCase()} ';
  for (final e in _categoryWords.entries) {
    for (final w in e.value) {
      if (t.contains(w)) return e.key;
    }
  }
  // Money sent to a person by UPI with no shop word: a transfer.
  if (RegExp(
    r'sent to|transferred to|via (upi|gpay|phonepe|paytm)',
  ).hasMatch(t)) {
    return 'Transfer';
  }
  return null;
}

/// The merchant or person a bank SMS names after "to", "at" or "by", up to
/// the date or reference. Null when the message has no such phrase.
String? merchantIn(String sms) {
  final m = RegExp(
    r'\b(?:to|at|by)\s+(?:(?:NEFT|IMPS|RTGS|neft|imps)\s+(?:(?:from|FROM)\s+)?)?([A-Z][A-Z0-9&.\- ]{2,}?)(?=\s+(?:on|via|upi|ref|for|from)\b|[.,]|$)',
  ).firstMatch(sms);
  final name = m?.group(1)?.trim();
  if (name == null || name.startsWith('A/C') || name.contains('XX')) {
    return null;
  }
  return _titleCase(name);
}

String _titleCase(String s) => s
    .toLowerCase()
    .split(RegExp(r'\s+'))
    .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
    .join(' ');

/// Turns each message's model line into a transaction. [run] must come from
/// running [spendSkill] with one piece per message in [messages].
List<Txn> txnsFrom(List<String> messages, List<ThiranLine?> perMessage) {
  final out = <Txn>[];
  for (var i = 0; i < messages.length; i++) {
    final sms = messages[i];
    final amount = smsAmount(sms);
    if (amount == null) continue;
    final line = i < perMessage.length ? perMessage[i] : null;
    final credit = smsIsCredit(sms);
    final category = knownCategory(sms) ?? line?['category'] ?? 'Other';
    out.add(
      Txn(
        sms: sms,
        amount: amount,
        credit: credit,
        merchant: merchantIn(sms) ?? line?['merchant'] ?? 'Unknown',
        // Money in is salary, a transfer, or something else; never "Food".
        category: credit && category != 'Salary' && category != 'Transfer'
            ? 'Other'
            : category,
      ),
    );
  }
  return out;
}

/// Runs the skill once per message so each line maps back to its SMS.
Future<List<Txn>> runSpend(
  ThiranRunner runner,
  String text, {
  required ThiranTierKind tier,
}) async {
  final messages = splitSms(text).where((m) => smsAmount(m) != null).toList();
  final lines = <ThiranLine?>[];
  for (final m in messages) {
    // Nothing to ask when the app already knows both answers.
    if (knownCategory(m) != null && merchantIn(m) != null) {
      lines.add(null);
      continue;
    }
    final run = await runner.run(spendSkill, m, tier: tier, pieces: [m]);
    lines.add(run.first('TXN'));
  }
  return txnsFrom(messages, lines);
}

class SpendSummary {
  final double spent;
  final double received;
  final Map<String, double> byCategory;
  final Map<String, double> byMerchant;

  const SpendSummary({
    required this.spent,
    required this.received,
    required this.byCategory,
    required this.byMerchant,
  });
}

SpendSummary summarise(List<Txn> txns) {
  var spent = 0.0, received = 0.0;
  final byCat = <String, double>{};
  final byMerchant = <String, double>{};
  for (final t in txns) {
    if (t.credit) {
      received += t.amount;
      continue;
    }
    spent += t.amount;
    byCat[t.category] = (byCat[t.category] ?? 0) + t.amount;
    byMerchant[t.merchant] = (byMerchant[t.merchant] ?? 0) + t.amount;
  }
  Map<String, double> sorted(Map<String, double> m) => Map.fromEntries(
    m.entries.toList()..sort((a, b) => b.value.compareTo(a.value)),
  );
  return SpendSummary(
    spent: spent,
    received: received,
    byCategory: sorted(byCat),
    byMerchant: sorted(byMerchant),
  );
}

String _csvCell(String s) =>
    s.contains(RegExp('[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;

String txnsCsv(List<Txn> txns) {
  final b = StringBuffer('type,amount,merchant,category,sms\n');
  for (final t in txns) {
    b.writeln(
      [
        t.credit ? 'credit' : 'debit',
        t.amount.toStringAsFixed(2),
        _csvCell(t.merchant),
        _csvCell(t.category),
        _csvCell(t.sms),
      ].join(','),
    );
  }
  return b.toString();
}
