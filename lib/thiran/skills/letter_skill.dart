/// Tamil letter: a one-line ask → a formal Tamil letter.
///
/// A 300M model cannot write formal Tamil. It does not need to: formal
/// letters follow a fixed shape (அனுப்புநர், பெறுநர், பொருள், body, இப்படிக்கு),
/// so the shape and the wording live here, and the model only reads the ask
/// for its slots — what kind of letter, to whom, from whom, why, how long.
library;

import '../thiran_format.dart';

const letterKinds = ['leave', 'permission', 'complaint', 'request', 'thanks'];

const letterSkill = ThiranSkill(
  id: 'letter',
  maxLines: 7,
  records: [
    ThiranRecord('KIND', [ThiranField.choice('value', letterKinds)]),
    ThiranRecord('TO', [ThiranField.text('value')]),
    ThiranRecord('FROM', [ThiranField.text('value')]),
    ThiranRecord('REASON', [ThiranField.text('value')]),
    ThiranRecord('DAYS', [ThiranField.number('value')]),
    ThiranRecord('START', [ThiranField.text('value')]),
  ],
  tiny: ThiranTier(
    system: 'Fill the letter details.',
    template: 'Ask: {input}',
    maxTokens: 90,
    chunkChars: 500,
    examples: [
      ThiranExample(
        'leave letter for 3 days from Monday, fever, to HM, from Kavin 8th B',
        'KIND | leave\nTO | HM\nFROM | Kavin, 8th B\nREASON | fever\nDAYS | 3\n'
            'START | Monday\n',
      ),
      ThiranExample(
        'complaint to EB office, street light not working in Gandhi Nagar, '
            'from Selvi',
        'KIND | complaint\nTO | EB office\nFROM | Selvi\n'
            'REASON | street light not working in Gandhi Nagar\n',
      ),
    ],
  ),
  full: ThiranTier(
    system:
        'Read a request for a formal letter. KIND is one of leave, '
        'permission, complaint, request, thanks. TO is who receives it, FROM '
        'who sends it, REASON the reason in a few words, DAYS and START only '
        'for leave.',
    template: 'Ask: {input}',
    maxTokens: 120,
    chunkChars: 800,
    examples: [
      ThiranExample(
        'leave letter for 3 days from Monday, fever, to HM, from Kavin 8th B',
        'KIND | leave\nTO | HM\nFROM | Kavin, 8th B\nREASON | fever\nDAYS | 3\n'
            'START | Monday\n',
      ),
    ],
  ),
);

/// Recipients people name in English, in the form a Tamil letter addresses
/// them. Longest key first so "class teacher" wins over "teacher".
const _recipients = <String, String>{
  'head master': 'தலைமை ஆசிரியர்',
  'headmaster': 'தலைமை ஆசிரியர்',
  'head mistress': 'தலைமை ஆசிரியை',
  'headmistress': 'தலைமை ஆசிரியை',
  'class teacher': 'வகுப்பு ஆசிரியர்',
  'principal': 'முதல்வர்',
  'hm': 'தலைமை ஆசிரியர்',
  'teacher': 'ஆசிரியர்',
  'manager': 'மேலாளர்',
  'hr': 'மனிதவள மேலாளர்',
  'eb office': 'உதவிப் பொறியாளர், மின்வாரிய அலுவலகம்',
  'eb': 'உதவிப் பொறியாளர், மின்வாரிய அலுவலகம்',
  'collector': 'மாவட்ட ஆட்சியர்',
  'commissioner': 'ஆணையர்',
  'municipality': 'ஆணையர், நகராட்சி அலுவலகம்',
  'corporation': 'ஆணையர், மாநகராட்சி அலுவலகம்',
  'panchayat president': 'ஊராட்சி மன்றத் தலைவர்',
  'panchayat': 'ஊராட்சி மன்றத் தலைவர்',
  'police': 'காவல் ஆய்வாளர், காவல் நிலையம்',
  'inspector': 'காவல் ஆய்வாளர், காவல் நிலையம்',
  'vao': 'கிராம நிர்வாக அலுவலர்',
  'bank manager': 'கிளை மேலாளர்',
  'branch manager': 'கிளை மேலாளர்',
  'secretary': 'செயலாளர்',
  'warden': 'விடுதிக் காப்பாளர்',
  'owner': 'உரிமையாளர்',
};

/// Common reasons, in the noun form that reads right before "காரணமாக" or
/// "குறித்து". Anything else is kept as written, for the user to edit.
const _reasons = <String, String>{
  'fever': 'காய்ச்சல்',
  'cold': 'சளி',
  'headache': 'தலைவலி',
  'stomach pain': 'வயிற்று வலி',
  'not well': 'உடல்நலக் குறைவு',
  'unwell': 'உடல்நலக் குறைவு',
  'sick': 'உடல்நலக் குறைவு',
  'illness': 'உடல்நலக் குறைவு',
  'hospital': 'மருத்துவமனை சிகிச்சை',
  'wedding': 'குடும்பத் திருமண நிகழ்வு',
  'marriage': 'குடும்பத் திருமண நிகழ்வு',
  'function': 'குடும்ப விழா',
  'family function': 'குடும்ப விழா',
  'death': 'குடும்பத்தில் துக்க நிகழ்வு',
  'funeral': 'குடும்பத்தில் துக்க நிகழ்வு',
  'native place': 'சொந்த ஊர் பயணம்',
  'native': 'சொந்த ஊர் பயணம்',
  'temple festival': 'கோவில் திருவிழா',
  'festival': 'பண்டிகை',
  'exam': 'தேர்வு',
  'street light not working': 'தெருவிளக்கு எரியாதது',
  'street light': 'தெருவிளக்கு எரியாதது',
  'power cut': 'அடிக்கடி மின்தடை',
  'drinking water': 'குடிநீர் வராதது',
  'water problem': 'குடிநீர் பிரச்சனை',
  'no water': 'குடிநீர் வராதது',
  'garbage': 'குப்பை அகற்றப்படாதது',
  'drainage': 'கழிவுநீர் வடிகால் அடைப்பு',
  'road damage': 'சாலை சேதம்',
  'bad road': 'சாலை சேதம்',
  'mosquito': 'கொசுத் தொல்லை',
  'noise': 'ஒலி மாசு',
  'bonafide certificate': 'உண்மைச் சான்றிதழ்',
  'bonafide': 'உண்மைச் சான்றிதழ்',
  'tc': 'மாற்றுச் சான்றிதழ்',
  'transfer certificate': 'மாற்றுச் சான்றிதழ்',
  'fee concession': 'கட்டணச் சலுகை',
  'salary certificate': 'ஊதியச் சான்றிதழ்',
  'new connection': 'புதிய மின் இணைப்பு',
  'ration card': 'குடும்ப அட்டை',
};

/// [english] in Tamil when it is a phrase in [table], matched on the
/// longest key it contains; otherwise as written.
String _lookup(Map<String, String> table, String english) {
  final e = ' ${english.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')} '
      .replaceAll(RegExp(r'\s+'), ' ');
  final keys = table.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  for (final k in keys) {
    if (e.contains(' $k ')) {
      // Keep any place named after the reason ("... in Gandhi Nagar").
      // Only a proper name counts as a place: "in Gandhi Nagar" yes, "at
      // night" no.
      final place = RegExp(
        r'\b(?:in|at|near)\s+([A-Z][\w .]*)$',
      ).firstMatch(english.trim());
      final where = place == null ? '' : '${place.group(1)!.trim()} பகுதியில் ';
      return '$where${table[k]!}';
    }
  }
  return english.trim();
}

String recipientTamil(String english) {
  final t = _lookup(_recipients, english);
  return t;
}

String reasonTamil(String english) => _lookup(_reasons, english);

const _tamilWeekdays = {
  'mon': 'திங்கட்கிழமை',
  'tue': 'செவ்வாய்க்கிழமை',
  'wed': 'புதன்கிழமை',
  'thu': 'வியாழக்கிழமை',
  'fri': 'வெள்ளிக்கிழமை',
  'sat': 'சனிக்கிழமை',
  'sun': 'ஞாயிற்றுக்கிழமை',
  'today': 'இன்று',
  'tomorrow': 'நாளை',
};

String startTamil(String english) {
  final e = english.toLowerCase();
  for (final k in _tamilWeekdays.keys) {
    if (e.contains(k)) return _tamilWeekdays[k]!;
  }
  return english.trim();
}

class Letter {
  String kind;
  String to;
  String from;
  String reason;
  int days;
  String start;

  Letter({
    required this.kind,
    required this.to,
    required this.from,
    required this.reason,
    this.days = 0,
    this.start = '',
  });
}

Letter letterFrom(ThiranLine? Function(String tag) first) => Letter(
  kind: first('KIND')?['value'] ?? 'request',
  to: recipientTamil(first('TO')?['value'] ?? ''),
  from: first('FROM')?['value'] ?? '',
  reason: reasonTamil(first('REASON')?['value'] ?? ''),
  days: (first('DAYS')?.number('value') ?? 0).round(),
  start: startTamil(first('START')?['value'] ?? ''),
);

class LetterText {
  final String subject;
  final String body;
  const LetterText(this.subject, this.body);
}

LetterText letterText(Letter l) {
  final reason = l.reason.isEmpty ? '…' : l.reason;
  switch (l.kind) {
    case 'leave':
      final days = l.days > 0 ? '${l.days} நாட்கள்' : 'ஒரு நாள்';
      final from = l.start.isEmpty ? '' : '${l.start} முதல் ';
      return LetterText(
        '$days விடுப்பு வேண்டுதல் – சார்பு',
        'வணக்கம். எனக்கு $reason காரணமாக $from$days வருகை தர '
            'இயலாத நிலை ஏற்பட்டுள்ளது. எனவே எனக்கு $days விடுப்பு '
            'அளிக்குமாறு பணிவுடன் கேட்டுக்கொள்கிறேன்.',
      );
    case 'permission':
      return LetterText(
        'அனுமதி வேண்டுதல் – சார்பு',
        'வணக்கம். $reason தொடர்பாக எனக்கு அனுமதி அளிக்குமாறு '
            'பணிவுடன் கேட்டுக்கொள்கிறேன்.',
      );
    case 'complaint':
      return LetterText(
        '$reason குறித்த புகார் – சார்பு',
        'வணக்கம். $reason குறித்து இப்புகாரைத் தெரிவித்துக்கொள்கிறேன். '
            'இதனால் இப்பகுதி மக்கள் மிகவும் சிரமப்படுகின்றனர். எனவே இது '
            'குறித்து உடனடியாக நடவடிக்கை எடுக்குமாறு பணிவுடன் '
            'கேட்டுக்கொள்கிறேன்.',
      );
    case 'thanks':
      return LetterText(
        'நன்றி தெரிவித்தல் – சார்பு',
        'வணக்கம். $reason தொடர்பாகத் தாங்கள் செய்த உதவிக்கு எனது '
            'மனமார்ந்த நன்றியைத் தெரிவித்துக்கொள்கிறேன்.',
      );
    default:
      return LetterText(
        '$reason வேண்டுதல் – சார்பு',
        'வணக்கம். $reason வேண்டி இக்கடிதத்தை எழுதுகிறேன். எனது '
            'கோரிக்கையைப் பரிசீலித்து ஆவன செய்யுமாறு பணிவுடன் '
            'கேட்டுக்கொள்கிறேன்.',
      );
  }
}

/// The whole letter as plain text, ready to share or render.
String letterDocument(Letter l, {DateTime? now}) {
  final d = now ?? DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final t = letterText(l);
  final to = l.to.isEmpty ? '…' : l.to;
  final from = l.from.isEmpty ? '…' : l.from;
  return 'அனுப்புநர்:\n'
      '    $from\n\n'
      'பெறுநர்:\n'
      '    $to அவர்கள்,\n\n'
      'மதிப்பிற்குரிய ஐயா / அம்மா,\n\n'
      'பொருள்: ${t.subject}.\n\n'
      '${t.body}\n\n'
      'நன்றி.\n\n'
      'இப்படிக்கு,\n'
      'தங்கள் உண்மையுள்ள,\n'
      '$from\n\n'
      'நாள்: ${two(d.day)}.${two(d.month)}.${d.year}\n'
      'இடம்: ';
}
