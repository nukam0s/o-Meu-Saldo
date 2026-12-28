import 'package:app_fina/database_helper.dart';
import 'package:app_fina/utils/cycle_math.dart' as cycle;
import 'package:app_fina/utils/money.dart' as money;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late List<DatabaseHelper> helpers;

  setUp(() {
    helpers = <DatabaseHelper>[];
  });

  tearDown(() async {
    for (final helper in helpers) {
      await helper.fecharConexaoParaTestes();
    }
    helpers.clear();
  });

  Future<DatabaseHelper> openMemory() async {
    final helper = DatabaseHelper.forTesting((version, onCreate, onUpgrade) {
      return databaseFactoryFfi.openDatabase(
        ':memory:',
        options: OpenDatabaseOptions(
          version: version,
          onCreate: (db, v) => onCreate(db, v),
          onUpgrade: (db, oldV, newV) => onUpgrade(db, oldV, newV),
          singleInstance: false,
        ),
      );
    });
    helpers.add(helper);
    await helper.database;
    return helper;
  }

  String isoNoon(DateTime day) =>
      DateTime(day.year, day.month, day.day, 12).toIso8601String();

  group('transação adicionada num ciclo passado (regressão)', () {
    test('cai no ciclo visualizado e recalcula o Saldo anterior', () async {
      final helper = await openMemory();
      const diaCorte = 1;
      final now = DateTime(2026, 3, 15, 10);

      // Salário de janeiro (ciclo passado).
      await helper.insertTransaction({
        'valor': 1000.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'Salário janeiro',
        'data_efetiva': isoNoon(DateTime(2026, 1, 10)),
      });
      await helper.processarSaldosAnteriores(diaCorte, agora: now);

      // Utilizador navega para o ciclo de janeiro (‹) e adiciona despesa.
      final viewedStart = DateTime(2026, 1, 1);
      final dataSelecionada = cycle.defaultTransactionDateForCycle(
        viewedStart,
        diaCorte,
        now,
      );
      expect(dataSelecionada, DateTime(2026, 1, 15));

      // Mesmo caminho de gravação do formulário: data_efetiva ao meio-dia da
      // data escolhida, não "hoje".
      await helper.insertTransaction({
        'valor': 250.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Despesa esquecida',
        'data_efetiva': cycle.isoDbDateTime(
          DateTime(
            dataSelecionada.year,
            dataSelecionada.month,
            dataSelecionada.day,
            12,
          ),
        ),
      });
      await helper.processarSaldosAnteriores(diaCorte, agora: now);

      // A despesa ficou no ciclo de janeiro (não no ciclo corrente).
      final janeiro = await helper.readTransactionsRange(
        DateTime(2026, 1, 1),
        DateTime(2026, 2, 1),
      );
      expect(
        janeiro.where((r) => r['descricao'] == 'Despesa esquecida'),
        hasLength(1),
      );

      // Saldo anterior recalculado com a despesa de janeiro.
      final db = await helper.database;
      final carries = await db.query(
        'transactions',
        where: "auto_key LIKE 'saldo:%'",
        orderBy: 'auto_key ASC',
      );
      expect(carries, hasLength(2));
      expect(carries[0]['auto_key'], 'saldo:2026-02-01');
      expect(carries[0]['valor'], 750.0);
      expect(carries[1]['auto_key'], 'saldo:2026-03-01');
      expect(carries[1]['valor'], 750.0);

      final resumoFevereiro = await helper.getResumoRange(
        DateTime(2026, 2, 1),
        DateTime(2026, 3, 1),
      );
      expect(money.centsFromDb(resumoFevereiro['saldo']), 75000);

      // O ciclo corrente (março) só contém o saldo anterior, sem a despesa.
      final marco = await helper.readTransactionsRange(
        DateTime(2026, 3, 1),
        DateTime(2026, 4, 1),
      );
      expect(marco, hasLength(1));
      expect(marco.single['auto_key'], 'saldo:2026-03-01');
    });

    test('despesa fixa num ciclo passado não suprime o ciclo corrente',
        () async {
      final helper = await openMemory();
      const diaCorte = 1;
      final now = DateTime(2026, 3, 20, 9);

      final viewedStart = DateTime(2026, 1, 1);
      final dataSelecionada = cycle.defaultTransactionDateForCycle(
        viewedStart,
        diaCorte,
        now,
      );
      expect(dataSelecionada, DateTime(2026, 1, 20));

      final cicloSelecionadoStart =
          cycle.cycleStart(dataSelecionada, diaCorte);
      final cicloAtualStart = cycle.cycleStart(now, diaCorte);
      final noCicloAtual = cycle.dateKey(cicloSelecionadoStart) ==
          cycle.dateKey(cicloAtualStart);
      expect(noCicloAtual, isFalse);

      await helper.salvarMovimentoComRecorrencia(
        transacao: {
          'valor': 30.0,
          'tipo': 'Despesa',
          'categoria': 'Saúde',
          'descricao': 'Seguro janeiro',
          'data_efetiva': isoNoon(dataSelecionada),
        },
        tarefaRecorrente: {
          'valor': 30.0,
          'tipo': 'Despesa',
          'categoria': 'Saúde',
          'descricao': 'Seguro',
          'dia_do_mes': 15,
          'data_especifica': null,
          'ultimo_mes_processado': '',
        },
        marcarOcorrenciaAtual: true,
        diaCorte: diaCorte,
        agora: now,
        cicloReferencia: noCicloAtual ? null : dataSelecionada,
      );

      final db = await helper.database;
      final occInicial = await db.query('recurring_occurrences');
      expect(occInicial, hasLength(1));
      expect(occInicial.single['ocorrencia'], '2026-01-15');
      final tasks = await db.query('recurring_tasks');
      expect(tasks.single['ultimo_mes_processado'], '2026-01-15');

      // A transação manual ficou no ciclo passado (janeiro).
      final janeiro = await helper.readTransactionsRange(
        DateTime(2026, 1, 1),
        DateTime(2026, 2, 1),
      );
      expect(janeiro, hasLength(1));
      expect(janeiro.single['descricao'], 'Seguro janeiro');

      // O motor continua a gerar a ocorrência do ciclo corrente (março).
      await helper.processarDespesasFixas(diaCorte, agora: now);
      final occDepois = await db.query(
        'recurring_occurrences',
        orderBy: 'ocorrencia ASC',
      );
      expect(
        occDepois.map((r) => r['ocorrencia']).toList(),
        ['2026-01-15', '2026-03-15'],
      );
      final marco = await helper.readTransactionsRange(
        DateTime(2026, 3, 1),
        DateTime(2026, 4, 1),
      );
      expect(marco, hasLength(1));
      expect((marco.single['auto_key'] as String).startsWith('fixa:'), isTrue);

      // Execuções subsequentes não duplicam.
      await helper.processarDespesasFixas(diaCorte, agora: now);
      expect(await db.query('recurring_occurrences'), hasLength(2));
    });

    test('despesa fixa num ciclo futuro marca a ocorrência desse ciclo',
        () async {
      final helper = await openMemory();
      const diaCorte = 1;
      final now = DateTime(2026, 3, 20, 9);

      final viewedStart = DateTime(2026, 5, 1);
      final dataSelecionada = cycle.defaultTransactionDateForCycle(
        viewedStart,
        diaCorte,
        now,
      );
      expect(dataSelecionada, DateTime(2026, 5, 20));

      await helper.salvarMovimentoComRecorrencia(
        transacao: {
          'valor': 40.0,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'Fixa maio',
          'data_efetiva': isoNoon(dataSelecionada),
        },
        tarefaRecorrente: {
          'valor': 40.0,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'Fixa',
          'dia_do_mes': 10,
          'data_especifica': null,
          'ultimo_mes_processado': '',
        },
        marcarOcorrenciaAtual: true,
        diaCorte: diaCorte,
        agora: now,
        cicloReferencia: dataSelecionada,
      );

      final db = await helper.database;
      final occ = await db.query('recurring_occurrences');
      expect(occ, hasLength(1));
      expect(occ.single['ocorrencia'], '2026-05-10');

      // Ciclo corrente (março) continua a ser processado normalmente.
      await helper.processarDespesasFixas(diaCorte, agora: now);
      final occDepois = await db.query(
        'recurring_occurrences',
        orderBy: 'ocorrencia ASC',
      );
      expect(
        occDepois.map((r) => r['ocorrencia']).toList(),
        ['2026-03-10', '2026-05-10'],
      );
    });
  });
}
