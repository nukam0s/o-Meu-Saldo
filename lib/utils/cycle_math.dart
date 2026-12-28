/// Pure calendar and billing-cycle math.
///
/// All public helpers work on date-only local [DateTime] values (time is
/// ignored) unless stated otherwise. Cycles start on [diaCorte], clamped to
/// the length of the month (e.g. cutoff 31 in February is the 28th/29th).
library;

/// Number of days in [month] of [year]. Supports DateTime-style month
/// overflow (0 and 13).
int daysInMonth(int year, int month) {
  return DateTime(year, month + 1, 0).day;
}

int _clampCutoff(int diaCorte) {
  if (diaCorte < 1) return 1;
  if (diaCorte > 31) return 31;
  return diaCorte;
}

/// Returns a local date-only DateTime (UTC inputs are converted to local
/// wall-clock first).
DateTime dateOnly(DateTime d) {
  final local = d.isUtc ? d.toLocal() : d;
  return DateTime(local.year, local.month, local.day);
}

/// Returns [day] clamped to a valid day of [month] in [year].
///
/// DateTime-style month overflow is accepted (month 0 / 13). Exposed so
/// migrations and legacy normalization never overflow dates such as
/// `DateTime(2026, 2, 31)` (which Dart would normalize to Mar 3).
DateTime clampedDate(int year, int month, int day) {
  final normalized = DateTime(year, month, 1);
  final y = normalized.year;
  final m = normalized.month;
  final last = daysInMonth(y, m);
  final clampedDay = day < 1 ? 1 : (day > last ? last : day);
  return DateTime(y, m, clampedDay);
}

DateTime _clampedDate(int year, int month, int day) =>
    clampedDate(year, month, day);

/// Start of the cycle that contains [date] for the given cutoff.
///
/// The cutoff is clamped to 1..31 and to the month length. Example with
/// cutoff 31: in February 2026 the cycle starts on Feb 28; a date on Feb 27
/// belongs to the previous cycle (Jan 31).
DateTime cycleStart(DateTime date, int diaCorte) {
  final cutoff = _clampCutoff(diaCorte);
  final target = dateOnly(date);
  final candidate = _clampedDate(target.year, target.month, cutoff);
  if (!target.isBefore(candidate)) return candidate;
  return _clampedDate(target.year, target.month - 1, cutoff);
}

/// Start of the cycle immediately after [start].
DateTime nextCycleStart(DateTime start, int diaCorte) {
  final cutoff = _clampCutoff(diaCorte);
  final s = dateOnly(start);
  return _clampedDate(s.year, s.month + 1, cutoff);
}

/// Returns the half-open range `[start, endExclusive)` of the cycle whose
/// start is [start].
({DateTime start, DateTime endExclusive}) cycleRange(
  DateTime start,
  int diaCorte,
) {
  final s = dateOnly(start);
  return (start: s, endExclusive: nextCycleStart(s, diaCorte));
}

/// True when [date] (date-only) falls inside the cycle whose start is
/// [viewedCycleStart] for [diaCorte], i.e. inside the half-open range
/// `[viewedCycleStart, nextCycleStart(viewedCycleStart, diaCorte))`.
bool isDateInCycle(DateTime date, DateTime viewedCycleStart, int diaCorte) {
  final start = dateOnly(viewedCycleStart);
  final endExclusive = nextCycleStart(start, diaCorte);
  final target = dateOnly(date);
  return !target.isBefore(start) && target.isBefore(endExclusive);
}

/// Date used by default when the user opens the "add transaction" form while
/// viewing the cycle that starts at [viewedCycleStart].
///
/// - When the viewed cycle is the current cycle (the one containing [now]),
///   returns [now]'s calendar day (today).
/// - Otherwise (past or future cycle) returns the same day-of-month as today,
///   clamped into the viewed cycle, so it can never leak into an adjacent
///   cycle. If that day falls before the cycle start (cutoff later in the
///   month) the cycle start is used.
///
/// The returned value is always a local date-only DateTime inside
/// `[viewedCycleStart, nextCycleStart(viewedCycleStart, diaCorte))`.
DateTime defaultTransactionDateForCycle(
  DateTime viewedCycleStart,
  int diaCorte,
  DateTime now,
) {
  final today = dateOnly(now);
  final start = dateOnly(viewedCycleStart);
  final endExclusive = nextCycleStart(start, diaCorte);
  final currentStart = cycleStart(today, diaCorte);

  if (dateKey(start) == dateKey(currentStart)) {
    return today;
  }

  final candidate = clampedDate(start.year, start.month, today.day);
  if (candidate.isBefore(start)) return start;
  if (!candidate.isBefore(endExclusive)) {
    return previousCalendarDay(endExclusive);
  }
  return candidate;
}

/// Date on which a monthly task with day [diaDoMes] occurs inside the cycle
/// starting at [cycleStartDate], or null when the task has NO occurrence in
/// that cycle.
///
/// Rule: if `diaDoMes < cycleStart.day` the occurrence falls in the next
/// month, otherwise in the start month; the day is always clamped to the
/// target month length.
///
/// The upper bound is derived conservatively from `cycleStart.day` (the
/// cutoff may have been clamped in the start month and is not known here).
/// When the clamped candidate lands on/after that bound — e.g. cutoff 31,
/// cycle starting Jan 31, task day 30 → Feb 30 clamps to Feb 28, which is
/// the next cycle start — the task simply has no occurrence in this cycle
/// (the real occurrence belongs to the next cycle). Returning null instead
/// of fabricating a day prevents duplicate fixed expenses across adjacent
/// cycles.
DateTime? cycleOccurrence(DateTime cycleStartDate, int diaDoMes) {
  final start = dateOnly(cycleStartDate);
  final targetDay = diaDoMes < 1 ? 1 : (diaDoMes > 31 ? 31 : diaDoMes);

  final DateTime candidate;
  if (targetDay < start.day) {
    candidate = _clampedDate(start.year, start.month + 1, targetDay);
  } else {
    candidate = _clampedDate(start.year, start.month, targetDay);
  }

  // Conservative exclusive upper bound: start.day <= real cutoff, so the
  // next cycle start computed with start.day is <= the real next start.
  final upperBound = _clampedDate(start.year, start.month + 1, start.day);
  if (candidate.isBefore(start) || !candidate.isBefore(upperBound)) {
    return null;
  }
  return candidate;
}

/// Calendar day immediately before [d] (local wall-clock).
///
/// Uses calendar arithmetic (`DateTime(y, m, day - 1)`) instead of
/// subtracting a [Duration] so DST transitions never shift the day (e.g.
/// Europe/Lisbon 2026-03-29). A duration-based subtraction from Mar 30
/// 00:00 would land on Mar 28 23:00 (day 28) because Mar 29 only has 23h.
DateTime previousCalendarDay(DateTime d) {
  final local = dateOnly(d);
  return DateTime(local.year, local.month, local.day - 1);
}

/// Returns `yyyy-MM-dd` with manual zero padding.
String dateKey(DateTime d) {
  final year = d.year.toString().padLeft(4, '0');
  final month = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

/// Iterates month by month (inclusive) from [first] to [last], returning the
/// clamped cycle start for each month using [diaCorte].
List<DateTime> cycleStartsBetween(DateTime first, DateTime last, int diaCorte) {
  final a = dateOnly(first);
  final b = dateOnly(last);
  if (a.isAfter(b)) return <DateTime>[];
  final cutoff = _clampCutoff(diaCorte);
  final result = <DateTime>[];
  var year = a.year;
  var month = a.month;
  final endYear = b.year;
  final endMonth = b.month;
  while (year < endYear || (year == endYear && month <= endMonth)) {
    result.add(_clampedDate(year, month, cutoff));
    month++;
    if (month > 12) {
      month = 1;
      year++;
    }
  }
  return result;
}

/// Strict parser for `yyyy-MM-dd`. Returns null for invalid dates (never
/// normalizes out-of-range days such as 2026-02-30).
DateTime? tryParseDateKey(String raw) {
  final match =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw.trim());
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  if (month < 1 || month > 12) return null;
  if (day < 1 || day > daysInMonth(year, month)) return null;
  return DateTime(year, month, day);
}

/// Strict parser for `yyyy-MM`, returning the first day of that month.
DateTime? tryParseYearMonth(String raw) {
  final match = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(raw.trim());
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  if (month < 1 || month > 12) return null;
  return DateTime(year, month, 1);
}

/// Robust parser for dates stored in the database.
///
/// Accepts `yyyy-MM-dd`, ISO-8601 local naive strings (`yyyy-MM-ddTHH:mm:ss
/// [.fff]`), and the same with a space instead of `T`. Timezone designators
/// are converted to local time. Out-of-range components are rejected (never
/// normalized to another date). Invalid values return null.
DateTime? tryParseDbDate(String raw) {
  final input = raw.trim();
  if (input.isEmpty) return null;

  final exactDate = tryParseDateKey(input);
  if (exactDate != null) return exactDate;

  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})'
    r'(?::(\d{2})(?:\.(\d{1,6}))?)?(Z|[+-]\d{2}:?\d{2})?$',
  ).firstMatch(input);
  if (match == null) return null;

  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final hour = int.parse(match.group(4)!);
  final minute = int.parse(match.group(5)!);
  final secondRaw = match.group(6);
  final second = secondRaw == null ? 0 : int.parse(secondRaw);
  final fractionRaw = match.group(7);

  if (month < 1 || month > 12) return null;
  if (day < 1 || day > daysInMonth(year, month)) return null;
  if (hour < 0 || hour > 23) return null;
  if (minute < 0 || minute > 59) return null;
  if (second < 0 || second > 59) return null;

  final totalMicros = fractionRaw == null
      ? 0
      : int.parse(fractionRaw.padRight(6, '0'));
  final millisecond = totalMicros ~/ 1000;
  final microsecond = totalMicros % 1000;

  final timezone = match.group(8);
  if (timezone == null) {
    return DateTime(
      year,
      month,
      day,
      hour,
      minute,
      second,
      millisecond,
      microsecond,
    );
  }

  var utc = DateTime.utc(
    year,
    month,
    day,
    hour,
    minute,
    second,
    millisecond,
    microsecond,
  );
  if (timezone != 'Z') {
    final sign = timezone.startsWith('-') ? -1 : 1;
    final digits = timezone.substring(1).replaceAll(':', '');
    final offsetHours = int.parse(digits.substring(0, 2));
    final offsetMinutes = int.parse(digits.substring(2, 4));
    if (offsetHours > 23 || offsetMinutes > 59) return null;
    utc = utc.subtract(
      Duration(hours: sign * offsetHours, minutes: sign * offsetMinutes),
    );
  }
  return utc.toLocal();
}

/// Like [tryParseDbDate], but throws a [FormatException] for invalid input.
DateTime parseDbDate(String raw) {
  final parsed = tryParseDbDate(raw);
  if (parsed == null) {
    throw FormatException('Data inválida: "$raw"', raw);
  }
  return parsed;
}

/// Local naive ISO-8601 string with milliseconds (or microseconds when
/// non-zero), consistent with `DateTime.toIso8601String()` storage.
String isoDbDateTime(DateTime d) {
  final local = d.isUtc ? d.toLocal() : d;
  return local.toIso8601String();
}

/// Local naive ISO string for the start of the day (`00:00:00.000`).
String isoDbDayStart(DateTime d) => dateOnly(d).toIso8601String();

/// ISO bounds for a half-open SQL range `[start, endExclusive)` using day
/// starts. Intended for `data_efetiva >= start AND data_efetiva <
/// endExclusive`.
({String start, String endExclusive}) isoDbRange(
  DateTime start,
  DateTime endExclusive,
) {
  return (
    start: isoDbDayStart(start),
    endExclusive: isoDbDayStart(endExclusive),
  );
}
