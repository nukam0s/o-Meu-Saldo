import 'package:app_fina/utils/category_matcher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalize/tokenize', () {
    test('remove acentos, maiúsculas, pontuação e espaços múltiplos', () {
      expect(normalize('  Café  '), 'cafe');
      expect(normalize('Café  RSEM'), 'cafe rsem');
      expect(normalize('Pão-de-ló'), 'pao de lo');
      expect(normalize('  Ação, coração!  '), 'acao coracao');
      expect(normalize('Não---é   possível???'), 'nao e possivel');
      expect(normalize('ÁÀÂÃÄ ÉÈÊË ÍÌÎÏ ÓÒÔÕÖ ÚÙÛÜ Ç Ñ ÝŸ'),
          'aaaaa eeee iiii ooooo uuuu c n yy');
      expect(normalize('   '), '');
      expect(normalize('---'), '');
    });

    test('tokenize devolve tokens normalizados não vazios', () {
      expect(tokenize('Pão-de-ló'), ['pao', 'de', 'lo']);
      expect(tokenize('  Café  '), ['cafe']);
      expect(tokenize(''), isEmpty);
      expect(tokenize('   !!!  '), isEmpty);
    });
  });

  group('matching ancorado ao início por tokens inteiros', () {
    test('não faz correspondência por substring', () {
      expect(matchesRule('rsem ordenado', 'sem'), isFalse);
      expect(matchesRule('café rsem', 'sem'), isFalse);
      expect(matchesRule('café rsem', 'rsem'), isFalse);
      expect(matchesRule('rsem ordenado', 'sem'), isFalse);
      expect(matchesRule('grsem', 'rsem'), isFalse);
      expect(matchesRule('consola', 'sol'), isFalse);
      expect(matchesRule('marido', 'mar'), isFalse);
      expect(matchesRule('bebi cafe', 'cafe'), isFalse);
      expect(matchesRule('cafezinho', 'cafe'), isFalse);
    });

    test('não interpreta curingas SQL LIKE (% e _)', () {
      expect(matchesRule('bebi cafe', '%'), isFalse);
      expect(matchesRule('bebi cafe', '_'), isFalse);
      expect(matchesRule('bebi cafe', '%cafe%'), isFalse);
    });

    test('faz correspondência quando o token inicial coincide', () {
      expect(matchesRule('rsem ordenado', 'rsem'), isTrue);
      expect(matchesRule('café rsem', 'cafe'), isTrue);
      expect(matchesRule('Café', 'cafe'), isTrue);
      expect(matchesRule('cafe com leite', 'cafe'), isTrue);
      expect(matchesRule('CAFÉ COM LEITE', 'Café'), isTrue);
      expect(matchesRule('cafe, com leite', 'cafe'), isTrue);
      expect(matchesRule('café-rsem', 'cafe'), isTrue);
      expect(matchesRule('rsem', 'rsem'), isTrue);
    });

    test('não corresponde a descrições vazias ou palavra-chave vazia', () {
      expect(matchesRule('', 'cafe'), isFalse);
      expect(matchesRule('   ', 'cafe'), isFalse);
      expect(matchesRule('cafe com leite', ''), isFalse);
      expect(matchesRule('cafe com leite', '   '), isFalse);
    });
  });

  group('palavras-chave com várias palavras (prefixo de tokens)', () {
    test('continente online', () {
      expect(matchesRule('continente online compra', 'continente online'),
          isTrue);
      expect(matchesRule('Continente  Online', 'continente online'), isTrue);
      expect(matchesRule('continente compra', 'continente online'), isFalse);
      expect(matchesRule('online continente', 'continente online'), isFalse);
    });

    test('cafe da manha', () {
      expect(matchesRule('cafe da manha no hotel', 'cafe da manha'), isTrue);
      expect(matchesRule('Café da Manhã no Hotel', 'cafe da manha'), isTrue);
      expect(matchesRule('cafe com manha', 'cafe da manha'), isFalse);
      expect(matchesRule('cafe da', 'cafe da manha'), isFalse);
    });
  });

  group('suggestCategory: prioridade, determinismo e ambiguidade', () {
    test('regra mais específica (mais tokens) ganha', () {
      const rules = [
        CategoryRule('continente', 'Outros'),
        CategoryRule('continente online', 'Casa'),
      ];
      expect(suggestCategory('continente online compra', rules), 'Casa');
      expect(
        suggestCategory('continente online compra', rules.reversed),
        'Casa',
      );
      expect(suggestCategory('continente loja', rules), 'Outros');
    });

    test('mais tokens vence mesmo quando a palavra-chave é mais curta', () {
      const rules = [
        CategoryRule('cafe', 'Restauração'),
        CategoryRule('cafe da manha', 'Lazer'),
      ];
      expect(suggestCategory('cafe da manha no hotel', rules), 'Lazer');
      expect(suggestCategory('cafe com leite', rules), 'Restauração');
    });

    test('mesmo número de tokens desempata por palavra-chave normalizada '
        'mais longa', () {
      const rules = [
        CategoryRule('sol', 'A'),
        CategoryRule('sol e mar', 'B'),
      ];
      // 'sol e mar' tem 3 tokens e é mais específica.
      expect(suggestCategory('sol e mar na praia', rules), 'B');
      // Só 'sol' se aplica.
      expect(suggestCategory('sol na praia', rules), 'A');
    });

    test('regras ambíguas de mesma especificidade e categorias diferentes '
        'devolvem null', () {
      const rules = [
        CategoryRule('cafe', 'Restauração'),
        CategoryRule('café', 'Lazer'),
      ];
      expect(suggestCategory('cafe com leite', rules), isNull);
      expect(suggestCategory('cafe com leite', rules.reversed), isNull);
    });

    test('regras duplicadas para a mesma categoria não são ambíguas', () {
      const rules = [
        CategoryRule('café', 'Restauração'),
        CategoryRule('cafe', 'Restauração'),
        CategoryRule('CAFE', 'Restauração'),
      ];
      expect(suggestCategory('cafe com leite', rules), 'Restauração');
    });

    test('ignora regras vazias/inválidas', () {
      const rules = [
        CategoryRule('', 'Vazio'),
        CategoryRule('   ', 'Espaços'),
        CategoryRule('cafe', '   '),
        CategoryRule('cafe', 'Restauração'),
      ];
      expect(suggestCategory('cafe com leite', rules), 'Restauração');
      expect(suggestCategory('', rules), isNull);
      expect(suggestCategory('   ', rules), isNull);
    });

    test('sem regras correspondentes devolve null', () {
      const rules = [
        CategoryRule('cafe', 'Restauração'),
        CategoryRule('rsem', 'Ordenado'),
      ];
      expect(suggestCategory('bebi cafe', rules), isNull);
      expect(suggestCategory('consola', rules), isNull);
      expect(suggestCategory('rsem ordenado', rules), 'Ordenado');
      expect(suggestCategory('café rsem', rules), 'Restauração');
    });
  });

  group('extractLearningKeyword', () {
    test('aprende o primeiro token normalizado', () {
      expect(extractLearningKeyword('Café rsem'), 'cafe');
      expect(extractLearningKeyword('rsem ordenado'), 'rsem');
      expect(extractLearningKeyword('  Pão-de-ló  caseiro'), 'pao');
      expect(extractLearningKeyword('Continente online compra'), 'continente');
    });

    test('rejeita descrições vazias, curtas, numéricas e stopwords', () {
      expect(extractLearningKeyword(''), isNull);
      expect(extractLearningKeyword('   '), isNull);
      expect(extractLearningKeyword('12'), isNull);
      expect(extractLearningKeyword('12345'), isNull);
      expect(extractLearningKeyword('de cafe'), isNull);
      expect(extractLearningKeyword('sem cafe'), isNull);
      expect(extractLearningKeyword('com cafe'), isNull);
      expect(extractLearningKeyword('não cafe'), isNull);
      expect(extractLearningKeyword('café'), 'cafe');
      expect(extractLearningKeyword('ir ao mercado'), isNull);
      expect(extractLearningKeyword('pão'), 'pao');
      expect(extractLearningKeyword(' luz'), 'luz');
    });
  });
}
