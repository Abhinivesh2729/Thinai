/// Turns the date phrases people write in chats into real times.
///
/// A small model can copy "tomorrow 5pm" out of a message but cannot work out
/// which date that is, so it copies and this resolves.
library;

const _weekdays = {
  'mon': DateTime.monday,
  'tue': DateTime.tuesday,
  'wed': DateTime.wednesday,
  'thu': DateTime.thursday,
  'fri': DateTime.friday,
  'sat': DateTime.saturday,
  'sun': DateTime.sunday,
};

const _months = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

/// Hour used when a phrase names a day but no time.
const int kDefaultHour = 9;

/// When [phrase] happens, read relative to [now]. Null when it names neither
/// a day nor a time.
DateTime? resolveWhen(String phrase, DateTime now) {
  final p = ' ${phrase.toLowerCase().trim()} ';
  final today = DateTime(now.year, now.month, now.day);
  DateTime? day;

  if (p.contains('day after tomorrow')) {
    day = today.add(const Duration(days: 2));
  } else if (p.contains('tomorrow') ||
      p.contains('tmrw') ||
      p.contains('nale')) {
    day = today.add(const Duration(days: 1));
  } else if (p.contains('today') ||
      p.contains('tonight') ||
      p.contains('this evening')) {
    day = today;
  } else if (RegExp(r'next week').hasMatch(p)) {
    day = today.add(const Duration(days: 7));
  }

  // "15 Dec", "Dec 15", "15th December"
  if (day == null) {
    final dm = RegExp(
      r'(\d{1,2})(?:st|nd|rd|th)?\s+(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*',
    ).firstMatch(p);
    final md = RegExp(
      r'(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+(\d{1,2})(?:st|nd|rd|th)?\b',
    ).firstMatch(p);
    int? d, m;
    if (dm != null) {
      d = int.parse(dm.group(1)!);
      m = _months[dm.group(2)!];
    } else if (md != null) {
      d = int.parse(md.group(2)!);
      m = _months[md.group(1)!];
    }
    if (d != null && m != null) day = _nextDate(today, m, d);
  }

  // "15/12", "15-12", "15/12/2026"
  if (day == null) {
    final num = RegExp(
      r'\b(\d{1,2})[/\-.](\d{1,2})(?:[/\-.](\d{2,4}))?\b',
    ).firstMatch(p);
    if (num != null) {
      final d = int.parse(num.group(1)!);
      final m = int.parse(num.group(2)!);
      if (d >= 1 && d <= 31 && m >= 1 && m <= 12) {
        final y = num.group(3);
        day = y == null
            ? _nextDate(today, m, d)
            : DateTime(
                y.length == 2 ? 2000 + int.parse(y) : int.parse(y),
                m,
                d,
              );
      }
    }
  }

  // Weekday names: the next one, today excluded unless "today" said so.
  if (day == null) {
    for (final e in _weekdays.entries) {
      if (RegExp('\\b${e.key}[a-z]*\\b').hasMatch(p)) {
        var diff = (e.value - today.weekday) % 7;
        if (diff == 0) diff = 7;
        day = today.add(Duration(days: diff));
        break;
      }
    }
  }

  // "15th" alone: that day this month, or next month if it has passed.
  if (day == null) {
    final th = RegExp(r'\b(\d{1,2})(st|nd|rd|th)\b').firstMatch(p);
    if (th != null) {
      final d = int.parse(th.group(1)!);
      if (d >= 1 && d <= 31) {
        var candidate = DateTime(today.year, today.month, d);
        if (candidate.isBefore(today)) {
          candidate = DateTime(today.year, today.month + 1, d);
        }
        day = candidate;
      }
    }
  }

  final time = _timeOf(p);
  if (day == null && time == null) return null;
  if (day == null) {
    // A time alone: today if it is still ahead, otherwise tomorrow.
    final at = DateTime(today.year, today.month, today.day, time!.$1, time.$2);
    return at.isAfter(now) ? at : at.add(const Duration(days: 1));
  }
  final (h, m) = time ?? (kDefaultHour, 0);
  return DateTime(day.year, day.month, day.day, h, m);
}

DateTime _nextDate(DateTime today, int month, int day) {
  final c = DateTime(today.year, month, day);
  return c.isBefore(today) ? DateTime(today.year + 1, month, day) : c;
}

(int, int)? _timeOf(String p) {
  final ampm = RegExp(
    r'\b(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)',
  ).firstMatch(p);
  if (ampm != null) {
    var h = int.parse(ampm.group(1)!);
    final m = int.tryParse(ampm.group(2) ?? '') ?? 0;
    final pm = ampm.group(3)!.startsWith('p');
    if (h == 12) h = 0;
    if (pm) h += 12;
    if (h < 24 && m < 60) return (h, m);
  }
  final h24 = RegExp(r'\b([01]?\d|2[0-3])[:.]([0-5]\d)\b').firstMatch(p);
  if (h24 != null) {
    return (int.parse(h24.group(1)!), int.parse(h24.group(2)!));
  }
  // "afternoon" first: it contains "noon".
  if (p.contains('afternoon')) return (15, 0);
  if (p.contains('noon')) return (12, 0);
  if (p.contains('morning')) return (9, 0);
  if (p.contains('evening')) return (18, 0);
  if (p.contains('night') || p.contains('tonight')) return (20, 0);
  return null;
}
