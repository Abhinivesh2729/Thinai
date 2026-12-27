import 'package:flutter_test/flutter_test.dart';
import 'package:local_llm/llm/llm_engine.dart';
import 'package:local_llm/thiran/date_resolver.dart';
import 'package:local_llm/thiran/money.dart';
import 'package:local_llm/thiran/skills/contact_skill.dart';
import 'package:local_llm/thiran/skills/invoice_skill.dart';
import 'package:local_llm/thiran/skills/letter_skill.dart';
import 'package:local_llm/thiran/skills/reminder_skill.dart';
import 'package:local_llm/thiran/skills/spend_skill.dart';
import 'package:local_llm/thiran/thiran_catalog.dart';
import 'package:local_llm/thiran/thiran_format.dart';
import 'package:local_llm/thiran/thiran_runner.dart';
import 'package:local_llm/thiran/thiran_service.dart';

/// Saturday 12 Dec 2026, 10:00.
final _now = DateTime(2026, 12, 12, 10);

ThiranRun _run(ThiranSkill s, String reply) => ThiranRun(
  tier: ThiranTierKind.tiny,
  lines: s.parse(reply),
  raw: [reply],
  elapsed: Duration.zero,
);

/// A runner whose model answers every request with [reply] (or the next of
/// [replies]).
ThiranRunner _runner(List<String> replies) => ThiranRunner(
  chat: (m, o) async* {
    final r = replies.length > 1 ? replies.removeAt(0) : replies.first;
    yield LlmToken(delta: r, full: r, done: true);
  },
  options: ({required maxTokens, required grammar}) async =>
      const GenerationOptions(),
);

void main() {
  group('money', () {
    test('formats Indian grouping', () {
      expect(formatInr(0), '0.00');
      expect(formatInr(999), '999.00');
      expect(formatInr(1234), '1,234.00');
      expect(formatInr(1234567.5), '12,34,567.50');
      expect(formatInr(-45000), '-45,000.00');
    });

    test('rupees in words', () {
      expect(rupeesInWords(0), 'Rupees Zero Only');
      expect(
        rupeesInWords(3685.5),
        'Rupees Three Thousand Six Hundred Eighty Five and Fifty Paise Only',
      );
      expect(rupeesInWords(12500000), 'Rupees One Crore Twenty Five Lakh Only');
      expect(rupeesInWords(115), 'Rupees One Hundred Fifteen Only');
      expect(rupeesInWords(40), 'Rupees Forty Only');
    });
  });

  group('resolveWhen', () {
    DateTime? w(String s) => resolveWhen(s, _now);

    test('relative days and times', () {
      expect(w('tomorrow 5pm'), DateTime(2026, 12, 13, 17));
      expect(w('today evening'), DateTime(2026, 12, 12, 18));
      expect(w('tonight'), DateTime(2026, 12, 12, 20));
      expect(w('day after tomorrow'), DateTime(2026, 12, 14, 9));
      expect(w('next week'), DateTime(2026, 12, 19, 9));
      expect(w('tmrw 10.30 am'), DateTime(2026, 12, 13, 10, 30));
    });

    test('weekdays are the next one', () {
      expect(w('Monday 11am'), DateTime(2026, 12, 14, 11));
      expect(w('Saturday'), DateTime(2026, 12, 19, 9));
      expect(w('friday evening'), DateTime(2026, 12, 18, 18));
    });

    test('dates in several shapes', () {
      expect(w('15 Dec 10:30 am'), DateTime(2026, 12, 15, 10, 30));
      expect(w('Dec 20th'), DateTime(2026, 12, 20, 9));
      expect(w('5 Jan'), DateTime(2027, 1, 5, 9));
      expect(w('15th'), DateTime(2026, 12, 15, 9));
      expect(w('before 3rd'), DateTime(2027, 1, 3, 9));
      expect(w('20/12'), DateTime(2026, 12, 20, 9));
      expect(w('01/02/2027 14:00'), DateTime(2027, 2, 1, 14));
      expect(w('noon'), DateTime(2026, 12, 12, 12));
    });

    test('a time alone that has passed means tomorrow', () {
      expect(w('9am'), DateTime(2026, 12, 13, 9));
      expect(w('12 pm'), DateTime(2026, 12, 12, 12));
      expect(w('afternoon'), DateTime(2026, 12, 12, 15));
      expect(w('morning'), DateTime(2026, 12, 13, 9));
    });

    test('nothing to resolve', () {
      expect(w('soon'), isNull);
      expect(w('asap'), isNull);
    });
  });

  group('invoice', () {
    test('computes totals and GST from the order text', () {
      final run = _run(
        invoiceSkill,
        'TO | Ravi Traders\nITEM | jute bags | 50 | 40\n'
        'ITEM | cotton bags | 20 | 65\nITEM | ghost | 0 | 5\nGST | 12\n',
      );
      final inv = invoiceFrom(run, 'jute and cotton, GST 5%', now: _now);
      expect(inv.buyer, 'Ravi Traders');
      expect(inv.items, hasLength(2));
      expect(inv.subtotal, 3300);
      expect(inv.gstPercent, 5);
      expect(inv.cgst, 82.5);
      expect(inv.total, 3465);
      expect(
        inv.totalInWords,
        contains('Three Thousand Four Hundred Sixty Five'),
      );
      expect(inv.number, 'INV-261212-1000');
    });

    test('falls back to the model GST and drops absurd rates', () {
      final run = _run(invoiceSkill, 'ITEM | a | 1 | 100\nGST | 18\n');
      expect(invoiceFrom(run, 'order', now: _now).gstPercent, 18);
      final bad = _run(invoiceSkill, 'ITEM | a | 1 | 100\nGST | 50\n');
      expect(invoiceFrom(bad, 'order', now: _now).gstPercent, 0);
      expect(invoiceFrom(bad, 'order', now: _now).buyer, '');
    });

    test('gstFromText', () {
      expect(gstFromText('gst @ 18'), 18);
      expect(gstFromText('add 12% GST'), 12);
      expect(gstFromText('GST:2.5%'), 2.5);
      expect(gstFromText('no tax'), isNull);
    });
  });

  group('spend', () {
    const sms =
        'Rs.349.00 debited to ZOMATO\n'
        'hello there\n'
        'Rs 45,000.00 credited by NEFT SALARY\n'
        'INR 1,250 spent at RELIANCE';

    test('splitSms by lines or blank lines', () {
      expect(splitSms(sms), hasLength(4));
      expect(splitSms('a\nb\n\nc'), ['a b', 'c']);
      expect(splitSms('  '), isEmpty);
    });

    test('amount and direction', () {
      expect(smsAmount('Rs.349.00 debited'), 349);
      expect(smsAmount('INR 1,250 spent'), 1250);
      expect(smsAmount('₹ 99.5 paid'), 99.5);
      expect(smsAmount('no money'), isNull);
      expect(smsIsCredit('Rs 5 credited'), isTrue);
      expect(smsIsCredit('Rs 5 debited'), isFalse);
    });

    test('one request per message with an amount', () async {
      // Zomato and the salary are known to the app; only Reliance is asked.
      final runner = _runner(['TXN | Reliance | Groceries\n']);
      final txns = await runSpend(runner, sms, tier: ThiranTierKind.tiny);
      expect(txns.map((t) => t.merchant), ['Zomato', 'Salary', 'Reliance']);
      expect(txns[1].credit, isTrue);
      expect(txns[1].category, 'Salary');
      final s = summarise(txns);
      expect(s.spent, 1599);
      expect(s.received, 45000);
      expect(s.byCategory.keys.first, 'Groceries');
      expect(s.byMerchant['Zomato'], 349);
      final csv = txnsCsv(txns);
      expect(csv.split('\n').first, 'type,amount,merchant,category,sms');
      expect(csv, contains('credit,45000.00,Salary,Salary'));
    });

    test('missing lines become Unknown, credits are not spending', () {
      final txns = txnsFrom(
        ['Rs 10 debited', 'Rs 20 refund credited', 'Rs 5 received from Anu'],
        [
          null,
          const ThiranLine('TXN', {'merchant': 'X', 'category': 'Food'}),
          const ThiranLine('TXN', {'merchant': 'Anu', 'category': 'Transfer'}),
        ],
      );
      expect(txns[0].merchant, 'Unknown');
      expect(txns[0].category, 'Other');
      expect(txns[1].category, 'Other');
      expect(txns[2].category, 'Transfer');
      expect(txnsCsv([txns[0]..merchant = 'A, "B"']), contains('"A, ""B"""'));
    });
  });

  group('reminders', () {
    test('resolves, dedupes and sorts', () {
      final run = _run(
        reminderSkill,
        'TASK | Pay EB bill | 15th\nTASK | Send quotation | tomorrow 5pm\n'
        'TASK | send quotation | today\nTASK | Think about it | someday\n',
      );
      final list = remindersFrom(run, now: _now);
      expect(list.map((r) => r.title), [
        'Send quotation',
        'Pay EB bill',
        'Think about it',
      ]);
      expect(list.first.at, DateTime(2026, 12, 13, 17));
      expect(list.last.at, isNull);
      expect(list.last.selected, isFalse);
    });

    test('ics holds selected, dated events only', () {
      final list = [
        Reminder('Call, Suresh; now', 'x', DateTime(2026, 12, 18, 18)),
        Reminder('Undated', 'x', null),
        Reminder('Unticked', 'x', DateTime(2026, 12, 19), selected: false),
      ];
      final ics = remindersIcs(list, now: _now);
      expect('BEGIN:VEVENT'.allMatches(ics), hasLength(1));
      expect(ics, contains(r'SUMMARY:Call\, Suresh\; now'));
      expect(ics, contains('TRIGGER:-PT15M'));
      expect(ics.trim().endsWith('END:VCALENDAR'), isTrue);
    });
  });

  group('contact', () {
    const text =
        'R. Meena\nPurchase Head, Kongu Eco Bags\n'
        'Mob: +91 94430 56789 | Off: 0424 2251234 | meena@KonguBags.in\n'
        'alt 9443056789 www.kongubags.in';

    test('patterns find phones, emails and site', () {
      expect(phonesIn(text), ['+919443056789', '04242251234']);
      expect(emailsIn(text), ['meena@kongubags.in']);
      expect(websiteIn(text), 'www.kongubags.in');
      expect(phonesIn('call 12345'), isEmpty);
    });

    test('merges model lines with patterns and writes a vCard', () {
      final run = _run(
        contactSkill,
        'NAME | R. Meena\nCOMPANY | Kongu Eco Bags\nTITLE | Purchase Head\nCITY | Erode\n',
      );
      final c = contactFrom(run.first, text);
      expect(c.name, 'R. Meena');
      expect(c.phones, hasLength(2));
      final v = contactVcf(c);
      expect(v, contains('FN:R. Meena'));
      expect(v, contains('ORG:Kongu Eco Bags'));
      expect(v, contains('TEL;TYPE=CELL:+919443056789'));
      expect(v, contains('EMAIL:meena@kongubags.in'));
      expect(v, contains('ADR:;;;Erode;;;'));
      expect(v, contains('URL:www.kongubags.in'));
      final empty = contactVcf(Contact(name: 'A;B'));
      expect(empty, contains(r'FN:A\;B'));
      expect(empty, isNot(contains('ORG:')));
    });
  });

  group('letter', () {
    test('slots become a Tamil leave letter', () {
      final run = _run(
        letterSkill,
        'KIND | leave\nTO | the HM\nFROM | Kavin, 7th A\nREASON | fever\nDAYS | 2\nSTART | Monday\n',
      );
      final l = letterFrom(run.first);
      expect(l.to, 'தலைமை ஆசிரியர்');
      expect(l.reason, 'காய்ச்சல்');
      expect(l.start, 'திங்கட்கிழமை');
      final doc = letterDocument(l, now: _now);
      expect(doc, contains('பொருள்: 2 நாட்கள் விடுப்பு வேண்டுதல்'));
      expect(doc, contains('காய்ச்சல் காரணமாக திங்கட்கிழமை முதல் 2 நாட்கள்'));
      expect(doc, contains('Kavin, 7th A'));
      expect(doc, contains('நாள்: 12.12.2026'));
    });

    test('lookups keep places and unknown words', () {
      expect(recipientTamil('Class Teacher'), 'வகுப்பு ஆசிரியர்');
      expect(recipientTamil('Mr. Raj'), 'Mr. Raj');
      expect(
        reasonTamil('street light not working in Gandhi Nagar'),
        'Gandhi Nagar பகுதியில் தெருவிளக்கு எரியாதது',
      );
      expect(reasonTamil('my cousin visiting'), 'my cousin visiting');
      expect(startTamil('tomorrow'), 'நாளை');
      expect(startTamil('15th'), '15th');
    });

    test('every kind has its own subject', () {
      final subjects = {
        for (final k in letterKinds)
          letterText(Letter(kind: k, to: 'x', from: 'y', reason: 'z')).subject,
      };
      expect(subjects, hasLength(letterKinds.length));
      final none = letterFrom((_) => null);
      expect(none.kind, 'request');
      expect(letterDocument(none, now: _now), contains('…'));
      expect(
        letterText(
          Letter(kind: 'leave', to: '', from: '', reason: 'x'),
        ).subject,
        contains('ஒரு நாள்'),
      );
    });
  });

  group('runEntry', () {
    Future<ThiranOutcome> go(String id, String reply, String input) async =>
        (await runEntry(
          _runner([reply]),
          thiranEntry(id)!,
          input,
          tier: ThiranTierKind.tiny,
          now: _now,
        )).outcome;

    test('each skill turns lines into its result', () async {
      expect(
        await go('invoice', 'ITEM | a | 2 | 10\n', 'a'),
        isA<InvoiceOutcome>().having((o) => o.invoice.subtotal, 'subtotal', 20),
      );
      expect(
        await go('spend', 'TXN | Z | Food\n', 'Rs 5 to Z'),
        isA<SpendOutcome>().having((o) => o.txns.length, 'txns', 1),
      );
      expect(
        await go(
          'reminders',
          'TASK | call Ravi | tomorrow\n',
          'call Ravi tomorrow',
        ),
        isA<RemindersOutcome>().having((o) => o.reminders.length, 'n', 1),
      );
      expect(
        await go('contact', 'NAME | Anu\n', 'Anu 9876543210'),
        isA<ContactOutcome>().having((o) => o.contact.phones, 'phones', [
          '+919876543210',
        ]),
      );
      expect(
        await go('letter', 'KIND | thanks\n', 'x'),
        isA<LetterOutcome>().having((o) => o.letter.kind, 'kind', 'thanks'),
      );
    });

    test('every catalog example has an input hint and example', () {
      for (final e in thiranCatalog) {
        expect(e.example, isNotEmpty);
        expect(e.inputHintTa, isNotEmpty);
        expect(e.titleTa, isNotEmpty);
      }
    });
  });

  group('app-side rules', () {
    test('knownCategory and merchantIn', () {
      expect(knownCategory('Rs 349 debited to ZOMATO'), 'Food');
      expect(knownCategory('Rs 2000 at HP PETROL PUMP'), 'Fuel');
      expect(knownCategory('Rs 500 sent to ANITHA R via GPay'), 'Transfer');
      expect(knownCategory('Rs 99 debited to XYZ CORP'), isNull);
      expect(knownCategory('current account rent'), 'Rent');
      expect(knownCategory('parent message'), isNull);
      expect(
        merchantIn('Rs.349.00 debited from A/c XX1234 to ZOMATO on 01-12-26'),
        'Zomato',
      );
      expect(
        merchantIn('INR 1,250 spent at RELIANCE SMART on 02-Dec'),
        'Reliance Smart',
      );
      expect(
        merchantIn('Rs 45,000 credited by NEFT from ACME SALARY'),
        'Acme Salary',
      );
      expect(merchantIn('Rs 10 debited'), isNull);
    });

    test('spend skips the model when the app knows both', () async {
      var asked = 0;
      final runner = ThiranRunner(
        chat: (m, o) async* {
          asked++;
          yield const LlmToken(
            delta: '',
            full: 'TXN | Xyz | Shopping\n',
            done: true,
          );
        },
        options: ({required maxTokens, required grammar}) async =>
            const GenerationOptions(),
      );
      final txns = await runSpend(
        runner,
        'Rs 349 debited to ZOMATO\nRs 99 debited to XYZ CORP',
        tier: ThiranTierKind.tiny,
      );
      expect(asked, 1);
      expect(txns.map((t) => t.category), ['Food', 'Shopping']);
    });

    test('invoice segments and coverage', () {
      final segs = orderSegments(
        'Bill to Ravi: 50 jute at 40, 20 cotton 65 and 5 pouches 120, GST 5%',
      );
      expect(segs, [
        'Bill to Ravi: 50 jute at 40',
        '20 cotton 65',
        '5 pouches 120',
      ]);
      const l = ThiranLine('ITEM', {
        'name': 'jute',
        'qty': '50',
        'price': '40',
      });
      expect(segmentCovered(segs[0], [l]), isTrue);
      expect(segmentCovered(segs[2], [l]), isFalse);
    });

    test('runInvoice asks again for uncovered segments', () async {
      final inputs = <String>[];
      final runner = ThiranRunner(
        chat: (m, o) async* {
          inputs.add(m.last.content);
          final r = inputs.length == 1
              ? 'TO | Ravi\nITEM | jute | 50 | 40\n'
              : 'ITEM | pouches | 5 | 120\n';
          yield LlmToken(delta: r, full: r, done: true);
        },
        options: ({required maxTokens, required grammar}) async =>
            const GenerationOptions(),
      );
      final run = await runInvoice(
        runner,
        'Ravi: 50 jute at 40, 5 pouches 120',
        tier: ThiranTierKind.tiny,
      );
      expect(inputs, hasLength(2));
      expect(inputs.last, 'Order: 5 pouches 120');
      expect(run.tagged('ITEM').map((l) => l['name']), ['jute', 'pouches']);
    });

    test(
      'repairItem takes numbers from the order when the model invents them',
      () {
        const order = 'Ravi: 50 jute at 40, 5 gift pouches 120, GST 5%';
        const made = ThiranLine('ITEM', {
          'name': 'gift pouches',
          'qty': '120',
          'price': '50',
        });
        final fixed = repairItem(made, order);
        expect(fixed.number('qty'), 5);
        expect(fixed.number('price'), 120);
        const good = ThiranLine('ITEM', {
          'name': 'jute',
          'qty': '50',
          'price': '40',
        });
        expect(identical(repairItem(good, order), good), isTrue);
        const other = ThiranLine('TO', {'buyer': 'Ravi'});
        expect(identical(repairItem(other, order), other), isTrue);
        const unknown = ThiranLine('ITEM', {
          'name': 'zzz',
          'qty': '1',
          'price': '2',
        });
        expect(identical(repairItem(unknown, order), unknown), isTrue);
      },
    );

    test('runReminders dates each task from its own line', () async {
      final runner = _runner([
        'TASK | Supplier meeting | 11am\n',
        'TASK | Pay school fees | 15th\n',
        'TASK | Pay the EB bill | 15th\n',
        'TASK | Buy school books | 15th\n',
        'TASK | Buy school books | 15th\n',
      ]);
      final list = await runReminders(
        runner,
        'R: supplier meeting on Monday 11am\nA: ok\nB: pay the EB bill before 15th\n'
        'C: gas cylinder comes Friday',
        tier: ThiranTierKind.tiny,
        now: _now,
      );
      expect(list.map((r) => r.title), [
        'Supplier meeting',
        'Pay the EB bill',
        'gas cylinder comes Friday',
      ]);
      expect(list.first.at, DateTime(2026, 12, 14, 11));
    });

    test('reminder pieces are the lines with a time', () {
      expect(
        reminderPieces(
          'A: hi\nB: call me tomorrow 5pm\nA: ok\nB: meeting Monday',
          _now,
        ),
        ['B: call me tomorrow 5pm', 'B: meeting Monday'],
      );
      expect(reminderPieces('just chatting', _now), ['just chatting']);
    });

    test('grounding drops copied examples', () {
      const copied = ThiranLine('TASK', {
        'what': 'Doctor appointment',
        'when': '15 Dec 10:30 am',
      });
      const real = ThiranLine('TASK', {
        'what': 'Send the quotation',
        'when': 'tomorrow 5pm',
      });
      const chat = 'Ravi: send the bag quotation by tomorrow 5pm';
      expect(reminderSkill.isGrounded(copied, chat), isFalse);
      expect(reminderSkill.isGrounded(real, chat), isTrue);
      expect(
        letterSkill.isGrounded(
          const ThiranLine('KIND', {'value': 'leave'}),
          'x',
        ),
        isTrue,
      );
    });
  });
}
