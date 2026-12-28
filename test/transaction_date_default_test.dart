import 'package:app_fina/utils/cycle_math.dart' as cycle;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('defaultTransactionDateForCycle — ciclo corrente', () {
    test('dia 1: devolve hoje quando o ciclo visualizado é o corrente', () {
      final now = DateTime(2026, 3, 15, 10, 30);
      final viewed = DateTime(2026, 3, 1);
      expect(
        cycle.defaultTransactionDateForCycle(viewed, 1, now),
        DateTime(2026, 3, 15),
      );
    });

    test('dia de corte 10: devolve hoje depois do corte', () {
      final now = DateTime(2026, 3, 15, 10);
      final viewed = DateTime(2026, 3, 10);
      expect(
        cycle.defaultTransactionDateForCycle(viewed, 10, now),
        DateTime(2026, 3, 15),
      );
    });

    test('dia de corte 10: devolve hoje antes do corte (ciclo do mês anterior)',
        () {
      final now = DateTime(2026, 3, 5, 8);
      final viewed = DateTime(2026, 2, 10);
      expect(
        cycle.defaultTransactionDateForCycle(viewed, 10, now),
        DateTime(2026, 3, 5),
      );
    });

    test('ignora a hora de now (devolve data-only)', () {
      final now = DateTime(2026, 3, 15, 23, 59, 59, 999);
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2026, 3, 1), 1, now);
      expect(result, DateTime(2026, 3, 15));
      expect(result.hour, 0);
      expect(result.minute, 0);
      expect(result.isUtc, isFalse);
    });
  });

  group('defaultTransactionDateForCycle — ciclo passado', () {
    test('dia 1: mesmo dia do mês do ciclo visualizado', () {
      final now = DateTime(2026, 3, 15, 10);
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2026, 1, 1), 1, now);
      expect(result, DateTime(2026, 1, 15));
      expect(cycle.isDateInCycle(result, DateTime(2026, 1, 1), 1), isTrue);
    });

    test('dia de corte 10: mesmo dia do mês dentro do ciclo', () {
      final now = DateTime(2026, 3, 15, 10);
      // Ciclo visualizado: 10 fev - 9 mar.
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2026, 2, 10), 10, now);
      expect(result, DateTime(2026, 2, 15));
      expect(
        cycle.isDateInCycle(result, DateTime(2026, 2, 10), 10),
        isTrue,
      );
    });

    test('dia do mês antes do corte cai no início do ciclo', () {
      final now = DateTime(2026, 3, 5, 8);
      // Ciclo visualizado: 10 jan - 9 fev. Dia 5 < 10 → início do ciclo.
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2026, 1, 10), 10, now);
      expect(result, DateTime(2026, 1, 10));
      expect(
        cycle.isDateInCycle(result, DateTime(2026, 1, 10), 10),
        isTrue,
      );
    });

    test('nunca devolve hoje quando o ciclo visualizado é passado', () {
      final now = DateTime(2026, 3, 15, 10);
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2026, 1, 1), 1, now);
      expect(result, isNot(DateTime(2026, 3, 15)));
      expect(result.isBefore(DateTime(2026, 2, 1)), isTrue);
    });

    test('mês curto: dia 31 limitado a 28 em fevereiro', () {
      final now = DateTime(2026, 3, 31, 10);
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2026, 2, 1), 1, now);
      expect(result, DateTime(2026, 2, 28));
      expect(cycle.isDateInCycle(result, DateTime(2026, 2, 1), 1), isTrue);
    });

    test('ano bissexto: dia 31 limitado a 29 em fevereiro de 2028', () {
      final now = DateTime(2028, 4, 30, 10);
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2028, 2, 1), 1, now);
      expect(result, DateTime(2028, 2, 29));
      expect(cycle.isDateInCycle(result, DateTime(2028, 2, 1), 1), isTrue);
    });

    test('viragem de ano: dezembro do ano anterior', () {
      final now = DateTime(2026, 1, 20, 10);
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2025, 12, 1), 1, now);
      expect(result, DateTime(2025, 12, 20));
      expect(cycle.isDateInCycle(result, DateTime(2025, 12, 1), 1), isTrue);
    });
  });

  group('defaultTransactionDateForCycle — ciclo futuro', () {
    test('dia 1: mesmo dia do mês no ciclo futuro', () {
      final now = DateTime(2026, 3, 15, 10);
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2026, 5, 1), 1, now);
      expect(result, DateTime(2026, 5, 15));
      expect(cycle.isDateInCycle(result, DateTime(2026, 5, 1), 1), isTrue);
    });

    test('dia de corte 10: dia do mês antes do corte cai no início do ciclo',
        () {
      final now = DateTime(2026, 3, 5, 8);
      // Próximo ciclo: 10 mar - 9 abr. Dia 5 < 10 → 10 mar.
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2026, 3, 10), 10, now);
      expect(result, DateTime(2026, 3, 10));
      expect(
        cycle.isDateInCycle(result, DateTime(2026, 3, 10), 10),
        isTrue,
      );
    });

    test('fevereiro: dia 31 limitado a 28', () {
      final now = DateTime(2026, 1, 31, 10);
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2026, 2, 1), 1, now);
      expect(result, DateTime(2026, 2, 28));
      expect(cycle.isDateInCycle(result, DateTime(2026, 2, 1), 1), isTrue);
    });

    test('viragem de ano: janeiro do ano seguinte', () {
      final now = DateTime(2026, 12, 12, 10);
      final result =
          cycle.defaultTransactionDateForCycle(DateTime(2027, 1, 1), 1, now);
      expect(result, DateTime(2027, 1, 12));
      expect(cycle.isDateInCycle(result, DateTime(2027, 1, 1), 1), isTrue);
    });
  });

  group('defaultTransactionDateForCycle — fronteiras com corte 31', () {
    test('ciclo corrente com dia limitado em fevereiro', () {
      final now = DateTime(2026, 3, 15, 10);
      // Corte 31 em março: candidate 31 mar; 15 mar < 31 mar → ciclo 28 fev.
      final result = cycle.defaultTransactionDateForCycle(
        DateTime(2026, 2, 28),
        31,
        now,
      );
      expect(result, DateTime(2026, 3, 15));
    });

    test('ciclo passado iniciado a 31 de janeiro (fim a 28 de fevereiro)', () {
      final now = DateTime(2026, 3, 15, 10);
      final viewed = DateTime(2026, 1, 31);
      final result = cycle.defaultTransactionDateForCycle(viewed, 31, now);
      expect(result, DateTime(2026, 1, 31));
      expect(cycle.isDateInCycle(result, viewed, 31), isTrue);
    });

    test('ciclo futuro iniciado a 31 de março', () {
      final now = DateTime(2026, 3, 15, 10);
      final viewed = DateTime(2026, 3, 31);
      final result = cycle.defaultTransactionDateForCycle(viewed, 31, now);
      expect(result, DateTime(2026, 3, 31));
      expect(cycle.isDateInCycle(result, viewed, 31), isTrue);
    });

    test('hoje a 31 de março com corte 31 → ciclo corrente devolve hoje', () {
      final now = DateTime(2026, 3, 31, 10);
      final result = cycle.defaultTransactionDateForCycle(
        DateTime(2026, 3, 31),
        31,
        now,
      );
      expect(result, DateTime(2026, 3, 31));
    });
  });

  group('isDateInCycle — fronteiras half-open', () {
    test('corte 31: jan 31 incluído, fev 28 excluído (início do seguinte)',
        () {
      final start = DateTime(2026, 1, 31);
      expect(cycle.isDateInCycle(DateTime(2026, 1, 30), start, 31), isFalse);
      expect(cycle.isDateInCycle(DateTime(2026, 1, 31), start, 31), isTrue);
      expect(cycle.isDateInCycle(DateTime(2026, 2, 27), start, 31), isTrue);
      expect(cycle.isDateInCycle(DateTime(2026, 2, 28), start, 31), isFalse);
    });

    test('corte 1: limites do mês', () {
      final start = DateTime(2026, 2, 1);
      expect(cycle.isDateInCycle(DateTime(2026, 1, 31), start, 1), isFalse);
      expect(cycle.isDateInCycle(DateTime(2026, 2, 1), start, 1), isTrue);
      expect(cycle.isDateInCycle(DateTime(2026, 2, 28), start, 1), isTrue);
      expect(cycle.isDateInCycle(DateTime(2026, 3, 1), start, 1), isFalse);
    });
  });

  group('defaultTransactionDateForCycle — invariante em vários cortes', () {
    test('resultado pertence sempre ao ciclo visualizado', () {
      final nows = <DateTime>[
        DateTime(2026, 1, 1, 9),
        DateTime(2026, 2, 28, 9),
        DateTime(2026, 3, 15, 9),
        DateTime(2026, 5, 31, 9),
        DateTime(2026, 12, 31, 9),
        DateTime(2028, 2, 29, 9),
      ];
      final cutoffs = <int>[1, 5, 10, 15, 28, 31];
      for (final now in nows) {
        for (final diaCorte in cutoffs) {
          final currentStart = cycle.cycleStart(now, diaCorte);
          for (var offset = -6; offset <= 6; offset++) {
            final viewedStart = cycle.clampedDate(
              currentStart.year,
              currentStart.month + offset,
              diaCorte,
            );
            final result = cycle.defaultTransactionDateForCycle(
              viewedStart,
              diaCorte,
              now,
            );
            expect(
              cycle.isDateInCycle(result, viewedStart, diaCorte),
              isTrue,
              reason: 'now=$now cutoff=$diaCorte viewed=$viewedStart '
                  'result=$result',
            );
          }
        }
      }
    });
  });
}
