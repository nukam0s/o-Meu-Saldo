import 'package:app_fina/database_helper.dart';
import 'package:app_fina/utils/csv_backup.dart';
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

  Future<int> countRows(
    DatabaseHelper helper,
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final db = await helper.database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS total FROM $table'
      '${where == null ? '' : ' WHERE $where'}',
      whereArgs,
    );
    return (rows.first['total'] as num).toInt();
  }

  group('R-1 — salvarMovimentoComRecorrencia + processarDespesasFixas', () {
    test('mesmo dia gera apenas 1 transação e 1 ocorrência', () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 10, 9);

      final txId = await helper.salvarMovimentoComRecorrencia(
        transacao: {
          'valor': 25.0,
          'tipo': 'Despesa',
          'categoria': 'Habitação',
          'descricao': 'Renda março',
          'data_efetiva': now.toIso8601String(),
        },
        tarefaRecorrente: {
          'valor': 25.0,
          'tipo': 'Despesa',
          'categoria': 'Habitação',
          'descricao': 'Renda',
          'dia_do_mes': 10,
          'data_especifica': null,
          'ultimo_mes_processado': '',
        },
        marcarOcorrenciaAtual: true,
        diaCorte: 1,
        agora: now,
      );
      expect(txId, greaterThan(0));

      // Motor corre no mesmo dia: já existe ocorrência no ciclo → não duplica.
      await helper.processarDespesasFixas(1, agora: now);
      await helper.processarDespesasFixas(1, agora: now);

      expect(await countRows(helper, 'transactions'), 1);
      expect(await countRows(helper, 'recurring_occurrences'), 1);
      expect(await countRows(helper, 'recurring_tasks'), 1);
    });

    test('dia da tarefa já passado no ciclo também não duplica', () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 10, 9);

      await helper.salvarMovimentoComRecorrencia(
        transacao: {
          'valor': 30.0,
          'tipo': 'Despesa',
          'categoria': 'Saúde',
          'descricao': 'Seguro março',
          'data_efetiva': now.toIso8601String(),
        },
        tarefaRecorrente: {
          'valor': 30.0,
          'tipo': 'Despesa',
          'categoria': 'Saúde',
          'descricao': 'Seguro',
          'dia_do_mes': 5,
          'data_especifica': null,
          'ultimo_mes_processado': '',
        },
        marcarOcorrenciaAtual: true,
        diaCorte: 1,
        agora: now,
      );
      await helper.processarDespesasFixas(1, agora: now);

      expect(await countRows(helper, 'transactions'), 1);
      expect(await countRows(helper, 'recurring_occurrences'), 1);
    });
  });

  group('R-2 — "Saldo inicial" não corrompe linhas derivadas', () {
    test('carry intacto e saldo 850 no exemplo', () async {
      final helper = await openMemory();
      final now = DateTime(2026, 6, 20, 10);

      // Ciclo de maio: 1000 - 250 = 750 de saldo arrastado.
      await helper.insertTransaction({
        'valor': 1000.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'Salário maio',
        'data_efetiva': '2026-05-10T12:00:00.000',
      });
      await helper.insertTransaction({
        'valor': 250.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Renda maio',
        'data_efetiva': '2026-05-15T12:00:00.000',
      });
      // Ciclo de junho: movimento manual com descrição "Saldo inicial".
      await helper.insertTransaction({
        'valor': 100.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'Saldo inicial',
        'data_efetiva': '2026-06-02T12:00:00.000',
      });

      await helper.processarSaldosAnteriores(1, agora: now);
      // Aprender "Saldo inicial" nunca deve aprender a palavra protegida
      // "saldo" nem renomear linhas derivadas.
      await helper.aprenderPalavra('Saldo inicial', 'Lazer');
      await helper.processarSaldosAnteriores(1, agora: now);

      final db = await helper.database;
      final carries = await db.query(
        'transactions',
        where: "auto_key LIKE 'saldo:%'",
      );
      expect(carries, hasLength(1));
      final carry = carries.single;
      expect(carry['valor'], 750.0);
      expect(carry['tipo'], 'Receita');
      expect(carry['categoria'], 'Saldo anterior');
      expect(carry['descricao'], 'Saldo anterior');
      expect(carry['auto_gerado'], 1);
      expect(carry['auto_key'], 'saldo:2026-06-01');
      expect(await countRows(helper, 'dictionary'), 0);

      final resumo = await helper.getResumoRange(
        DateTime(2026, 6, 1),
        DateTime(2026, 7, 1),
      );
      expect(money.centsFromDb(resumo['saldo']), 85000);
    });
  });

  group('R-3 — CSV roundtrip após carry', () {
    test('saldo igual e carries únicos', () async {
      final a = await openMemory();
      final now = DateTime(2026, 6, 20, 10);
      await a.insertTransaction({
        'valor': 200.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'Maio',
        'data_efetiva': '2026-05-10T12:00:00.000',
      });
      await a.insertTransaction({
        'valor': 50.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Maio D',
        'data_efetiva': '2026-05-15T12:00:00.000',
      });
      await a.insertTransaction({
        'valor': 300.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'Junho',
        'data_efetiva': '2026-06-05T12:00:00.000',
      });
      await a.processarSaldosAnteriores(1, agora: now);

      final resumoA = await a.getResumoRange(
        DateTime(2026, 6, 1),
        DateTime(2026, 7, 1),
      );
      expect(money.centsFromDb(resumoA['saldo']), 45000); // 150 carry + 300

      final decoded = decodeBackupCsv(
        encodeBackupCsv(
          BackupExportData(
            categorias: await a.getCategorias(),
            dicionario: await a.getDictionaryEntries(),
            tarefasRecorrentes: await a.getRecurringTasks(),
            ocorrencias: await a.getRecurringOccurrences(),
            transacoes: await a.readAllTransactions('', ''),
            poupancaInicial: 0.0,
            isDarkMode: false,
            appColor: 0xFF00897B,
            diaCorte: 1,
          ),
        ),
      );
      expect(decoded.transacoes, hasLength(3));

      final b = await openMemory();
      await b.importarBackupAtomicamente(decoded);
      await b.processarSaldosAnteriores(1, agora: now);

      final resumoB = await b.getResumoRange(
        DateTime(2026, 6, 1),
        DateTime(2026, 7, 1),
      );
      expect(money.centsFromDb(resumoB['saldo']), 45000);
      expect(
        await countRows(b, 'transactions', where: "auto_key LIKE 'saldo:%'"),
        1,
      );
    });
  });

  group('ocorrências mensais e edição de tarefas', () {
    test('editar dia/categoria/valor no mesmo ciclo não duplica', () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 10, 9);
      final taskId = await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Original',
        'dia_do_mes': 5,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.processarDespesasFixas(1, agora: now);
      expect(await countRows(helper, 'transactions'), 1);
      expect(await countRows(helper, 'recurring_occurrences'), 1);

      // Edita dia para 10 (ocorrência atual seria 2026-03-10), categoria e valor.
      await helper.updateRecurringTask({
        'id': taskId,
        'valor': 99.0,
        'tipo': 'Despesa',
        'categoria': 'Lazer',
        'descricao': 'Editada',
        'dia_do_mes': 10,
        'data_especifica': null,
        'ultimo_mes_processado': '2026-03-05',
      });
      await helper.processarDespesasFixas(1, agora: now);

      // A ocorrência antiga (2026-03-05) está no mesmo ciclo → ciclo processado.
      expect(await countRows(helper, 'transactions'), 1);
      expect(await countRows(helper, 'recurring_occurrences'), 1);
      final occ = await (await helper.database).query('recurring_occurrences');
      expect(occ.single['ocorrencia'], '2026-03-05');
    });

    test('mudança de diaCorte + dia no mesmo ciclo não duplica', () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 25, 9);
      final taskId = await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Corte e dia',
        'dia_do_mes': 20,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.processarDespesasFixas(1, agora: now);
      expect(await countRows(helper, 'transactions'), 1);
      expect(await countRows(helper, 'recurring_occurrences'), 1);

      // Muda o dia para 22 e o cutoff para 15 (ciclo [Mar15, Abr15)).
      await helper.updateRecurringTask({
        'id': taskId,
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Corte e dia',
        'dia_do_mes': 22,
        'data_especifica': null,
        'ultimo_mes_processado': '2026-03-20',
      });
      await helper.processarDespesasFixas(15, agora: now);
      expect(await countRows(helper, 'transactions'), 1);
      expect(await countRows(helper, 'recurring_occurrences'), 1);
    });

    test('editar data_especifica após processar move o movimento para a nova data', () async {
      final helper = await openMemory();
      final now = DateTime(2026, 5, 20, 9);
      final taskId = await helper.insertRecurringTask({
        'valor': 50.0,
        'tipo': 'Despesa',
        'categoria': 'Saúde',
        'descricao': 'Consulta',
        'dia_do_mes': 10,
        'data_especifica': '2026-05-10',
        'ultimo_mes_processado': '',
      });
      await helper.processarDespesasFixas(1, agora: now);
      expect(await countRows(helper, 'transactions'), 1);
      final db = await helper.database;
      final tx = await db.query('transactions');
      expect(tx.single['data_efetiva'], '2026-05-10T12:00:00.000');
      expect(await countRows(helper, 'recurring_occurrences'), 1);

      // Edita a data específica: o movimento automático ligado é movido para
      // a nova data (exatamente 1 movimento, sem duplicar nem deixar stale).
      await helper.updateRecurringTask({
        'id': taskId,
        'valor': 50.0,
        'tipo': 'Despesa',
        'categoria': 'Saúde',
        'descricao': 'Consulta',
        'dia_do_mes': 10,
        'data_especifica': '2026-05-12',
        'ultimo_mes_processado': '2026-05-10',
      });
      await helper.processarDespesasFixas(1, agora: now);

      expect(await countRows(helper, 'transactions'), 1);
      final txDepois = await db.query('transactions');
      expect(txDepois.single['data_efetiva'], '2026-05-12T12:00:00.000');
      expect(txDepois.single['auto_key'], 'fixa:$taskId:2026-05-12');
      final occ = await db.query('recurring_occurrences');
      expect(occ, hasLength(1));
      expect(occ.single['ocorrencia'], '2026-05-12');

      // Editar para a mesma data não duplica.
      await helper.updateRecurringTask({
        'id': taskId,
        'valor': 50.0,
        'tipo': 'Despesa',
        'categoria': 'Saúde',
        'descricao': 'Consulta',
        'dia_do_mes': 10,
        'data_especifica': '2026-05-12',
        'ultimo_mes_processado': '2026-05-12',
      });
      await helper.processarDespesasFixas(1, agora: now);
      expect(await countRows(helper, 'transactions'), 1);
      expect(await countRows(helper, 'recurring_occurrences'), 1);
    });
  });

  group('proteção de linhas derivadas e edição de fixas', () {
    test('linhas de saldo anterior não podem ser editadas nem apagadas', () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 20, 10);
      await helper.insertTransaction({
        'valor': 1000.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'Fevereiro',
        'data_efetiva': '2026-02-10T12:00:00.000',
      });
      await helper.processarSaldosAnteriores(1, agora: now);

      final db = await helper.database;
      final carry = (await db.query(
        'transactions',
        where: "auto_key LIKE 'saldo:%'",
      ))
          .single;
      final carryId = carry['id'] as int;

      await expectLater(
        helper.updateTransaction({
          'id': carryId,
          'valor': 1.0,
          'tipo': 'Despesa',
          'categoria': 'Lazer',
          'descricao': 'Hack',
          'data_efetiva': carry['data_efetiva'],
        }),
        throwsA(isA<DerivedCarryException>()),
      );
      await expectLater(
        helper.deleteTransaction(carryId),
        throwsA(isA<DerivedCarryException>()),
      );

      final after = (await db.query(
        'transactions',
        where: 'id = ?',
        whereArgs: [carryId],
      ))
          .single;
      expect(after['valor'], 1000.0);
      expect(after['categoria'], 'Saldo anterior');
      expect(after['descricao'], 'Saldo anterior');
    });

    test('linhas geradas por fixas continuam editáveis/apagáveis', () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 20, 10);
      await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Fixa',
        'dia_do_mes': 5,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.processarDespesasFixas(1, agora: now);

      final db = await helper.database;
      final fixa = (await db.query(
        'transactions',
        where: "auto_key LIKE 'fixa:%'",
      ))
          .single;
      final fixaId = fixa['id'] as int;

      expect(
        await helper.updateTransaction({
          'id': fixaId,
          'valor': 123.45,
          'tipo': 'Despesa',
          'categoria': 'Lazer',
          'descricao': 'Fixa editada',
          'data_efetiva': fixa['data_efetiva'],
        }),
        1,
      );
      final updated = (await db.query(
        'transactions',
        where: 'id = ?',
        whereArgs: [fixaId],
      ))
          .single;
      expect(updated['descricao'], 'Fixa editada');
      expect(updated['valor'], 123.45);
      expect(await helper.deleteTransaction(fixaId), 1);
    });
  });

  group('criarTarefaRecorrente e pendentes por categoria', () {
    test('incluir no ciclo atual cria tarefa + transação + ocorrência atomicamente', () async {
      final helper = await openMemory();
      final taskId = await helper.criarTarefaRecorrente(
        tarefa: {
          'valor': 20.0,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'Internet',
          'dia_do_mes': 20,
          'data_especifica': null,
          'ultimo_mes_processado': '',
        },
        ocorrenciaKey: '2026-03-20',
        incluirTransacaoNaOcorrencia: true,
        agora: DateTime(2026, 3, 10, 9),
      );
      expect(taskId, greaterThan(0));

      final db = await helper.database;
      final task = (await db.query('recurring_tasks')).single;
      expect(task['ultimo_mes_processado'], '2026-03-20');
      final tx = (await db.query('transactions')).single;
      expect(tx['valor'], 20.0);
      expect(tx['data_efetiva'], '2026-03-20T12:00:00.000');
      expect(tx['auto_key'], isNull);
      final occ = (await db.query('recurring_occurrences')).single;
      expect(occ['ocorrencia'], '2026-03-20');

      await helper.processarDespesasFixas(1, agora: DateTime(2026, 3, 20, 10));
      expect(await countRows(helper, 'transactions'), 1);
      expect(await countRows(helper, 'recurring_occurrences'), 1);
    });

    test('começar no próximo ciclo marca ocorrência atual como saltada', () async {
      final helper = await openMemory();
      await helper.criarTarefaRecorrente(
        tarefa: {
          'valor': 15.0,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'Streaming',
          'dia_do_mes': 10,
          'data_especifica': null,
          'ultimo_mes_processado': '',
        },
        ocorrenciaKey: '2026-03-10',
        incluirTransacaoNaOcorrencia: false,
        agora: DateTime(2026, 3, 10, 9),
      );
      expect(await countRows(helper, 'transactions'), 0);
      expect(await countRows(helper, 'recurring_occurrences'), 1);

      // Mesmo ciclo: não gera.
      await helper.processarDespesasFixas(1, agora: DateTime(2026, 3, 10, 10));
      expect(await countRows(helper, 'transactions'), 0);

      // Próximo ciclo: gera normalmente.
      await helper.processarDespesasFixas(1, agora: DateTime(2026, 4, 10, 10));
      expect(await countRows(helper, 'transactions'), 1);
      expect(await countRows(helper, 'recurring_occurrences'), 2);
    });

    test('getContasFixasPendentes separa despesas por categoria e outras', () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 10, 9);
      await helper.insertRecurringTask({
        'valor': 700.0,
        'tipo': 'Despesa',
        'categoria': 'Casa',
        'descricao': 'Renda',
        'dia_do_mes': 20,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.insertRecurringTask({
        'valor': 50.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'Bónus',
        'dia_do_mes': 25,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.insertRecurringTask({
        'valor': 30.0,
        'tipo': 'Poupança',
        'categoria': 'Mealheiro',
        'descricao': 'PPR',
        'dia_do_mes': 28,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });

      final resumo = await helper.getContasFixasPendentes(
        DateTime(2026, 3, 1),
        1,
        agora: now,
      );
      expect(resumo.despesasPorCategoriaCents, {'Casa': 70000});
      expect(resumo.outrasImpactoCents, 2000); // +50 -30
      expect(resumo.impactoCents, 2000 - 70000);

      final impacto = await helper.getImpactoContasFixasPendentes(
        DateTime(2026, 3, 1),
        DateTime(2026, 3, 31),
        1,
        agora: now,
      );
      expect(impacto, money.dbValueFromCents(-68000));
    });

    test('insertCategory devolve false para duplicados/vazios', () async {
      final helper = await openMemory();
      expect(await helper.insertCategory('Casa'), isTrue);
      expect(await helper.insertCategory('  casa  '), isFalse);
      expect(await helper.insertCategory('   '), isFalse);
      expect(
        await countRows(
          helper,
          'categorias',
          where: 'LOWER(nome) = ?',
          whereArgs: ['casa'],
        ),
        1,
      );
    });
  });
}
