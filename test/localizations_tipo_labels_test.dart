import 'package:app_fina/localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Rótulos de apresentação dos tipos (UI)', () {
    test('PT: tipos de poupança aparecem como transferências', () {
      final l10n = L10n('pt');
      expect(l10n.tipoDisplayLabel('Poupança'), 'Transferir para Poupança');
      expect(l10n.tipoDisplayLabel('Retirar Poupança'), 'Retirar da Poupança');
      expect(l10n.tipoDisplayLabel('Despesa'), 'Despesa');
      expect(l10n.tipoDisplayLabel('Receita'), 'Receita');
      expect(l10n.tipoDisplayLabel('Outro'), 'Outro');
    });

    test('EN: tipos de poupança aparecem como transferências', () {
      final l10n = L10n('en');
      expect(l10n.tipoDisplayLabel('Poupança'), 'Transfer to Savings');
      expect(l10n.tipoDisplayLabel('Retirar Poupança'), 'Withdraw from Savings');
      expect(l10n.tipoDisplayLabel('Despesa'), 'Expense');
      expect(l10n.tipoDisplayLabel('Receita'), 'Income');
      expect(l10n.tipoDisplayLabel('Outro'), 'Outro');
    });

    test('valores internos/BD/CSV permanecem inalterados', () {
      final pt = L10n('pt');
      expect(pt.tiposTransacao, [
        'Despesa',
        'Receita',
        'Poupança',
        'Retirar Poupança',
      ]);
      // traduzirTipo mantém o contrato anterior (filtros/lógica existente).
      expect(pt.traduzirTipo('Poupança'), 'Poupança');
      expect(pt.traduzirTipo('Retirar Poupança'), 'Retirar Poupança');

      final en = L10n('en');
      expect(en.traduzirTipo('Poupança'), 'Savings');
      expect(en.traduzirTipo('Retirar Poupança'), 'Withdraw Savings');
      expect(en.traduzirTipo('Despesa'), 'Expense');
      expect(en.traduzirTipo('Receita'), 'Income');

      // Mapeamento dropdown <-> BD continua a usar os valores canónicos.
      expect(en.tipoDeDropdown(en.tipoParaDropdown('Poupança')), 'Poupança');
      expect(
        en.tipoDeDropdown(en.tipoParaDropdown('Retirar Poupança')),
        'Retirar Poupança',
      );
      expect(en.traduzirParaBD('Savings'), 'Poupança');
      expect(en.traduzirParaBD('Withdraw Savings'), 'Retirar Poupança');
    });

    test('tiposDisplay alinha por índice com tiposTransacao', () {
      final pt = L10n('pt');
      expect(pt.tiposDisplay, [
        'Despesa',
        'Receita',
        'Transferir para Poupança',
        'Retirar da Poupança',
      ]);
      expect(pt.tiposDisplay.length, pt.tiposTransacao.length);

      final en = L10n('en');
      expect(en.tiposDisplay, [
        'Expense',
        'Income',
        'Transfer to Savings',
        'Withdraw from Savings',
      ]);
    });
  });

  group('Ajuda contextual dos tipos de poupança', () {
    test('PT', () {
      final l10n = L10n('pt');
      expect(
        l10n.ajudaParaTipo('Poupança'),
        'Sai do saldo disponível e entra no Mealheiro.',
      );
      expect(
        l10n.ajudaParaTipo('Retirar Poupança'),
        'Sai do Mealheiro e volta ao saldo disponível.',
      );
      expect(l10n.ajudaParaTipo('Despesa'), isNull);
      expect(l10n.ajudaParaTipo('Receita'), isNull);
      expect(l10n.ajudaParaTipo('Outro'), isNull);
    });

    test('EN', () {
      final l10n = L10n('en');
      expect(
        l10n.ajudaParaTipo('Poupança'),
        'Leaves your available balance and goes into the Mealheiro (savings).',
      );
      expect(
        l10n.ajudaParaTipo('Retirar Poupança'),
        'Leaves the Mealheiro (savings) and goes back to your available balance.',
      );
      expect(l10n.ajudaParaTipo('Despesa'), isNull);
      expect(l10n.ajudaParaTipo('Receita'), isNull);
    });
  });
}
