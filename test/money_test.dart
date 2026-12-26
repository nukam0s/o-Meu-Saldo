import 'package:app_fina/utils/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('centsFromDb / dbValueFromCents / roundToCents', () {
    test('centsFromDb aceita num/int/double/String/null', () {
      expect(centsFromDb(null), 0);
      expect(centsFromDb(10), 1000);
      expect(centsFromDb(10.5), 1050);
      expect(centsFromDb(0.1), 10);
      expect(centsFromDb(0.29), 29);
      expect(centsFromDb(0.30000000000000004), 30);
      expect(centsFromDb('12.34'), 1234);
      expect(centsFromDb(double.nan), 0);
    });

    test('dbValueFromCents converte cêntimos em double', () {
      expect(dbValueFromCents(1050), 10.5);
      expect(dbValueFromCents(1), 0.01);
      expect(dbValueFromCents(-5), -0.05);
    });

    test('roundToCents arredonda para 2 casas', () {
      expect(roundToCents(0.1 + 0.2), 0.3);
      expect(roundToCents(1.234), 1.23);
      expect(roundToCents(1.236), 1.24);
      expect(roundToCents(-1.236), -1.24);
      expect(roundToCents(double.infinity), 0.0);
    });

    test('normalizeMoneyValue normaliza artefactos binários', () {
      expect(normalizeMoneyValue(0.1 + 0.2), 0.3);
      expect(normalizeMoneyValue('0.29000000000000004'), 0.29);
    });
  });

  group('formatCents', () {
    test('formata em estilo pt-PT', () {
      expect(formatCents(1050), '10,50 €');
      expect(formatCents(123456), '1 234,56 €');
      expect(formatCents(123456789), '1 234 567,89 €');
      expect(formatCents(-5), '-0,05 €');
    });

    test('sem símbolo', () {
      expect(formatCents(123456, includeSymbol: false), '1 234,56');
    });
  });

  group('parseMoneyToCents — casos aceites', () {
    test('formatos simples', () {
      expect(parseMoneyToCents('10,5'), 1050);
      expect(parseMoneyToCents('10.50'), 1050);
      expect(parseMoneyToCents('10,50'), 1050);
      expect(parseMoneyToCents('1234'), 123400);
      expect(parseMoneyToCents(' 42 '), 4200);
      expect(parseMoneyToCents('0,01'), 1);
      expect(parseMoneyToCents('0,5'), 50);
      expect(parseMoneyToCents('00012,50'), 1250);
      expect(parseMoneyToCents('+10,50'), 1050);
      expect(parseMoneyToCents('999999999,99'), kMaxMoneyCents);
    });

    test('agrupamento de milhares bem formado com ambos os separadores', () {
      expect(parseMoneyToCents('1.234,56'), 123456);
      expect(parseMoneyToCents('1,234.56'), 123456);
      expect(parseMoneyToCents('1.234.567,89'), 123456789);
      expect(parseMoneyToCents('1,234,567.89'), 123456789);
      expect(parseMoneyToCents('1.234,5'), 123450);
    });

    test('separadores repetidos só como agrupamento de milhares', () {
      expect(parseMoneyToCents('1.234.567'), 123456700);
      expect(parseMoneyToCents('1,234,567'), 123456700);
    });

    test('negativos apenas com allowNegative', () {
      expect(parseMoneyToCents('-10,50', allowNegative: true), -1050);
      expect(
        parseMoneyToCents('-0', allowNegative: true, allowZero: true),
        0,
      );
    });

    test('zero apenas com allowZero', () {
      expect(parseMoneyToCents('0', allowZero: true), 0);
      expect(parseMoneyToCents('0,00', allowZero: true), 0);
    });
  });

  group('parseMoneyToCents — casos rejeitados', () {
    void expectError(
      String input, {
      bool allowNegative = false,
      bool allowZero = false,
    }) {
      expect(
        () => parseMoneyToCents(
          input,
          allowNegative: allowNegative,
          allowZero: allowZero,
        ),
        throwsA(isA<MoneyFormatException>()),
      );
    }

    test('vazio, letras, espaços internos e caracteres inválidos', () {
      expectError('');
      expectError('   ');
      expectError('abc');
      expectError('10a');
      expectError('a10');
      expectError('10 50');
      expectError('10€');
      expectError('10_50');
      expectError('10/50');
    });

    test('sinais múltiplos ou no lugar errado', () {
      expectError('-');
      expectError('+');
      expectError('--10');
      expectError('++10');
      expectError('+-10');
      expectError('10-5');
      expectError('10+5');
      expectError('1-0,50');
    });

    test('casas decimais a mais e separador único ambíguo', () {
      expectError('10.500');
      expectError('1,500');
      expectError('0.123');
      expectError('1.2345');
      expectError('10,1234');
      expectError('1,234.567');
      expectError('1.234,567');
      expectError('.50');
      expectError('10.');
      expectError(',50');
      expectError('10,');
    });

    test('agrupamento de milhares mal formado', () {
      expectError('1.23.456');
      expectError('1,23,456');
      expectError('12.34.567');
      expectError('1234,567.89');
      expectError('10.50,50');
      expectError('1,23,456.78');
    });

    test('negativos sem permissão e zero sem permissão', () {
      expectError('-10,50');
      expectError('0');
      expectError('0,00');
      expectError('-0,00', allowNegative: true);
    });

    test('limite superior', () {
      expectError('1000000000');
      expectError('9999999999');
      expectError('1.000.000.000,00');
      expectError('1000000000,00');
    });

    test('mensagem em português', () {
      try {
        parseMoneyToCents('1.500');
        fail('deveria ter lançado MoneyFormatException');
      } on MoneyFormatException catch (e) {
        expect(e.message, isNotEmpty);
        expect(e.message.toLowerCase(), contains('ambígu'));
      }
      try {
        parseMoneyToCents('-1');
        fail('deveria ter lançado MoneyFormatException');
      } on MoneyFormatException catch (e) {
        expect(e.message.toLowerCase(), contains('negativo'));
      }
      try {
        parseMoneyToCents('0');
        fail('deveria ter lançado MoneyFormatException');
      } on MoneyFormatException catch (e) {
        expect(e.message.toLowerCase(), contains('zero'));
      }
    });
  });
}
