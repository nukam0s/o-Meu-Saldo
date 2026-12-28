import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'utils/category_matcher.dart' as matcher;
import 'utils/csv_backup.dart';
import 'utils/cycle_math.dart' as cycle;
import 'utils/money.dart' as money;
import 'utils/transaction_rules.dart';

/// Lançada ao tentar editar ou apagar uma linha derivada de "Saldo anterior"
/// (`auto_gerado = 1` ou `auto_key LIKE 'saldo:%'`).
class DerivedCarryException implements Exception {
  const DerivedCarryException(this.id);

  final int id;

  @override
  String toString() =>
      'Este movimento é gerado automaticamente (Saldo anterior) e não pode '
      'ser editado nem apagado.';
}

/// Resumo em cêntimos das contas fixas pendentes num ciclo.
class ContasFixasPendentesResumo {
  const ContasFixasPendentesResumo({
    required this.despesasPorCategoriaCents,
    required this.outrasImpactoCents,
  });

  /// Despesas fixas pendentes agrupadas por categoria (cêntimos positivos).
  final Map<String, int> despesasPorCategoriaCents;

  /// Impacto líquido das pendentes que não são despesas de categoria:
  /// Receita `+`, Poupança `-`, Retirar Poupança `+`.
  final int outrasImpactoCents;

  int get despesasTotalCents =>
      despesasPorCategoriaCents.values.fold<int>(0, (a, b) => a + b);

  /// Impacto líquido total no saldo (mesma semântica do método legado).
  int get impactoCents => outrasImpactoCents - despesasTotalCents;
}

/// Lançada por [DatabaseHelper.deleteCategory] quando a categoria ainda está
/// referenciada por transações ou tarefas recorrentes.
class CategoryInUseException implements Exception {
  CategoryInUseException(
    this.categoria, {
    this.transacoes = 0,
    this.tarefas = 0,
  });

  final String categoria;
  final int transacoes;
  final int tarefas;

  @override
  String toString() =>
      'A categoria "$categoria" está em uso e não pode ser apagada.';
}

/// Assinatura mínima de abertura de BD usada para injetar
/// `sqflite_common_ffi` nos testes, sem efeitos secundários de produção.
typedef DatabaseTestOpener = Future<Database> Function(
  int version,
  Future<void> Function(Database db, int version) onCreate,
  Future<void> Function(Database db, int oldVersion, int newVersion) onUpgrade,
);

class DatabaseHelper {
  // ------------------------------------------------------------------
  // MULTI-PERFIL: uma instância por ficheiro de base de dados.
  // O 'financas.db' original é o perfil principal; perfis adicionais
  // usam 'perfil_<id>.db'. Isolamento físico total entre perfis.
  // ------------------------------------------------------------------
  static final Map<String, DatabaseHelper> _instances = {};

  /// Ficheiros eliminados definitivamente durante a sessão: impedem que uma
  /// chamada tardia a [instanceFor]/[instance] recrie a BD eliminada.
  static final Set<String> _dbFilesEliminados = {};

  /// Ficheiro do perfil ativo. Padrão 'financas.db' (retrocompatível).
  static String _dbFileAtivo = 'financas.db';

  static const int _schemaVersion = 8;

  static const String _protectedCategoryGeral = 'Geral';
  static const String _protectedCategorySaldoAnterior = 'Saldo anterior';
  static const String _protectedWord = 'saldo';

  final String dbFile;
  final DatabaseTestOpener? _testOpener;
  Database? _database;
  Future<Database>? _dbFuture;

  /// Fila por instância que serializa operações compostas (processamento de
  /// saldos/despesas fixas, upserts, limpezas). Evita corridas entre chamadas
  /// concorrentes no mesmo perfil.
  Future<void> _writeQueue = Future<void>.value();

  /// Ciclo de vida da ligação: durante [fechar] rejeitam-se novas operações
  /// e, depois de fechada, qualquer operação na instância falha em vez de
  /// reabrir/escrever numa BD que pode estar a ser eliminada.
  bool _fechando = false;
  bool _encerrado = false;
  bool _executandoSerializada = false;

  DatabaseHelper._(this.dbFile, [this._testOpener]);

  /// Cria uma instância isolada para testes (sem registo estático nem
  /// caminho de produção). O [opener] recebe a versão e os callbacks de
  /// criação/upgrade para abrir a BD (ex.: `databaseFactoryFfi`).
  @visibleForTesting
  factory DatabaseHelper.forTesting(DatabaseTestOpener opener) {
    return DatabaseHelper._(':memory:test', opener);
  }

  /// Alias retrocompatível: encaminha sempre para o perfil ativo.
  /// Todas as chamadas existentes `DatabaseHelper.instance.x` continuam a
  /// funcionar, agora a operar sobre os dados do perfil ativo.
  static DatabaseHelper get instance => instanceFor(_dbFileAtivo);

  /// Instância ligada a um ficheiro de perfil específico.
  static DatabaseHelper instanceFor(String dbFile) {
    if (_dbFilesEliminados.contains(dbFile)) {
      // Devolve uma instância já encerrada: qualquer operação falha em vez
      // de voltar a criar/escrever numa BD que foi eliminada.
      final encerrada = DatabaseHelper._(dbFile);
      encerrada._encerrado = true;
      return encerrada;
    }
    return _instances.putIfAbsent(dbFile, () => DatabaseHelper._(dbFile));
  }

  /// Define o ficheiro do perfil ativo (chamado pelo ProfileService
  /// ao arrancar e ao trocar de perfil).
  static void definirPerfilAtivo(String dbFile) {
    _dbFileAtivo = dbFile;
  }

  /// Fecha e remove da cache a ligação de um perfil
  /// (chamado antes de apagar o ficheiro na eliminação de perfil).
  ///
  /// Drena a fila de escritas pendentes antes de fechar e marca a instância
  /// como encerrada, impedindo que operações capturadas sobre o perfil
  /// eliminado continuem a escrever depois do fecho.
  static Future<void> fechar(String dbFile) async {
    final inst = _instances.remove(dbFile);
    if (inst == null) return;

    inst._fechando = true;

    // Deixa terminar operações já em fila (ex.: transações em curso).
    try {
      await inst._writeQueue;
    } catch (_) {
      // Erros das operações em fila são entregues aos seus callers.
    }

    // Se existir uma abertura em curso, aguarda-a para a fechar em seguida.
    final pending = inst._dbFuture;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {
        // Se a abertura falhou, não há ligação a fechar.
      }
    }

    inst._encerrado = true;
    final db = inst._database;
    inst._database = null;
    inst._dbFuture = null;
    if (db != null && db.isOpen) await db.close();
  }

  /// Fecha a ligação e marca o ficheiro como eliminado de forma permanente
  /// na sessão (usado antes de apagar a BD de um perfil eliminado). A partir
  /// daqui qualquer acesso tardio falha em vez de recriar o ficheiro.
  static Future<void> eliminarLigacao(String dbFile) async {
    _dbFilesEliminados.add(dbFile);
    await fechar(dbFile);
  }

  /// Permite reabrir um ficheiro marcado por [eliminarLigacao] quando a
  /// eliminação falhou antes de o ficheiro ser realmente apagado.
  static void permitirReabertura(String dbFile) {
    _dbFilesEliminados.remove(dbFile);
  }

  /// Fecha todas as ligações em cache e repõe o alias do perfil ativo.
  /// Uso exclusivo em testes (chamado por [ProfileService.resetParaTestes]).
  static Future<void> fecharTodasAsLigacoesParaTestes() async {
    final ficheiros = _instances.keys.toList();
    for (final ficheiro in ficheiros) {
      await fechar(ficheiro);
    }
    _dbFilesEliminados.clear();
    _dbFileAtivo = 'financas.db';
  }

  /// Fecha a ligação desta instância (usado em testes).
  @visibleForTesting
  Future<void> fecharConexaoParaTestes() async {
    _fechando = true;
    try {
      await _writeQueue;
    } catch (_) {
      // Ignora erros pendentes em testes.
    }
    final db = _database;
    _database = null;
    _dbFuture = null;
    if (db != null && db.isOpen) await db.close();
    _fechando = false;
    _encerrado = false;
    _executandoSerializada = false;
  }

  Future<Database> get database {
    if (_encerrado || (_fechando && !_executandoSerializada)) {
      return Future<Database>.error(
        StateError('A base de dados "$dbFile" foi encerrada.'),
      );
    }
    final current = _database;
    if (current != null && current.isOpen) {
      return Future<Database>.value(current);
    }
    final pending = _dbFuture;
    if (pending != null) return pending;
    final future = _openDatabaseInternal();
    _dbFuture = future;
    return future;
  }

  Future<Database> _openDatabaseInternal() async {
    try {
      final db = await _initDB(dbFile);
      _database = db;
      return db;
    } finally {
      _dbFuture = null;
    }
  }

  Future<Database> _initDB(String filePath) async {
    final opener = _testOpener;
    if (opener != null) {
      return await opener(_schemaVersion, _createDB, _upgradeDB);
    }
    // Rede de segurança: caminho vazio resolveria para a própria PASTA de
    // bases de dados → SQLITE_CANTOPEN ("Is a directory"). Nesse caso cai
    // no ficheiro original.
    final ficheiro = filePath.trim().isEmpty ? 'financas.db' : filePath;
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, ficheiro);

    return await openDatabase(
      path,
      version: _schemaVersion,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
    );
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        valor REAL NOT NULL,
        tipo TEXT NOT NULL,
        categoria TEXT NOT NULL,
        descricao TEXT,
        data_efetiva TEXT NOT NULL,
        auto_gerado INTEGER DEFAULT 0,
        auto_key TEXT
      )
    ''');
    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_transactions_auto_key
      ON transactions(auto_key) WHERE auto_key IS NOT NULL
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
    await db.execute('''
      CREATE TABLE recurring_occurrences (
        task_id INTEGER NOT NULL,
        ocorrencia TEXT NOT NULL,
        created_at TEXT NOT NULL,
        PRIMARY KEY(task_id, ocorrencia)
      )
    ''');

    final categoriasBase = <String>[
      'Geral',
      'Supermercado',
      'Habitação',
      'Veículo',
      'Restauração',
      'Lazer',
      'Saúde',
      'Compras',
      'Ordenado',
      'Saldo anterior',
    ];
    for (final cat in categoriasBase) {
      await db.insert(
        'categorias',
        {'nome': cat},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  Future<void> _upgradeDB(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE categorias (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          nome TEXT NOT NULL UNIQUE
        )
      ''');
      final categoriasBase = <String>[
        'Geral',
        'Supermercado',
        'Habitação',
        'Veículo',
        'Restauração',
        'Lazer',
        'Saúde',
        'Compras',
        'Ordenado',
      ];
      for (final cat in categoriasBase) {
        await db.insert(
          'categorias',
          {'nome': cat},
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    }
    if (oldVersion < 3) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS recurring_tasks (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          valor REAL NOT NULL,
          tipo TEXT NOT NULL,
          categoria TEXT NOT NULL,
          descricao TEXT NOT NULL,
          dia_do_mes INTEGER NOT NULL,
          ultimo_mes_processado TEXT
        )
      ''');
    }
    if (oldVersion < 4) {
      if (!await _tableHasColumn(db, 'categorias', 'limite')) {
        await db.execute(
          'ALTER TABLE categorias ADD COLUMN limite REAL DEFAULT 0.0',
        );
      }
    }
    if (oldVersion < 5) {
      if (!await _tableHasColumn(db, 'recurring_tasks', 'data_especifica')) {
        await db.execute(
          'ALTER TABLE recurring_tasks ADD COLUMN data_especifica TEXT',
        );
      }
    }
    if (oldVersion < 6) {
      // Migração: converte ultimo_mes_processado de chave de calendário
      // "YYYY-MM" para chave de ciclo "YYYY-MM-DD" (inicio do ciclo baseado
      // no diaCorte).
      //
      // Fonte do diaCorte: chave global legada (utilizadores antigos) ou,
      // se já migrada, a chave prefixada do perfil correspondente. Nunca
      // quebra utilizadores existentes cujo legado já foi removido.
      var diaCorte = 1;
      try {
        final prefs = await SharedPreferences.getInstance();
        diaCorte = _diaCorteParaMigracaoV6(prefs) ?? 1;
      } catch (_) {
        diaCorte = 1;
      }
      final tarefas = await db.query('recurring_tasks');
      for (final t in tarefas) {
        final ultimoMes = t['ultimo_mes_processado'] as String?;
        final diaRaw = t['dia_do_mes'];
        final diaDoMes =
            diaRaw is num ? diaRaw.toInt() : int.tryParse('$diaRaw') ?? 1;
        final dataEspecifica = t['data_especifica'] as String?;
        // Dados com data específica já usam formato YYYY-MM-DD — manter
        if (dataEspecifica != null &&
            dataEspecifica.isNotEmpty &&
            ultimoMes == dataEspecifica) {
          continue;
        }
        // Converter "YYYY-MM" → ciclo key "YYYY-MM-DD"
        if (ultimoMes != null && ultimoMes.length == 7) {
          try {
            final partes = ultimoMes.split('-');
            final ano = int.parse(partes[0]);
            final mes = int.parse(partes[1]);
            // Determinar o início do ciclo que continha esse mês.
            // clampedDate evita overflow (ex.: diaCorte 31 em Fevereiro
            // daria DateTime(2026, 2, 31) → 3 de Março).
            final DateTime inicioDoCiclo;
            if (diaDoMes >= diaCorte) {
              inicioDoCiclo = cycle.clampedDate(ano, mes, diaCorte);
            } else {
              inicioDoCiclo = cycle.clampedDate(ano, mes - 1, diaCorte);
            }
            final novoKey = cycle.dateKey(inicioDoCiclo);
            await db.update(
              'recurring_tasks',
              {'ultimo_mes_processado': novoKey},
              where: 'id = ?',
              whereArgs: [t['id']],
            );
          } catch (_) {
            // Ignora valores legados inválidos.
          }
        }
      }
    }
    if (oldVersion < 7) {
      if (!await _tableHasColumn(db, 'transactions', 'auto_gerado')) {
        await db.execute(
          'ALTER TABLE transactions ADD COLUMN auto_gerado INTEGER DEFAULT 0',
        );
      }
      await db.insert(
        'categorias',
        {'nome': _protectedCategorySaldoAnterior},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
    if (oldVersion < 8) {
      await _migrateToV8(db);
    }
  }

  Future<bool> _tableHasColumn(
    DatabaseExecutor db,
    String table,
    String column,
  ) async {
    final rows = await db.rawQuery('PRAGMA table_info($table)');
    for (final row in rows) {
      if (row['name'] == column) return true;
    }
    return false;
  }

  Future<void> _migrateToV8(Database db) async {
    if (!await _tableHasColumn(db, 'transactions', 'auto_key')) {
      await db.execute('ALTER TABLE transactions ADD COLUMN auto_key TEXT');
    }

    // Só o arrastamento automático de "Saldo anterior" usava auto_gerado = 1
    // (despesas fixas nunca o definiam). Purgar todas essas linhas remove
    // saldos antigos, renomeados por aprendizagem retroativa ou corrompidos;
    // serão regeneradas de forma limpa no próximo processarSaldosAnteriores().
    // Inclui o padrão legado sem flags (categoria e descrição ambas "Saldo
    // anterior") via [kDerivedCarrySql]; movimentos manuais na categoria com
    // outra descrição são preservados.
    final hasAutoGerado =
        await _tableHasColumn(db, 'transactions', 'auto_gerado');
    await db.delete(
      'transactions',
      where: hasAutoGerado
          ? kDerivedCarrySql
          : "auto_key LIKE 'saldo:%' OR "
              "(TRIM(COALESCE(categoria, '')) = 'Saldo anterior' AND "
              "LOWER(TRIM(COALESCE(descricao, ''))) = 'saldo anterior')",
    );

    await db.execute('''
      CREATE UNIQUE INDEX IF NOT EXISTS idx_transactions_auto_key
      ON transactions(auto_key) WHERE auto_key IS NOT NULL
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS recurring_occurrences (
        task_id INTEGER NOT NULL,
        ocorrencia TEXT NOT NULL,
        created_at TEXT NOT NULL,
        PRIMARY KEY(task_id, ocorrencia)
      )
    ''');

    // Semear ocorrências a partir dos marcadores legados para não gerar
    // duplicados depois do upgrade. A coluna ultimo_mes_processado mantém-se.
    final tasks = await db.query('recurring_tasks');
    final createdAt = DateTime.now().toIso8601String();
    for (final t in tasks) {
      final idRaw = t['id'];
      if (idRaw is! num) continue;
      final diaRaw = t['dia_do_mes'];
      final diaDoMes =
          diaRaw is num ? diaRaw.toInt() : int.tryParse('$diaRaw') ?? 1;
      await _seedLegacyOccurrence(
        db,
        taskId: idRaw.toInt(),
        dataEspecifica: t['data_especifica'] as String?,
        diaDoMes: diaDoMes,
        ultimoMesProcessado: t['ultimo_mes_processado'] as String?,
        createdAt: createdAt,
      );
    }
  }

  /// Insere uma ocorrência em [recurring_occurrences] a partir de um marcador
  /// legado em `recurring_tasks.ultimo_mes_processado`.
  ///
  /// - tarefa com `data_especifica` e `ultimo` não vazio → marca a data
  ///   específica;
  /// - `ultimo` no formato `YYYY-MM-DD` (início de ciclo legado ou data de
  ///   ocorrência) → `cycleOccurrence(ultimo, diaDoMes)`;
  /// - `ultimo` no formato `YYYY-MM` (marcador mensal do formulário antigo)
  ///   → dia da tarefa nesse mês, limitado ao tamanho do mês;
  /// - valores inválidos/vazios são ignorados.
  Future<void> _seedLegacyOccurrence(
    DatabaseExecutor executor, {
    required int taskId,
    required String? dataEspecifica,
    required int diaDoMes,
    required String? ultimoMesProcessado,
    required String createdAt,
  }) async {
    final ultimo = ultimoMesProcessado?.trim() ?? '';
    if (ultimo.isEmpty) return;

    final diaTarefa = diaDoMes < 1 ? 1 : (diaDoMes > 31 ? 31 : diaDoMes);
    final dataEsp = dataEspecifica?.trim() ?? '';
    String? occurrenceKey;

    if (dataEsp.isNotEmpty) {
      final parsed = cycle.tryParseDbDate(dataEsp);
      if (parsed != null) {
        occurrenceKey = cycle.dateKey(cycle.dateOnly(parsed));
      }
    } else {
      final parsedDate = cycle.tryParseDateKey(ultimo);
      if (parsedDate != null) {
        var occ = cycle.cycleOccurrence(parsedDate, diaTarefa);
        if (occ == null) {
          // A ocorrência deste ciclo cai na fronteira do ciclo seguinte
          // (mês curto limitado): marcar a ocorrência real seguinte para
          // não duplicar no primeiro arranque.
          final proximoInicio =
              cycle.nextCycleStart(parsedDate, parsedDate.day);
          occ = cycle.cycleOccurrence(proximoInicio, diaTarefa);
        }
        if (occ != null) occurrenceKey = cycle.dateKey(occ);
      } else {
        final parsedMonth = cycle.tryParseYearMonth(ultimo);
        if (parsedMonth != null) {
          final last = cycle.daysInMonth(parsedMonth.year, parsedMonth.month);
          final day = diaTarefa > last ? last : diaTarefa;
          occurrenceKey = cycle.dateKey(
            DateTime(parsedMonth.year, parsedMonth.month, day),
          );
        }
      }
    }

    if (occurrenceKey == null) return;
    await executor.insert(
      'recurring_occurrences',
      {
        'task_id': taskId,
        'ocorrencia': occurrenceKey,
        'created_at': createdAt,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  /// Serializa operações compostas numa fila por instância.
  Future<T> _serialize<T>(Future<T> Function() action) {
    if (_fechando || _encerrado) {
      return Future<T>.error(
        StateError('A base de dados "$dbFile" foi encerrada.'),
      );
    }
    final completer = Completer<T>();
    _writeQueue = _writeQueue.then((_) async {
      if (_encerrado) {
        completer.completeError(
          StateError('A base de dados "$dbFile" foi encerrada.'),
        );
        return;
      }
      _executandoSerializada = true;
      try {
        final result = await action();
        completer.complete(result);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      } finally {
        _executandoSerializada = false;
      }
    });
    return completer.future;
  }

  /// Resolve o diaCorte para a migração de esquema v5→v6 sem depender de
  /// APIs de serviços: prefere a chave legada, cai para a chave prefixada
  /// do perfil (ou única prefixada existente, no caso do principal).
  int? _diaCorteParaMigracaoV6(SharedPreferences prefs) {
    final legado = prefs.get('diaCorte');
    if (legado is num) return legado.toInt();

    final match = RegExp(r'^perfil_(\d+)\.db$').firstMatch(dbFile);
    if (match != null) {
      final valor = prefs.get('perfil_${match.group(1)}_diaCorte');
      if (valor is num) return valor.toInt();
      return null;
    }

    // 'financas.db' (principal): se só existir uma chave prefixada de
    // diaCorte, corresponde ao perfil principal.
    final prefixadas = prefs
        .getKeys()
        .where((k) => k.startsWith('perfil_') && k.endsWith('_diaCorte'))
        .toList();
    if (prefixadas.length == 1) {
      final valor = prefs.get(prefixadas.first);
      if (valor is num) return valor.toInt();
    }
    return null;
  }

  Map<String, dynamic> _normalizeTransactionRow(Map<String, dynamic> row) {
    final values = Map<String, dynamic>.from(row);
    if (values.containsKey('valor')) {
      values['valor'] = money.normalizeMoneyValue(values['valor']);
    }
    return values;
  }

  Map<String, dynamic> _normalizeRecurringRow(Map<String, dynamic> row) {
    final values = Map<String, dynamic>.from(row);
    if (values.containsKey('valor')) {
      values['valor'] = money.normalizeMoneyValue(values['valor']);
    }
    final dia = values['dia_do_mes'];
    if (dia is num) {
      values['dia_do_mes'] = dia.toInt();
    } else if (dia is String) {
      final parsed = int.tryParse(dia.trim());
      if (parsed != null) values['dia_do_mes'] = parsed;
    }
    return values;
  }

  Map<int, Set<String>> _occurrencesByTask(
    List<Map<String, dynamic>> rows,
  ) {
    final result = <int, Set<String>>{};
    for (final row in rows) {
      final taskIdRaw = row['task_id'];
      final ocorrenciaRaw = row['ocorrencia'];
      if (taskIdRaw is! num || ocorrenciaRaw is! String) continue;
      result
          .putIfAbsent(taskIdRaw.toInt(), () => <String>{})
          .add(ocorrenciaRaw);
    }
    return result;
  }

  /// True when any recorded occurrence key falls inside `[cycleStart,
  /// nextCycleStart)` for the given cutoff.
  bool _hasOccurrenceInCycle(
    Set<String> keys,
    DateTime cycleStartDate,
    int diaCorte,
  ) {
    if (keys.isEmpty) return false;
    final start = cycle.dateOnly(cycleStartDate);
    final endExclusive = cycle.nextCycleStart(start, diaCorte);
    for (final key in keys) {
      final parsed = cycle.tryParseDateKey(key);
      if (parsed == null) continue;
      if (!parsed.isBefore(start) && parsed.isBefore(endExclusive)) {
        return true;
      }
    }
    return false;
  }

  Future<Map<String, dynamic>?> _getTransactionRow(
    DatabaseExecutor executor,
    int id,
  ) async {
    final rows = await executor.query(
      'transactions',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<bool> _isDerivedCarryId(
    DatabaseExecutor executor,
    int id,
  ) async {
    final row = await _getTransactionRow(executor, id);
    if (row == null) return false;
    return isDerivedCarryRow(row);
  }

  bool _legacyMarkerIndicatesProcessed({
    required String ultimoMesProcessado,
    required String dataEspecifica,
    required DateTime occurrence,
    DateTime? cycleStartRef,
  }) {
    final ultimo = ultimoMesProcessado.trim();
    if (ultimo.isEmpty) return false;
    final occurrenceKey = cycle.dateKey(occurrence);

    if (dataEspecifica.trim().isNotEmpty) {
      if (ultimo == dataEspecifica.trim() || ultimo == occurrenceKey) {
        return true;
      }
      final parsed = cycle.tryParseDbDate(ultimo);
      return parsed != null &&
          cycle.dateKey(cycle.dateOnly(parsed)) == occurrenceKey;
    }

    if (cycleStartRef != null && ultimo == cycle.dateKey(cycleStartRef)) {
      return true;
    }
    if (ultimo == occurrenceKey) return true;

    final parsedMonth = cycle.tryParseYearMonth(ultimo);
    if (parsedMonth != null &&
        parsedMonth.year == occurrence.year &&
        parsedMonth.month == occurrence.month) {
      return true;
    }
    return false;
  }

  /// Apaga TODOS os dados do perfil ativo (transações, ocorrências, tarefas
  /// recorrentes, dicionário e categorias), numa única transação.
  ///
  /// As categorias protegidas `Geral` e `Saldo anterior` são sempre semeadas
  /// de novo para a UI nunca ficar sem as categorias base.
  Future<void> limparDadosDoPerfil() {
    return _serialize(() async {
      final db = await database;
      await db.transaction((txn) async {
        await txn.delete('transactions');
        await txn.delete('recurring_occurrences');
        await txn.delete('recurring_tasks');
        await txn.delete('dictionary');
        await txn.delete('categorias');
        await txn.insert('categorias', {
          'nome': _protectedCategoryGeral,
          'limite': 0.0,
        });
        await txn.insert('categorias', {
          'nome': _protectedCategorySaldoAnterior,
          'limite': 0.0,
        });
      });
    });
  }

  /// Processa o arrastamento de saldo entre ciclos.
  ///
  /// Calcula o saldo final de cada ciclo e insere uma transação automática
  /// de "Saldo anterior" no ciclo seguinte. Retroativo, transacional e
  /// idempotente. Os saldos são calculados em cêntimos inteiros. As linhas
  /// derivadas são identificadas por `auto_key = 'saldo:<yyyy-MM-dd>'`.
  ///
  /// [agora] permite injetar o relógio em testes (omissão: DateTime.now()).
  Future<void> processarSaldosAnteriores(int diaCorte, {DateTime? agora}) {
    return _serialize(() async {
      final db = await database;
      final now = agora ?? DateTime.now();

      await db.transaction((txn) async {
        // Apaga apenas linhas derivadas (nunca movimentos manuais na
        // categoria "Saldo anterior" com outra descrição). Predicado
        // partilhado com a UI/CSV/migração v8 ([kDerivedCarrySql]).
        await txn.delete(
          'transactions',
          where: kDerivedCarrySql,
        );

        final rows = await txn.query(
          'transactions',
          where: kNotDerivedCarrySql,
          orderBy: 'data_efetiva ASC',
        );
        if (rows.isEmpty) return;

        final rawByCycle = <String, int>{};
        final txStarts = <DateTime>[];
        var hasValidDate = false;

        for (final row in rows) {
          final dataRaw = row['data_efetiva'];
          if (dataRaw is! String) continue;
          final parsed = cycle.tryParseDbDate(dataRaw);
          if (parsed == null) continue;

          hasValidDate = true;
          final start = cycle.cycleStart(parsed, diaCorte);
          final key = cycle.dateKey(start);
          final tipo = row['tipo'];
          final cents = money.centsFromDb(row['valor']);

          var signedCents = 0;
          switch (tipo) {
            case 'Receita':
              signedCents = cents;
              break;
            case 'Despesa':
              signedCents = -cents;
              break;
            case 'Poupança':
              signedCents = -cents;
              break;
            case 'Retirar Poupança':
              signedCents = cents;
              break;
          }

          rawByCycle[key] = (rawByCycle[key] ?? 0) + signedCents;
          txStarts.add(start);
        }

        if (!hasValidDate) return;

        final currentStart = cycle.cycleStart(now, diaCorte);
        var minStart = currentStart;
        var maxStart = currentStart;
        for (final start in txStarts) {
          if (start.isBefore(minStart)) minStart = start;
          if (start.isAfter(maxStart)) maxStart = start;
        }

        final starts = cycle.cycleStartsBetween(minStart, maxStart, diaCorte);
        var saldoArrastadoCents = 0; // cêntimos

        for (final start in starts) {
          final key = cycle.dateKey(start);
          final rawCents = rawByCycle[key] ?? 0;
          final saldoFinalCents = saldoArrastadoCents + rawCents;

          if (saldoArrastadoCents != 0) {
            final tipo = saldoArrastadoCents > 0 ? 'Receita' : 'Despesa';
            await txn.insert(
              'transactions',
              {
                'valor': money.dbValueFromCents(saldoArrastadoCents.abs()),
                'tipo': tipo,
                'categoria': _protectedCategorySaldoAnterior,
                'descricao': _protectedCategorySaldoAnterior,
                'data_efetiva':
                    DateTime(start.year, start.month, start.day)
                        .toIso8601String(),
                'auto_gerado': 1,
                'auto_key': 'saldo:$key',
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }

          saldoArrastadoCents = saldoFinalCents;
        }
      });
    });
  }

  /// Processa as tarefas recorrentes pendentes com idempotência por
  /// ocorrência (`recurring_occurrences`).
  ///
  /// Para tarefas com `data_especifica`, a ocorrência é essa data (se já
  /// chegou). Para tarefas mensais, é calculada no ciclo corrente com
  /// [cycle.cycleOccurrence]. A inserção da ocorrência e da transação é
  /// atómica na mesma transação SQLite.
  ///
  /// [agora] permite injetar o relógio em testes (omissão: DateTime.now()).
  Future<void> processarDespesasFixas(int diaCorte, {DateTime? agora}) {
    return _serialize(() async {
      final db = await database;
      final now = agora ?? DateTime.now();
      final today = cycle.dateOnly(now);

      await db.transaction((txn) async {
        final tarefas = await txn.query('recurring_tasks');
        final occurrenceRows = await txn.query(
          'recurring_occurrences',
          columns: ['task_id', 'ocorrencia'],
        );
        final occByTask = _occurrencesByTask(occurrenceRows);

        for (final t in tarefas) {
          final idRaw = t['id'];
          if (idRaw is! num) continue;
          final taskId = idRaw.toInt();
          final tipo = t['tipo'] is String ? t['tipo'] as String : '';
          final categoria =
              t['categoria'] is String ? t['categoria'] as String : '';
          final descricao =
              t['descricao'] is String ? t['descricao'] as String : '';
          final valorCents = money.centsFromDb(t['valor']);

          final diaRaw = t['dia_do_mes'];
          final diaDoMes =
              diaRaw is num ? diaRaw.toInt() : int.tryParse('$diaRaw') ?? 1;
          final dataEsp = (t['data_especifica'] as String?)?.trim() ?? '';
          final ultimo = (t['ultimo_mes_processado'] as String?)?.trim() ?? '';

          final bool isEspecifica = dataEsp.isNotEmpty;
          DateTime? occurrence;
          DateTime? cycleStartRef;

          if (isEspecifica) {
            final parsed = cycle.tryParseDbDate(dataEsp);
            if (parsed == null) continue;
            occurrence = cycle.dateOnly(parsed);
          } else {
            cycleStartRef = cycle.cycleStart(now, diaCorte);
            occurrence = cycle.cycleOccurrence(cycleStartRef, diaDoMes);
            // Sem ocorrência neste ciclo (o dia limitado cai na fronteira do
            // ciclo seguinte): não gerar nada neste ciclo.
            if (occurrence == null) continue;
          }

          // Só processa se o dia da ocorrência já chegou (hoje ou antes).
          if (occurrence.isAfter(today)) continue;

          final occurrenceKey = cycle.dateKey(occurrence);
          final taskKeys = occByTask[taskId] ?? <String>{};

          // Tarefa pontual (data_especifica): qualquer ocorrência registada
          // significa que já foi tratada (evita duplicar ao alterar a data).
          if (isEspecifica) {
            if (taskKeys.isNotEmpty) continue;
          } else {
            // Tarefa mensal: se QUALQUER ocorrência registada cair neste
            // ciclo, o ciclo já está processado (cobre alterações de dia,
            // data_especifica e diaCorte dentro do mesmo ciclo).
            if (_hasOccurrenceInCycle(taskKeys, cycleStartRef!, diaCorte)) {
              continue;
            }
          }
          if (taskKeys.contains(occurrenceKey)) continue;

          // Compatibilidade com marcadores legados (ex.: tarefas criadas
          // pelo formulário antigo antes da migração de ocorrências).
          if (_legacyMarkerIndicatesProcessed(
            ultimoMesProcessado: ultimo,
            dataEspecifica: dataEsp,
            occurrence: occurrence,
            cycleStartRef: cycleStartRef,
          )) {
            await txn.insert(
              'recurring_occurrences',
              {
                'task_id': taskId,
                'ocorrencia': occurrenceKey,
                'created_at': now.toIso8601String(),
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            occByTask.putIfAbsent(taskId, () => <String>{}).add(occurrenceKey);
            await txn.update(
              'recurring_tasks',
              {'ultimo_mes_processado': occurrenceKey},
              where: 'id = ?',
              whereArgs: [taskId],
            );
            continue;
          }

          // INSERT OR IGNORE + verificação de rowid: se outra execução já
          // marcou a ocorrência, não insere transação.
          final occurrenceRowId = await txn.insert(
            'recurring_occurrences',
            {
              'task_id': taskId,
              'ocorrencia': occurrenceKey,
              'created_at': now.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          if (occurrenceRowId == 0) continue;
          occByTask.putIfAbsent(taskId, () => <String>{}).add(occurrenceKey);

          final dataEfetiva =
              DateTime(occurrence.year, occurrence.month, occurrence.day, 12)
                  .toIso8601String();

          await txn.insert(
            'transactions',
            {
              'valor': money.dbValueFromCents(valorCents),
              'tipo': tipo,
              'categoria': categoria,
              'descricao': descricao,
              'data_efetiva': dataEfetiva,
              'auto_key': 'fixa:$taskId:$occurrenceKey',
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );

          await txn.update(
            'recurring_tasks',
            {'ultimo_mes_processado': occurrenceKey},
            where: 'id = ?',
            whereArgs: [taskId],
          );
        }
      });
    });
  }

  /// Verifica se uma tarefa recorrente, com um dado dia do mês, cai no ciclo
  /// atual com o dia ainda HOJE ou no futuro. Retorna a chave do ciclo se
  /// sim, null se já passou.
  /// Usado pelo formulário para perguntar ao utilizador se quer incluir neste
  /// ciclo.
  static String? verificarCicloAtual(int diaDoMes, int diaCorte) {
    final agora = DateTime.now();
    final inicio = cycle.cycleStart(agora, diaCorte);
    final ocorrencia = cycle.cycleOccurrence(inicio, diaDoMes);
    final hoje = cycle.dateOnly(agora);
    if (ocorrencia == null || ocorrencia.isBefore(hoje)) {
      return null; // Sem ocorrência neste ciclo ou dia já passou
    }
    return cycle.dateKey(inicio);
  }

  /// Calcula a chave `yyyy-MM-dd` da ocorrência corrente de uma tarefa
  /// (usada pela UI para decidir/mostrar a inclusão no ciclo atual).
  ///
  /// Para tarefas com [dataEspecifica], devolve essa data; para mensais,
  /// devolve `cycleOccurrence(cycleStart(agora, diaCorte), diaDoMes)`.
  /// Devolve null se a data específica for inválida.
  static String? ocorrenciaAtualDaTarefa({
    required String? dataEspecifica,
    required int diaDoMes,
    int diaCorte = 1,
    DateTime? agora,
  }) {
    final now = agora ?? DateTime.now();
    final dataEsp = dataEspecifica?.trim() ?? '';
    if (dataEsp.isNotEmpty) {
      final parsed = cycle.tryParseDbDate(dataEsp);
      if (parsed == null) return null;
      return cycle.dateKey(cycle.dateOnly(parsed));
    }
    final start = cycle.cycleStart(now, diaCorte);
    final occurrence = cycle.cycleOccurrence(start, diaDoMes);
    if (occurrence == null) return null;
    return cycle.dateKey(occurrence);
  }

  /// Calcula o resumo em cêntimos das contas fixas pendentes no ciclo.
  ///
  /// Pendente = ocorrência no ciclo ainda no futuro e não processada
  /// (nem marcada em `recurring_occurrences`, nem com marcador legado).
  ///
  /// Inclui:
  /// - [ContasFixasPendentesResumo.despesasPorCategoriaCents]: despesas fixas
  ///   pendentes por categoria (usadas no dashboard para orçamentos);
  /// - [ContasFixasPendentesResumo.outrasImpactoCents]: restantes tipos
  ///   (Receita `+`, Poupança `-`, Retirar Poupança `+`).
  Future<ContasFixasPendentesResumo> getContasFixasPendentes(
    DateTime inicioCiclo,
    int diaCorte, {
    DateTime? agora,
  }) async {
    final db = await database;
    final now = agora ?? DateTime.now();
    final start = cycle.cycleStart(inicioCiclo, diaCorte);
    final endExclusive = cycle.nextCycleStart(start, diaCorte);

    final tarefas = await db.query('recurring_tasks');
    final occurrenceRows = await db.query(
      'recurring_occurrences',
      columns: ['task_id', 'ocorrencia'],
    );
    final occByTask = _occurrencesByTask(occurrenceRows);

    final despesasPorCategoria = <String, int>{};
    var outrasImpactoCents = 0;

    for (final t in tarefas) {
      final idRaw = t['id'];
      if (idRaw is! num) continue;
      final taskId = idRaw.toInt();

      final diaRaw = t['dia_do_mes'];
      final diaDoMes =
          diaRaw is num ? diaRaw.toInt() : int.tryParse('$diaRaw') ?? 1;
      final tipo = t['tipo'] is String ? t['tipo'] as String : '';
      final valorCents = money.centsFromDb(t['valor']);
      final dataEsp = (t['data_especifica'] as String?)?.trim() ?? '';
      final ultimo = (t['ultimo_mes_processado'] as String?)?.trim() ?? '';
      final categoriaRaw = t['categoria'];
      final categoria = categoriaRaw is String ? categoriaRaw : '';

      DateTime? occurrence;
      if (dataEsp.isNotEmpty) {
        final parsed = cycle.tryParseDbDate(dataEsp);
        if (parsed == null) continue;
        occurrence = cycle.dateOnly(parsed);
      } else {
        occurrence = cycle.cycleOccurrence(start, diaDoMes);
        if (occurrence == null) continue;
      }

      // Dentro do ciclo pedido: [start, endExclusive)
      if (occurrence.isBefore(start) || !occurrence.isBefore(endExclusive)) {
        continue;
      }
      // Ainda no futuro (hoje já não conta como pendente).
      if (!occurrence.isAfter(now)) continue;

      final occurrenceKey = cycle.dateKey(occurrence);
      final taskKeys = occByTask[taskId] ?? <String>{};
      if (taskKeys.contains(occurrenceKey)) continue;
      if (dataEsp.isNotEmpty) {
        if (taskKeys.isNotEmpty) continue;
      } else if (_hasOccurrenceInCycle(taskKeys, start, diaCorte)) {
        continue;
      }
      if (_legacyMarkerIndicatesProcessed(
        ultimoMesProcessado: ultimo,
        dataEspecifica: dataEsp,
        occurrence: occurrence,
        cycleStartRef: start,
      )) {
        continue;
      }

      switch (tipo) {
        case 'Receita':
          outrasImpactoCents += valorCents;
          break;
        case 'Despesa':
          despesasPorCategoria[categoria] =
              (despesasPorCategoria[categoria] ?? 0) + valorCents;
          break;
        case 'Poupança':
          outrasImpactoCents -= valorCents;
          break;
        case 'Retirar Poupança':
          outrasImpactoCents += valorCents;
          break;
      }
    }

    return ContasFixasPendentesResumo(
      despesasPorCategoriaCents: Map<String, int>.unmodifiable(
        despesasPorCategoria,
      ),
      outrasImpactoCents: outrasImpactoCents,
    );
  }

  /// Calcula o impacto líquido no saldo das contas fixas pendentes dentro do
  /// ciclo indicado. Pendente = ocorrência no ciclo ainda no futuro e não
  /// marcada em `recurring_occurrences`.
  ///
  /// O cálculo é feito em cêntimos inteiros. [fimCiclo] mantém-se na
  /// assinatura por compatibilidade; o limite superior é derivado do ciclo
  /// (`cycleRange`).
  Future<double> getImpactoContasFixasPendentes(
    DateTime inicioCiclo,
    DateTime fimCiclo,
    int diaCorte, {
    DateTime? agora,
  }) async {
    final resumo = await getContasFixasPendentes(
      inicioCiclo,
      diaCorte,
      agora: agora,
    );
    return money.dbValueFromCents(resumo.impactoCents);
  }

  Future<List<Map<String, dynamic>>> getRecurringTasks() async {
    final db = await database;
    return await db.query('recurring_tasks');
  }

  /// Insere uma tarefa recorrente, arredondando o valor e semeando a
  /// ocorrência legada (se `ultimo_mes_processado` vier preenchido pelo
  /// formulário antigo) na mesma transação.
  Future<int> insertRecurringTask(Map<String, dynamic> row) {
    final values = _normalizeRecurringRow(row);
    return _serialize(() async {
      final db = await database;
      late int id;
      await db.transaction((txn) async {
        id = await txn.insert('recurring_tasks', values);
        final diaRaw = values['dia_do_mes'];
        final diaDoMes =
            diaRaw is num ? diaRaw.toInt() : int.tryParse('$diaRaw') ?? 1;
        await _seedLegacyOccurrence(
          txn,
          taskId: id,
          dataEspecifica: values['data_especifica'] as String?,
          diaDoMes: diaDoMes,
          ultimoMesProcessado: values['ultimo_mes_processado'] as String?,
          createdAt: DateTime.now().toIso8601String(),
        );
      });
      return id;
    });
  }

  /// Elimina a tarefa recorrente e as suas ocorrências registadas.
  Future<int> deleteRecurringTask(int id) {
    return _serialize(() async {
      final db = await database;
      return db.transaction((txn) async {
        await txn.delete(
          'recurring_occurrences',
          where: 'task_id = ?',
          whereArgs: [id],
        );
        return txn.delete(
          'recurring_tasks',
          where: 'id = ?',
          whereArgs: [id],
        );
      });
    });
  }

  /// Atualiza uma tarefa recorrente.
  ///
  /// Quando `data_especifica` muda para outra data, ajusta o estado
  /// derivado de forma coerente:
  /// - se existir a transação automática ligada (`auto_key`
  ///   `fixa:<taskId>:<oldKey>`), move-a para a nova data/chave e atualiza a
  ///   ocorrência marcada (sem duplicar);
  /// - se não existir (ex.: só o marcador foi criado), remove os marcadores
  ///   antigos para que a nova data possa gerar em `processarDespesasFixas`;
  /// - ao passar de mensal para data específica, limpa as ocorrências
  ///   mensais antigas para a data específica poder gerar.
  Future<int> updateRecurringTask(Map<String, dynamic> row) {
    final values = _normalizeRecurringRow(row);
    final idRaw = values.remove('id');
    if (idRaw is! num) {
      return Future<int>.error(ArgumentError('id em falta'));
    }
    final taskId = idRaw.toInt();
    return _serialize(() async {
      final db = await database;
      return db.transaction((txn) async {
        final existingRows = await txn.query(
          'recurring_tasks',
          where: 'id = ?',
          whereArgs: [taskId],
          limit: 1,
        );
        final existing = existingRows.isEmpty ? null : existingRows.first;

        final contemDataEspecifica = values.containsKey('data_especifica');
        final novoRaw = contemDataEspecifica
            ? (values['data_especifica'] is String
                ? (values['data_especifica'] as String).trim()
                : '')
            : ((existing?['data_especifica'] as String?)?.trim() ?? '');
        final antigoRaw =
            (existing?['data_especifica'] as String?)?.trim() ?? '';

        final antigoParsed =
            antigoRaw.isEmpty ? null : cycle.tryParseDbDate(antigoRaw);
        final novoParsed =
            novoRaw.isEmpty ? null : cycle.tryParseDbDate(novoRaw);
        final antigoKey = antigoParsed == null
            ? null
            : cycle.dateKey(cycle.dateOnly(antigoParsed));
        final novoKey =
            novoParsed == null ? null : cycle.dateKey(cycle.dateOnly(novoParsed));

        if (contemDataEspecifica) {
          values['data_especifica'] = novoKey;
        }

        if (existing != null &&
            antigoKey != null &&
            novoKey != null &&
            antigoKey != novoKey) {
          // Data específica mudou: mover a transação automática ligada (se
          // existir) ou remover os marcadores antigos para a nova data gerar.
          final oldOccurrences = await txn.query(
            'recurring_occurrences',
            columns: ['ocorrencia'],
            where: 'task_id = ?',
            whereArgs: [taskId],
          );
          var transacaoMovida = false;
          for (final occRow in oldOccurrences) {
            final oldKey = occRow['ocorrencia'];
            if (oldKey is! String || oldKey == novoKey) continue;
            final linked = await txn.query(
              'transactions',
              columns: ['id'],
              where: 'auto_key = ?',
              whereArgs: ['fixa:$taskId:$oldKey'],
              limit: 1,
            );
            await txn.delete(
              'recurring_occurrences',
              where: 'task_id = ? AND ocorrencia = ?',
              whereArgs: [taskId, oldKey],
            );
            if (linked.isEmpty) continue;
            final txId = linked.first['id'];
            final jaExisteNovo = await txn.query(
              'transactions',
              columns: ['id'],
              where: 'auto_key = ?',
              whereArgs: ['fixa:$taskId:$novoKey'],
              limit: 1,
            );
            if (jaExisteNovo.isNotEmpty) {
              // Já existe transação na nova chave: eliminar a antiga para não
              // deixar movimento obsoleto + duplicado.
              await txn.delete(
                'transactions',
                where: 'id = ?',
                whereArgs: [txId],
              );
            } else {
              final novaData = cycle.tryParseDateKey(novoKey)!;
              final dataEfetiva = DateTime(
                novaData.year,
                novaData.month,
                novaData.day,
                12,
              ).toIso8601String();
              await txn.update(
                'transactions',
                {
                  'data_efetiva': dataEfetiva,
                  'auto_key': 'fixa:$taskId:$novoKey',
                },
                where: 'id = ?',
                whereArgs: [txId],
              );
            }
            transacaoMovida = true;
          }
          if (transacaoMovida) {
            await txn.insert(
              'recurring_occurrences',
              {
                'task_id': taskId,
                'ocorrencia': novoKey,
                'created_at': DateTime.now().toIso8601String(),
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            values['ultimo_mes_processado'] = novoKey;
          } else {
            values['ultimo_mes_processado'] = '';
          }
        } else if (existing != null &&
            antigoKey == null &&
            novoKey != null) {
          // Mensal → data específica: limpar marcadores mensais antigos para
          // a data específica poder gerar.
          await txn.delete(
            'recurring_occurrences',
            where: 'task_id = ?',
            whereArgs: [taskId],
          );
          values['ultimo_mes_processado'] = '';
        }

        return txn.update(
          'recurring_tasks',
          values,
          where: 'id = ?',
          whereArgs: [taskId],
        );
      });
    });
  }

  /// Marca uma ocorrência (`task_id`, `ocorrencia` = yyyy-MM-dd) como
  /// processada e atualiza `ultimo_mes_processado` por compatibilidade.
  /// Devolve true se a ocorrência foi criada agora, false se já existia.
  ///
  /// API destinada ao fluxo de UI que inclui manualmente o movimento do ciclo
  /// corrente para uma tarefa recorrente.
  Future<bool> marcarOcorrencia(
    int taskId,
    String ocorrenciaKey, {
    String? createdAt,
  }) {
    final normalized = _normalizeOccurrenceKey(ocorrenciaKey);
    if (normalized == null) {
      return Future<bool>.error(
        FormatException(
          'Data de ocorrência inválida: "$ocorrenciaKey"',
          ocorrenciaKey,
        ),
      );
    }
    return _serialize(() async {
      final db = await database;
      return db.transaction((txn) async {
        final existing = await txn.query(
          'recurring_occurrences',
          columns: ['task_id'],
          where: 'task_id = ? AND ocorrencia = ?',
          whereArgs: [taskId, normalized],
          limit: 1,
        );
        final isNew = existing.isEmpty;
        if (isNew) {
          await txn.insert(
            'recurring_occurrences',
            {
              'task_id': taskId,
              'ocorrencia': normalized,
              'created_at': createdAt ?? DateTime.now().toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
        await txn.update(
          'recurring_tasks',
          {'ultimo_mes_processado': normalized},
          where: 'id = ?',
          whereArgs: [taskId],
        );
        return isNew;
      });
    });
  }

  /// Verifica se uma ocorrência de uma tarefa já está marcada como processada.
  Future<bool> ocorrenciaProcessada(int taskId, String ocorrenciaKey) async {
    final normalized = _normalizeOccurrenceKey(ocorrenciaKey);
    if (normalized == null) return false;
    final db = await database;
    final rows = await db.query(
      'recurring_occurrences',
      columns: ['task_id'],
      where: 'task_id = ? AND ocorrencia = ?',
      whereArgs: [taskId, normalized],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// Insere uma transação manual e, opcionalmente, uma nova tarefa recorrente
  /// de forma atómica (uma única transação SQLite).
  ///
  /// Quando [marcarOcorrenciaAtual] é true e [tarefaRecorrente] é fornecida,
  /// a ocorrência do ciclo de referência da tarefa (calculada com
  /// [ocorrenciaAtualDaTarefa]) é marcada como processada e
  /// `ultimo_mes_processado` é atualizado, evitando que o motor de despesas
  /// fixas duplique o movimento que o utilizador acabou de lançar.
  /// Para tarefas mensais é necessário passar o [diaCorte] do perfil.
  ///
  /// [cicloReferencia] permite marcar a ocorrência de outro ciclo (ex.: o
  /// utilizador adicionou a despesa fixa enquanto navegava num ciclo
  /// passado/futuro). O ciclo é derivado de [ciclo.cycleStart] aplicado a essa
  /// data. Quando omitido usa-se [agora] (ciclo corrente), preservando o
  /// comportamento anterior.
  ///
  /// Devolve o id da transação inserida.
  Future<int> salvarMovimentoComRecorrencia({
    required Map<String, dynamic> transacao,
    Map<String, dynamic>? tarefaRecorrente,
    bool marcarOcorrenciaAtual = false,
    int diaCorte = 1,
    DateTime? agora,
    DateTime? cicloReferencia,
  }) {
    return _serialize(() async {
      final db = await database;
      final now = agora ?? DateTime.now();
      final txValues = _normalizeTransactionRow(transacao);
      final taskValues = tarefaRecorrente == null
          ? null
          : _normalizeRecurringRow(tarefaRecorrente);

      return db.transaction((txn) async {
        final txId = await txn.insert('transactions', txValues);
        if (taskValues == null) return txId;

        final dataEspRaw = taskValues['data_especifica'];
        final dataEsp = dataEspRaw is String ? dataEspRaw : null;
        final diaRaw = taskValues['dia_do_mes'];
        final diaDoMes =
            diaRaw is num ? diaRaw.toInt() : int.tryParse('$diaRaw') ?? 1;

        String? occurrenceKey;
        if (marcarOcorrenciaAtual) {
          occurrenceKey = ocorrenciaAtualDaTarefa(
            dataEspecifica: dataEsp,
            diaDoMes: diaDoMes,
            diaCorte: diaCorte,
            agora: cicloReferencia ?? now,
          );
          if (occurrenceKey != null) {
            taskValues['ultimo_mes_processado'] = occurrenceKey;
          }
        }

        final taskId = await txn.insert('recurring_tasks', taskValues);

        if (marcarOcorrenciaAtual && occurrenceKey != null) {
          await txn.insert(
            'recurring_occurrences',
            {
              'task_id': taskId,
              'ocorrencia': occurrenceKey,
              'created_at': now.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        } else {
          await _seedLegacyOccurrence(
            txn,
            taskId: taskId,
            dataEspecifica: dataEsp,
            diaDoMes: diaDoMes,
            ultimoMesProcessado: taskValues['ultimo_mes_processado'] as String?,
            createdAt: now.toIso8601String(),
          );
        }

        return txId;
      });
    });
  }

  /// Cria uma tarefa recorrente e, opcionalmente, marca uma ocorrência e
  /// insere a transação correspondente — tudo numa única transação SQLite.
  ///
  /// - [incluirTransacaoNaOcorrencia] true: insere uma transação manual com a
  ///   data da ocorrência e marca a ocorrência como processada.
  /// - false (com [ocorrenciaKey]): apenas marca a ocorrência como
  ///   processada/"saltada", impedindo `processarDespesasFixas` de gerar no
  ///   ciclo atual (ex.: "começar no próximo ciclo").
  Future<int> criarTarefaRecorrente({
    required Map<String, dynamic> tarefa,
    String? ocorrenciaKey,
    bool incluirTransacaoNaOcorrencia = false,
    DateTime? agora,
  }) {
    final taskValues = _normalizeRecurringRow(tarefa);
    String? normalizedKey;
    if (ocorrenciaKey != null) {
      normalizedKey = _normalizeOccurrenceKey(ocorrenciaKey);
      if (normalizedKey == null) {
        return Future<int>.error(
          FormatException(
            'Data de ocorrência inválida: "$ocorrenciaKey"',
            ocorrenciaKey,
          ),
        );
      }
    }
    if (incluirTransacaoNaOcorrencia && normalizedKey == null) {
      return Future<int>.error(
        ArgumentError(
          'ocorrenciaKey é obrigatório para incluir a transação da ocorrência.',
        ),
      );
    }

    return _serialize(() async {
      final db = await database;
      final now = agora ?? DateTime.now();
      return db.transaction((txn) async {
        final values = Map<String, dynamic>.from(taskValues);
        if (normalizedKey != null) {
          values['ultimo_mes_processado'] = normalizedKey;
        }
        final taskId = await txn.insert('recurring_tasks', values);

        if (normalizedKey != null) {
          await txn.insert(
            'recurring_occurrences',
            {
              'task_id': taskId,
              'ocorrencia': normalizedKey,
              'created_at': now.toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }

        if (incluirTransacaoNaOcorrencia && normalizedKey != null) {
          final occurrenceDate = cycle.tryParseDateKey(normalizedKey);
          final dataEfetiva = occurrenceDate == null
              ? now.toIso8601String()
              : DateTime(
                  occurrenceDate.year,
                  occurrenceDate.month,
                  occurrenceDate.day,
                  12,
                ).toIso8601String();
          final txValues = _normalizeTransactionRow({
            'valor': values['valor'],
            'tipo': values['tipo'],
            'categoria': values['categoria'],
            'descricao': values['descricao'],
            'data_efetiva': dataEfetiva,
          });
          await txn.insert('transactions', txValues);
        }

        return taskId;
      });
    });
  }

  /// Importa um backup já validado (ver `decodeBackupCsv`) de forma atómica.
  ///
  /// Limpa todos os dados do perfil (transações, ocorrências, tarefas
  /// recorrentes, dicionário e categorias) e insere o conteúdo do backup numa
  /// única transação SQLite. Se algo falhar, tudo é revertido e os dados
  /// antigos permanecem intactos.
  ///
  /// As transações importadas ficam manuais (`auto_gerado = 0`,
  /// `auto_key = NULL`); o saldo anterior é recalculado depois pelo chamador
  /// via `processarSaldosAnteriores`. As categorias protegidas `Geral` e
  /// `Saldo anterior` existem sempre no fim.
  Future<int> importarBackupAtomicamente(BackupImportData data) {
    return _serialize(() async {
      final db = await database;
      return db.transaction((txn) async {
        await txn.delete('transactions');
        await txn.delete('recurring_occurrences');
        await txn.delete('recurring_tasks');
        await txn.delete('dictionary');
        await txn.delete('categorias');

        final categorias = <String, int>{};
        for (final c in data.categorias) {
          final nome = c.nome.trim();
          if (nome.isEmpty) continue;
          categorias[nome] = c.limiteCents;
        }
        for (final tx in data.transacoes) {
          categorias.putIfAbsent(tx.categoria, () => 0);
        }
        for (final task in data.tarefas) {
          categorias.putIfAbsent(task.categoria, () => 0);
        }
        for (final d in data.dicionario) {
          categorias.putIfAbsent(d.categoria, () => 0);
        }
        categorias.putIfAbsent(_protectedCategoryGeral, () => 0);
        categorias.putIfAbsent(_protectedCategorySaldoAnterior, () => 0);

        for (final entry in categorias.entries) {
          await txn.insert('categorias', {
            'nome': entry.key,
            'limite': money.dbValueFromCents(entry.value),
          });
        }

        for (final tx in data.transacoes) {
          final row = _normalizeTransactionRow({
            'valor': money.dbValueFromCents(tx.valorCents),
            'tipo': tx.tipo,
            'categoria': tx.categoria,
            'descricao': tx.descricao,
            'data_efetiva': tx.dataEfetiva,
            'auto_gerado': 0,
            'auto_key': null,
          });
          await txn.insert('transactions', row);
        }

        for (final d in data.dicionario) {
          await txn.insert('dictionary', {
            'palavra_chave': d.palavraChave,
            'categoria': d.categoria,
          });
        }

        final taskIds = <int>[];
        for (final task in data.tarefas) {
          final id = await txn.insert('recurring_tasks', {
            'valor': money.dbValueFromCents(task.valorCents),
            'tipo': task.tipo,
            'categoria': task.categoria,
            'descricao': task.descricao,
            'dia_do_mes': task.diaDoMes,
            'data_especifica': task.dataEspecifica,
            'ultimo_mes_processado': task.ultimoMesProcessado.isEmpty
                ? null
                : task.ultimoMesProcessado,
          });
          taskIds.add(id);
        }

        final occVistas = <String>{};
        final createdAt = DateTime.now().toIso8601String();
        for (final occ in data.ocorrencias) {
          if (occ.taskIndex < 0 || occ.taskIndex >= taskIds.length) {
            throw StateError(
              'Ocorrência com tarefa inválida (índice ${occ.taskIndex}).',
            );
          }
          final taskId = taskIds[occ.taskIndex];
          if (!occVistas.add('$taskId|${occ.ocorrencia}')) continue;
          await txn.insert(
            'recurring_occurrences',
            {
              'task_id': taskId,
              'ocorrencia': occ.ocorrencia,
              'created_at': createdAt,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }

        return data.transacoes.length;
      });
    });
  }

  /// Entradas do dicionário ordenadas por id (para exportação CSV).
  Future<List<Map<String, dynamic>>> getDictionaryEntries() async {
    final db = await database;
    return db.query('dictionary', orderBy: 'id ASC');
  }

  /// Ocorrências recorrentes ordenadas (para exportação CSV).
  Future<List<Map<String, dynamic>>> getRecurringOccurrences() async {
    final db = await database;
    return db.query(
      'recurring_occurrences',
      orderBy: 'task_id ASC, ocorrencia ASC',
    );
  }

  String? _normalizeOccurrenceKey(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final strict = cycle.tryParseDateKey(trimmed);
    if (strict != null) return cycle.dateKey(strict);
    final parsed = cycle.tryParseDbDate(trimmed);
    if (parsed != null) return cycle.dateKey(cycle.dateOnly(parsed));
    return null;
  }

  Future<List<Map<String, dynamic>>> getCategorias() async {
    final db = await database;
    return await db.query('categorias', orderBy: 'nome ASC');
  }

  /// Insere uma categoria. Devolve false (sem alterar nada) se o nome estiver
  /// vazio ou já existir (comparação case-insensitive, após trim).
  Future<bool> insertCategory(String nome, {double limite = 0.0}) {
    final nomeLimpo = nome.trim();
    if (nomeLimpo.isEmpty) return Future<bool>.value(false);
    return _serialize(() async {
      final db = await database;
      return db.transaction((txn) async {
        final existentes = await txn.query(
          'categorias',
          columns: ['nome'],
          where: 'LOWER(nome) = ?',
          whereArgs: [nomeLimpo.toLowerCase()],
          limit: 1,
        );
        if (existentes.isNotEmpty) return false;
        await txn.insert('categorias', {
          'nome': nomeLimpo,
          'limite': money.roundToCents(limite),
        });
        return true;
      });
    });
  }

  /// Apaga uma categoria (e regras do dicionário associadas) atomicamente.
  ///
  /// Categorias protegidas (`Geral`, `Saldo anterior`) devolvem 0 sem apagar.
  /// Se a categoria estiver em uso em transações ou tarefas recorrentes,
  /// lança [CategoryInUseException] e não altera nada.
  Future<int> deleteCategory(String nome) {
    if (nome == _protectedCategoryGeral ||
        nome == _protectedCategorySaldoAnterior) {
      return Future<int>.value(0);
    }
    return _serialize(() async {
      final db = await database;
      return db.transaction((txn) async {
        final txRows = await txn.rawQuery(
          'SELECT COUNT(*) AS total FROM transactions WHERE categoria = ?',
          [nome],
        );
        final transacoes =
            (txRows.first['total'] as num?)?.toInt() ?? 0;
        final taskRows = await txn.rawQuery(
          'SELECT COUNT(*) AS total FROM recurring_tasks WHERE categoria = ?',
          [nome],
        );
        final tarefas = (taskRows.first['total'] as num?)?.toInt() ?? 0;

        if (transacoes > 0 || tarefas > 0) {
          throw CategoryInUseException(
            nome,
            transacoes: transacoes,
            tarefas: tarefas,
          );
        }

        await txn.delete(
          'dictionary',
          where: 'categoria = ?',
          whereArgs: [nome],
        );
        return txn.delete(
          'categorias',
          where: 'nome = ?',
          whereArgs: [nome],
        );
      });
    });
  }

  Future<void> updateCategoryLimit(String nome, double limite) async {
    final db = await database;
    await db.update(
      'categorias',
      {'limite': money.roundToCents(limite)},
      where: 'nome = ?',
      whereArgs: [nome],
    );
  }

  Future<int> insertTransaction(Map<String, dynamic> row) async {
    final db = await database;
    return await db.insert('transactions', _normalizeTransactionRow(row));
  }

  Future<int> updateTransaction(Map<String, dynamic> row) async {
    final db = await database;
    final values = _normalizeTransactionRow(row);
    final idRaw = values.remove('id');
    if (idRaw is! num) throw ArgumentError('id em falta');
    final id = idRaw.toInt();
    if (await _isDerivedCarryId(db, id)) {
      throw DerivedCarryException(id);
    }
    return await db.update(
      'transactions',
      values,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<List<Map<String, dynamic>>> readAllTransactions(
    String dataInicio,
    String dataFim,
  ) async {
    final db = await database;
    if (dataInicio.isEmpty && dataFim.isEmpty) {
      return await db.query('transactions', orderBy: 'data_efetiva DESC');
    }
    return await db.query(
      'transactions',
      where: 'data_efetiva >= ? AND data_efetiva <= ?',
      whereArgs: [dataInicio, dataFim],
      orderBy: 'data_efetiva DESC',
    );
  }

  /// Lê transações no intervalo half-open `[inicio, fimExclusivo)` (limites
  /// ao início do dia, hora local naive). API para a UI pós-Phase 1.
  Future<List<Map<String, dynamic>>> readTransactionsRange(
    DateTime inicio,
    DateTime fimExclusivo,
  ) async {
    final db = await database;
    final bounds = cycle.isoDbRange(inicio, fimExclusivo);
    return db.query(
      'transactions',
      where: 'data_efetiva >= ? AND data_efetiva < ?',
      whereArgs: [bounds.start, bounds.endExclusive],
      orderBy: 'data_efetiva DESC',
    );
  }

  Future<int> deleteTransaction(int id) async {
    final db = await database;
    if (await _isDerivedCarryId(db, id)) {
      throw DerivedCarryException(id);
    }
    return await db.delete('transactions', where: 'id = ?', whereArgs: [id]);
  }

  /// Resumo do período com a mesma semântica de limites do método legado
  /// (`data_efetiva >= dataInicio AND data_efetiva <= dataFim`), mas com
  /// somas em cêntimos inteiros em Dart (sem SUM flutuante em SQL).
  Future<Map<String, double>> getResumo(
    String dataInicio,
    String dataFim,
  ) async {
    return _calcularResumo(
      where: 'data_efetiva >= ? AND data_efetiva <= ?',
      whereArgs: [dataInicio, dataFim],
    );
  }

  /// Resumo para o intervalo half-open `[inicio, fimExclusivo)`, com limites
  /// ao início do dia local. API explícita para a UI pós-Phase 1.
  Future<Map<String, double>> getResumoRange(
    DateTime inicio,
    DateTime fimExclusivo,
  ) async {
    final bounds = cycle.isoDbRange(inicio, fimExclusivo);
    return _calcularResumo(
      where: 'data_efetiva >= ? AND data_efetiva < ?',
      whereArgs: [bounds.start, bounds.endExclusive],
    );
  }

  Future<Map<String, double>> _calcularResumo({
    required String where,
    required List<Object?> whereArgs,
  }) async {
    final db = await database;
    final rows = await db.query(
      'transactions',
      columns: ['tipo', 'valor'],
      where: where,
      whereArgs: whereArgs,
    );

    var totalDespesas = 0;
    var totalReceitas = 0;
    var totalPoupancaMes = 0;
    var totalRetirarPoupancaMes = 0;

    for (final row in rows) {
      final cents = money.centsFromDb(row['valor']);
      switch (row['tipo']) {
        case 'Despesa':
          totalDespesas += cents;
          break;
        case 'Receita':
          totalReceitas += cents;
          break;
        case 'Poupança':
          totalPoupancaMes += cents;
          break;
        case 'Retirar Poupança':
          totalRetirarPoupancaMes += cents;
          break;
      }
    }

    final globais = await db.query(
      'transactions',
      columns: ['tipo', 'valor'],
      where: "tipo IN ('Poupança', 'Retirar Poupança')",
    );
    var totalPoupancaGlobal = 0;
    var totalRetirarPoupancaGlobal = 0;
    for (final row in globais) {
      final cents = money.centsFromDb(row['valor']);
      if (row['tipo'] == 'Poupança') {
        totalPoupancaGlobal += cents;
      } else if (row['tipo'] == 'Retirar Poupança') {
        totalRetirarPoupancaGlobal += cents;
      }
    }

    final poupancaLiquidaMesCents =
        totalPoupancaMes - totalRetirarPoupancaMes;
    final poupancaLiquidaGlobalCents =
        totalPoupancaGlobal - totalRetirarPoupancaGlobal;
    final saldoCents =
        totalReceitas - totalDespesas - poupancaLiquidaMesCents;

    return {
      'despesas': money.dbValueFromCents(totalDespesas),
      'receitas': money.dbValueFromCents(totalReceitas),
      'poupanca_mes': money.dbValueFromCents(poupancaLiquidaMesCents),
      'poupanca_total': money.dbValueFromCents(poupancaLiquidaGlobalCents),
      // O Saldo desconta as despesas e a poupança líquida (se retiraste
      // poupança, ela volta a somar ao saldo livre!)
      'saldo': money.dbValueFromCents(saldoCents),
    };
  }

  Future<Map<String, double>> getDespesasPorCategoria(
    String dataInicio,
    String dataFim,
  ) async {
    return _calcularDespesasPorCategoria(
      where: "tipo = 'Despesa' AND data_efetiva >= ? AND data_efetiva <= ?",
      whereArgs: [dataInicio, dataFim],
    );
  }

  /// Despesas por categoria no intervalo half-open `[inicio, fimExclusivo)`.
  Future<Map<String, double>> getDespesasPorCategoriaRange(
    DateTime inicio,
    DateTime fimExclusivo,
  ) async {
    final bounds = cycle.isoDbRange(inicio, fimExclusivo);
    return _calcularDespesasPorCategoria(
      where: "tipo = 'Despesa' AND data_efetiva >= ? AND data_efetiva < ?",
      whereArgs: [bounds.start, bounds.endExclusive],
    );
  }

  Future<Map<String, double>> _calcularDespesasPorCategoria({
    required String where,
    required List<Object?> whereArgs,
  }) async {
    final db = await database;
    final rows = await db.query(
      'transactions',
      columns: ['categoria', 'valor'],
      where: where,
      whereArgs: whereArgs,
    );
    final totals = <String, int>{};
    for (final row in rows) {
      final categoriaRaw = row['categoria'];
      final categoria =
          categoriaRaw is String ? categoriaRaw : '$categoriaRaw';
      totals[categoria] =
          (totals[categoria] ?? 0) + money.centsFromDb(row['valor']);
    }
    return {
      for (final entry in totals.entries)
        entry.key: money.dbValueFromCents(entry.value),
    };
  }

  Future<String?> getCategoriaDaPalavra(String texto) async {
    final db = await database;
    final rows = await db.query(
      'dictionary',
      columns: ['palavra_chave', 'categoria'],
    );
    final rules = <matcher.CategoryRule>[];
    for (final row in rows) {
      final keyword = row['palavra_chave'];
      final categoria = row['categoria'];
      if (keyword is String && categoria is String) {
        rules.add(matcher.CategoryRule(keyword, categoria));
      }
    }
    return matcher.suggestCategory(texto, rules);
  }

  /// Aprende uma palavra-chave e atualiza retroativamente transações reais
  /// cuja descrição corresponda estritamente à regra.
  ///
  /// - Nunca aprende a palavra protegida `saldo` (normalizada);
  /// - Nunca altera linhas derivadas de "Saldo anterior" (`auto_gerado = 1`
  ///   ou `auto_key LIKE 'saldo:%'`);
  /// - Upsert no dicionário e atualizações correm numa única transação.
  Future<void> aprenderPalavra(String descricao, String categoria) async {
    final palavraChave = matcher.extractLearningKeyword(descricao);
    if (palavraChave == null) return;

    final palavraNormalizada = matcher.normalize(palavraChave);
    if (palavraNormalizada.isEmpty || palavraNormalizada == _protectedWord) {
      return;
    }

    await _serialize(() async {
      final db = await database;
      await db.transaction((txn) async {
        final rows = await txn.query(
          'dictionary',
          columns: ['id', 'palavra_chave'],
        );
        final idsExistentes = <int>[];
        for (final row in rows) {
          final keyword = row['palavra_chave'];
          final id = row['id'];
          if (keyword is String &&
              id is num &&
              matcher.normalize(keyword) == palavraNormalizada) {
            idsExistentes.add(id.toInt());
          }
        }

        if (idsExistentes.isEmpty) {
          await txn.insert('dictionary', {
            'palavra_chave': palavraChave,
            'categoria': categoria,
          });
        } else {
          for (final id in idsExistentes) {
            await txn.update(
              'dictionary',
              {'categoria': categoria},
              where: 'id = ?',
              whereArgs: [id],
            );
          }
        }

        final transacoes = await txn.query(
          'transactions',
          columns: ['id', 'descricao', 'categoria'],
          where: kNotDerivedCarrySql,
        );
        for (final row in transacoes) {
          final id = row['id'];
          final descricaoTx = row['descricao'];
          if (id is! num || descricaoTx is! String) continue;
          if (!matcher.matchesRule(descricaoTx, palavraChave)) continue;
          if (row['categoria'] == categoria) continue;
          await txn.update(
            'transactions',
            {'categoria': categoria},
            where: 'id = ?',
            whereArgs: [id.toInt()],
          );
        }
      });
    });
  }
}
