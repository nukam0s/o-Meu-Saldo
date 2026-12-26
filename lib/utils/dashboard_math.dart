/// Pure dashboard/forecast calculations in integer cents.
///
/// All functions take and return integer cents so binary floating point
/// artifacts never leak into the dashboard. Use `centsFromDb` when reading
/// database values and `dbValueFromCents` when rendering mock doubles.
library;

import 'money.dart';

/// Planned expense (cents) for one category.
///
/// - When a limit is set (`limiteCents > 0`), the planned amount is the
///   larger of the full limit and the real spending plus pending fixed
///   expenses in that category. Pending fixed expenses are therefore never
///   counted twice on top of the limit.
/// - Without a limit, planned = real spending + pending fixed expenses.
int plannedCategoryCents({
  required int gastoCents,
  required int limiteCents,
  required int pendingExpenseCents,
}) {
  final total = gastoCents + pendingExpenseCents;
  if (limiteCents > 0 && limiteCents > total) return limiteCents;
  return total;
}

/// Sum of planned expenses across every relevant category.
int calcularDespesasPrevistasCents({
  required Map<String, int> gastoPorCategoriaCents,
  required Map<String, int> limitePorCategoriaCents,
  required Map<String, int> pendingExpensePorCategoriaCents,
}) {
  final categorias = <String>{
    ...gastoPorCategoriaCents.keys,
    ...limitePorCategoriaCents.keys
        .where((cat) => (limitePorCategoriaCents[cat] ?? 0) > 0),
    ...pendingExpensePorCategoriaCents.keys,
  };

  var total = 0;
  for (final categoria in categorias) {
    total += plannedCategoryCents(
      gastoCents: gastoPorCategoriaCents[categoria] ?? 0,
      limiteCents: limitePorCategoriaCents[categoria] ?? 0,
      pendingExpenseCents: pendingExpensePorCategoriaCents[categoria] ?? 0,
    );
  }
  return total;
}

/// Projected final balance in cents for the current cycle.
///
/// `receitasCents` are the real receipts in the cycle, `poupancaMesCents` is
/// the net savings of the cycle (positive when money was saved, negative when
/// withdrawn) and `outrasPendentesImpactoCents` is the net impact of pending
/// fixed tasks that are NOT category expenses (Receita `+`, Poupança `-`,
/// Retirar Poupança `+`). Pending fixed expenses per category are already
/// folded into the planned expenses and must not be added again.
int calcularSaldoPrevistoCents({
  required int receitasCents,
  required int poupancaMesCents,
  required Map<String, int> gastoPorCategoriaCents,
  required Map<String, int> limitePorCategoriaCents,
  required Map<String, int> pendingExpensePorCategoriaCents,
  required int outrasPendentesImpactoCents,
}) {
  final despesasPrevistasCents = calcularDespesasPrevistasCents(
    gastoPorCategoriaCents: gastoPorCategoriaCents,
    limitePorCategoriaCents: limitePorCategoriaCents,
    pendingExpensePorCategoriaCents: pendingExpensePorCategoriaCents,
  );
  return receitasCents -
      despesasPrevistasCents -
      poupancaMesCents +
      outrasPendentesImpactoCents;
}

/// Total piggy bank in cents: initial savings + Poupança − Retirar Poupança.
///
/// [poupancaGlobalLiquidaCents] is the all-time net savings movement
/// (`totalPoupanca - totalRetirarPoupanca`).
int mealheiroTotalCents({
  required int poupancaInicialCents,
  required int poupancaGlobalLiquidaCents,
}) {
  return poupancaInicialCents + poupancaGlobalLiquidaCents;
}

/// Signed balance impact in cents for a transaction type.
/// Positive increases the available balance; negative reduces it.
int signedBalanceImpactCents(String tipo, int valorCents) {
  switch (tipo) {
    case 'Receita':
      return valorCents;
    case 'Despesa':
      return -valorCents;
    case 'Poupança':
      return -valorCents;
    case 'Retirar Poupança':
      return valorCents;
    default:
      return 0;
  }
}

/// Exact sum (cents) of database money values. `0.1 + 0.2` yields 30.
int sumMoneyValuesCents(Iterable<dynamic> valores) {
  var total = 0;
  for (final valor in valores) {
    total += centsFromDb(valor);
  }
  return total;
}
