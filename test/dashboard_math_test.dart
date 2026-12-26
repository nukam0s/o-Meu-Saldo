import 'package:app_fina/utils/dashboard_math.dart';
import 'package:app_fina/utils/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('plannedCategoryCents / calcularDespesasPrevistasCents', () {
    test('limite com despesa fixa pendente não conta duas vezes', () {
      // Exemplo da auditoria: receitas 2000, limite 800, fixa pendente 700.
      final planned = plannedCategoryCents(
        gastoCents: 0,
        limiteCents: 80000,
        pendingExpenseCents: 70000,
      );
      expect(planned, 80000);

      final previsto = calcularSaldoPrevistoCents(
        receitasCents: 200000,
        poupancaMesCents: 0,
        gastoPorCategoriaCents: const <String, int>{},
        limitePorCategoriaCents: const <String, int>{'Casa': 80000},
        pendingExpensePorCategoriaCents: const <String, int>{'Casa': 70000},
        outrasPendentesImpactoCents: 0,
      );
      expect(previsto, 120000); // 2000 - 800 = 1200 (não 500)
    });

    test('após materializar a fixa o previsto mantém-se igual (sem duplicar)', () {
      final previsto = calcularSaldoPrevistoCents(
        receitasCents: 200000,
        poupancaMesCents: 0,
        gastoPorCategoriaCents: const <String, int>{'Casa': 70000},
        limitePorCategoriaCents: const <String, int>{'Casa': 80000},
        pendingExpensePorCategoriaCents: const <String, int>{},
        outrasPendentesImpactoCents: 0,
      );
      expect(previsto, 120000);
    });

    test('gasto real acima do limite usa o total real + pendente', () {
      expect(
        plannedCategoryCents(
          gastoCents: 90000,
          limiteCents: 80000,
          pendingExpenseCents: 10000,
        ),
        100000,
      );
    });

    test('sem limite soma gasto real + fixa pendente', () {
      expect(
        plannedCategoryCents(
          gastoCents: 1000,
          limiteCents: 0,
          pendingExpenseCents: 2500,
        ),
        3500,
      );

      final previsto = calcularSaldoPrevistoCents(
        receitasCents: 100000,
        poupancaMesCents: 0,
        gastoPorCategoriaCents: const <String, int>{},
        limitePorCategoriaCents: const <String, int>{},
        pendingExpensePorCategoriaCents: const <String, int>{'X': 70000},
        outrasPendentesImpactoCents: 0,
      );
      expect(previsto, 30000);
    });

    test('categorias relevantes incluem limite > 0, gasto e pendentes', () {
      final total = calcularDespesasPrevistasCents(
        gastoPorCategoriaCents: const <String, int>{'Gasto': 1000},
        limitePorCategoriaCents: const <String, int>{
          'ComLimite': 5000,
          'SemLimite': 0,
        },
        pendingExpensePorCategoriaCents: const <String, int>{'Pendente': 2000},
      );
      // Gasto=1000, ComLimite=5000, Pendente=2000 (SemLimite com 0 é ignorado)
      expect(total, 8000);
    });
  });

  group('saldoPrevisto — sinais e cêntimos', () {
    test('poupança líquida mensal é subtraída e outras pendentes somam impacto', () {
      final previsto = calcularSaldoPrevistoCents(
        receitasCents: 200000,
        poupancaMesCents: 10000,
        gastoPorCategoriaCents: const <String, int>{'Casa': 20000},
        limitePorCategoriaCents: const <String, int>{},
        pendingExpensePorCategoriaCents: const <String, int>{},
        outrasPendentesImpactoCents: -5000,
      );
      expect(previsto, 200000 - 20000 - 10000 - 5000);
    });

    test('mealheiro = poupança inicial + Poupança − Retirar Poupança', () {
      expect(
        mealheiroTotalCents(
          poupancaInicialCents: 50000,
          poupancaGlobalLiquidaCents: 1250 - 300,
        ),
        50950,
      );
      expect(
        mealheiroTotalCents(
          poupancaInicialCents: 0,
          poupancaGlobalLiquidaCents: -50,
        ),
        -50,
      );
    });

    test('impacto assinado por tipo de movimento', () {
      expect(signedBalanceImpactCents('Receita', 100), 100);
      expect(signedBalanceImpactCents('Despesa', 100), -100);
      expect(signedBalanceImpactCents('Poupança', 100), -100);
      expect(signedBalanceImpactCents('Retirar Poupança', 100), 100);
      expect(signedBalanceImpactCents('Desconhecido', 100), 0);
    });
  });

  group('somas em cêntimos', () {
    test('0.1 + 0.2 = 30 cêntimos exatos', () {
      expect(sumMoneyValuesCents(<dynamic>[0.1, 0.2]), 30);
      expect(centsFromDb(0.1 + 0.2), 30);
      expect(formatCents(30), '0,30 €');
    });

    test('somas de muitos valores não acumulam erro binário', () {
      final valores = List<double>.filled(10, 0.1);
      expect(sumMoneyValuesCents(valores), 100);
    });
  });
}
