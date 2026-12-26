import 'package:app_fina/utils/cycle_math.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime d(int year, int month, int day) => DateTime(year, month, day);

void main() {
  group('daysInMonth', () {
    test('fevereiro bissexto e não bissexto', () {
      expect(daysInMonth(2024, 2), 29);
      expect(daysInMonth(2025, 2), 28);
      expect(daysInMonth(2026, 2), 28);
      expect(daysInMonth(2000, 2), 29);
      expect(daysInMonth(1900, 2), 28);
    });

    test('meses de 30 e 31 dias', () {
      expect(daysInMonth(2026, 1), 31);
      expect(daysInMonth(2026, 4), 30);
      expect(daysInMonth(2026, 12), 31);
    });
  });

  group('cycleStart', () {
    test('diaCorte 15', () {
      expect(cycleStart(d(2026, 1, 14), 15), d(2025, 12, 15));
      expect(cycleStart(d(2026, 1, 15), 15), d(2026, 1, 15));
      expect(cycleStart(d(2026, 1, 31), 15), d(2026, 1, 15));
      expect(cycleStart(d(2026, 2, 14), 15), d(2026, 1, 15));
      expect(cycleStart(d(2026, 2, 15), 15), d(2026, 2, 15));
    });

    test('diaCorte 1', () {
      expect(cycleStart(d(2026, 1, 1), 1), d(2026, 1, 1));
      expect(cycleStart(d(2026, 1, 31), 1), d(2026, 1, 1));
      expect(cycleStart(d(2026, 2, 1), 1), d(2026, 2, 1));
    });

    test('diaCorte 25, 28, 29, 30, 31 com meses curtos', () {
      expect(cycleStart(d(2026, 1, 24), 25), d(2025, 12, 25));
      expect(cycleStart(d(2026, 1, 25), 25), d(2026, 1, 25));

      expect(cycleStart(d(2026, 2, 27), 28), d(2026, 1, 28));
      expect(cycleStart(d(2026, 2, 28), 28), d(2026, 2, 28));

      // Fevereiro não bissexto: corte 29 fica no dia 28.
      expect(cycleStart(d(2025, 2, 27), 29), d(2025, 1, 29));
      expect(cycleStart(d(2025, 2, 28), 29), d(2025, 2, 28));
      // Fevereiro bissexto: corte 29 fica no dia 29.
      expect(cycleStart(d(2024, 2, 28), 29), d(2024, 1, 29));
      expect(cycleStart(d(2024, 2, 29), 29), d(2024, 2, 29));

      expect(cycleStart(d(2026, 2, 27), 30), d(2026, 1, 30));
      expect(cycleStart(d(2026, 2, 28), 30), d(2026, 2, 28));
      expect(cycleStart(d(2026, 3, 29), 30), d(2026, 2, 28));

      expect(cycleStart(d(2026, 2, 27), 31), d(2026, 1, 31));
      expect(cycleStart(d(2026, 2, 28), 31), d(2026, 2, 28));
      expect(cycleStart(d(2026, 3, 30), 31), d(2026, 2, 28));
      expect(cycleStart(d(2024, 2, 28), 31), d(2024, 1, 31));
      expect(cycleStart(d(2024, 2, 29), 31), d(2024, 2, 29));
    });

    test('diaCorte fora do intervalo é limitado a 1..31', () {
      expect(cycleStart(d(2026, 1, 5), 0), d(2026, 1, 1));
      expect(cycleStart(d(2026, 1, 5), -3), d(2026, 1, 1));
      expect(cycleStart(d(2026, 2, 28), 100), d(2026, 2, 28));
    });
  });

  group('nextCycleStart e cycleRange', () {
    test('próximo início com clamping', () {
      expect(nextCycleStart(d(2026, 1, 31), 31), d(2026, 2, 28));
      expect(nextCycleStart(d(2026, 2, 28), 31), d(2026, 3, 31));
      expect(nextCycleStart(d(2025, 12, 31), 31), d(2026, 1, 31));
      expect(nextCycleStart(d(2026, 1, 30), 30), d(2026, 2, 28));
      expect(nextCycleStart(d(2026, 2, 28), 30), d(2026, 3, 30));
      expect(nextCycleStart(d(2025, 1, 29), 29), d(2025, 2, 28));
      expect(nextCycleStart(d(2024, 2, 29), 29), d(2024, 3, 29));
      expect(nextCycleStart(d(2026, 1, 15), 15), d(2026, 2, 15));
    });

    test('cycleRange devolve intervalo half-open', () {
      final range = cycleRange(d(2026, 1, 31), 31);
      expect(range.start, d(2026, 1, 31));
      expect(range.endExclusive, d(2026, 2, 28));

      final range15 = cycleRange(d(2026, 1, 15), 15);
      expect(range15.start, d(2026, 1, 15));
      expect(range15.endExclusive, d(2026, 2, 15));
    });

    test('cycleStart(date) está sempre em [start, nextStart)', () {
      for (var cutoff = 1; cutoff <= 31; cutoff++) {
        for (final year in [2024, 2025, 2026]) {
          for (var month = 1; month <= 12; month++) {
            for (final probeDay in [
              1,
              5,
              14,
              15,
              25,
              27,
              28,
              29,
              30,
              31,
            ]) {
              if (probeDay > daysInMonth(year, month)) continue;
              final probe = d(year, month, probeDay);
              final start = cycleStart(probe, cutoff);
              final next = nextCycleStart(start, cutoff);
              expect(
                !start.isAfter(probe),
                isTrue,
                reason: 'cutoff=$cutoff probe=$probe start=$start',
              );
              expect(
                probe.isBefore(next),
                isTrue,
                reason: 'cutoff=$cutoff probe=$probe next=$next',
              );
            }
          }
        }
      }
    });
  });

  group('cycleOccurrence', () {
    test('diaCorte 15: dia 20 no mesmo mês, dia 5 no mês seguinte', () {
      final start = d(2026, 1, 15);
      expect(cycleOccurrence(start, 20), d(2026, 1, 20));
      expect(cycleOccurrence(start, 5), d(2026, 2, 5));
      expect(cycleOccurrence(start, 15), d(2026, 1, 15));
      expect(cycleOccurrence(start, 31), d(2026, 1, 31));
    });

    test('diaCorte 1: sempre no mesmo mês', () {
      final start = d(2026, 1, 1);
      expect(cycleOccurrence(start, 1), d(2026, 1, 1));
      expect(cycleOccurrence(start, 15), d(2026, 1, 15));
      expect(cycleOccurrence(start, 31), d(2026, 1, 31));
    });

    test('diaCorte 25', () {
      final start = d(2026, 1, 25);
      expect(cycleOccurrence(start, 20), d(2026, 2, 20));
      expect(cycleOccurrence(start, 25), d(2026, 1, 25));
      expect(cycleOccurrence(start, 31), d(2026, 1, 31));
    });

    test('dia 31 em Fevereiro é limitado a 28/29', () {
      expect(cycleOccurrence(d(2026, 2, 28), 31), d(2026, 2, 28));
      expect(cycleOccurrence(d(2026, 2, 28), 30), d(2026, 2, 28));
      expect(cycleOccurrence(d(2026, 2, 28), 29), d(2026, 2, 28));
      expect(cycleOccurrence(d(2026, 2, 28), 28), d(2026, 2, 28));
      expect(cycleOccurrence(d(2026, 2, 28), 27), d(2026, 3, 27));
      expect(cycleOccurrence(d(2026, 2, 28), 1), d(2026, 3, 1));

      expect(cycleOccurrence(d(2024, 2, 29), 31), d(2024, 2, 29));
      expect(cycleOccurrence(d(2024, 2, 29), 30), d(2024, 2, 29));
      expect(cycleOccurrence(d(2024, 2, 29), 29), d(2024, 2, 29));
      // Dia 28 < dia 29 do início do ciclo → mês seguinte.
      expect(cycleOccurrence(d(2024, 2, 29), 28), d(2024, 3, 28));
      expect(cycleOccurrence(d(2024, 2, 29), 27), d(2024, 3, 27));
    });

    test('diaCorte 30 em Fevereiro não bissexto', () {
      final start = d(2026, 2, 28);
      expect(cycleOccurrence(start, 30), d(2026, 2, 28));
      expect(cycleOccurrence(start, 29), d(2026, 2, 28));
      expect(cycleOccurrence(start, 28), d(2026, 2, 28));
      expect(cycleOccurrence(start, 27), d(2026, 3, 27));
    });

    test('caso-limite diaCorte 31 em Janeiro: dia 30 não tem ocorrência no ciclo', () {
      final start = d(2026, 1, 31);
      expect(cycleOccurrence(start, 31), d(2026, 1, 31));
      // 30/Fev limitado a 28/Fev, que é o início do ciclo seguinte → sem
      // ocorrência neste ciclo (não fabricar 27/Fev).
      expect(cycleOccurrence(start, 30), isNull);
      expect(cycleOccurrence(start, 29), isNull);
      // No ciclo seguinte (Fev 28 – Mar 31) gera exatamente uma vez: 28/Fev.
      final nextStart = nextCycleStart(start, 31);
      expect(nextStart, d(2026, 2, 28));
      expect(cycleOccurrence(nextStart, 30), d(2026, 2, 28));
      expect(cycleOccurrence(nextStart, 29), d(2026, 2, 28));
      expect(cycleOccurrence(nextStart, 31), d(2026, 2, 28));
    });

    test('diaCorte 31, dia 28 em Fevereiro: sem ocorrência em Jan31–Fev28', () {
      final jan31 = d(2026, 1, 31);
      expect(cycleOccurrence(jan31, 28), isNull);
      expect(cycleOccurrence(d(2026, 2, 28), 28), d(2026, 2, 28));
      // Cadeia de dois ciclos: Jan31→null, Fev28→Fev28 (uma só ocorrência).
      final feb28Start = cycleStart(d(2026, 2, 28), 31);
      expect(feb28Start, d(2026, 2, 28));
      expect(cycleOccurrence(feb28Start, 28), d(2026, 2, 28));
    });

    test('diaCorte 30/29 e meses de 30 dias: sem ocorrência fabricada', () {
      expect(cycleOccurrence(d(2026, 1, 30), 29), isNull);
      expect(cycleOccurrence(d(2026, 2, 28), 29), d(2026, 2, 28));
      expect(cycleOccurrence(d(2026, 1, 29), 28), isNull);
      expect(cycleOccurrence(d(2026, 2, 28), 28), d(2026, 2, 28));
      // Abril tem 30 dias: cutoff 31 / dia 30.
      expect(cycleOccurrence(d(2026, 3, 31), 30), isNull);
      expect(cycleOccurrence(d(2026, 4, 30), 30), d(2026, 4, 30));
      // Bissexto: cutoff 31 / dia 29 em Fev 2024.
      expect(cycleOccurrence(d(2024, 1, 31), 29), isNull);
      expect(cycleOccurrence(d(2024, 2, 29), 29), d(2024, 2, 29));
      // Bissexto: cutoff 30 / dia 29 em Fev 2024.
      expect(cycleOccurrence(d(2024, 1, 30), 29), isNull);
      expect(cycleOccurrence(d(2024, 2, 29), 29), d(2024, 2, 29));
    });

    test('invariante: quando existe, ocorrência em [start, nextCycleStart)', () {
      for (var cutoff = 1; cutoff <= 31; cutoff++) {
        for (final year in [2024, 2025, 2026]) {
          for (var month = 1; month <= 12; month++) {
            // Usa o último dia do mês para também gerar inícios limitados.
            final last = daysInMonth(year, month);
            final probe = d(year, month, last);
            final start = cycleStart(probe, cutoff);
            final next = nextCycleStart(start, cutoff);
            for (var taskDay = 1; taskDay <= 31; taskDay++) {
              final occ = cycleOccurrence(start, taskDay);
              if (occ == null) continue;
              expect(
                !occ.isBefore(start),
                isTrue,
                reason:
                    'cutoff=$cutoff start=$start taskDay=$taskDay occ=$occ',
              );
              expect(
                occ.isBefore(next),
                isTrue,
                reason:
                    'cutoff=$cutoff start=$start taskDay=$taskDay occ=$occ next=$next',
              );
            }
          }
        }
      }
    });
  });

  group('clampedDate / previousCalendarDay (DST)', () {
    test('clampedDate limita dias e normaliza meses', () {
      expect(clampedDate(2026, 2, 31), d(2026, 2, 28));
      expect(clampedDate(2024, 2, 31), d(2024, 2, 29));
      expect(clampedDate(2026, 4, 31), d(2026, 4, 30));
      expect(clampedDate(2026, 2, 29), d(2026, 2, 28));
      expect(clampedDate(2026, 13, 5), d(2027, 1, 5));
      expect(clampedDate(2026, 0, 5), d(2025, 12, 5));
      expect(clampedDate(2026, 2, 0), d(2026, 2, 1));
    });

    test('previousCalendarDay atravessa DST sem recuar o dia', () {
      // 2026-03-29 é a mudança de hora em Europe/Lisbon (dia de 23h).
      expect(previousCalendarDay(DateTime(2026, 3, 30)), d(2026, 3, 29));
      expect(previousCalendarDay(DateTime(2026, 3, 29)), d(2026, 3, 28));
      // Rótulo do ciclo Feb 28 – Mar 30 (cutoff 30): mostra 29 Mar.
      final range = cycleRange(d(2026, 2, 28), 30);
      expect(range.endExclusive, d(2026, 3, 30));
      expect(previousCalendarDay(range.endExclusive), d(2026, 3, 29));
    });
  });

  group('dateKey / cycleStartsBetween', () {
    test('dateKey com zero padding manual', () {
      expect(dateKey(d(2026, 1, 5)), '2026-01-05');
      expect(dateKey(d(2026, 12, 31)), '2026-12-31');
      expect(dateKey(d(99, 2, 3)), '0099-02-03');
    });

    test('cycleStartsBetween inclusivo, incluindo mudança de ano', () {
      expect(
        cycleStartsBetween(d(2026, 1, 15), d(2026, 3, 15), 15),
        [d(2026, 1, 15), d(2026, 2, 15), d(2026, 3, 15)],
      );
      expect(
        cycleStartsBetween(d(2025, 12, 31), d(2026, 3, 31), 31),
        [
          d(2025, 12, 31),
          d(2026, 1, 31),
          d(2026, 2, 28),
          d(2026, 3, 31),
        ],
      );
      expect(
        cycleStartsBetween(d(2026, 1, 30), d(2026, 2, 28), 30),
        [d(2026, 1, 30), d(2026, 2, 28)],
      );
      expect(
        cycleStartsBetween(d(2026, 3, 15), d(2026, 1, 15), 15),
        isEmpty,
      );
    });
  });

  group('parseDbDate / tryParseDateKey / tryParseYearMonth', () {
    test('tryParseDateKey é estrito', () {
      expect(tryParseDateKey('2026-02-28'), d(2026, 2, 28));
      expect(tryParseDateKey(' 2026-01-05 '), d(2026, 1, 5));
      expect(tryParseDateKey('2026-02-30'), isNull);
      expect(tryParseDateKey('2026-13-01'), isNull);
      expect(tryParseDateKey('2026-00-10'), isNull);
      expect(tryParseDateKey('2026-02'), isNull);
    });

    test('tryParseYearMonth', () {
      expect(tryParseYearMonth('2026-02'), d(2026, 2, 1));
      expect(tryParseYearMonth('2026-13'), isNull);
      expect(tryParseYearMonth('2026-00'), isNull);
      expect(tryParseYearMonth('2026-02-01'), isNull);
    });

    test('tryParseDbDate aceita formatos ISO e com espaço', () {
      expect(
        tryParseDbDate('2026-01-15T12:34:56.789'),
        DateTime(2026, 1, 15, 12, 34, 56, 789),
      );
      expect(
        tryParseDbDate('2026-01-15 12:34:56'),
        DateTime(2026, 1, 15, 12, 34, 56),
      );
      expect(tryParseDbDate('2026-01-15'), d(2026, 1, 15));
      expect(tryParseDbDate(''), isNull);
      expect(tryParseDbDate('abc'), isNull);
      expect(tryParseDbDate('2026-02-30T10:00:00'), isNull);
      expect(tryParseDbDate('2026-13-01T10:00:00'), isNull);
      expect(tryParseDbDate('2026-01-15T99:00:00'), isNull);
    });

    test('parseDbDate lança FormatException em data inválida', () {
      expect(() => parseDbDate('invalida'), throwsA(isA<FormatException>()));
      expect(
        parseDbDate('2026-01-15T12:00:00.000'),
        DateTime(2026, 1, 15, 12),
      );
    });
  });

  group('limites ISO para SQL', () {
    test('isoDbDayStart normaliza para 00:00:00.000 local', () {
      expect(
        isoDbDayStart(DateTime(2026, 1, 15, 12, 34, 56)),
        '2026-01-15T00:00:00.000',
      );
    });

    test('isoDbDateTime mantém hora local naive', () {
      expect(
        isoDbDateTime(DateTime(2026, 1, 15, 12, 34, 56, 789)),
        '2026-01-15T12:34:56.789',
      );
    });

    test('isoDbRange devolve extremos ao início do dia', () {
      final bounds = isoDbRange(
        DateTime(2026, 1, 15, 8),
        DateTime(2026, 2, 15, 23, 59),
      );
      expect(bounds.start, '2026-01-15T00:00:00.000');
      expect(bounds.endExclusive, '2026-02-15T00:00:00.000');
    });
  });
}
