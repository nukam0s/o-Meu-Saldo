import 'dart:io';

import 'package:app_fina/database_helper.dart';
import 'package:app_fina/utils/cycle_math.dart' as cycle;
import 'package:app_fina/utils/money.dart' as money;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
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

  Future<DatabaseHelper> openFilePath(String path) async {
    final helper = DatabaseHelper.forTesting((version, onCreate, onUpgrade) {
      return databaseFactoryFfi.openDatabase(
        path,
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

  group('schema v8 e arredondamento', () {
    test('schema v8 cria auto_key, índice único e recurring_occurrences',
        () async {
      final helper = await openMemory();
      final db = await helper.database;

      final txCols = await db.rawQuery('PRAGMA table_info(transactions)');
      expect(txCols.any((row) => row['name'] == 'auto_key'), isTrue);

      final occCols =
          await db.rawQuery('PRAGMA table_info(recurring_occurrences)');
      expect(
        occCols.map((row) => row['name']).toSet(),
        containsAll(<String>['task_id', 'ocorrencia', 'created_at']),
      );

      final indexes = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' "
        "AND name = 'idx_transactions_auto_key'",
      );
      expect(indexes, isNotEmpty);

      // O índice único parcial impede duas linhas com o mesmo auto_key.
      await db.insert(
        'transactions',
        {
          'valor': 1.0,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'A',
          'data_efetiva': '2026-01-01T12:00:00.000',
          'auto_key': 'dup',
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      await db.insert(
        'transactions',
        {
          'valor': 2.0,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'B',
          'data_efetiva': '2026-01-01T12:00:00.000',
          'auto_key': 'dup',
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      expect(
        await countRows(helper, 'transactions', where: "auto_key = 'dup'"),
        1,
      );
    });

    test('escritas de dinheiro são arredondadas a cêntimos', () async {
      final helper = await openMemory();
      final db = await helper.database;

      await helper.insertTransaction({
        'valor': 0.1 + 0.2,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Soma binária',
        'data_efetiva': '2026-01-10T12:00:00.000',
      });
      final txRows =
          await db.query('transactions', columns: ['id', 'valor']);
      expect(txRows, hasLength(1));
      expect(money.centsFromDb(txRows.first['valor']), 30);
      expect((txRows.first['valor'] as num).toDouble(), 0.3);

      final txId = txRows.first['id'] as int;
      await helper.updateTransaction({
        'id': txId,
        'valor': 1.25,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Atualizada',
        'data_efetiva': '2026-01-10T12:00:00.000',
      });
      final updated = await db.query(
        'transactions',
        columns: ['valor'],
        where: 'id = ?',
        whereArgs: [txId],
      );
      expect(money.centsFromDb(updated.first['valor']), 125);

      await helper.insertCategory('Casa', limite: 0.1 + 0.2);
      await helper.updateCategoryLimit('Casa', 1.239);
      final cat = await db.query(
        'categorias',
        where: 'nome = ?',
        whereArgs: ['Casa'],
      );
      expect(money.centsFromDb(cat.first['limite']), 124);

      final taskId = await helper.insertRecurringTask({
        'valor': 0.1 + 0.2,
        'tipo': 'Despesa',
        'categoria': 'Casa',
        'descricao': 'Fixa',
        'dia_do_mes': 10,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      final taskBefore = await db.query(
        'recurring_tasks',
        where: 'id = ?',
        whereArgs: [taskId],
      );
      expect(money.centsFromDb(taskBefore.first['valor']), 30);

      await helper.updateRecurringTask({
        'id': taskId,
        'valor': 2.349,
        'tipo': 'Despesa',
        'categoria': 'Casa',
        'descricao': 'Fixa editada',
        'dia_do_mes': 10,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      final taskAfter = await db.query(
        'recurring_tasks',
        where: 'id = ?',
        whereArgs: [taskId],
      );
      expect(money.centsFromDb(taskAfter.first['valor']), 235);
    });
  });

  group('migração v7 → v8', () {
    test(
      'purga saldos legados auto_gerado=1, preserva manuais/fixas e semeia ocorrências',
      () async {
        final dir = await Directory.systemTemp.createTemp('o_meu_saldo_mig_');
        final dbPath = p.join(dir.path, 'v7.db');
        try {
          final v7 = await databaseFactoryFfi.openDatabase(
            dbPath,
            options: OpenDatabaseOptions(
              version: 7,
              onCreate: (db, version) async {
                await db.execute('''
                  CREATE TABLE transactions (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    valor REAL NOT NULL,
                    tipo TEXT NOT NULL,
                    categoria TEXT NOT NULL,
                    descricao TEXT,
                    data_efetiva TEXT NOT NULL,
                    auto_gerado INTEGER DEFAULT 0
                  )
                ''');
                await db.execute('''
                  CREATE TABLE dictionary (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    palavra_chave TEXT NOT NULL,
                    categoria TEXT NOT NULL
                  )
                ''');
                await db.execute('''
                  CREATE TABLE categorias (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    nome TEXT NOT NULL UNIQUE,
                    limite REAL DEFAULT 0.0
                  )
                ''');
                await db.execute('''
                  CREATE TABLE recurring_tasks (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    valor REAL NOT NULL,
                    tipo TEXT NOT NULL,
                    categoria TEXT NOT NULL,
                    descricao TEXT NOT NULL,
                    dia_do_mes INTEGER NOT NULL,
                    data_especifica TEXT,
                    ultimo_mes_processado TEXT
                  )
                ''');
                for (final cat in [
                  'Geral',
                  'Saldo anterior',
                  'Habitação',
                  'Lazer',
                ]) {
                  await db.insert(
                    'categorias',
                    {'nome': cat},
                    conflictAlgorithm: ConflictAlgorithm.ignore,
                  );
                }
              },
            ),
          );

          await v7.insert('transactions', {
            'valor': 100.0,
            'tipo': 'Receita',
            'categoria': 'Geral',
            'descricao': 'Manual',
            'data_efetiva': '2026-01-10T12:00:00.000',
            'auto_gerado': 0,
          });
          await v7.insert('transactions', {
            'valor': 20.0,
            'tipo': 'Despesa',
            'categoria': 'Habitação',
            'descricao': 'Renda',
            'data_efetiva': '2026-01-12T12:00:00.000',
            'auto_gerado': 0,
          });
          await v7.insert('transactions', {
            'valor': 30.0,
            'tipo': 'Receita',
            'categoria': 'Saldo anterior',
            'descricao': 'Saldo anterior',
            'data_efetiva': '2026-02-01T00:00:00.000',
            'auto_gerado': 1,
          });
          await v7.insert('transactions', {
            'valor': 40.0,
            'tipo': 'Despesa',
            'categoria': 'Lazer',
            'descricao': 'Saldo anterior',
            'data_efetiva': '2026-02-01T00:00:00.000',
            'auto_gerado': 1,
          });
          await v7.insert('transactions', {
            'valor': 5.0,
            'tipo': 'Despesa',
            'categoria': 'Saldo anterior',
            'descricao': 'Ajuste manual',
            'data_efetiva': '2026-01-15T12:00:00.000',
            'auto_gerado': 0,
          });

          Future<int> addTask({
            required String descricao,
            required int diaDoMes,
            String? dataEspecifica,
            String? ultimo,
          }) {
            return v7.insert('recurring_tasks', {
              'valor': 10.0,
              'tipo': 'Despesa',
              'categoria': 'Geral',
              'descricao': descricao,
              'dia_do_mes': diaDoMes,
              'data_especifica': dataEspecifica,
              'ultimo_mes_processado': ultimo,
            });
          }

          final idA = await addTask(
            descricao: 'A-data',
            diaDoMes: 10,
            dataEspecifica: '2026-05-10',
            ultimo: '2026-05-10',
          );
          final idB = await addTask(
            descricao: 'B-ciclo',
            diaDoMes: 20,
            ultimo: '2026-01-15',
          );
          final idC = await addTask(
            descricao: 'C-mes',
            diaDoMes: 31,
            ultimo: '2026-02',
          );
          final idD = await addTask(
            descricao: 'D-ciclo',
            diaDoMes: 5,
            ultimo: '2026-01-15',
          );
          final idE = await addTask(
            descricao: 'E-invalido',
            diaDoMes: 10,
            ultimo: 'invalido',
          );
          final idF = await addTask(
            descricao: 'F-data-sem-ultimo',
            diaDoMes: 1,
            dataEspecifica: '2026-06-01',
            ultimo: '',
          );
          final idG = await addTask(
            descricao: 'G-data-com-ultimo',
            diaDoMes: 4,
            dataEspecifica: '2026-07-04',
            ultimo: '2026-01',
          );
          await v7.close();

          final helper = await openFilePath(dbPath);
          final db = await helper.database;

          final txRows = await db.query('transactions', orderBy: 'id ASC');
          expect(txRows, hasLength(3));
          expect(
            txRows.map((r) => r['descricao']).toSet(),
            {'Manual', 'Renda', 'Ajuste manual'},
          );
          expect(txRows.any((r) => r['auto_gerado'] == 1), isFalse);
          expect(
            txRows.any((r) =>
                r['categoria'] == 'Saldo anterior' &&
                r['descricao'] == 'Ajuste manual'),
            isTrue,
          );

          final txCols = await db.rawQuery('PRAGMA table_info(transactions)');
          expect(txCols.any((r) => r['name'] == 'auto_key'), isTrue);

          final occurrenceRows = await db.query('recurring_occurrences');
          final occurrences = <String, String>{
            for (final row in occurrenceRows)
              '${row['task_id']}': row['ocorrencia'] as String,
          };
          expect(occurrenceRows, hasLength(5));
          expect(occurrences['$idA'], '2026-05-10');
          expect(occurrences['$idB'], '2026-01-20');
          expect(occurrences['$idC'], '2026-02-28');
          expect(occurrences['$idD'], '2026-02-05');
          expect(occurrences.containsKey('$idE'), isFalse);
          expect(occurrences.containsKey('$idF'), isFalse);
          expect(occurrences['$idG'], '2026-07-04');

          // ultimo_mes_processado mantém-se por compatibilidade.
          final tasksB = await db.query(
            'recurring_tasks',
            where: 'id = ?',
            whereArgs: [idB],
          );
          expect(tasksB.first['ultimo_mes_processado'], '2026-01-15');
        } finally {
          for (final helper in helpers) {
            await helper.fecharConexaoParaTestes();
          }
          helpers.clear();
          if (dir.existsSync()) {
            await dir.delete(recursive: true);
          }
        }
      },
    );
  });

  group('processarSaldosAnteriores', () {
    test(
      'multi-ciclo, ciclo intermédio vazio, 1 cêntimo, idempotente e concorrente',
      () async {
        final helper = await openMemory();
        final now = DateTime(2026, 6, 20, 10);
        const cutoff = 15;
        final currentStart = cycle.cycleStart(now, cutoff);
        final prevStart = DateTime(2026, 5, 15);
        final prev2Start = DateTime(2026, 4, 15);
        expect(currentStart, DateTime(2026, 6, 15));

        await helper.insertTransaction({
          'valor': 10.00,
          'tipo': 'Receita',
          'categoria': 'Geral',
          'descricao': 'Receita',
          'data_efetiva': isoNoon(DateTime(2026, 4, 16)),
        });
        await helper.insertTransaction({
          'valor': 9.99,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'Despesa',
          'data_efetiva': isoNoon(DateTime(2026, 4, 17)),
        });
        await helper.insertTransaction({
          'valor': 5.00,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'Atual',
          'data_efetiva': isoNoon(DateTime(2026, 6, 16)),
        });

        await Future.wait([
          helper.processarSaldosAnteriores(cutoff, agora: now),
          helper.processarSaldosAnteriores(cutoff, agora: now),
        ]);
        await helper.processarSaldosAnteriores(cutoff, agora: now);

        final db = await helper.database;
        final carries = await db.query(
          'transactions',
          where: "auto_key LIKE 'saldo:%'",
          orderBy: 'auto_key ASC',
        );
        expect(carries, hasLength(2));
        final byKey = <String, Map<String, dynamic>>{
          for (final row in carries) row['auto_key'] as String: row,
        };

        final carryPrev = byKey['saldo:${cycle.dateKey(prevStart)}'];
        expect(carryPrev, isNotNull);
        expect(carryPrev!['valor'], 0.01);
        expect(carryPrev['tipo'], 'Receita');
        expect(carryPrev['categoria'], 'Saldo anterior');
        expect(carryPrev['descricao'], 'Saldo anterior');
        expect(carryPrev['auto_gerado'], 1);
        expect(
          carryPrev['data_efetiva'],
          DateTime(2026, 5, 15).toIso8601String(),
        );

        final carryCurrent = byKey['saldo:${cycle.dateKey(currentStart)}'];
        expect(carryCurrent, isNotNull);
        expect(carryCurrent!['valor'], 0.01);
        expect(carryCurrent['tipo'], 'Receita');
        expect(carryCurrent['auto_gerado'], 1);

        expect(byKey.containsKey('saldo:${cycle.dateKey(prev2Start)}'), isFalse);
        expect(await countRows(helper, 'transactions'), 5);
      },
    );

    test(
      'saldo negativo e movimento manual na categoria Saldo anterior é preservado',
      () async {
        final helper = await openMemory();
        final now = DateTime(2026, 6, 20, 10);
        const cutoff = 15;
        final db = await helper.database;

        await helper.insertTransaction({
          'valor': 10.00,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'Despesa',
          'data_efetiva': isoNoon(DateTime(2026, 4, 16)),
        });
        await db.insert('transactions', {
          'valor': 1.00,
          'tipo': 'Receita',
          'categoria': 'Saldo anterior',
          'descricao': 'Ajuste manual',
          'data_efetiva': isoNoon(DateTime(2026, 4, 18)),
          'auto_gerado': 0,
        });
        await helper.insertTransaction({
          'valor': 25.00,
          'tipo': 'Receita',
          'categoria': 'Geral',
          'descricao': 'Receita atual',
          'data_efetiva': isoNoon(DateTime(2026, 6, 16)),
        });

        await helper.processarSaldosAnteriores(cutoff, agora: now);
        await helper.processarSaldosAnteriores(cutoff, agora: now);

        final manual = await db.query(
          'transactions',
          where: "categoria = 'Saldo anterior' AND COALESCE(auto_gerado, 0) = 0",
        );
        expect(manual, hasLength(1));
        expect(manual.first['descricao'], 'Ajuste manual');

        final carries = await db.query(
          'transactions',
          where: "auto_key LIKE 'saldo:%'",
          orderBy: 'auto_key ASC',
        );
        expect(carries, hasLength(2));
        for (final carry in carries) {
          expect(carry['tipo'], 'Despesa');
          expect(carry['valor'], 9.00);
          expect(carry['auto_gerado'], 1);
        }
        expect(carries.first['auto_key'], 'saldo:2026-05-15');
        expect(carries.last['auto_key'], 'saldo:2026-06-15');
      },
    );
  });

  group('processarDespesasFixas', () {
    test('mensal repetida no mesmo dia não duplica e regista ocorrência',
        () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 10, 9);
      final taskId = await helper.insertRecurringTask({
        'valor': 12.34,
        'tipo': 'Despesa',
        'categoria': 'Habitação',
        'descricao': 'Renda',
        'dia_do_mes': 5,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.processarDespesasFixas(1, agora: now);
      await helper.processarDespesasFixas(1, agora: now);

      final db = await helper.database;
      final tx = await db.query(
        'transactions',
        where: "auto_key LIKE 'fixa:%'",
      );
      expect(tx, hasLength(1));
      expect(tx.first['valor'], 12.34);
      expect(tx.first['tipo'], 'Despesa');
      expect(tx.first['categoria'], 'Habitação');
      expect(tx.first['descricao'], 'Renda');
      expect(tx.first['data_efetiva'], '2026-03-05T12:00:00.000');
      expect(tx.first['auto_key'], 'fixa:$taskId:2026-03-05');
      expect(tx.first['auto_gerado'], 0);

      final occ = await db.query('recurring_occurrences');
      expect(occ, hasLength(1));
      expect(occ.first['task_id'], taskId);
      expect(occ.first['ocorrencia'], '2026-03-05');

      final task = await db.query(
        'recurring_tasks',
        where: 'id = ?',
        whereArgs: [taskId],
      );
      expect(task.first['ultimo_mes_processado'], '2026-03-05');
    });

    test('ocorrência futura no ciclo não é gerada', () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 10, 9);
      await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Futura',
        'dia_do_mes': 20,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.processarDespesasFixas(1, agora: now);
      expect(await countRows(helper, 'transactions'), 0);
      expect(await countRows(helper, 'recurring_occurrences'), 0);
    });

    test('dia 31 em Fevereiro é limitado a 28 e a 29 (bissexto)',
        () async {
      final helper = await openMemory();
      final taskId = await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Dia 31',
        'dia_do_mes': 31,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.processarDespesasFixas(1, agora: DateTime(2026, 2, 28, 10));
      await helper.processarDespesasFixas(1, agora: DateTime(2026, 2, 28, 11));

      final db = await helper.database;
      final tx = await db.query(
        'transactions',
        where: "auto_key LIKE 'fixa:%'",
      );
      expect(tx, hasLength(1));
      expect(tx.first['data_efetiva'], '2026-02-28T12:00:00.000');
      expect(tx.first['auto_key'], 'fixa:$taskId:2026-02-28');
      final occ = await db.query('recurring_occurrences');
      expect(occ.single['ocorrencia'], '2026-02-28');

      final leapHelper = await openMemory();
      final leapTaskId = await leapHelper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Dia 31',
        'dia_do_mes': 31,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await leapHelper.processarDespesasFixas(
        1,
        agora: DateTime(2024, 2, 29, 10),
      );
      final leapDb = await leapHelper.database;
      final leapTx = await leapDb.query(
        'transactions',
        where: "auto_key LIKE 'fixa:%'",
      );
      expect(leapTx, hasLength(1));
      expect(leapTx.first['data_efetiva'], '2024-02-29T12:00:00.000');
      expect(leapTx.first['auto_key'], 'fixa:$leapTaskId:2024-02-29');
    });

    test('diaCorte 31 em Fevereiro (início limitado a 28) gera no dia 28',
        () async {
      final helper = await openMemory();
      final taskId = await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Corte 31',
        'dia_do_mes': 31,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.processarDespesasFixas(31, agora: DateTime(2026, 2, 28, 10));
      final db = await helper.database;
      final tx = await db.query(
        'transactions',
        where: "auto_key LIKE 'fixa:%'",
      );
      expect(tx, hasLength(1));
      expect(tx.first['data_efetiva'], '2026-02-28T12:00:00.000');
      expect(tx.first['auto_key'], 'fixa:$taskId:2026-02-28');
    });

    test('mudança de diaCorte não duplica a mesma ocorrência', () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 10, 9);
      final taskId = await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Corte variável',
        'dia_do_mes': 5,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.processarDespesasFixas(1, agora: now);
      await helper.processarDespesasFixas(15, agora: now);
      await helper.processarDespesasFixas(20, agora: now);
      await helper.processarDespesasFixas(25, agora: now);

      final db = await helper.database;
      final tx = await db.query(
        'transactions',
        where: "auto_key LIKE 'fixa:%'",
      );
      expect(tx, hasLength(1));
      expect(tx.first['auto_key'], 'fixa:$taskId:2026-03-05');
      expect(await countRows(helper, 'recurring_occurrences'), 1);
    });

    test(
      'data_especifica é datada corretamente e não duplica; futura não gera',
      () async {
        final helper = await openMemory();
        final now = DateTime(2026, 5, 20, 9);
        final pastId = await helper.insertRecurringTask({
          'valor': 50.0,
          'tipo': 'Despesa',
          'categoria': 'Saúde',
          'descricao': 'Consulta',
          'dia_do_mes': 10,
          'data_especifica': '2026-05-10',
          'ultimo_mes_processado': '',
        });
        final futureId = await helper.insertRecurringTask({
          'valor': 80.0,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'Futura',
          'dia_do_mes': 1,
          'data_especifica': '2026-06-01',
          'ultimo_mes_processado': '',
        });
        await helper.processarDespesasFixas(1, agora: now);
        await helper.processarDespesasFixas(1, agora: now);

        final db = await helper.database;
        final tx = await db.query(
          'transactions',
          where: "auto_key LIKE 'fixa:%'",
        );
        expect(tx, hasLength(1));
        expect(tx.first['data_efetiva'], '2026-05-10T12:00:00.000');
        expect(tx.first['auto_key'], 'fixa:$pastId:2026-05-10');
        expect(tx.first['descricao'], 'Consulta');

        final occ = await db.query('recurring_occurrences');
        expect(occ, hasLength(1));
        expect(occ.first['task_id'], pastId);
        expect(occ.first['ocorrencia'], '2026-05-10');
        expect(occ.any((r) => r['task_id'] == futureId), isFalse);

        final pastTask = await db.query(
          'recurring_tasks',
          where: 'id = ?',
          whereArgs: [pastId],
        );
        expect(pastTask.first['ultimo_mes_processado'], '2026-05-10');
      },
    );

    test('data_especifica já processada via marcador legado não duplica',
        () async {
      final helper = await openMemory();
      final taskId = await helper.insertRecurringTask({
        'valor': 50.0,
        'tipo': 'Despesa',
        'categoria': 'Saúde',
        'descricao': 'Consulta',
        'dia_do_mes': 10,
        'data_especifica': '2026-05-10',
        'ultimo_mes_processado': '2026-05-10',
      });
      // insertRecurringTask semeia a ocorrência a partir do marcador legado.
      expect(
        await countRows(
          helper,
          'recurring_occurrences',
          where: 'task_id = ? AND ocorrencia = ?',
          whereArgs: [taskId, '2026-05-10'],
        ),
        1,
      );
      await helper.processarDespesasFixas(1, agora: DateTime(2026, 5, 20, 9));
      expect(await countRows(helper, 'transactions'), 0);
    });

    test(
      'ocorrência com transação de auto_key já existente mantém-se consistente',
      () async {
        final helper = await openMemory();
        final now = DateTime(2026, 3, 10, 9);
        final taskId = await helper.insertRecurringTask({
          'valor': 10.0,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'Pré-existente',
          'dia_do_mes': 5,
          'data_especifica': null,
          'ultimo_mes_processado': '',
        });
        final db = await helper.database;
        await db.insert('transactions', {
          'valor': 99.0,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'Pré-existente',
          'data_efetiva': '2026-03-05T12:00:00.000',
          'auto_key': 'fixa:$taskId:2026-03-05',
        });
        await helper.processarDespesasFixas(1, agora: now);
        final tx = await db.query(
          'transactions',
          where: 'auto_key = ?',
          whereArgs: ['fixa:$taskId:2026-03-05'],
        );
        expect(tx, hasLength(1));
        expect(
          await countRows(
            helper,
            'recurring_occurrences',
            where: 'task_id = ? AND ocorrencia = ?',
            whereArgs: [taskId, '2026-03-05'],
          ),
          1,
        );
        final task = await db.query(
          'recurring_tasks',
          where: 'id = ?',
          whereArgs: [taskId],
        );
        expect(task.first['ultimo_mes_processado'], '2026-03-05');
      },
    );

    test('formulário antigo com ultimo YYYY-MM não duplica o ciclo já lançado',
        () async {
      final helper = await openMemory();
      final now = DateTime(2026, 12, 26, 9);
      await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Manual dezembro',
        'dia_do_mes': 26,
        'data_especifica': null,
        'ultimo_mes_processado': '2026-12',
      });
      // Task day 26, cutoff 15, now Dec 26 → occurrence Dec 26.
      await helper.processarDespesasFixas(15, agora: now);
      expect(await countRows(helper, 'transactions'), 0);
      expect(await countRows(helper, 'recurring_occurrences'), 1);
    });

    test('formulário antigo "começar próximo ciclo" com chave de ciclo não gera',
        () async {
      final helper = await openMemory();
      final now = DateTime(2026, 12, 26, 9);
      const cutoff = 15;
      final cycleKey = cycle.dateKey(cycle.cycleStart(now, cutoff));
      await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Próximo ciclo',
        'dia_do_mes': 28,
        'data_especifica': null,
        'ultimo_mes_processado': cycleKey,
      });
      expect(await countRows(helper, 'recurring_occurrences'), 1);
      await helper.processarDespesasFixas(
        cutoff,
        agora: DateTime(2026, 12, 28, 9),
      );
      expect(await countRows(helper, 'transactions'), 0);
    });
  });

  group('aprenderPalavra', () {
    test('nunca aprende "saldo" nem altera linhas derivadas', () async {
      final helper = await openMemory();
      final db = await helper.database;

      await helper.insertTransaction({
        'valor': 2.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Café especial',
        'data_efetiva': '2026-01-10T12:00:00.000',
      });
      await helper.insertTransaction({
        'valor': 3.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Consola cafe',
        'data_efetiva': '2026-01-11T12:00:00.000',
      });
      await db.insert('transactions', {
        'valor': 1.0,
        'tipo': 'Despesa',
        'categoria': 'Lazer',
        'descricao': 'Café especial',
        'data_efetiva': '2026-01-12T12:00:00.000',
        'auto_gerado': 1,
        'auto_key': 'saldo:2026-01-01',
      });
      await db.insert('transactions', {
        'valor': 1.0,
        'tipo': 'Despesa',
        'categoria': 'Lazer',
        'descricao': 'Café auto',
        'data_efetiva': '2026-01-13T12:00:00.000',
        'auto_gerado': 1,
      });
      await db.insert('transactions', {
        'valor': 1.0,
        'tipo': 'Despesa',
        'categoria': 'Lazer',
        'descricao': 'Café carry',
        'data_efetiva': '2026-01-14T12:00:00.000',
        'auto_gerado': 0,
        'auto_key': 'saldo:2026-02-01',
      });
      await db.insert('transactions', {
        'valor': 4.0,
        'tipo': 'Receita',
        'categoria': 'Lazer',
        'descricao': 'Saldo anterior',
        'data_efetiva': '2026-01-15T00:00:00.000',
        'auto_gerado': 1,
        'auto_key': 'saldo:2026-01-15',
      });

      await helper.aprenderPalavra('Saldo anterior', 'Lazer');
      await helper.aprenderPalavra('SALDO', 'Lazer');
      final dicSaldo = await db.query('dictionary');
      expect(dicSaldo, isEmpty);

      await helper.aprenderPalavra('Café especial', 'Restauração');
      final dic = await db.query('dictionary');
      expect(dic, hasLength(1));
      expect(dic.first['palavra_chave'], 'cafe');
      expect(dic.first['categoria'], 'Restauração');

      final rows = await db.query('transactions', orderBy: 'id ASC');
      expect(rows[0]['categoria'], 'Restauração');
      expect(rows[1]['categoria'], 'Geral');
      for (final row in rows.skip(2)) {
        expect(row['categoria'], 'Lazer');
      }
      final saldoRow = rows.firstWhere(
        (r) => r['descricao'] == 'Saldo anterior',
      );
      expect(saldoRow['categoria'], 'Lazer');
    });

    test('atualização retroativa usa matcher estrito e é idempotente',
        () async {
      final helper = await openMemory();
      final db = await helper.database;
      await helper.insertTransaction({
        'valor': 1.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Cafe com leite',
        'data_efetiva': '2026-01-10T12:00:00.000',
      });
      await helper.insertTransaction({
        'valor': 1.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Cafezinho',
        'data_efetiva': '2026-01-11T12:00:00.000',
      });
      await helper.insertTransaction({
        'valor': 1.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Bebi cafe',
        'data_efetiva': '2026-01-12T12:00:00.000',
      });
      await helper.aprenderPalavra('Cafe', 'Restauração');
      await helper.aprenderPalavra('Cafe', 'Restauração');
      final dic = await db.query('dictionary');
      expect(dic, hasLength(1));
      final rows = await db.query('transactions', orderBy: 'id ASC');
      expect(rows[0]['categoria'], 'Restauração');
      expect(rows[1]['categoria'], 'Geral');
      expect(rows[2]['categoria'], 'Geral');
    });
  });

  group('getResumo / getDespesasPorCategoria em cêntimos', () {
    test('somas exatas 0.1 + 0.2 = 0.30 e limites legados vs range',
        () async {
      final helper = await openMemory();
      await helper.insertTransaction({
        'valor': 0.1,
        'tipo': 'Despesa',
        'categoria': 'Casa',
        'descricao': 'A',
        'data_efetiva': '2026-01-10T12:00:00.000',
      });
      await helper.insertTransaction({
        'valor': 0.2,
        'tipo': 'Despesa',
        'categoria': 'Casa',
        'descricao': 'B',
        'data_efetiva': '2026-01-11T12:00:00.000',
      });
      await helper.insertTransaction({
        'valor': 1.0,
        'tipo': 'Receita',
        'categoria': 'Ordenado',
        'descricao': 'C',
        'data_efetiva': '2026-01-15T12:00:00.000',
      });
      await helper.insertTransaction({
        'valor': 2.0,
        'tipo': 'Despesa',
        'categoria': 'Casa',
        'descricao': 'Fim do mês',
        'data_efetiva': '2026-01-31T23:59:59.999',
      });
      await helper.insertTransaction({
        'valor': 5.0,
        'tipo': 'Despesa',
        'categoria': 'Casa',
        'descricao': 'Fevereiro',
        'data_efetiva': '2026-02-01T00:00:00.000',
      });

      final legacy = await helper.getResumo(
        '2026-01-01T00:00:00.000',
        '2026-01-31T23:59:59.000',
      );
      expect(legacy['despesas'], 0.30);
      expect(legacy['receitas'], 1.0);
      expect(legacy['saldo'], 0.70);
      final legacyCat = await helper.getDespesasPorCategoria(
        '2026-01-01T00:00:00.000',
        '2026-01-31T23:59:59.000',
      );
      expect(legacyCat['Casa'], 0.30);

      final range = await helper.getResumoRange(
        DateTime(2026, 1, 1),
        DateTime(2026, 2, 1),
      );
      expect(range['despesas'], 2.30);
      expect(range['receitas'], 1.0);
      expect(range['saldo'], -1.30);
      final rangeCat = await helper.getDespesasPorCategoriaRange(
        DateTime(2026, 1, 1),
        DateTime(2026, 2, 1),
      );
      expect(rangeCat['Casa'], 2.30);

      final movements = await helper.readTransactionsRange(
        DateTime(2026, 1, 1),
        DateTime(2026, 2, 1),
      );
      expect(movements, hasLength(4));
    });

    test('poupança líquida mensal e global em cêntimos', () async {
      final helper = await openMemory();
      await helper.insertTransaction({
        'valor': 0.1,
        'tipo': 'Poupança',
        'categoria': 'Mealheiro',
        'descricao': 'Guardar',
        'data_efetiva': '2026-01-10T12:00:00.000',
      });
      await helper.insertTransaction({
        'valor': 0.2,
        'tipo': 'Retirar Poupança',
        'categoria': 'Mealheiro',
        'descricao': 'Retirar',
        'data_efetiva': '2026-01-11T12:00:00.000',
      });
      await helper.insertTransaction({
        'valor': 1.0,
        'tipo': 'Poupança',
        'categoria': 'Mealheiro',
        'descricao': 'Fevereiro',
        'data_efetiva': '2026-02-10T12:00:00.000',
      });
      final resumo = await helper.getResumo(
        '2026-01-01T00:00:00.000',
        '2026-01-31T23:59:59.000',
      );
      expect(resumo['poupanca_mes'], -0.10);
      expect(resumo['poupanca_total'], 0.90);
      expect(resumo['saldo'], 0.10);
    });
  });

  group('deleteCategory', () {
    test('bloqueia categorias protegidas e apaga categoria não usada + regras',
        () async {
      final helper = await openMemory();
      final db = await helper.database;

      expect(await helper.deleteCategory('Geral'), 0);
      expect(await helper.deleteCategory('Saldo anterior'), 0);
      final cats = await helper.getCategorias();
      expect(
        cats.map((c) => c['nome']),
        containsAll(<String>['Geral', 'Saldo anterior']),
      );

      await helper.insertCategory('Extra', limite: 0.1 + 0.2);
      final extra = await db.query(
        'categorias',
        where: 'nome = ?',
        whereArgs: ['Extra'],
      );
      expect(money.centsFromDb(extra.first['limite']), 30);

      await db.insert('dictionary', {
        'palavra_chave': 'extra',
        'categoria': 'Extra',
      });
      final deleted = await helper.deleteCategory('Extra');
      expect(deleted, 1);
      expect(
        await countRows(
          helper,
          'categorias',
          where: 'nome = ?',
          whereArgs: ['Extra'],
        ),
        0,
      );
      expect(
        await countRows(
          helper,
          'dictionary',
          where: 'categoria = ?',
          whereArgs: ['Extra'],
        ),
        0,
      );
    });

    test('lança CategoryInUseException se usada em transações ou tarefas',
        () async {
      final helper = await openMemory();
      await helper.insertTransaction({
        'valor': 1.0,
        'tipo': 'Despesa',
        'categoria': 'Lazer',
        'descricao': 'Cinema',
        'data_efetiva': '2026-01-10T12:00:00.000',
      });
      await expectLater(
        helper.deleteCategory('Lazer'),
        throwsA(isA<CategoryInUseException>()),
      );
      expect(
        await countRows(
          helper,
          'categorias',
          where: 'nome = ?',
          whereArgs: ['Lazer'],
        ),
        1,
      );

      await helper.insertRecurringTask({
        'valor': 5.0,
        'tipo': 'Despesa',
        'categoria': 'Saúde',
        'descricao': 'Seguro',
        'dia_do_mes': 10,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await expectLater(
        helper.deleteCategory('Saúde'),
        throwsA(isA<CategoryInUseException>()),
      );
      expect(
        await countRows(
          helper,
          'categorias',
          where: 'nome = ?',
          whereArgs: ['Saúde'],
        ),
        1,
      );
    });
  });

  group('limparDadosDoPerfil', () {
    test('limpa tudo incluindo ocorrências e repõe categorias protegidas', () async {
      final helper = await openMemory();
      final db = await helper.database;

      await helper.insertTransaction({
        'valor': 1.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'X',
        'data_efetiva': '2026-01-10T12:00:00.000',
      });
      await helper.insertRecurringTask({
        'valor': 5.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Fixa',
        'dia_do_mes': 10,
        'data_especifica': null,
        'ultimo_mes_processado': '2026-01',
      });
      await db.insert('dictionary', {
        'palavra_chave': 'x',
        'categoria': 'Geral',
      });
      await helper.insertCategory('Nova');
      expect(await countRows(helper, 'recurring_occurrences'), 1);

      await helper.limparDadosDoPerfil();
      expect(await countRows(helper, 'transactions'), 0);
      expect(await countRows(helper, 'recurring_tasks'), 0);
      expect(await countRows(helper, 'recurring_occurrences'), 0);
      expect(await countRows(helper, 'dictionary'), 0);
      expect(await countRows(helper, 'categorias'), 2);
      final cats = await helper.getCategorias();
      expect(
        cats.map((c) => c['nome']),
        containsAll(<String>['Geral', 'Saldo anterior']),
      );
    });
  });

  group('getImpactoContasFixasPendentes', () {
    test('calcula pendentes futuras no ciclo excluindo ocorrências marcadas',
        () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 10, 9);
      const cutoff = 1;
      await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'A',
        'dia_do_mes': 20,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.insertRecurringTask({
        'valor': 7.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'B',
        'dia_do_mes': 5,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.insertRecurringTask({
        'valor': 3.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'C',
        'dia_do_mes': 25,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      final idD = await helper.insertRecurringTask({
        'valor': 4.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'D',
        'dia_do_mes': 28,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.insertRecurringTask({
        'valor': 2.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'E',
        'dia_do_mes': 15,
        'data_especifica': '2026-03-15',
        'ultimo_mes_processado': '',
      });
      await helper.insertRecurringTask({
        'valor': 100.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'F',
        'dia_do_mes': 15,
        'data_especifica': '2026-04-15',
        'ultimo_mes_processado': '',
      });

      final marked = await helper.marcarOcorrencia(idD, '2026-03-28');
      expect(marked, isTrue);
      expect(await helper.ocorrenciaProcessada(idD, '2026-03-28'), isTrue);

      final impacto = await helper.getImpactoContasFixasPendentes(
        DateTime(2026, 3, 1),
        DateTime(2026, 3, 31, 23, 59, 59),
        cutoff,
        agora: now,
      );
      // A: -10, C: +3, E: +2 => -5 (B passado, D marcado, F fora do ciclo).
      expect(impacto, -5.0);
    });
  });

  group('salvarMovimentoComRecorrencia', () {
    test('transação + tarefa + ocorrência atual são atómicas e evitam duplicação',
        () async {
      final helper = await openMemory();
      final now = DateTime(2026, 3, 10, 9);
      final txId = await helper.salvarMovimentoComRecorrencia(
        transacao: {
          'valor': 25.0,
          'tipo': 'Despesa',
          'categoria': 'Habitação',
          'descricao': 'Renda março',
          'data_efetiva': '2026-03-10T09:00:00.000',
        },
        tarefaRecorrente: {
          'valor': 25.0,
          'tipo': 'Despesa',
          'categoria': 'Habitação',
          'descricao': 'Renda',
          'dia_do_mes': 20,
          'data_especifica': null,
          'ultimo_mes_processado': '',
        },
        marcarOcorrenciaAtual: true,
        diaCorte: 1,
        agora: now,
      );
      expect(txId, greaterThan(0));

      final db = await helper.database;
      final task = await db.query('recurring_tasks');
      expect(task, hasLength(1));
      final taskId = task.first['id'] as int;
      expect(task.first['ultimo_mes_processado'], '2026-03-20');

      final occ = await db.query('recurring_occurrences');
      expect(occ, hasLength(1));
      expect(occ.first['task_id'], taskId);
      expect(occ.first['ocorrencia'], '2026-03-20');

      // Ao chegar o dia 20, o motor não duplica a ocorrência marcada.
      await helper.processarDespesasFixas(1, agora: DateTime(2026, 3, 20, 10));
      expect(await countRows(helper, 'transactions'), 1);
      expect(await countRows(helper, 'recurring_occurrences'), 1);
    });

    test('falha na tarefa reverte a transação manual', () async {
      final helper = await openMemory();
      await expectLater(
        helper.salvarMovimentoComRecorrencia(
          transacao: {
            'valor': 10.0,
            'tipo': 'Despesa',
            'categoria': 'Geral',
            'descricao': 'Manual',
            'data_efetiva': '2026-03-10T09:00:00.000',
          },
          tarefaRecorrente: {
            'valor': 10.0,
            'tipo': 'Despesa',
            'categoria': 'Geral',
            // 'descricao' em falta (NOT NULL) provoca exceção.
            'dia_do_mes': 20,
            'data_especifica': null,
            'ultimo_mes_processado': '',
          },
          marcarOcorrenciaAtual: true,
          diaCorte: 1,
          agora: DateTime(2026, 3, 10, 9),
        ),
        throwsA(anything),
      );
      expect(await countRows(helper, 'transactions'), 0);
      expect(await countRows(helper, 'recurring_tasks'), 0);
      expect(await countRows(helper, 'recurring_occurrences'), 0);
    });
  });
}
