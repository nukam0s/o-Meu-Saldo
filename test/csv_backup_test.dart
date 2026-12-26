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

  BackupExportData buildExportData() {
    return BackupExportData(
      categorias: const <Map<String, dynamic>>[
        {'nome': 'Geral', 'limite': 0.0},
        {'nome': 'Saldo anterior', 'limite': 0.0},
        {'nome': 'Casa', 'limite': 800.0},
        {'nome': 'Casa; Especial', 'limite': 0.0},
      ],
      dicionario: const <Map<String, dynamic>>[
        {'palavra_chave': 'Café', 'categoria': 'Restauração'},
        {'palavra_chave': 'cafe', 'categoria': 'Lazer'}, // duplicado normalizado
        {'palavra_chave': 'salario', 'categoria': 'Ordenado'},
      ],
      tarefasRecorrentes: const <Map<String, dynamic>>[
        {
          'id': 7,
          'valor': 300.0,
          'tipo': 'Despesa',
          'categoria': 'Habitação',
          'descricao': 'Renda',
          'dia_do_mes': 5,
          'data_especifica': null,
          'ultimo_mes_processado': '2026-03-05',
        },
        {
          'id': 9,
          'valor': 12.5,
          'tipo': 'Despesa',
          'categoria': 'Saúde',
          'descricao': 'Consulta',
          'dia_do_mes': 10,
          'data_especifica': '2026-05-10',
          'ultimo_mes_processado': '2026-05-10',
        },
      ],
      ocorrencias: const <Map<String, dynamic>>[
        {'task_id': 7, 'ocorrencia': '2026-03-05'},
        {'task_id': 9, 'ocorrencia': '2026-05-10'},
      ],
      transacoes: const <Map<String, dynamic>>[
        {
          'valor': 10.0,
          'tipo': 'Despesa',
          'categoria': 'Casa; Especial',
          'descricao': 'Café; "especial"\nlinha 2',
          'data_efetiva': '2026-03-10T12:00:00.000',
          'auto_gerado': 0,
          'auto_key': null,
        },
        {
          'valor': 99.0,
          'tipo': 'Receita',
          'categoria': 'Saldo anterior',
          'descricao': 'Saldo anterior',
          'data_efetiva': '2026-03-01T00:00:00.000',
          'auto_gerado': 1,
          'auto_key': 'saldo:2026-03-01',
        },
        {
          'valor': 300.0,
          'tipo': 'Despesa',
          'categoria': 'Habitação',
          'descricao': 'Renda',
          'data_efetiva': '2026-03-05T12:00:00.000',
          'auto_gerado': 0,
          'auto_key': 'fixa:7:2026-03-05',
        },
      ],
      poupancaInicial: 1234.56,
      isDarkMode: true,
      appColor: 0xFF00897B,
      diaCorte: 15,
    );
  }

  group('encodeBackupCsv', () {
    test('quoting com ;, aspas e newlines, versão 2, exclusão de carry e dedup', () {
      final csv = encodeBackupCsv(buildExportData());

      expect(csv.split('\n').first, 'Data;Tipo;Categoria;Descrição;Valor');
      expect(csv, contains('META;Versao;2'));
      expect(csv, contains('META;DiaCorte;;;15'));
      expect(csv, contains('META;PoupancaInicial;;;1234,56'));

      // Descrição com ; aspas e newline fica entre aspas e com aspas duplicadas.
      expect(csv, contains('"Café; ""especial""\nlinha 2"'));

      // Categoria com ; também fica entre aspas.
      expect(csv, contains('"Casa; Especial"'));

      // Todas as categorias (incluindo limite 0) são exportadas.
      expect(
        'META;CategoriaLimite;'.allMatches(csv).length,
        4,
        reason: 'todas as categorias devem ser exportadas',
      );
      expect(csv, contains('META;CategoriaLimite;Casa;;800,00'));
      expect(
        csv,
        contains('META;CategoriaLimite;"Casa; Especial";;0,00'),
      );

      // Dicionário deduplicado por keyword normalizada (Café/cafe -> 1 linha).
      expect('META;Dicionario;'.allMatches(csv).length, 2);

      // Linha derivada de saldo anterior NÃO é exportada.
      expect(csv, isNot(contains('saldo:2026-03-01')));
      expect(
        csv,
        isNot(contains('2026-03-01;Receita;Saldo anterior;Saldo anterior')),
      );

      // Transações reais (manual + fixa) são exportadas com decimal vírgula.
      expect(csv, contains('2026-03-05;Despesa;Habitação;Renda;300,00'));

      // Ocorrências com índice da tarefa.
      expect(csv, contains('META;Ocorrencia;0;2026-03-05'));
      expect(csv, contains('META;Ocorrencia;1;2026-05-10'));
    });

    test('roundtrip v2 preserva metas, categorias, dicionário, tarefas e ocorrências', () {
      final csv = encodeBackupCsv(buildExportData());
      final decoded = decodeBackupCsv(csv);

      expect(decoded.version, 2);
      expect(decoded.isLegacy, isFalse);

      expect(decoded.settings.poupancaInicialCents, 123456);
      expect(decoded.settings.isDarkMode, isTrue);
      expect(decoded.settings.appColor, 0xFF00897B);
      expect(decoded.settings.diaCorte, 15);

      final catMap = {
        for (final c in decoded.categorias) c.nome: c.limiteCents,
      };
      expect(catMap['Geral'], 0);
      expect(catMap['Saldo anterior'], 0);
      expect(catMap['Casa'], 80000);
      expect(catMap['Casa; Especial'], 0);
      expect(catMap['Habitação'], 0); // referenciada, limite implícito 0
      expect(catMap['Saúde'], 0);
      expect(catMap['Restauração'], 0);

      // Dicionário deduplicado (Café/cafe) + salario.
      expect(decoded.dicionario, hasLength(2));
      final cafe = decoded.dicionario.firstWhere(
        (d) => d.palavraChave == 'Café',
      );
      expect(cafe.categoria, 'Restauração');
      expect(
        decoded.dicionario.any((d) => d.palavraChave == 'cafe'),
        isFalse,
      );

      expect(decoded.tarefas, hasLength(2));
      final renda = decoded.tarefas[0];
      expect(renda.valorCents, 30000);
      expect(renda.tipo, 'Despesa');
      expect(renda.categoria, 'Habitação');
      expect(renda.descricao, 'Renda');
      expect(renda.diaDoMes, 5);
      expect(renda.dataEspecifica, isNull);
      expect(renda.ultimoMesProcessado, '2026-03-05');

      final consulta = decoded.tarefas[1];
      expect(consulta.valorCents, 1250);
      expect(consulta.diaDoMes, 10);
      expect(consulta.dataEspecifica, '2026-05-10');
      expect(consulta.ultimoMesProcessado, '2026-05-10');

      expect(decoded.ocorrencias, hasLength(2));
      expect(decoded.ocorrencias[0].taskIndex, 0);
      expect(decoded.ocorrencias[0].ocorrencia, '2026-03-05');
      expect(decoded.ocorrencias[1].taskIndex, 1);
      expect(decoded.ocorrencias[1].ocorrencia, '2026-05-10');

      // Carry derivado excluído; ficam manual (com newline) + fixa.
      expect(decoded.transacoes, hasLength(2));
      final manual = decoded.transacoes.firstWhere(
        (t) => t.categoria == 'Casa; Especial',
      );
      expect(manual.descricao, 'Café; "especial"\nlinha 2');
      expect(manual.valorCents, 1000);
      expect(manual.tipo, 'Despesa');
      expect(manual.dataEfetiva, '2026-03-10T12:00:00.000');

      final fixa = decoded.transacoes.firstWhere(
        (t) => t.categoria == 'Habitação',
      );
      expect(fixa.valorCents, 30000);
      expect(fixa.dataEfetiva, '2026-03-05T12:00:00.000');
    });
  });

  group('compatibilidade legada e validação', () {
    test('backup antigo sem versão ignora Saldo anterior e semeia ocorrências', () {
      const legacy = '''
Data;Tipo;Categoria;Descrição;Valor
META;PoupancaInicial;;;500,00
META;IsDarkMode;;;false
META;AppColor;;;123
META;DiaCorte;;;1
META;CategoriaLimite;Casa;;800,00
META;Recorrente;Habitação;Renda;300,00|Despesa|5|
META;Dicionario;Restauração;;cafe
2026-03-01;Receita;Saldo anterior;Saldo anterior;99,00
2026-03-02;Receita;Geral;Salário;1000,00
2026-03-05;Despesa;Habitação;Renda;300,00
2026-03-10;Despesa;Casa;Compras;200,00
2026-03-11;Despesa;Casa;Zero;0,00
''';
      final decoded = decodeBackupCsv(legacy);

      expect(decoded.isLegacy, isTrue);
      expect(decoded.version, 1);
      expect(decoded.settings.poupancaInicialCents, 50000);
      expect(decoded.settings.diaCorte, 1);

      // Saldo anterior ignorado; linha zero ignorada por tolerância legada.
      expect(decoded.transacoes, hasLength(3));
      expect(
        decoded.transacoes.any((t) => t.categoria == 'Saldo anterior'),
        isFalse,
      );
      expect(decoded.transacoes.any((t) => t.valorCents == 0), isFalse);

      // Tarefa legada conservada.
      expect(decoded.tarefas, hasLength(1));
      expect(decoded.tarefas.first.descricao, 'Renda');
      expect(decoded.tarefas.first.diaDoMes, 5);

      // Ocorrência semeada a partir da transação fixa correspondente.
      expect(decoded.ocorrencias, hasLength(1));
      expect(decoded.ocorrencias.first.taskIndex, 0);
      expect(decoded.ocorrencias.first.ocorrencia, '2026-03-05');

      final catMap = {
        for (final c in decoded.categorias) c.nome: c.limiteCents,
      };
      expect(catMap['Casa'], 80000);
      expect(catMap.containsKey('Geral'), isTrue);
      expect(catMap.containsKey('Saldo anterior'), isTrue);
      expect(catMap.containsKey('Habitação'), isTrue);
      expect(catMap.containsKey('Restauração'), isTrue);
    });

    test('rejeita cabeçalho inválido', () {
      expect(
        () => decodeBackupCsv('Data;Tipo\nMETA;Versao;2\n'),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('rejeita ficheiro vazio', () {
      expect(
        () => decodeBackupCsv('   \n'),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('rejeita tipo inválido com número de linha', () {
      const csv = 'Data;Tipo;Categoria;Descrição;Valor\n'
          'META;Versao;2\n'
          '2026-03-10;Investimento;Geral;X;10,00\n';
      expect(
        () => decodeBackupCsv(csv),
        throwsA(
          isA<BackupFormatException>()
              .having((e) => e.linha, 'linha', 3)
              .having((e) => e.message, 'message', contains('Tipo')),
        ),
      );
    });

    test('rejeita datas inválidas (inclui 2026-02-30)', () {
      const csv = 'Data;Tipo;Categoria;Descrição;Valor\n'
          'META;Versao;2\n'
          '2026-02-30;Despesa;Geral;X;10,00\n';
      expect(
        () => decodeBackupCsv(csv),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('rejeita dinheiro negativo, inválido e zero em v2', () {
      const cabecalho = 'Data;Tipo;Categoria;Descrição;Valor\nMETA;Versao;2\n';
      for (final valor in <String>['-5,00', 'abc', '0,00', '1.234']) {
        expect(
          () => decodeBackupCsv(
            '${cabecalho}2026-03-10;Despesa;Geral;X;$valor\n',
          ),
          throwsA(isA<BackupFormatException>()),
          reason: 'valor "$valor" deve ser rejeitado',
        );
      }
    });

    test('rejeita dia de tarefa fora de 1..31 e data específica inválida', () {
      const cabecalho = 'Data;Tipo;Categoria;Descrição;Valor\nMETA;Versao;2\n';
      for (final dia in <String>['0', '32', 'abc']) {
        expect(
          () => decodeBackupCsv(
            '${cabecalho}META;Recorrente;Geral;X;10,00|Despesa|$dia|\n',
          ),
          throwsA(isA<BackupFormatException>()),
          reason: 'dia "$dia" deve ser rejeitado',
        );
      }
      expect(
        () => decodeBackupCsv(
          '${cabecalho}META;Recorrente;Geral;X;10,00|Despesa|5|2026-02-30\n',
        ),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('rejeita ocorrência com índice inexistente ou data inválida', () {
      const cabecalho = 'Data;Tipo;Categoria;Descrição;Valor\nMETA;Versao;2\n';
      expect(
        () => decodeBackupCsv('${cabecalho}META;Ocorrencia;5;2026-03-05\n'),
        throwsA(isA<BackupFormatException>()),
      );
      const comTarefa =
          '${cabecalho}META;Recorrente;Geral;X;10,00|Despesa|5|\n';
      expect(
        () => decodeBackupCsv('${comTarefa}META;Ocorrencia;0;2026-13-01\n'),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('rejeita metadados inválidos e largura errada', () {
      const cabecalho = 'Data;Tipo;Categoria;Descrição;Valor\n';
      expect(
        () => decodeBackupCsv('${cabecalho}META;Versao;2\nMETA;Desconhecido;;;x\n'),
        throwsA(isA<BackupFormatException>()),
      );
      expect(
        () => decodeBackupCsv('${cabecalho}META;Versao;2\nMETA;DiaCorte;;;32\n'),
        throwsA(isA<BackupFormatException>()),
      );
      expect(
        () => decodeBackupCsv('${cabecalho}META;Versao;2\nMETA;IsDarkMode;;;sim\n'),
        throwsA(isA<BackupFormatException>()),
      );
      expect(
        () => decodeBackupCsv(
          '${cabecalho}META;Versao;2\nMETA;PoupancaInicial;;;-1,00\n',
        ),
        throwsA(isA<BackupFormatException>()),
      );
      expect(
        () => decodeBackupCsv(
          '${cabecalho}META;Versao;2\n2026-03-10;Despesa;Geral;X\n',
        ),
        throwsA(isA<BackupFormatException>()),
      );
      expect(
        () => decodeBackupCsv(
          '${cabecalho}META;Versao;2\nMETA;Versao;2\n',
        ),
        throwsA(isA<BackupFormatException>()),
      );
      expect(
        () => decodeBackupCsv('${cabecalho}META;Versao;3\n'),
        throwsA(isA<BackupFormatException>()),
      );
    });
  });

  group('importação atómica na BD', () {
    test('falha a meio reverte tudo e mantém os dados antigos', () async {
      final helper = await openMemory();
      await helper.insertTransaction({
        'valor': 50.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'Antiga',
        'data_efetiva': '2026-01-10T12:00:00.000',
      });
      await helper.insertCategory('Casa');
      await helper.insertRecurringTask({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Tarefa antiga',
        'dia_do_mes': 5,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      final db = await helper.database;
      await db.insert('dictionary', {
        'palavra_chave': 'cafe',
        'categoria': 'Geral',
      });

      // Dados deliberadamente inválidos a nível de BD: ocorrência para
      // tarefa inexistente (o codec nunca produziria isto).
      final invalido = BackupImportData(
        version: 2,
        isLegacy: false,
        categorias: const [
          BackupCategory(nome: 'Geral', limiteCents: 0),
        ],
        dicionario: const [],
        tarefas: const [],
        ocorrencias: const [
          BackupOccurrence(taskIndex: 0, ocorrencia: '2026-03-05'),
        ],
        transacoes: const [
          BackupTransaction(
            dataEfetiva: '2026-03-10T12:00:00.000',
            tipo: 'Despesa',
            categoria: 'Geral',
            descricao: 'Importada',
            valorCents: 100,
          ),
        ],
        settings: const BackupSettings(),
      );

      await expectLater(
        helper.importarBackupAtomicamente(invalido),
        throwsA(isA<StateError>()),
      );

      // Nada mudou: transação antiga, categoria, tarefa e dicionário intactos.
      expect(await countRows(helper, 'transactions'), 1);
      final tx = await db.query('transactions');
      expect(tx.single['descricao'], 'Antiga');
      expect(
        await countRows(helper, 'categorias', where: 'nome = ?', whereArgs: ['Casa']),
        1,
      );
      expect(await countRows(helper, 'recurring_tasks'), 1);
      expect(await countRows(helper, 'dictionary'), 1);
      expect(await countRows(helper, 'recurring_occurrences'), 0);
    });

    test('roundtrip com saldo anterior: saldo igual e sem carry duplicado', () async {
      final a = await openMemory();
      final now = DateTime(2026, 3, 20, 10);

      // Ciclo anterior (Fevereiro): +100.
      await a.insertTransaction({
        'valor': 100.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'Receita fev',
        'data_efetiva': '2026-02-10T12:00:00.000',
      });
      // Ciclo atual (Março): +1000 -200 -300 fixa = +500 (+100 carry = 600).
      await a.insertTransaction({
        'valor': 1000.0,
        'tipo': 'Receita',
        'categoria': 'Geral',
        'descricao': 'Salário',
        'data_efetiva': '2026-03-02T12:00:00.000',
      });
      await a.insertTransaction({
        'valor': 200.0,
        'tipo': 'Despesa',
        'categoria': 'Casa',
        'descricao': 'Compras',
        'data_efetiva': '2026-03-10T12:00:00.000',
      });
      await a.updateCategoryLimit('Habitação', 500.0);
      await a.insertRecurringTask({
        'valor': 300.0,
        'tipo': 'Despesa',
        'categoria': 'Habitação',
        'descricao': 'Renda',
        'dia_do_mes': 5,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await a.processarDespesasFixas(1, agora: now);
      await a.processarSaldosAnteriores(1, agora: now);

      final aDb = await a.database;
      final aCarries = await aDb.query(
        'transactions',
        where: "auto_key LIKE 'saldo:%'",
      );
      expect(aCarries, hasLength(1));
      final resumoA = await a.getResumoRange(
        DateTime(2026, 3, 1),
        DateTime(2026, 4, 1),
      );
      expect(money.centsFromDb(resumoA['saldo']), 60000);

      // Dicionário com duplicado normalizado.
      await aDb.insert('dictionary', {
        'palavra_chave': 'Cafe',
        'categoria': 'Restauração',
      });
      await aDb.insert('dictionary', {
        'palavra_chave': 'café',
        'categoria': 'Lazer',
      });

      final exportData = BackupExportData(
        categorias: await a.getCategorias(),
        dicionario: await a.getDictionaryEntries(),
        tarefasRecorrentes: await a.getRecurringTasks(),
        ocorrencias: await a.getRecurringOccurrences(),
        transacoes: await a.readAllTransactions('', ''),
        poupancaInicial: 50.0,
        isDarkMode: false,
        appColor: 0xFF00897B,
        diaCorte: 1,
      );
      final csv = encodeBackupCsv(exportData);
      final decoded = decodeBackupCsv(csv);

      // Export exclui a linha derivada de carry; inclui as 4 reais.
      expect(decoded.transacoes, hasLength(4));
      expect(decoded.dicionario, hasLength(1));
      expect(decoded.tarefas, hasLength(1));
      expect(decoded.ocorrencias, hasLength(1));
      expect(decoded.settings.poupancaInicialCents, 5000);

      // Importa noutra BD limpa.
      final b = await openMemory();
      await b.insertTransaction({
        'valor': 999.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Lixo antigo',
        'data_efetiva': '2026-01-01T12:00:00.000',
      });
      final importadas = await b.importarBackupAtomicamente(decoded);
      expect(importadas, 4);
      await b.processarSaldosAnteriores(1, agora: now);

      final bDb = await b.database;
      // Transações reais são manuais (sem auto_key/auto_gerado).
      final bReais = await bDb.query(
        'transactions',
        where: "auto_key IS NULL OR auto_key NOT LIKE 'saldo:%'",
      );
      expect(bReais, hasLength(4));
      for (final row in bReais) {
        expect(row['auto_key'], isNull);
        expect((row['auto_gerado'] as num?)?.toInt() ?? 0, 0);
      }
      final bCarries = await bDb.query(
        'transactions',
        where: "auto_key LIKE 'saldo:%'",
      );
      expect(bCarries, hasLength(1));
      expect(bCarries.single['valor'], 100.0);

      final resumoB = await b.getResumoRange(
        DateTime(2026, 3, 1),
        DateTime(2026, 4, 1),
      );
      expect(money.centsFromDb(resumoB['saldo']), 60000);

      // Categorias (incluindo default e limite) restauradas.
      final catB = await b.getCategorias();
      final mapB = {
        for (final c in catB)
          c['nome'] as String: money.centsFromDb(c['limite']),
      };
      expect(mapB['Geral'], 0);
      expect(mapB['Saldo anterior'], 0);
      expect(mapB['Habitação'], 50000);

      // Ocorrência restaurada: o motor não duplica a fixa no mesmo ciclo.
      // As transações importadas são manuais (sem auto_key 'fixa:'), pelo que
      // o total após o motor continua 5 (4 reais + 1 carry).
      await b.processarDespesasFixas(1, agora: now);
      expect(
        await countRows(b, 'transactions', where: "auto_key LIKE 'fixa:%'"),
        0,
      );
      expect(
        await countRows(b, 'transactions', where: 'descricao = ?', whereArgs: ['Renda']),
        1,
      );
      expect(await countRows(b, 'transactions'), 5);
      expect(await countRows(b, 'recurring_occurrences'), 1);
    });

    test('backup legado importado não duplica despesa fixa já lançada', () async {
      const legacy = '''
Data;Tipo;Categoria;Descrição;Valor
META;PoupancaInicial;;;0,00
META;DiaCorte;;;1
META;Recorrente;Habitação;Renda;300,00|Despesa|5|
2026-03-02;Receita;Geral;Salário;1000,00
2026-03-05;Despesa;Habitação;Renda;300,00
''';
      final decoded = decodeBackupCsv(legacy);
      expect(decoded.isLegacy, isTrue);
      expect(decoded.transacoes, hasLength(2));
      expect(decoded.ocorrencias, hasLength(1));

      final helper = await openMemory();
      await helper.importarBackupAtomicamente(decoded);
      await helper.processarDespesasFixas(1, agora: DateTime(2026, 3, 20, 10));

      // A linha fixa importada continua a ser a única (nenhuma nova gerada).
      expect(await countRows(helper, 'transactions'), 2);
      expect(
        await countRows(helper, 'transactions', where: "auto_key LIKE 'fixa:%'"),
        0,
      );
      expect(await countRows(helper, 'recurring_occurrences'), 1);
    });
  });

  group('N-03 — deteção legada de Saldo anterior', () {
    test('carry com categoria renomeada pelo bug antigo é ignorado', () {
      const legacy = '''
Data;Tipo;Categoria;Descrição;Valor
META;DiaCorte;;;1
2026-03-01;Receita;Lazer;Saldo anterior;99,00
2026-03-02;Receita;Geral;Salário;1000,00
''';
      final decoded = decodeBackupCsv(legacy);
      expect(decoded.isLegacy, isTrue);
      expect(decoded.transacoes, hasLength(1));
      expect(decoded.transacoes.single.descricao, 'Salário');
      expect(
        decoded.transacoes.any((t) => t.categoria == 'Lazer'),
        isFalse,
      );
    });

    test('movimento manual na categoria Saldo anterior com outra descrição é preservado', () {
      const legacy = '''
Data;Tipo;Categoria;Descrição;Valor
META;DiaCorte;;;1
2026-03-01;Receita;Saldo anterior;Saldo anterior;99,00
2026-03-02;Despesa;Saldo anterior;Ajuste manual;5,00
''';
      final decoded = decodeBackupCsv(legacy);
      expect(decoded.isLegacy, isTrue);
      expect(decoded.transacoes, hasLength(1));
      expect(decoded.transacoes.single.descricao, 'Ajuste manual');
      expect(decoded.transacoes.single.categoria, 'Saldo anterior');
    });

    test('carry legado normal é ignorado', () {
      const legacy = '''
Data;Tipo;Categoria;Descrição;Valor
META;DiaCorte;;;1
2026-03-01;Receita;Saldo anterior;Saldo anterior;99,00
''';
      final decoded = decodeBackupCsv(legacy);
      expect(decoded.transacoes, isEmpty);
    });
  });

  group('N-04 — semeadura tolerante de ocorrências legadas', () {
    test('tarefa editada (valor/categoria diferentes) não duplica no arranque', () async {
      const legacy = '''
Data;Tipo;Categoria;Descrição;Valor
META;DiaCorte;;;1
META;Recorrente;Habitação;Renda;350,00|Despesa|5|
2026-03-05;Despesa;Lazer;Renda;300,00
''';
      final decoded = decodeBackupCsv(legacy);
      expect(decoded.tarefas.single.valorCents, 35000);
      expect(decoded.transacoes, hasLength(1));
      expect(decoded.ocorrencias, hasLength(1));
      expect(decoded.ocorrencias.single.ocorrencia, '2026-03-05');

      final helper = await openMemory();
      await helper.importarBackupAtomicamente(decoded);
      await helper.processarDespesasFixas(1, agora: DateTime(2026, 3, 20, 10));
      expect(await countRows(helper, 'transactions'), 1);
      expect(
        await countRows(helper, 'transactions', where: "auto_key LIKE 'fixa:%'"),
        0,
      );
      expect(await countRows(helper, 'recurring_occurrences'), 1);
    });

    test('descrição normalizada (acentos/case) e múltiplas transações', () {
      const legacy = '''
Data;Tipo;Categoria;Descrição;Valor
META;DiaCorte;;;1
META;Recorrente;Saúde;Consulta médica;50,00|Despesa|10|
2026-02-10;Despesa;Geral;consulta  MEDICA;45,00
2026-03-10;Despesa;Saúde;Consulta médica;50,00
''';
      final decoded = decodeBackupCsv(legacy);
      expect(decoded.ocorrencias, hasLength(2));
      expect(
        decoded.ocorrencias.map((o) => o.ocorrencia).toSet(),
        {'2026-02-10', '2026-03-10'},
      );
    });
  });

  group('N-05 — política de exportação v2 sempre importável', () {
    test('linhas legadas inválidas são excluídas com contagem e roundtrip válido', () async {
      final a = await openMemory();
      final db = await a.database;

      await a.insertTransaction({
        'valor': 10.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Válida',
        'data_efetiva': '2026-03-10T12:00:00.000',
      });
      await db.insert('transactions', {
        'valor': 0.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Zero',
        'data_efetiva': '2026-03-10T12:00:00.000',
      });
      await db.insert('transactions', {
        'valor': -5.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Negativa',
        'data_efetiva': '2026-03-10T12:00:00.000',
      });
      await db.insert('transactions', {
        'valor': 5.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Data inválida',
        'data_efetiva': '2026-02-30T12:00:00.000',
      });
      await db.insert('transactions', {
        'valor': 5.0,
        'tipo': 'Investimento',
        'categoria': 'Geral',
        'descricao': 'Tipo inválido',
        'data_efetiva': '2026-03-10T12:00:00.000',
      });
      await db.insert('transactions', {
        'valor': 5.0,
        'tipo': 'Despesa',
        'categoria': '   ',
        'descricao': 'Categoria vazia',
        'data_efetiva': '2026-03-10T12:00:00.000',
      });
      await db.insert('recurring_tasks', {
        'valor': 0.0,
        'tipo': 'Despesa',
        'categoria': 'Geral',
        'descricao': 'Tarefa inválida',
        'dia_do_mes': 0,
        'data_especifica': null,
        'ultimo_mes_processado': '',
      });
      await db.insert('recurring_occurrences', {
        'task_id': 1,
        'ocorrencia': 'invalida',
        'created_at': '2026-01-01T00:00:00.000',
      });

      final resultado = encodeBackupCsvReport(
        BackupExportData(
          categorias: await a.getCategorias(),
          dicionario: await a.getDictionaryEntries(),
          tarefasRecorrentes: await a.getRecurringTasks(),
          ocorrencias: await a.getRecurringOccurrences(),
          transacoes: await a.readAllTransactions('', ''),
          poupancaInicial: -10.0,
          isDarkMode: false,
          appColor: -1,
          diaCorte: 99,
        ),
      );
      expect(resultado.transacoesExportadas, 1);
      expect(resultado.transacoesIgnoradas, 5);

      final decoded = decodeBackupCsv(resultado.csv);
      expect(decoded.isLegacy, isFalse);
      expect(decoded.transacoes, hasLength(1));
      expect(decoded.transacoes.single.descricao, 'Válida');
      expect(decoded.tarefas, isEmpty);
      expect(decoded.ocorrencias, isEmpty);
      expect(decoded.settings.poupancaInicialCents, 0);
      expect(decoded.settings.diaCorte, 31);
      expect(decoded.settings.appColor, 0xFFFFFFFF);

      final b = await openMemory();
      final importadas = await b.importarBackupAtomicamente(decoded);
      expect(importadas, 1);
      expect(await countRows(b, 'transactions'), 1);
    });
  });
}
