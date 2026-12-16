import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DatabaseHelper {
  // ------------------------------------------------------------------
  // MULTI-PERFIL: uma instância por ficheiro de base de dados.
  // O 'financas.db' original é o perfil principal; perfis adicionais
  // usam 'perfil_<id>.db'. Isolamento físico total entre perfis.
  // ------------------------------------------------------------------
  static final Map<String, DatabaseHelper> _instances = {};

  /// Ficheiro do perfil ativo. Padrão 'financas.db' (retrocompatível).
  static String _dbFileAtivo = 'financas.db';

  final String dbFile;
  Database? _database;

  DatabaseHelper._(this.dbFile);

  /// Alias retrocompatível: encaminha sempre para o perfil ativo.
  /// Todas as chamadas existentes `DatabaseHelper.instance.x` continuam a
  /// funcionar, agora a operar sobre os dados do perfil ativo.
  static DatabaseHelper get instance => instanceFor(_dbFileAtivo);

  /// Instância ligada a um ficheiro de perfil específico.
  static DatabaseHelper instanceFor(String dbFile) =>
      _instances.putIfAbsent(dbFile, () => DatabaseHelper._(dbFile));

  /// Define o ficheiro do perfil ativo (chamado pelo ProfileService
  /// ao arrancar e ao trocar de perfil).
  static void definirPerfilAtivo(String dbFile) {
    _dbFileAtivo = dbFile;
  }

  /// Fecha e remove da cache a ligação de um perfil
  /// (chamado antes de apagar o ficheiro na eliminação de perfil).
  static Future<void> fechar(String dbFile) async {
    final inst = _instances.remove(dbFile);
    final db = inst?._database;
    if (db != null && db.isOpen) await db.close();
    inst?._database = null;
  }

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) return _database!;
    _database = await _initDB(dbFile);
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    // Rede de segurança: caminho vazio resolveria para a própria PASTA de
    // bases de dados → SQLITE_CANTOPEN ("Is a directory"). Nesse caso cai
    // no ficheiro original.
    final ficheiro = filePath.trim().isEmpty ? 'financas.db' : filePath;
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, ficheiro);

    return await openDatabase(
      path,
      version: 7,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
    );
  }

  Future _createDB(Database db, int version) async {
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

    List<String> categoriasBase = ['Geral', 'Supermercado', 'Habitação', 'Veículo', 'Restauração', 'Lazer', 'Saúde', 'Compras', 'Ordenado', 'Saldo anterior'];
    for (String cat in categoriasBase) {
      await db.insert('categorias', {'nome': cat}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  Future _upgradeDB(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE categorias (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          nome TEXT NOT NULL UNIQUE
        )
      ''');
      List<String> categoriasBase = ['Geral', 'Supermercado', 'Habitação', 'Veículo', 'Restauração', 'Lazer', 'Saúde', 'Compras', 'Ordenado'];
      for (String cat in categoriasBase) {
        await db.insert('categorias', {'nome': cat}, conflictAlgorithm: ConflictAlgorithm.ignore);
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
      await db.execute('ALTER TABLE categorias ADD COLUMN limite REAL DEFAULT 0.0');
    }
    if (oldVersion < 5) {
      await db.execute('ALTER TABLE recurring_tasks ADD COLUMN data_especifica TEXT');
    }
    if (oldVersion < 6) {
      // Migração: converte ultimo_mes_processado de chave de calendário "YYYY-MM"
      // para chave de ciclo "YYYY-MM-DD" (inicio do ciclo baseado no diaCorte).
      final prefs = await SharedPreferences.getInstance();
      final diaCorte = prefs.getInt('diaCorte') ?? 1;
      final tarefas = await db.query('recurring_tasks');
      for (var t in tarefas) {
        final String? ultimoMes = t['ultimo_mes_processado'] as String?;
        final int diaDoMes = t['dia_do_mes'] as int;
        final String? dataEspecifica = t['data_especifica'] as String?;
        // Dados com data específica já usam formato YYYY-MM-DD — manter
        if (dataEspecifica != null && dataEspecifica.isNotEmpty && ultimoMes == dataEspecifica) continue;
        // Converter "YYYY-MM" → ciclo key "YYYY-MM-DD"
        if (ultimoMes != null && ultimoMes.length == 7) {
          final partes = ultimoMes.split('-');
          final int ano = int.parse(partes[0]);
          final int mes = int.parse(partes[1]);
          // Determinar o início do ciclo que continha esse mês de processamento
          DateTime inicioDoCiclo;
          if (diaDoMes >= diaCorte) {
            inicioDoCiclo = DateTime(ano, mes, diaCorte);
          } else {
            inicioDoCiclo = DateTime(ano, mes - 1, diaCorte);
          }
          final novoKey = '${inicioDoCiclo.year}-${inicioDoCiclo.month.toString().padLeft(2, '0')}-${inicioDoCiclo.day.toString().padLeft(2, '0')}';
          await db.update('recurring_tasks', {'ultimo_mes_processado': novoKey}, where: 'id = ?', whereArgs: [t['id']]);
        }
      }
    }
    if (oldVersion < 7) {
      await db.execute('ALTER TABLE transactions ADD COLUMN auto_gerado INTEGER DEFAULT 0');
      await db.insert('categorias', {'nome': 'Saldo anterior'}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
  }

  /// Determina o início do ciclo a partir do diaCorte e da data atual.
  static DateTime _obterInicioCiclo(DateTime agora, int diaCorte) {
    if (agora.day >= diaCorte) {
      return DateTime(agora.year, agora.month, diaCorte);
    } else {
      return DateTime(agora.year, agora.month - 1, diaCorte);
    }
  }

  /// Calcula a data agendada de uma tarefa recorrente dentro do ciclo.
  static DateTime _dataAgendadaNoCiclo(DateTime inicioCiclo, int diaDoMes, int diaCorte) {
    if (diaDoMes >= diaCorte) {
      return DateTime(inicioCiclo.year, inicioCiclo.month, diaDoMes);
    } else {
      return DateTime(inicioCiclo.year, inicioCiclo.month + 1, diaDoMes);
    }
  }

  /// Gera a chave do ciclo no formato 'YYYY-MM-DD' a partir do início do ciclo.
  static String _chaveCiclo(DateTime inicioCiclo) {
    return '${inicioCiclo.year}-${inicioCiclo.month.toString().padLeft(2, '0')}-${inicioCiclo.day.toString().padLeft(2, '0')}';
  }

  /// Converte uma chave de ciclo 'YYYY-MM-DD' de volta para DateTime.
  static DateTime _parseChaveCiclo(String chave) {
    final partes = chave.split('-');
    return DateTime(int.parse(partes[0]), int.parse(partes[1]), int.parse(partes[2]));
  }

  /// Apaga TODOS os dados do perfil ativo (transações, recorrentes,
  /// dicionário e categorias não-base) para preparar uma importação em
  /// modo substituição.  As categorias base são recriadas pelo _createDB
  /// e pelo próprio import, por isso é seguro apagá-las — o import volta
  /// a inseri-las com os dados do backup.
  Future<void> limparDadosDoPerfil() async {
    final db = await instance.database;
    await db.delete('transactions');
    await db.delete('recurring_tasks');
    await db.delete('dictionary');
    await db.delete('categorias');
  }

  /// Processa o arrastamento de saldo entre ciclos.
  /// Calcula o saldo final de cada ciclo e insere uma transação automática
  /// de "Saldo anterior" no ciclo seguinte. Retroativo e idempotente.
  Future<void> processarSaldosAnteriores(int diaCorte) async {
    final db = await instance.database;

    // 1. Apagar todas as transações automáticas de "Saldo anterior"
    await db.delete('transactions', where: "categoria = 'Saldo anterior' AND auto_gerado = 1");

    // 2. Obter todas as transações restantes (ordenadas por data ASC)
    final transactions = await db.query('transactions', orderBy: 'data_efetiva ASC');
    if (transactions.isEmpty) return;

    // 3. Agrupar transações por ciclo
    Map<String, List<Map<String, dynamic>>> ciclos = {};
    for (var t in transactions) {
      final dataStr = t['data_efetiva'] as String;
      final data = DateTime.parse(dataStr);
      final inicioCiclo = _obterInicioCiclo(data, diaCorte);
      final chaveCiclo = _chaveCiclo(inicioCiclo);
      ciclos.putIfAbsent(chaveCiclo, () => []).add(t);
    }

    // 4. Ordenar chaves de ciclo e garantir que o ciclo atual está incluído
    final chavesOrdenadas = ciclos.keys.toList()..sort();

    final agora = DateTime.now();
    final inicioCicloAtual = _obterInicioCiclo(agora, diaCorte);
    final chaveCicloAtual = _chaveCiclo(inicioCicloAtual);

    if (!chavesOrdenadas.contains(chaveCicloAtual)) {
      chavesOrdenadas.add(chaveCicloAtual);
      chavesOrdenadas.sort();
    }

    // Se só existe um ciclo, não há nada para arrastar
    if (chavesOrdenadas.length < 2) return;

    // 5. Iterar ciclos em ordem cronológica, calculando e inserindo o saldo arrastado
    double saldoArrastado = 0.0;

    for (final chave in chavesOrdenadas) {
      final transacoesCiclo = ciclos[chave] ?? [];

      // Calcular saldo próprio do ciclo (excluindo Saldo anterior, já apagados)
      double rawSaldo = 0.0;
      for (var t in transacoesCiclo) {
        final tipo = t['tipo'] as String;
        final valor = (t['valor'] as num).toDouble();
        switch (tipo) {
          case 'Receita': rawSaldo += valor; break;
          case 'Despesa': rawSaldo -= valor; break;
          case 'Poupança': rawSaldo -= valor; break;
          case 'Retirar Poupança': rawSaldo += valor; break;
        }
      }

      final saldoFinal = saldoArrastado + rawSaldo;

      // Inserir "Saldo anterior" neste ciclo se há saldo para arrastar
      if (saldoArrastado.abs() > 0.01) {
        final dataInicioCiclo = _parseChaveCiclo(chave);
        final tipo = saldoArrastado >= 0 ? 'Receita' : 'Despesa';
        await db.insert('transactions', {
          'valor': saldoArrastado.abs(),
          'tipo': tipo,
          'categoria': 'Saldo anterior',
          'descricao': 'Saldo anterior',
          'data_efetiva': dataInicioCiclo.toIso8601String(),
          'auto_gerado': 1,
        });
      }

      saldoArrastado = saldoFinal;
    }
  }

  Future<void> processarDespesasFixas(int diaCorte) async {
    final db = await instance.database;
    final agora = DateTime.now();
    final dataHojeStr = '${agora.year}-${agora.month.toString().padLeft(2, '0')}-${agora.day.toString().padLeft(2, '0')}';

    // Determina o ciclo atual baseado no diaCorte
    final inicioCiclo = _obterInicioCiclo(agora, diaCorte);

    final tarefas = await db.query('recurring_tasks');
    
    for (var t in tarefas) {
      final int diaDoMes = t['dia_do_mes'] as int;
      final String? ultimoProcessado = t['ultimo_mes_processado'] as String?;
      final String? dataEspecifica = t['data_especifica'] as String?;

      // Se tem data específica (pagamento anual/uma só vez)
      if (dataEspecifica != null && dataEspecifica.isNotEmpty) {
        // Só processa se a data de hoje coincide ou já passou a data específica
        if (dataHojeStr.compareTo(dataEspecifica) >= 0 && ultimoProcessado != dataEspecifica) {
          await insertTransaction({
            'valor': t['valor'],
            'tipo': t['tipo'],
            'categoria': t['categoria'],
            'descricao': t['descricao'],
            'data_efetiva': agora.toIso8601String(),
          });
          // Marca como processado usando a própria data específica como identificador único
          await db.update('recurring_tasks', {'ultimo_mes_processado': dataEspecifica}, where: 'id = ?', whereArgs: [t['id']]);
        }
      } else {
        // Comportamento ciclo-aware: determina data agendada no ciclo atual
        final dataAgendada = _dataAgendadaNoCiclo(inicioCiclo, diaDoMes, diaCorte);
        final chaveCiclo = '${inicioCiclo.year}-${inicioCiclo.month.toString().padLeft(2, '0')}-${inicioCiclo.day.toString().padLeft(2, '0')}';

        // Se é uma tarefa nova (nunca processada) e o dia JÁ passou no ciclo atual,
        // marca como processado sem inserir transação — evita duplicação com movimentos manuais.
        final dataInicioHoje = DateTime(agora.year, agora.month, agora.day);
        if ((ultimoProcessado == null || ultimoProcessado.isEmpty) && dataAgendada.isBefore(dataInicioHoje)) {
          await db.update('recurring_tasks', {'ultimo_mes_processado': chaveCiclo}, where: 'id = ?', whereArgs: [t['id']]);
          continue;
        }

        // Processa se a data agendada já chegou e não foi processada neste ciclo
        if (!dataAgendada.isAfter(agora) && ultimoProcessado != chaveCiclo) {
          await insertTransaction({
            'valor': t['valor'],
            'tipo': t['tipo'],
            'categoria': t['categoria'],
            'descricao': t['descricao'],
            'data_efetiva': agora.toIso8601String(),
          });
          await db.update('recurring_tasks', {'ultimo_mes_processado': chaveCiclo}, where: 'id = ?', whereArgs: [t['id']]);
        }
      }
    }
  }

  /// Verifica se uma tarefa recorrente, com um dado dia do mês, cai no ciclo atual
  /// com o dia ainda HOJE ou no futuro. Retorna a chave do ciclo se sim, null se já passou.
  /// Usado pelo formulário para perguntar ao utilizador se quer incluir neste ciclo.
  static String? verificarCicloAtual(int diaDoMes, int diaCorte) {
    final agora = DateTime.now();
    final inicioCiclo = _obterInicioCiclo(agora, diaCorte);
    final dataAgendada = _dataAgendadaNoCiclo(inicioCiclo, diaDoMes, diaCorte);
    final dataInicioHoje = DateTime(agora.year, agora.month, agora.day);
    if (dataAgendada.isBefore(dataInicioHoje)) {
      return null; // Dia já passou — próximo ciclo automaticamente
    }
    return '${inicioCiclo.year}-${inicioCiclo.month.toString().padLeft(2, '0')}-${inicioCiclo.day.toString().padLeft(2, '0')}';
  }

  /// Calcula o impacto líquido no saldo das contas fixas pendentes dentro do ciclo.
  /// Pendente = data agendada no ciclo mas ainda não chegou o dia.
  Future<double> getImpactoContasFixasPendentes(
      DateTime inicioCiclo, DateTime fimCiclo, int diaCorte) async {
    final db = await instance.database;
    final agora = DateTime.now();
    final tarefas = await db.query('recurring_tasks');
    double impacto = 0.0;

    for (var t in tarefas) {
      final int diaDoMes = t['dia_do_mes'] as int;
      final String? ultimoProcessado = t['ultimo_mes_processado'] as String?;
      final String? dataEspecifica = t['data_especifica'] as String?;
      final String tipo = t['tipo'] as String;
      final double valor = (t['valor'] as num).toDouble();

      DateTime? dataAgendada;
      String? chaveEsperada;

      if (dataEspecifica != null && dataEspecifica.isNotEmpty) {
        // Data específica: data fixa
        final partes = dataEspecifica.split('-');
        dataAgendada = DateTime(int.parse(partes[0]), int.parse(partes[1]), int.parse(partes[2]));
        chaveEsperada = dataEspecifica;
      } else {
        // Mensal recorrente: calcula data agendada no ciclo
        dataAgendada = _dataAgendadaNoCiclo(inicioCiclo, diaDoMes, diaCorte);
        chaveEsperada = '${inicioCiclo.year}-${inicioCiclo.month.toString().padLeft(2, '0')}-${inicioCiclo.day.toString().padLeft(2, '0')}';
      }

      // Pendente se: dentro do ciclo, não processada ainda, e no futuro
      if (!dataAgendada.isBefore(inicioCiclo) &&
          !dataAgendada.isAfter(fimCiclo) &&
          ultimoProcessado != chaveEsperada &&
          dataAgendada.isAfter(agora)) {
        switch (tipo) {
          case 'Receita':
            impacto += valor;
            break;
          case 'Despesa':
            impacto -= valor;
            break;
          case 'Poupança':
            impacto -= valor;
            break;
          case 'Retirar Poupança':
            impacto += valor;
            break;
        }
      }
    }
    return impacto;
  }

  Future<List<Map<String, dynamic>>> getRecurringTasks() async {
    final db = await instance.database;
    return await db.query('recurring_tasks');
  }

  Future<int> insertRecurringTask(Map<String, dynamic> row) async {
    final db = await instance.database;
    return await db.insert('recurring_tasks', row);
  }

  Future<int> deleteRecurringTask(int id) async {
    final db = await instance.database;
    return await db.delete('recurring_tasks', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> updateRecurringTask(Map<String, dynamic> row) async {
    final db = await instance.database;
    int id = row['id'];
    return await db.update('recurring_tasks', row, where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getCategorias() async {
    final db = await instance.database;
    return await db.query('categorias', orderBy: 'nome ASC');
  }

  // --- FUNÇÃO INSERIR CATEGORIA CORRIGIDA E ÚNICA ---
  Future<void> insertCategory(String nome, {double limite = 0.0}) async {
    final db = await instance.database;
    await db.insert('categorias', {'nome': nome, 'limite': limite}, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<int> deleteCategory(String nome) async {
    if (nome == 'Geral') return 0; 
    
    final db = await instance.database;
    return await db.delete('categorias', where: 'nome = ?', whereArgs: [nome]);
  }

  Future<void> updateCategoryLimit(String nome, double limite) async {
    final db = await instance.database;
    await db.update('categorias', {'limite': limite}, where: 'nome = ?', whereArgs: [nome]);
  }

  Future<int> insertTransaction(Map<String, dynamic> row) async {
    final db = await instance.database;
    return await db.insert('transactions', row);
  }

  Future<int> updateTransaction(Map<String, dynamic> row) async {
    final db = await instance.database;
    int id = row['id'];
    return await db.update('transactions', row, where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> readAllTransactions(String dataInicio, String dataFim) async {
    final db = await instance.database;
    if (dataInicio.isEmpty && dataFim.isEmpty) {
      return await db.query('transactions', orderBy: 'data_efetiva DESC');
    }
    return await db.query('transactions', 
      where: 'data_efetiva >= ? AND data_efetiva <= ?', 
      whereArgs: [dataInicio, dataFim], 
      orderBy: 'data_efetiva DESC'
    );
  }

  Future<int> deleteTransaction(int id) async {
    final db = await instance.database;
    return await db.delete('transactions', where: 'id = ?', whereArgs: [id]);
  }

  Future<Map<String, double>> getResumo(String dataInicio, String dataFim) async {
    final db = await instance.database;
    final resDespesas = await db.rawQuery("SELECT SUM(valor) as total FROM transactions WHERE tipo = 'Despesa' AND data_efetiva >= ? AND data_efetiva <= ?", [dataInicio, dataFim]);
    final resReceitas = await db.rawQuery("SELECT SUM(valor) as total FROM transactions WHERE tipo = 'Receita' AND data_efetiva >= ? AND data_efetiva <= ?", [dataInicio, dataFim]);
    final resPoupancaMes = await db.rawQuery("SELECT SUM(valor) as total FROM transactions WHERE tipo = 'Poupança' AND data_efetiva >= ? AND data_efetiva <= ?", [dataInicio, dataFim]);
    final resRetirarPoupancaMes = await db.rawQuery("SELECT SUM(valor) as total FROM transactions WHERE tipo = 'Retirar Poupança' AND data_efetiva >= ? AND data_efetiva <= ?", [dataInicio, dataFim]);
    
    final resPoupancaTotal = await db.rawQuery("SELECT SUM(valor) as total FROM transactions WHERE tipo = 'Poupança'");
    final resRetirarPoupancaTotal = await db.rawQuery("SELECT SUM(valor) as total FROM transactions WHERE tipo = 'Retirar Poupança'");
    
    double totalDespesas = (resDespesas.first['total'] ?? 0.0) as double;
    double totalReceitas = (resReceitas.first['total'] ?? 0.0) as double;
    double totalPoupancaMes = (resPoupancaMes.first['total'] ?? 0.0) as double;
    double totalRetirarPoupancaMes = (resRetirarPoupancaMes.first['total'] ?? 0.0) as double;
    double totalPoupancaGlobal = (resPoupancaTotal.first['total'] ?? 0.0) as double;
    double totalRetirarPoupancaGlobal = (resRetirarPoupancaTotal.first['total'] ?? 0.0) as double;
    
    // Calcula o valor líquido da poupança (O que entrou menos o que saiu)
    double poupancaLiquidaMes = totalPoupancaMes - totalRetirarPoupancaMes;
    double poupancaLiquidaGlobal = totalPoupancaGlobal - totalRetirarPoupancaGlobal;
    
    return {
      'despesas': totalDespesas,
      'receitas': totalReceitas,
      'poupanca_mes': poupancaLiquidaMes,
      'poupanca_total': poupancaLiquidaGlobal,
      // O Saldo desconta as despesas e a poupança líquida (se retiraste poupança, ela volta a somar ao saldo livre!)
      'saldo': totalReceitas - totalDespesas - poupancaLiquidaMes,
    };
  }

  Future<Map<String, double>> getDespesasPorCategoria(String dataInicio, String dataFim) async {
    final db = await instance.database;
    final List<Map<String, dynamic>> resultado = await db.rawQuery(
      "SELECT categoria, SUM(valor) as total FROM transactions WHERE tipo = 'Despesa' AND data_efetiva >= ? AND data_efetiva <= ? GROUP BY categoria", [dataInicio, dataFim]
    );
    Map<String, double> mapa = {};
    for (var linha in resultado) {
      mapa[linha['categoria'] as String] = (linha['total'] as num).toDouble();
    }
    return mapa;
  }

  Future<String?> getCategoriaDaPalavra(String texto) async {
    final db = await instance.database;
    final termo = texto.toLowerCase().trim();
    final resultado = await db.rawQuery("SELECT categoria FROM dictionary WHERE palavra_chave LIKE ? OR ? LIKE '%' || palavra_chave || '%' LIMIT 1", ['%$termo%', termo]);
    if (resultado.isNotEmpty) return resultado.first['categoria'] as String;
    return null;
  }

  Future<void> aprenderPalavra(String descricao, String categoria) async {
    final db = await instance.database;
    final palavraLimpa = descricao.toLowerCase().trim().split(' ')[0];
    final resultado = await db.query('dictionary', where: 'palavra_chave = ?', whereArgs: [palavraLimpa]);
    
    if (resultado.isEmpty) {
      await db.insert('dictionary', {'palavra_chave': palavraLimpa, 'categoria': categoria});
    } else {
      await db.update('dictionary', {'categoria': categoria}, where: 'palavra_chave = ?', whereArgs: [palavraLimpa]);
    }
    await db.rawUpdate("UPDATE transactions SET categoria = ? WHERE LOWER(descricao) LIKE ?", [categoria, '%$palavraLimpa%']);
  }
}