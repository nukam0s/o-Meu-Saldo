/// Pure monetary helpers using integer cents.
///
/// All database reads go through [centsFromDb] and all writes through
/// [dbValueFromCents] / [normalizeMoneyValue] so binary floating point
/// artifacts (e.g. 0.1 + 0.2) never accumulate in balances.
///
/// [parseMoneyToCents] is a strict parser for user/CSV input. It never falls
/// back to zero: invalid input always throws [MoneyFormatException].
library;

/// Limite máximo aceite pelo parser: 999 999 999,99 €.
const int kMaxMoneyCents = 99999999999;

/// Erro de parsing monetário com mensagem em português.
class MoneyFormatException extends FormatException {
  MoneyFormatException(String message, {String? source})
      : super(message, source);
}

/// Converte um valor vindo da base de dados (num/int/double/String/null)
/// para cêntimos inteiros.
int centsFromDb(dynamic value) {
  if (value == null) return 0;
  if (value is int) return value * 100;
  if (value is num) {
    if (!value.isFinite) return 0;
    return (value * 100).round();
  }
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    if (parsed == null || !parsed.isFinite) return 0;
    return (parsed * 100).round();
  }
  return 0;
}

/// Converte cêntimos inteiros para o valor REAL a gravar na base de dados.
double dbValueFromCents(int cents) => cents / 100.0;

/// Arredonda um double para 2 casas decimais (em cêntimos).
double roundToCents(double value) {
  if (!value.isFinite) return 0.0;
  return (value * 100).round() / 100.0;
}

/// Normaliza qualquer valor monetário (BD/utilizador) para double com no
/// máximo 2 casas decimais, sem nunca perder precisão de cêntimos.
double normalizeMoneyValue(dynamic value) =>
    dbValueFromCents(centsFromDb(value));

/// Formata cêntimos no estilo pt-PT: `1 234,56 €`, `-0,05 €`.
///
/// Usa espaço simples como separador de milhares e vírgula decimal.
String formatCents(
  int cents, {
  bool includeSymbol = true,
  String symbol = '€',
}) {
  final negative = cents < 0;
  final abs = cents.abs();
  final integerPart = abs ~/ 100;
  final fractionPart = (abs % 100).toString().padLeft(2, '0');
  final digits = integerPart.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) {
      buffer.write(' ');
    }
    buffer.write(digits[i]);
  }
  final formatted =
      '$buffer,$fractionPart${includeSymbol ? ' $symbol' : ''}';
  return negative ? '-$formatted' : formatted;
}

/// Faz parse estrito de dinheiro introduzido pelo utilizador/CSV e devolve
/// cêntimos inteiros.
///
/// Regras:
/// - remove espaços nas extremidades; rejeita vazio, letras e caracteres
///   não numéricos;
/// - aceita um único sinal inicial (`+`/`-`); `-` só com [allowNegative];
/// - aceita `10,5`, `10.50`, `10,50`, `1234`;
/// - aceita ambos os separadores quando o agrupamento de milhares está bem
///   formado (`1.234,56` ou `1,234.56` → 123456 cêntimos);
/// - rejeita mais de 2 casas decimais e separadores únicos ambíguos com 3
///   dígitos (`1.500` é rejeitado para evitar a ambiguidade 1,5 vs 1500);
/// - rejeita zero sem [allowZero] e negativos sem [allowNegative];
/// - rejeita valores acima de 999 999 999,99.
int parseMoneyToCents(
  String input, {
  bool allowNegative = false,
  bool allowZero = false,
}) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) {
    throw MoneyFormatException('Introduza um valor monetário.', source: input);
  }

  var body = trimmed;
  var negative = false;

  final firstChar = body[0];
  if (firstChar == '-' || firstChar == '+') {
    negative = firstChar == '-';
    body = body.substring(1);
    if (body.isEmpty) {
      throw MoneyFormatException('Valor inválido: "$input".', source: input);
    }
    if (body.startsWith('-') || body.startsWith('+')) {
      throw MoneyFormatException(
        'Sinal inválido no valor "$input".',
        source: input,
      );
    }
  }

  if (body.contains('-') || body.contains('+')) {
    throw MoneyFormatException(
      'Sinal inválido no valor "$input".',
      source: input,
    );
  }

  if (!RegExp(r'^[0-9.,]+$').hasMatch(body)) {
    throw MoneyFormatException(
      'Valor inválido "$input": utilize apenas números, vírgula ou ponto.',
      source: input,
    );
  }

  final dotCount = '.'.allMatches(body).length;
  final commaCount = ','.allMatches(body).length;

  String integerDigits;
  String fractionDigits;

  if (dotCount > 0 && commaCount > 0) {
    // O último separador é o decimal; o outro é agrupamento de milhares.
    final lastDot = body.lastIndexOf('.');
    final lastComma = body.lastIndexOf(',');
    final decimalSeparator = lastDot > lastComma ? '.' : ',';
    final groupSeparator = decimalSeparator == '.' ? ',' : '.';

    final decimalCount = decimalSeparator == '.' ? dotCount : commaCount;
    if (decimalCount != 1) {
      throw MoneyFormatException(
        'Separadores inválidos no valor "$input".',
        source: input,
      );
    }

    final parts = body.split(decimalSeparator);
    if (parts.length != 2) {
      throw MoneyFormatException(
        'Separadores inválidos no valor "$input".',
        source: input,
      );
    }
    final integerPartRaw = parts[0];
    final fractionRaw = parts[1];

    if (fractionRaw.isEmpty) {
      throw MoneyFormatException(
        'Casas decimais em falta no valor "$input".',
        source: input,
      );
    }
    if (fractionRaw.length > 2) {
      throw MoneyFormatException(
        'O valor "$input" tem mais de 2 casas decimais.',
        source: input,
      );
    }
    if (!_isValidGroupedInteger(integerPartRaw, groupSeparator)) {
      throw MoneyFormatException(
        'Agrupamento de milhares inválido no valor "$input".',
        source: input,
      );
    }
    if (!RegExp(r'^[0-9]+$').hasMatch(fractionRaw)) {
      throw MoneyFormatException(
        'Casas decimais inválidas no valor "$input".',
        source: input,
      );
    }

    integerDigits = integerPartRaw.replaceAll(groupSeparator, '');
    fractionDigits = fractionRaw;
  } else if (dotCount > 0 || commaCount > 0) {
    final separator = dotCount > 0 ? '.' : ',';
    final separatorCount = dotCount > 0 ? dotCount : commaCount;

    if (separatorCount > 1) {
      // Vários separadores iguais: só pode ser agrupamento de milhares.
      if (!_isValidGroupedInteger(body, separator)) {
        throw MoneyFormatException(
          'Agrupamento de milhares inválido no valor "$input".',
          source: input,
        );
      }
      integerDigits = body.replaceAll(separator, '');
      fractionDigits = '';
    } else {
      final index = body.indexOf(separator);
      final integerPart = body.substring(0, index);
      final fractionRaw = body.substring(index + 1);
      if (integerPart.isEmpty || fractionRaw.isEmpty) {
        throw MoneyFormatException(
          'Valor inválido "$input".',
          source: input,
        );
      }
      if (!RegExp(r'^[0-9]+$').hasMatch(integerPart) ||
          !RegExp(r'^[0-9]+$').hasMatch(fractionRaw)) {
        throw MoneyFormatException(
          'Valor inválido "$input".',
          source: input,
        );
      }
      if (fractionRaw.length > 2) {
        if (fractionRaw.length == 3) {
          throw MoneyFormatException(
            'Valor ambíguo "$input": use 2 casas decimais ou o separador '
            'de milhares completo.',
            source: input,
          );
        }
        throw MoneyFormatException(
          'O valor "$input" tem mais de 2 casas decimais.',
          source: input,
        );
      }
      integerDigits = integerPart;
      fractionDigits = fractionRaw;
    }
  } else {
    if (!RegExp(r'^[0-9]+$').hasMatch(body)) {
      throw MoneyFormatException('Valor inválido "$input".', source: input);
    }
    integerDigits = body;
    fractionDigits = '';
  }

  // Remove zeros à esquerda e valida o limite antes de converter para int.
  var integerClean = integerDigits.replaceFirst(RegExp(r'^0+'), '');
  if (integerClean.isEmpty) integerClean = '0';
  if (integerClean.length > 9) {
    throw MoneyFormatException(
      'Valor demasiado elevado (máximo 999 999 999,99).',
      source: input,
    );
  }

  final integerValue = int.parse(integerClean);
  final fractionValue = fractionDigits.isEmpty
      ? 0
      : int.parse(fractionDigits.padRight(2, '0'));
  var totalCents = integerValue * 100 + fractionValue;

  if (totalCents > kMaxMoneyCents) {
    throw MoneyFormatException(
      'Valor demasiado elevado (máximo 999 999 999,99).',
      source: input,
    );
  }

  if (negative) {
    if (!allowNegative) {
      throw MoneyFormatException(
        'Valores negativos não são permitidos.',
        source: input,
      );
    }
    totalCents = -totalCents;
  }

  if (totalCents == 0 && !allowZero) {
    throw MoneyFormatException(
      'O valor tem de ser diferente de zero.',
      source: input,
    );
  }

  return totalCents;
}

bool _isValidGroupedInteger(String input, String separator) {
  final groups = input.split(separator);
  if (groups.length < 2) return false;
  final first = groups.first;
  if (first.isEmpty || first.length > 3) return false;
  if (!RegExp(r'^[0-9]+$').hasMatch(first)) return false;
  for (var i = 1; i < groups.length; i++) {
    final group = groups[i];
    if (group.length != 3) return false;
    if (!RegExp(r'^[0-9]+$').hasMatch(group)) return false;
  }
  return true;
}
