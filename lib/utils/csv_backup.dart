/// CSV backup codec (export/import) for a single profile.
///
/// - Uses the `csv` package with `;` as delimiter, proper quoting/escaping.
/// - Adds a `META;Versao;2` marker while remaining compatible with legacy
///   backups (no version marker, no occurrences, auto "Saldo anterior" rows).
/// - [encodeBackupCsv] excludes derived carry rows and exports categories,
///   dictionary (deduplicated by normalized keyword), recurring tasks and
///   their occurrences. Invalid legacy rows (zero/negative amount, invalid
///   date/type/category) are excluded and reported by
///   [encodeBackupCsvReport] so every exported v2 file is always importable
///   (`decode(encode(db))` invariant).
/// - [decodeBackupCsv] parses and validates the ENTIRE file in memory before
///   the caller touches the database. Invalid input throws
///   [BackupFormatException] with a per-line message.
///
/// Notes:
/// - Descriptions are exported verbatim (quoted per CSV rules). Spreadsheet
///   formula neutralization (prefixing `=`, `+`, `-`, `@`) is not applied;
///   open backups in the app or a safe viewer if untrusted descriptions exist.
/// - Date-only transaction rows are stored at 12:00 local to avoid DST
///   midnight edge cases; a time component present in the input is preserved.
library;

import 'package:csv/csv.dart';

import 'category_matcher.dart' as matcher;
import 'cycle_math.dart' as cycle;
import 'money.dart';
import 'transaction_rules.dart';

const String kCsvBackupDelimiter = ';';
const String kCsvBackupVersao = '2';

/// Canonical header kept compatible with previous exports.
const List<String> kCsvBackupHeader = <String>[
  'Data',
  'Tipo',
  'Categoria',
  'Descrição',
  'Valor',
];

const Set<String> kTiposTransacaoValidos = <String>{
  'Despesa',
  'Receita',
  'Poupança',
  'Retirar Poupança',
};

const String _categoriaGeral = 'Geral';
const String _categoriaSaldoAnterior = 'Saldo anterior';

/// Erro de validação do backup com número de linha (1-based) quando aplicável.
class BackupFormatException extends FormatException {
  BackupFormatException(String message, {this.linha, String? source})
      : super(message, source);

  final int? linha;

  @override
  String toString() {
    final base = super.toString();
    if (linha == null) return 'Backup inválido: $base';
    return 'Linha $linha: $base';
  }
}

class BackupExportData {
  const BackupExportData({
    required this.categorias,
    required this.dicionario,
    required this.tarefasRecorrentes,
    required this.ocorrencias,
    required this.transacoes,
    required this.poupancaInicial,
    required this.isDarkMode,
    required this.appColor,
    required this.diaCorte,
  });

  /// Rows from `categorias` (nome, limite).
  final List<Map<String, dynamic>> categorias;

  /// Rows from `dictionary` (palavra_chave, categoria).
  final List<Map<String, dynamic>> dicionario;

  /// Rows from `recurring_tasks` (id, valor, tipo, categoria, descricao,
  /// dia_do_mes, data_especifica, ultimo_mes_processado).
  final List<Map<String, dynamic>> tarefasRecorrentes;

  /// Rows from `recurring_occurrences` (task_id, ocorrencia).
  final List<Map<String, dynamic>> ocorrencias;

  /// Rows from `transactions` (may include derived carry rows; they are
  /// filtered out during encoding).
  final List<Map<String, dynamic>> transacoes;

  final double poupancaInicial;
  final bool isDarkMode;
  final int appColor;
  final int diaCorte;
}

class BackupCategory {
  const BackupCategory({required this.nome, required this.limiteCents});

  final String nome;
  final int limiteCents;
}

class BackupDictionaryEntry {
  const BackupDictionaryEntry({
    required this.palavraChave,
    required this.categoria,
  });

  final String palavraChave;
  final String categoria;
}

class BackupRecurringTask {
  const BackupRecurringTask({
    required this.valorCents,
    required this.tipo,
    required this.categoria,
    required this.descricao,
    required this.diaDoMes,
    required this.dataEspecifica,
    required this.ultimoMesProcessado,
    this.linha,
  });

  final int valorCents;
  final String tipo;
  final String categoria;
  final String descricao;
  final int diaDoMes;

  /// `yyyy-MM-dd` or null.
  final String? dataEspecifica;

  /// Marker restored verbatim (may be empty).
  final String ultimoMesProcessado;
  final int? linha;
}

class BackupOccurrence {
  const BackupOccurrence({
    required this.taskIndex,
    required this.ocorrencia,
  });

  /// 0-based index into [BackupImportData.tarefas] (order of `Recorrente`
  /// lines in the file).
  final int taskIndex;

  /// `yyyy-MM-dd`.
  final String ocorrencia;
}

class BackupTransaction {
  const BackupTransaction({
    required this.dataEfetiva,
    required this.tipo,
    required this.categoria,
    required this.descricao,
    required this.valorCents,
    this.linha,
  });

  final String dataEfetiva;
  final String tipo;
  final String categoria;
  final String descricao;
  final int valorCents;
  final int? linha;
}

class BackupSettings {
  const BackupSettings({
    this.poupancaInicialCents,
    this.isDarkMode,
    this.appColor,
    this.diaCorte,
  });

  final int? poupancaInicialCents;
  final bool? isDarkMode;
  final int? appColor;
  final int? diaCorte;
}

class BackupImportData {
  const BackupImportData({
    required this.version,
    required this.isLegacy,
    required this.categorias,
    required this.dicionario,
    required this.tarefas,
    required this.ocorrencias,
    required this.transacoes,
    required this.settings,
  });

  final int version;
  final bool isLegacy;
  final List<BackupCategory> categorias;
  final List<BackupDictionaryEntry> dicionario;

  /// Recurring tasks in file order. [BackupOccurrence.taskIndex] indexes
  /// into this list.
  final List<BackupRecurringTask> tarefas;
  final List<BackupOccurrence> ocorrencias;
  final List<BackupTransaction> transacoes;
  final BackupSettings settings;
}

// ---------------------------------------------------------------------------
// Export
// ---------------------------------------------------------------------------

/// Resultado da codificação de um backup CSV.
class BackupEncodeResult {
  const BackupEncodeResult({
    required this.csv,
    required this.transacoesExportadas,
    required this.transacoesIgnoradas,
  });

  final String csv;

  /// Movimentos reais incluídos no ficheiro.
  final int transacoesExportadas;

  /// Movimentos não derivados excluídos por serem inválidos para o formato
  /// v2 (valor zero/negativo, data/tipo/categoria inválidos). A UI deve
  /// mostrar este número ao utilizador como aviso.
  final int transacoesIgnoradas;
}

/// Encodes [data] into a version 2 CSV backup string (`;` delimiter, UTF-8).
String encodeBackupCsv(BackupExportData data) =>
    encodeBackupCsvReport(data).csv;

/// Como [encodeBackupCsv], mas devolve também o número de movimentos
/// inválidos ignorados para a UI poder mostrar um aviso visível.
///
/// Política (invariante `decodeBackupCsv(encodeBackupCsv(db))` é sempre
/// válido para qualquer BD alcançável):
/// - linhas derivadas de saldo anterior nunca são exportadas (recalculadas);
/// - linhas com valor zero/negativo, data/tipo/categoria inválidos são
///   excluídas e contadas em [BackupEncodeResult.transacoesIgnoradas];
/// - limites negativos e poupança inicial negativa são limitados a 0;
/// - tarefas/ocorrências inválidas são ignoradas (índices remapeados).
BackupEncodeResult encodeBackupCsvReport(BackupExportData data) {
  final rows = <List<dynamic>>[];
  rows.add(kCsvBackupHeader);
  rows.add(<dynamic>['META', 'Versao', kCsvBackupVersao]);

  final poupancaCents = centsFromDb(data.poupancaInicial);
  final poupancaSegura = poupancaCents < 0 ? 0 : poupancaCents;
  rows.add(<dynamic>[
    'META',
    'PoupancaInicial',
    '',
    '',
    _formatCentsForCsv(poupancaSegura),
  ]);
  rows.add(<dynamic>[
    'META',
    'IsDarkMode',
    '',
    '',
    data.isDarkMode ? 'true' : 'false',
  ]);
  final corSegura = data.appColor & 0xFFFFFFFF;
  rows.add(<dynamic>['META', 'AppColor', '', '', corSegura.toString()]);
  final diaCorteSeguro =
      data.diaCorte < 1 ? 1 : (data.diaCorte > 31 ? 31 : data.diaCorte);
  rows.add(<dynamic>[
    'META',
    'DiaCorte',
    '',
    '',
    diaCorteSeguro.toString(),
  ]);

  // All categories (including limit 0 / unused).
  for (final cat in data.categorias) {
    final nome = _stringOrEmpty(cat['nome']).trim();
    if (nome.isEmpty) continue;
    final limiteCents = centsFromDb(cat['limite']);
    final limiteSeguro = limiteCents < 0 ? 0 : limiteCents;
    rows.add(<dynamic>[
      'META',
      'CategoriaLimite',
      nome,
      '',
      _formatCentsForCsv(limiteSeguro),
    ]);
  }

  // Dictionary deduplicated by normalized keyword (first occurrence wins).
  final palavrasVistas = <String>{};
  for (final d in data.dicionario) {
    final palavra = _stringOrEmpty(d['palavra_chave']).trim();
    final categoria = _stringOrEmpty(d['categoria']).trim();
    if (palavra.isEmpty || categoria.isEmpty) continue;
    final chave = matcher.normalize(palavra);
    if (chave.isEmpty || !palavrasVistas.add(chave)) continue;
    rows.add(<dynamic>['META', 'Dicionario', categoria, '', palavra]);
  }

  // Recurring tasks: only rows accepted by the v2 decoder are emitted;
  // occurrences are mapped to the new (emitted) indexes.
  final tarefaRows = <List<dynamic>>[];
  final taskIdToNewIndex = <int, int>{};
  for (var i = 0; i < data.tarefasRecorrentes.length; i++) {
    final t = data.tarefasRecorrentes[i];
    final categoria = _stringOrEmpty(t['categoria']).trim();
    final descricao = _stringOrEmpty(t['descricao']).trim();
    final valorCents = centsFromDb(t['valor']);
    final tipo = _stringOrEmpty(t['tipo']).trim();
    final dia = _parseIntOrNull(t['dia_do_mes']) ?? 0;
    if (categoria.isEmpty || descricao.isEmpty) continue;
    if (!kTiposTransacaoValidos.contains(tipo)) continue;
    if (valorCents <= 0) continue;
    if (dia < 1 || dia > 31) continue;

    final dataEspRaw = _stringOrEmpty(t['data_especifica']).trim();
    String dataEsp = '';
    if (dataEspRaw.isNotEmpty) {
      final parsed = cycle.tryParseDbDate(dataEspRaw);
      if (parsed == null) continue;
      dataEsp = cycle.dateKey(cycle.dateOnly(parsed));
    }
    final ultimo = _stringOrEmpty(t['ultimo_mes_processado'])
        .trim()
        .replaceAll('|', '');
    final serialized = <String>[
      _formatCentsForCsv(valorCents),
      tipo,
      dia.toString(),
      dataEsp,
      ultimo,
    ].join('|');
    final novoIdx = tarefaRows.length;
    final id = _parseIntOrNull(t['id']);
    if (id != null) taskIdToNewIndex[id] = novoIdx;
    tarefaRows.add(<dynamic>[
      'META',
      'Recorrente',
      categoria,
      descricao,
      serialized,
    ]);
  }
  rows.addAll(tarefaRows);

  // Occurrences grouped per emitted task, deduplicated and sorted.
  final occByNewIndex = <int, List<String>>{};
  for (final occ in data.ocorrencias) {
    final taskId = _parseIntOrNull(occ['task_id']);
    if (taskId == null) continue;
    final novoIdx = taskIdToNewIndex[taskId];
    if (novoIdx == null) continue;
    final rawKey = _stringOrEmpty(occ['ocorrencia']).trim();
    if (rawKey.isEmpty) continue;
    final parsed = cycle.tryParseDbDate(rawKey);
    if (parsed == null) continue;
    final key = cycle.dateKey(cycle.dateOnly(parsed));
    occByNewIndex.putIfAbsent(novoIdx, () => <String>[]).add(key);
  }
  for (var i = 0; i < tarefaRows.length; i++) {
    final keys = occByNewIndex[i];
    if (keys == null || keys.isEmpty) continue;
    keys.sort();
    final vistas = <String>{};
    for (final key in keys) {
      if (!vistas.add(key)) continue;
      rows.add(<dynamic>['META', 'Ocorrencia', i.toString(), key]);
    }
  }

  // Real transactions only: manual + fixed-generated (exclude derived carry).
  // Invalid rows (zero/negative, invalid date/type/category) are excluded
  // and counted so the exported v2 file is always importable.
  var exportadas = 0;
  var ignoradas = 0;
  for (final mov in data.transacoes) {
    if (isDerivedCarryRow(mov)) continue;
    final dataRaw = mov['data_efetiva'];
    final parsed =
        dataRaw is String ? cycle.tryParseDbDate(dataRaw) : null;
    if (parsed == null) {
      ignoradas++;
      continue;
    }
    final tipo = _stringOrEmpty(mov['tipo']).trim();
    if (!kTiposTransacaoValidos.contains(tipo)) {
      ignoradas++;
      continue;
    }
    final categoria = _stringOrEmpty(mov['categoria']).trim();
    if (categoria.isEmpty) {
      ignoradas++;
      continue;
    }
    final valorCents = centsFromDb(mov['valor']);
    if (valorCents <= 0) {
      ignoradas++;
      continue;
    }
    final descricao = _stringOrEmpty(mov['descricao']);
    rows.add(<dynamic>[
      cycle.dateKey(cycle.dateOnly(parsed)),
      tipo,
      categoria,
      descricao,
      _formatCentsForCsv(valorCents),
    ]);
    exportadas++;
  }

  const encoder = CsvEncoder(
    fieldDelimiter: kCsvBackupDelimiter,
    lineDelimiter: '\n',
    addBom: false,
  );
  return BackupEncodeResult(
    csv: encoder.convert(rows),
    transacoesExportadas: exportadas,
    transacoesIgnoradas: ignoradas,
  );
}

// ---------------------------------------------------------------------------
// Import (decode + validate everything in memory)
// ---------------------------------------------------------------------------

class _RawRow {
  _RawRow(this.fields, this.linha);

  final List<String> fields;
  final int linha;

  bool get isBlank => fields.every((f) => f.trim().isEmpty);

  String get first => fields.isEmpty ? '' : fields.first.trim();
}

class _PendingOccurrence {
  const _PendingOccurrence(this.taskIndex, this.ocorrencia, this.linha);

  final int taskIndex;
  final String ocorrencia;
  final int linha;
}

List<_RawRow> _decodeRawRows(String content) {
  var normalized = content;
  if (normalized.startsWith('\uFEFF')) normalized = normalized.substring(1);
  normalized = normalized.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (normalized.trim().isEmpty) {
    throw BackupFormatException('O ficheiro está vazio.');
  }

  List<List<dynamic>> decoded;
  try {
    const decoder = CsvDecoder(
      fieldDelimiter: kCsvBackupDelimiter,
      skipEmptyLines: false,
    );
    decoded = decoder.convert(normalized);
  } catch (e) {
    throw BackupFormatException('CSV malformado: $e');
  }

  final rows = <_RawRow>[];
  var line = 1;
  for (final raw in decoded) {
    final cells = <String>[];
    var embeddedNewlines = 0;
    for (final cell in raw) {
      final value = cell == null ? '' : cell.toString();
      cells.add(value);
      embeddedNewlines += '\n'.allMatches(value).length;
    }
    rows.add(_RawRow(cells, line));
    line += 1 + embeddedNewlines;
  }
  return rows;
}

void _validarCabecalho(List<String> fields, int linha) {
  if (fields.length != 5) {
    throw BackupFormatException(
      'Cabeçalho inválido (esperadas 5 colunas).',
      linha: linha,
    );
  }
  final norm = fields.map((f) => f.trim()).toList(growable: false);
  const esperadoComAcento = <String>[
    'Data',
    'Tipo',
    'Categoria',
    'Descrição',
    'Valor',
  ];
  const esperadoSemAcento = <String>[
    'Data',
    'Tipo',
    'Categoria',
    'Descricao',
    'Valor',
  ];
  bool igual(List<String> esperado) {
    for (var i = 0; i < esperado.length; i++) {
      if (norm[i] != esperado[i]) return false;
    }
    return true;
  }

  if (!igual(esperadoComAcento) && !igual(esperadoSemAcento)) {
    throw BackupFormatException(
      'Cabeçalho inválido. Esperado: Data;Tipo;Categoria;Descrição;Valor',
      linha: linha,
    );
  }
}

void _requireWidth(List<String> fields, int expected, int linha, String kind) {
  if (fields.length != expected) {
    throw BackupFormatException(
      'Linha META "$kind" inválida (esperadas $expected colunas).',
      linha: linha,
    );
  }
}

int _parseMoneyCsv(
  String raw,
  int linha, {
  required String campo,
  required bool allowZero,
}) {
  try {
    return parseMoneyToCents(
      raw,
      allowZero: allowZero,
      allowNegative: false,
    );
  } on MoneyFormatException catch (e) {
    throw BackupFormatException(
      '$campo inválido: ${e.message}',
      linha: linha,
      source: raw,
    );
  }
}

/// Parses and validates the whole CSV backup in memory.
///
/// Throws [BackupFormatException] (with [BackupFormatException.linha] when the
/// problem is tied to a row) without any side effects.
BackupImportData decodeBackupCsv(String content) {
  final rawRows = _decodeRawRows(content);
  final nonBlank = rawRows.where((r) => !r.isBlank).toList(growable: false);
  if (nonBlank.isEmpty) {
    throw BackupFormatException('O ficheiro está vazio.', linha: 1);
  }

  final header = nonBlank.first;
  _validarCabecalho(header.fields, header.linha);
  final dataRows = nonBlank.skip(1).toList(growable: false);
  if (dataRows.isEmpty) {
    throw BackupFormatException('O ficheiro não tem dados.', linha: header.linha);
  }

  // First pass: detect the version marker anywhere in the file.
  var version = 1;
  var versaoEncontrada = false;
  for (final row in dataRows) {
    final f = row.fields;
    if (f.isEmpty) continue;
    if (f[0].trim() == 'META' && f.length >= 2 && f[1].trim() == 'Versao') {
      if (versaoEncontrada) {
        throw BackupFormatException(
          'Marcador de versão duplicado.',
          linha: row.linha,
        );
      }
      versaoEncontrada = true;
      if (f.length != 3) {
        throw BackupFormatException(
          'Linha META "Versao" inválida (esperadas 3 colunas).',
          linha: row.linha,
        );
      }
      final parsed = int.tryParse(f[2].trim());
      if (parsed == null || parsed < 1 || parsed > 2) {
        throw BackupFormatException(
          'Versão de backup não suportada: "${f[2]}".',
          linha: row.linha,
        );
      }
      version = parsed;
    }
  }
  final isLegacy = version < 2;

  final categorias = <String, int>{};
  final dicionario = <String, BackupDictionaryEntry>{};
  final tarefas = <BackupRecurringTask>[];
  final ocorrenciasPendentes = <_PendingOccurrence>[];
  final transacoes = <BackupTransaction>[];

  int? poupancaInicialCents;
  bool? isDarkMode;
  int? appColor;
  int? diaCorte;

  for (final row in dataRows) {
    final f = row.fields;
    final first = row.first;

    if (first == 'META') {
      if (f.length < 2) {
        throw BackupFormatException('Linha META inválida.', linha: row.linha);
      }
      final kind = f[1].trim();
      switch (kind) {
        case 'Versao':
          // Já validada na primeira passagem.
          break;
        case 'PoupancaInicial':
          _requireWidth(f, 5, row.linha, kind);
          poupancaInicialCents = _parseMoneyCsv(
            f[4],
            row.linha,
            campo: 'PoupancaInicial',
            allowZero: true,
          );
          break;
        case 'IsDarkMode':
          _requireWidth(f, 5, row.linha, kind);
          final raw = f[4].trim().toLowerCase();
          if (raw != 'true' && raw != 'false') {
            throw BackupFormatException(
              'Valor booleano inválido para IsDarkMode: "${f[4]}".',
              linha: row.linha,
            );
          }
          isDarkMode = raw == 'true';
          break;
        case 'AppColor':
          _requireWidth(f, 5, row.linha, kind);
          final parsed = int.tryParse(f[4].trim());
          if (parsed == null || parsed < 0 || parsed > 0xFFFFFFFF) {
            throw BackupFormatException(
              'Cor inválida para AppColor: "${f[4]}".',
              linha: row.linha,
            );
          }
          appColor = parsed;
          break;
        case 'DiaCorte':
          _requireWidth(f, 5, row.linha, kind);
          final parsed = int.tryParse(f[4].trim());
          if (parsed == null || parsed < 1 || parsed > 31) {
            throw BackupFormatException(
              'Dia de corte inválido: "${f[4]}" (1 a 31).',
              linha: row.linha,
            );
          }
          diaCorte = parsed;
          break;
        case 'CategoriaLimite':
          _requireWidth(f, 5, row.linha, kind);
          final nome = f[2].trim();
          if (nome.isEmpty) {
            throw BackupFormatException(
              'Categoria sem nome.',
              linha: row.linha,
            );
          }
          final limiteCents = _parseMoneyCsv(
            f[4],
            row.linha,
            campo: 'Limite da categoria "$nome"',
            allowZero: true,
          );
          categorias[nome] = limiteCents;
          break;
        case 'Recorrente':
          _requireWidth(f, 5, row.linha, kind);
          final categoria = f[2].trim();
          if (categoria.isEmpty) {
            throw BackupFormatException(
              'Tarefa recorrente sem categoria.',
              linha: row.linha,
            );
          }
          final descricao = f[3].trim();
          if (descricao.isEmpty) {
            throw BackupFormatException(
              'Tarefa recorrente sem descrição.',
              linha: row.linha,
            );
          }
          final partes = f[4].split('|');
          if (partes.length < 3 || partes.length > 5) {
            throw BackupFormatException(
              'Formato de tarefa recorrente inválido.',
              linha: row.linha,
            );
          }
          final valorCents = _parseMoneyCsv(
            partes[0],
            row.linha,
            campo: 'Valor da tarefa recorrente',
            allowZero: false,
          );
          final tipo = partes[1].trim();
          if (!kTiposTransacaoValidos.contains(tipo)) {
            throw BackupFormatException(
              'Tipo de movimento inválido: "$tipo".',
              linha: row.linha,
            );
          }
          final dia = int.tryParse(partes[2].trim());
          if (dia == null || dia < 1 || dia > 31) {
            throw BackupFormatException(
              'Dia do mês inválido: "${partes[2]}" (1 a 31).',
              linha: row.linha,
            );
          }
          String? dataEspecifica;
          if (partes.length >= 4 && partes[3].trim().isNotEmpty) {
            final parsed = cycle.tryParseDbDate(partes[3]);
            if (parsed == null) {
              throw BackupFormatException(
                'Data específica inválida: "${partes[3]}".',
                linha: row.linha,
              );
            }
            dataEspecifica = cycle.dateKey(cycle.dateOnly(parsed));
          }
          final ultimo =
              partes.length >= 5 ? partes[4].trim() : '';
          tarefas.add(
            BackupRecurringTask(
              valorCents: valorCents,
              tipo: tipo,
              categoria: categoria,
              descricao: descricao,
              diaDoMes: dia,
              dataEspecifica: dataEspecifica,
              ultimoMesProcessado: ultimo,
              linha: row.linha,
            ),
          );
          break;
        case 'Dicionario':
          _requireWidth(f, 5, row.linha, kind);
          final categoria = f[2].trim();
          if (categoria.isEmpty) {
            throw BackupFormatException(
              'Regra de dicionário sem categoria.',
              linha: row.linha,
            );
          }
          final palavra = f[4].trim();
          if (palavra.isEmpty) {
            throw BackupFormatException(
              'Palavra-chave vazia no dicionário.',
              linha: row.linha,
            );
          }
          final chave = matcher.normalize(palavra);
          if (chave.isEmpty) {
            throw BackupFormatException(
              'Palavra-chave inválida no dicionário: "$palavra".',
              linha: row.linha,
            );
          }
          dicionario.putIfAbsent(
            chave,
            () => BackupDictionaryEntry(
              palavraChave: palavra,
              categoria: categoria,
            ),
          );
          break;
        case 'Ocorrencia':
          final larguraOk = f.length == 4 ||
              (f.length == 5 && f[4].trim().isEmpty);
          if (!larguraOk) {
            throw BackupFormatException(
              'Linha META "Ocorrencia" inválida (esperadas 4 colunas).',
              linha: row.linha,
            );
          }
          final index = int.tryParse(f[2].trim());
          if (index == null || index < 0) {
            throw BackupFormatException(
              'Índice de tarefa inválido na ocorrência: "${f[2]}".',
              linha: row.linha,
            );
          }
          final data = cycle.tryParseDateKey(f[3].trim());
          if (data == null) {
            throw BackupFormatException(
              'Data de ocorrência inválida: "${f[3]}".',
              linha: row.linha,
            );
          }
          ocorrenciasPendentes.add(
            _PendingOccurrence(index, cycle.dateKey(data), row.linha),
          );
          break;
        default:
          throw BackupFormatException(
            'Metadado desconhecido: "$kind".',
            linha: row.linha,
          );
      }
      continue;
    }

    // Transaction row (5 exact columns).
    if (f.length != 5) {
      throw BackupFormatException(
        'Linha de movimento inválida (esperadas 5 colunas).',
        linha: row.linha,
      );
    }
    final dataRaw = f[0].trim();
    final parsedDate = cycle.tryParseDbDate(dataRaw);
    if (parsedDate == null) {
      throw BackupFormatException(
        'Data inválida: "$dataRaw".',
        linha: row.linha,
      );
    }
    final tipo = f[1].trim();
    if (!kTiposTransacaoValidos.contains(tipo)) {
      throw BackupFormatException(
        'Tipo de movimento inválido: "$tipo".',
        linha: row.linha,
      );
    }
    final categoria = f[2].trim();
    if (categoria.isEmpty) {
      throw BackupFormatException(
        'Movimento sem categoria.',
        linha: row.linha,
      );
    }
    final descricao = f[3];
    final valorCents = _parseMoneyCsv(
      f[4],
      row.linha,
      campo: 'Valor',
      allowZero: true,
    );
    if (valorCents == 0) {
      if (isLegacy) {
        // Tolerância legada: linhas a zero não afetam o saldo; ignorar.
        continue;
      }
      throw BackupFormatException(
        'O valor tem de ser diferente de zero.',
        linha: row.linha,
      );
    }

    final temHora = dataRaw.contains('T') || dataRaw.contains(' ');
    final dataEfetiva = temHora
        ? cycle.isoDbDateTime(parsedDate)
        : DateTime(
            parsedDate.year,
            parsedDate.month,
            parsedDate.day,
            12,
          ).toIso8601String();

    if (isLegacy && matcher.normalize(descricao) == 'saldo anterior') {
      // Backups antigos incluem o saldo anterior automático (descrição
      // sempre "Saldo anterior"; a categoria podia ter sido renomeada pelo
      // antigo bug de aprenderPalavra). Ignorar para recomputar de forma
      // limpa depois da importação. Movimentos manuais na categoria "Saldo
      // anterior" com outra descrição são preservados.
      continue;
    }

    transacoes.add(
      BackupTransaction(
        dataEfetiva: dataEfetiva,
        tipo: tipo,
        categoria: categoria,
        descricao: descricao,
        valorCents: valorCents,
        linha: row.linha,
      ),
    );
  }

  // Resolve occurrences (task index must exist).
  final ocorrencias = <BackupOccurrence>[];
  final occVistas = <String>{};
  for (final p in ocorrenciasPendentes) {
    if (p.taskIndex >= tarefas.length) {
      throw BackupFormatException(
        'Ocorrência refere uma tarefa inexistente (índice ${p.taskIndex}).',
        linha: p.linha,
      );
    }
    if (occVistas.add('${p.taskIndex}|${p.ocorrencia}')) {
      ocorrencias.add(
        BackupOccurrence(taskIndex: p.taskIndex, ocorrencia: p.ocorrencia),
      );
    }
  }

  // Legacy backups lack occurrences: seed them from imported transactions
  // that match a recurring task so restoring does not duplicate fixed
  // expenses. Matching is tolerant (tipo + normalized description, ignoring
  // value/category edits made after generation); exact matches are preferred
  // first. Each transaction seeds at most one task occurrence (deterministic
  // file order). Best-effort caveat: a fixed transaction manually deleted by
  // the user has no row in the backup, so the first run may regenerate it.
  if (isLegacy) {
    final cutoff = diaCorte ?? 1;
    final usados = <int>{};
    for (var i = 0; i < tarefas.length; i++) {
      final task = tarefas[i];
      final descricaoTarefa = matcher.normalize(task.descricao);
      if (descricaoTarefa.isEmpty) continue;

      final exatos = <int>[];
      final tolerantes = <int>[];
      for (var j = 0; j < transacoes.length; j++) {
        if (usados.contains(j)) continue;
        final tx = transacoes[j];
        if (tx.tipo != task.tipo) continue;
        if (matcher.normalize(tx.descricao) != descricaoTarefa) continue;
        final ehExato = tx.valorCents == task.valorCents &&
            tx.categoria == task.categoria &&
            tx.descricao.trim() == task.descricao.trim();
        (ehExato ? exatos : tolerantes).add(j);
      }

      for (final j in [...exatos, ...tolerantes]) {
        if (!usados.add(j)) continue;
        final tx = transacoes[j];
        String? occKey;
        if (task.dataEspecifica != null) {
          occKey = task.dataEspecifica;
        } else {
          final txDate = cycle.tryParseDbDate(tx.dataEfetiva);
          if (txDate == null) continue;
          final inicio = cycle.cycleStart(txDate, cutoff);
          var occ = cycle.cycleOccurrence(inicio, task.diaDoMes);
          if (occ == null) {
            // Ocorrência na fronteira do ciclo seguinte (mês curto limitado):
            // marcar a ocorrência real seguinte para não duplicar.
            final proxInicio = cycle.nextCycleStart(inicio, cutoff);
            occ = cycle.cycleOccurrence(proxInicio, task.diaDoMes);
          }
          if (occ == null) continue;
          occKey = cycle.dateKey(occ);
        }
        if (occKey == null) continue;
        if (occVistas.add('$i|$occKey')) {
          ocorrencias.add(
            BackupOccurrence(taskIndex: i, ocorrencia: occKey),
          );
        }
      }
    }
  }

  // Final categories: explicit ones + any referenced + protected defaults.
  final categoriasFinais = <String, int>{};
  categoriasFinais.addAll(categorias);
  for (final tx in transacoes) {
    categoriasFinais.putIfAbsent(tx.categoria, () => 0);
  }
  for (final task in tarefas) {
    categoriasFinais.putIfAbsent(task.categoria, () => 0);
  }
  for (final d in dicionario.values) {
    categoriasFinais.putIfAbsent(d.categoria, () => 0);
  }
  categoriasFinais.putIfAbsent(_categoriaGeral, () => 0);
  categoriasFinais.putIfAbsent(_categoriaSaldoAnterior, () => 0);

  return BackupImportData(
    version: version,
    isLegacy: isLegacy,
    categorias: <BackupCategory>[
      for (final entry in categoriasFinais.entries)
        BackupCategory(nome: entry.key, limiteCents: entry.value),
    ],
    dicionario: dicionario.values.toList(growable: false),
    tarefas: List<BackupRecurringTask>.unmodifiable(tarefas),
    ocorrencias: List<BackupOccurrence>.unmodifiable(ocorrencias),
    transacoes: List<BackupTransaction>.unmodifiable(transacoes),
    settings: BackupSettings(
      poupancaInicialCents: poupancaInicialCents,
      isDarkMode: isDarkMode,
      appColor: appColor,
      diaCorte: diaCorte,
    ),
  );
}

// ---------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------

String _stringOrEmpty(dynamic value) => value == null ? '' : value.toString();

int? _parseIntOrNull(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

/// Canonical decimal string with comma (no thousands separator), e.g. 12,34.
String _formatCentsForCsv(int cents) {
  final negative = cents < 0;
  final abs = cents.abs();
  final integerPart = abs ~/ 100;
  final fractionPart = (abs % 100).toString().padLeft(2, '0');
  return '${negative ? '-' : ''}$integerPart,$fractionPart';
}
