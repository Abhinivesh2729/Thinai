/// Contact saver: a signature, card text or message → a phone contact.
///
/// Phone numbers, emails and websites have exact shapes, so the app finds
/// them with patterns. The model's part is what patterns cannot tell: which
/// words are the person's name, which are the company and which the role.
library;

import '../thiran_format.dart';

const contactSkill = ThiranSkill(
  id: 'contact',
  maxLines: 6,
  records: [
    ThiranRecord('NAME', [ThiranField.text('value')]),
    ThiranRecord('COMPANY', [ThiranField.text('value')]),
    ThiranRecord('TITLE', [ThiranField.text('value')]),
    ThiranRecord('CITY', [ThiranField.text('value')]),
  ],
  tiny: ThiranTier(
    system: 'Find the person, company, job and city.',
    template: 'Text:\n{input}',
    maxTokens: 80,
    chunkChars: 700,
    examples: [
      ThiranExample(
        'Regards,\nS. Karthik\nSales Manager | Sri Murugan Tex, Tiruppur\n'
            '+91 98430 12345',
        'NAME | S. Karthik\nCOMPANY | Sri Murugan Tex\nTITLE | Sales Manager\n'
            'CITY | Tiruppur\n',
      ),
      ThiranExample(
        'Hi this is Priya from Bloom Florist, Erode. call me 9876543210',
        'NAME | Priya\nCOMPANY | Bloom Florist\nCITY | Erode\n',
      ),
    ],
  ),
  full: ThiranTier(
    system:
        'From a signature, visiting card or message, write the person\'s '
        'name, their company, their job title and their city. Leave out '
        'any that the text does not give.',
    template: 'Text:\n{input}',
    maxTokens: 100,
    chunkChars: 1200,
    examples: [
      ThiranExample(
        'Regards,\nS. Karthik\nSales Manager | Sri Murugan Tex, Tiruppur\n'
            '+91 98430 12345',
        'NAME | S. Karthik\nCOMPANY | Sri Murugan Tex\nTITLE | Sales Manager\n'
            'CITY | Tiruppur\n',
      ),
    ],
  ),
);

class Contact {
  String name;
  String company;
  String title;
  String city;
  List<String> phones;
  List<String> emails;
  String website;

  Contact({
    this.name = '',
    this.company = '',
    this.title = '',
    this.city = '',
    this.phones = const [],
    this.emails = const [],
    this.website = '',
  });
}

/// Indian mobile and landline numbers, normalised to `+91XXXXXXXXXX` for
/// mobiles and kept as written (digits only) otherwise.
List<String> phonesIn(String text) {
  final out = <String>[];
  for (final m in RegExp(r'(?:\+?\d[\d\s\-()]{7,}\d)').allMatches(text)) {
    var digits = m.group(0)!.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 12 && digits.startsWith('91')) {
      digits = digits.substring(2);
    }
    if (digits.length == 11 && digits.startsWith('0')) {
      // A landline with its STD code: keep as written.
      if (!out.contains(digits)) out.add(digits);
      continue;
    }
    if (digits.length == 10 && RegExp(r'^[6-9]').hasMatch(digits)) {
      final n = '+91$digits';
      if (!out.contains(n)) out.add(n);
    }
  }
  return out;
}

List<String> emailsIn(String text) => {
  for (final m in RegExp(r'[\w.+\-]+@[\w\-]+(\.[\w\-]+)+').allMatches(text))
    m.group(0)!.toLowerCase(),
}.toList();

String websiteIn(String text) {
  final m = RegExp(
    r'\b(?:https?://)?(?:www\.)[\w\-]+(\.[\w\-]+)+[^\s]*',
    caseSensitive: false,
  ).firstMatch(text);
  return m?.group(0) ?? '';
}

Contact contactFrom(ThiranLine? Function(String tag) first, String text) {
  return Contact(
    name: first('NAME')?['value'] ?? '',
    company: first('COMPANY')?['value'] ?? '',
    title: first('TITLE')?['value'] ?? '',
    city: first('CITY')?['value'] ?? '',
    phones: phonesIn(text),
    emails: emailsIn(text),
    website: websiteIn(text),
  );
}

String _vcf(String s) =>
    s.replaceAll(r'\', r'\\').replaceAll(',', r'\,').replaceAll(';', r'\;');

/// A vCard 3.0 for [c].
String contactVcf(Contact c) {
  final b = StringBuffer()
    ..writeln('BEGIN:VCARD')
    ..writeln('VERSION:3.0')
    ..writeln('FN:${_vcf(c.name)}')
    ..writeln('N:${_vcf(c.name)};;;;');
  if (c.company.isNotEmpty) b.writeln('ORG:${_vcf(c.company)}');
  if (c.title.isNotEmpty) b.writeln('TITLE:${_vcf(c.title)}');
  for (final p in c.phones) {
    b.writeln('TEL;TYPE=CELL:$p');
  }
  for (final e in c.emails) {
    b.writeln('EMAIL:$e');
  }
  if (c.city.isNotEmpty) b.writeln('ADR:;;;${_vcf(c.city)};;;');
  if (c.website.isNotEmpty) b.writeln('URL:${c.website}');
  b.writeln('END:VCARD');
  return b.toString();
}
