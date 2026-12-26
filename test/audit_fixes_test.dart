import 'dart:io';

import 'package:app_fina/database_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Integration tests for the accounting-integrity audit fixes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late List<DatabaseHelper> helpers;

  setUp(() async {
    helpers = <DatabaseHelper>[];
    SharedPreferences.setMockInitialValues({});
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

  /// Legacy pre-v7 schema (v5/v6) without auto_gerado/auto_key.
  Future<void> criarSchemaPreV7(Database db) async {
    await db.execute('''
      CREATE TABLE transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        valor REAL NOT NULL,
        tipo TEXT NOT NULL,
        categoria TEXT NOT NULL,
        descricao TEXT,
        data_efetiva TEXT NOT NULL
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
    for (final cat in <String>['Geral', 'Saldo anterior']) {
      await db.insert(
        'categorias',
        {'nome': cat},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  group('N-01 — cycleOccurrence sem duplicação em fronteiras', () {
    test('cutoff 31 / dia 28 em Fev 2026: só gera em 28/Fev', () async {
      final helper = await openMemory();
      await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Dia 28',
        'dia_do_mes': 28,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });

      await helper.processarDespesasFixas(31, agora: DateTime(2026, 2, 27, 10));
      expect(await countRows(helper, 'transactions'), 0);
      expect(await countRows(helper, 'recurring_occurrences'), 0);

      await helper.processarDespesasFixas(31, agora: DateTime(2026, 2, 28, 10));
      await helper.processarDespesasFixas(31, agora: DateTime(2026, 2, 28, 11));

      final db = await helper.database;
      final tx = await db.query('transactions');
      expect(tx, hasLength(1));
      expect(tx.single['data_efetiva'], '2026-02-28T12:00:00.000');
      expect(tx.single['auto_key'], 'fixa:1:2026-02-28');
      expect(await countRows(helper, 'recurring_occurrences'), 1);
    });

    test('diversos cutoffs/dias/meses/bissexto: 1 por ocorrência real',
        () async {
      final cenarios =
          <({int cutoff, int dia, DateTime antes, DateTime noDia, DateTime esperado})>[
        (
          cutoff: 30,
          dia: 29,
          antes: DateTime(2026, 2, 27, 10),
          noDia: DateTime(2026, 2, 28, 10),
          esperado: DateTime(2026, 2, 28),
        ),
        (
          cutoff: 29,
          dia: 28,
          antes: DateTime(2026, 2, 27, 10),
          noDia: DateTime(2026, 2, 28, 10),
          esperado: DateTime(2026, 2, 28),
        ),
        (
          cutoff: 31,
          dia: 30,
          antes: DateTime(2026, 4, 29, 10),
          noDia: DateTime(2026, 4, 30, 10),
          esperado: DateTime(2026, 4, 30),
        ),
        (
          cutoff: 31,
          dia: 29,
          antes: DateTime(2024, 2, 28, 10),
          noDia: DateTime(2024, 2, 29, 10),
          esperado: DateTime(2024, 2, 29),
        ),
        (
          cutoff: 30,
          dia: 29,
          antes: DateTime(2024, 2, 28, 10),
          noDia: DateTime(2024, 2, 29, 10),
          esperado: DateTime(2024, 2, 29),
        ),
      ];

      for (final c in cenarios) {
        final helper = await openMemory();
        await helper.insertRecurringTask({
          'valor': 10.0,
          'tipo': 'Despesa',
          'categoria': 'Geral',
          'descricao': 'Caso ${c.cutoff}/${c.dia}',
          'dia_do_mes': c.dia,
          'data_especifica': null,
          'ultimo_mes_processado': '',
        });

        await helper.processarDespesasFixas(c.cutoff, agora: c.antes);
        expect(
          await countRows(helper, 'transactions'),
          0,
          reason: 'antes $c',
        );

        await helper.processarDespesasFixas(c.cutoff, agora: c.noDia);
        await helper.processarDespesasFixas(
          c.cutoff,
          agora: DateTime(c.noDia.year, c.noDia.month, c.noDia.day, 11),
        );

        final db = await helper.database;
        final tx = await db.query('transactions');
        expect(tx, hasLength(1), reason: 'cenário $c');
        final esperadoIso = DateTime(
          c.esperado.year,
          c.esperado.month,
          c.esperado.day,
          12,
        ).toIso8601String();
        expect(tx.single['data_efetiva'], esperadoIso, reason: 'cenário $c');
        expect(
          await countRows(helper, 'recurring_occurrences'),
          1,
          reason: 'cenário $c',
        );
      }
    });

    test('getContasFixasPendentes é consistente com ciclo sem ocorrência',
        () async {
      final helper = await openMemory();
      await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Dia 28',
        'dia_do_mes': 28,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });

      // Ciclo Jan31–Fev28 não tem ocorrência para o dia 28.
      final jan31 = await helper.getContasFixasPendentes(
        DateTime(2026, 1, 31),
        31,
        agora: DateTime(2026, 2, 27, 10),
      );
      expect(jan31.impactoCents, 0);

      // Ciclo Fev28–Mar31 tem uma ocorrência em 28/Fev (pendente a 27/Fev).
      final fev28 = await helper.getContasFixasPendentes(
        DateTime(2026, 2, 28),
        31,
        agora: DateTime(2026, 2, 27, 10),
      );
      expect(fev28.despesasPorCategoriaCents, {'Geral': 1000});
      expect(fev28.impactoCents, -1000);

      await helper.processarDespesasFixas(31, agora: DateTime(2026, 2, 28, 10));
      final depois = await helper.getContasFixasPendentes(
        DateTime(2026, 2, 28),
        31,
        agora: DateTime(2026, 2, 28, 11),
      );
      expect(depois.impactoCents, 0);
    });
  });

  group('N-02 — migração v5→v8 com diaCorte limitado', () {
    test('diaCorte 31: Fevereiro não transborda e semente é 28/Fev',
        () async {
      SharedPreferences.setMockInitialValues({'diaCorte': 31});
      final dir = await Directory.systemTemp.createTemp('o_meu_saldo_n02_');
      final dbPath = p.join(dir.path, 'v5.db');
      try {
        final v5 = await databaseFactoryFfi.openDatabase(
          dbPath,
          options: OpenDatabaseOptions(
            version: 5,
            onCreate: (db, _) async {
              await criarSchemaPreV7(db);
              Future<int> addTask(String desc, int dia) {
                return db.insert('recurring_tasks', {
                  'valor': 10.0,
                  'tipo': 'Despesa',
                  'categoria': 'Geral',
                  'descricao': desc,
                  'dia_do_mes': dia,
                  'data_especifica': null,
                  'ultimo_mes_processado': '2026-02',
                });
              }

              await addTask('Dia28', 28);
              await addTask('Dia30', 30);
              await addTask('Dia31', 31);
            },
          ),
        );
        await v5.close();

        final helper = await openFilePath(dbPath);
        final db = await helper.database;
        final tasks = await db.query('recurring_tasks', orderBy: 'id ASC');
        expect(tasks, hasLength(3));
        final occRows = await db.query('recurring_occurrences');
        expect(occRows, hasLength(3));
        for (final row in occRows) {
          expect(row['ocorrencia'], '2026-02-28');
        }
        for (final t in tasks) {
          final ultimo = t['ultimo_mes_processado'] as String?;
          expect(
            ultimo == null || !ultimo.startsWith('2026-03'),
            isTrue,
            reason: 'ultimo=$ultimo (não pode transbordar para Março)',
          );
        }

        // Motor não duplica no ciclo que contém 28/Fev.
        await helper.processarDespesasFixas(31, agora: DateTime(2026, 2, 28, 10));
        expect(await countRows(helper, 'transactions'), 0);
        expect(await countRows(helper, 'recurring_occurrences'), 3);
      } finally {
        for (final h in helpers) {
          await h.fecharConexaoParaTestes();
        }
        helpers.clear();
        if (dir.existsSync()) await dir.delete(recursive: true);
      }
    });

    test('diaCorte 30/29/31 em Fevereiro limitam corretamente e não duplicam',
        () async {
      final cenarios = <({int cutoff, int dia})>[
        (cutoff: 30, dia: 29),
        (cutoff: 30, dia: 30),
        (cutoff: 29, dia: 28),
        (cutoff: 29, dia: 29),
        (cutoff: 31, dia: 31),
      ];
      for (final c in cenarios) {
        SharedPreferences.setMockInitialValues({'diaCorte': c.cutoff});
        final dir = await Directory.systemTemp.createTemp('o_meu_saldo_n02c_');
        final dbPath = p.join(dir.path, 'v5.db');
        try {
          final v5 = await databaseFactoryFfi.openDatabase(
            dbPath,
            options: OpenDatabaseOptions(
              version: 5,
              onCreate: (db, _) async {
                await criarSchemaPreV7(db);
                await db.insert('recurring_tasks', {
                  'valor': 10.0,
                  'tipo': 'Despesa',
                  'categoria': 'Geral',
                  'descricao': 'T',
                  'dia_do_mes': c.dia,
                  'data_especifica': null,
                  'ultimo_mes_processado': '2026-02',
                });
              },
            ),
          );
          await v5.close();

          final helper = await openFilePath(dbPath);
          final db = await helper.database;
          final occRows = await db.query('recurring_occurrences');
          expect(occRows, hasLength(1), reason: 'cenário $c');
          expect(
            occRows.single['ocorrencia'],
            '2026-02-28',
            reason: 'cenário $c',
          );
          await helper.processarDespesasFixas(
            c.cutoff,
            agora: DateTime(2026, 3, 1, 10),
          );
          expect(
            await countRows(helper, 'transactions'),
            0,
            reason: 'cenário $c',
          );
        } finally {
          for (final h in helpers) {
            await h.fecharConexaoParaTestes();
          }
          helpers.clear();
          if (dir.existsSync()) await dir.delete(recursive: true);
        }
      }
    });
  });

  group('N-06 — deteção consistente de linhas derivadas', () {
    test('v6→v8 purga carry legado sem flags e preserva manual', () async {
      final dir = await Directory.systemTemp.createTemp('o_meu_saldo_n06_');
      final dbPath = p.join(dir.path, 'v6.db');
      try {
        final v6 = await databaseFactoryFfi.openDatabase(
          dbPath,
          options: OpenDatabaseOptions(
            version: 6,
            onCreate: (db, _) async {
              await criarSchemaPreV7(db);
              Future<void> add({
                required double valor,
                required String tipo,
                required String categoria,
                required String descricao,
                required String data,
              }) {
                return db.insert('transactions', {
                  'valor': valor,
                  'tipo': tipo,
                  'categoria': categoria,
                  'descricao': descricao,
                  'data_efetiva': data,
                });
              }

              await add(
                valor: 100.0,
                tipo: 'Receita',
                categoria: 'Geral',
                descricao: 'Manual',
                data: '2026-01-10T12:00:00.000',
              );
              await add(
                valor: 30.0,
                tipo: 'Receita',
                categoria: 'Saldo anterior',
                descricao: 'Saldo anterior',
                data: '2026-02-01T00:00:00.000',
              );
              await add(
                valor: 40.0,
                tipo: 'Despesa',
                categoria: 'Saldo anterior',
                descricao: 'Saldo anterior',
                data: '2026-02-01T00:00:00.000',
              );
              await add(
                valor: 5.0,
                tipo: 'Despesa',
                categoria: 'Saldo anterior',
                descricao: 'Ajuste manual',
                data: '2026-01-15T12:00:00.000',
              );
            },
          ),
        );
        await v6.close();

        final helper = await openFilePath(dbPath);
        final db = await helper.database;
        final rows = await db.query('transactions', orderBy: 'id ASC');
        expect(rows, hasLength(2));
        expect(
          rows.map((r) => r['descricao']).toSet(),
          {'Manual', 'Ajuste manual'},
        );
        expect(
          rows.any((r) => (r['auto_gerado'] as num?)?.toInt() == 1),
          isFalse,
        );
      } finally {
        for (final h in helpers) {
          await h.fecharConexaoParaTestes();
        }
        helpers.clear();
        if (dir.existsSync()) await dir.delete(recursive: true);
      }
    });

    test('processarSaldosAnteriores ignora/apaga carry legado sem flags',
        () async {
      final helper = await openMemory();
      final db = await helper.database;
      final now = DateTime(2026, 3, 20, 10);

      await helper.insertTransaction({
        'valor': 1000.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'Salário Janeiro',
        'data_efetiva': '2026-01-10T12:00:00.000',
      });
      // Stale auto_gerado=1 sem auto_key (antes seria contado como real).
      await db.insert('transactions', {
        'valor': 500.0,
        'tipo': 'Receita',
        'categoria': 'Lazer',
        'descricao': 'Antigo auto',
        'data_efetiva': '2026-02-05T12:00:00.000',
        'auto_gerado': 1,
      });
      // Carry legado sem flags (categoria e descrição "Saldo anterior").
      await db.insert('transactions', {
        'valor': 700.0,
        'tipo': 'Receita',
        'categoria': 'Saldo anterior',
        'descricao': 'Saldo anterior',
        'data_efetiva': '2026-02-06T12:00:00.000',
        'auto_gerado': 0,
      });
      // Manual na categoria (descrição diferente) preservado.
      await db.insert('transactions', {
        'valor': 50.0,
        'tipo': 'Despesa',
        'categoria': 'Saldo anterior',
        'descricao': 'Ajuste manual',
        'data_efetiva': '2026-02-07T12:00:00.000',
        'auto_gerado': 0,
      });

      await helper.processarSaldosAnteriores(1, agora: now);
      await helper.processarSaldosAnteriores(1, agora: now);

      final carries = await db.query(
        'transactions',
        where: "auto_key LIKE 'saldo:%'",
        orderBy: 'auto_key ASC',
      );
      expect(carries, hasLength(2));
      final porKey = {
        for (final r in carries) r['auto_key'] as String: r,
      };
      expect(porKey['saldo:2026-02-01']!['valor'], 1000.0);
      expect(porKey['saldo:2026-03-01']!['valor'], 950.0);
      expect(
        await countRows(
          helper,
          'transactions',
          where: "descricao = 'Antigo auto'",
        ),
        0,
      );
      expect(
        await countRows(
          helper,
          'transactions',
          where: "descricao = 'Ajuste manual'",
        ),
        1,
      );
      expect(await countRows(helper, 'transactions'), 4);
    });
  });

  group('N-07 — edição de data_especifica e mensal→específica', () {
    test('marcador sem transação: nova data gera exatamente um movimento',
        () async {
      final helper = await openMemory();
      final taskId = await helper.criarTarefaRecorrente(
        tarefa: {
          'valor': 50.0,
          'tipo': 'Despesa',
          'categoria': 'Saúde',
          'descricao': 'Consulta',
          'dia_do_mes': 10,
          'data_especifica': '2026-05-10',
          'ultimo_mes_processado': '',
        },
        ocorrenciaKey: '2026-05-10',
        incluirTransacaoNaOcorrencia: false,
        agora: DateTime(2026, 5, 1, 9),
      );
      expect(await countRows(helper, 'transactions'), 0);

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
      await helper.processarDespesasFixas(1, agora: DateTime(2026, 5, 20, 9));

      final db = await helper.database;
      final tx = await db.query('transactions');
      expect(tx, hasLength(1));
      expect(tx.single['data_efetiva'], '2026-05-12T12:00:00.000');
      expect(tx.single['auto_key'], 'fixa:$taskId:2026-05-12');
      final occ = await db.query('recurring_occurrences');
      expect(occ, hasLength(1));
      expect(occ.single['ocorrencia'], '2026-05-12');
    });

    test('mensal→data específica após processado gera no novo dia', () async {
      final helper = await openMemory();
      final taskId = await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Mensal',
        'dia_do_mes': 5,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await helper.processarDespesasFixas(1, agora: DateTime(2026, 3, 10, 9));
      expect(await countRows(helper, 'transactions'), 1);

      await helper.updateRecurringTask({
        'id': taskId,
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Mensal',
        'dia_do_mes': 5,
        'data_especifica': '2026-03-15',
        'ultimo_mes_processado': '2026-03-05',
      });
      await helper.processarDespesasFixas(1, agora: DateTime(2026, 3, 20, 9));

      final db = await helper.database;
      final especifica = await db.query(
        'transactions',
        where: "data_efetiva = '2026-03-15T12:00:00.000'",
      );
      expect(especifica, hasLength(1));
      expect(
        await countRows(
          helper,
          'recurring_occurrences',
          where: "ocorrencia = '2026-03-15'",
        ),
        1,
      );
    });
  });
}
