import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'database_helper.dart';
import 'nova_categoria_page.dart';
import 'despesas_fixas_page.dart';
import 'localizations.dart';
import 'package:pie_chart/pie_chart.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'models/perfil.dart';
import 'services/app_state.dart';
import 'services/migration_service.dart';
import 'services/profile_service.dart';
import 'services/settings_service.dart';
import 'pages/perfil_picker_page.dart';
import 'pages/gestao_perfis_page.dart';
import 'services/update_service.dart';
import 'widgets/update_dialog.dart';
import 'utils/csv_backup.dart';
import 'utils/cycle_math.dart' as cycle;
import 'utils/dashboard_math.dart';
import 'utils/money.dart';
import 'utils/transaction_rules.dart';

final ValueNotifier<ThemeMode> temaNotifier = ValueNotifier(ThemeMode.light);
final ValueNotifier<Color> corNotifier = ValueNotifier(Colors.teal);
// diaCorteNotifier vive em services/app_state.dart (partilhado com o picker).
final ValueNotifier<bool> privacidadeNotifier = ValueNotifier(false);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final prefs = await SharedPreferences.getInstance();
  final isDark = prefs.getBool('isDarkMode') ?? false;
  final colorValue = prefs.getInt('appColor') ?? Colors.teal.toARGB32();
  final isPrivacidade = prefs.getBool('isPrivacidadeAtiva') ?? false;
  final idioma = prefs.getString('idiomaApp') ?? 'pt';

  temaNotifier.value = isDark ? ThemeMode.dark : ThemeMode.light;
  corNotifier.value = Color(colorValue);
  privacidadeNotifier.value = isPrivacidade;
  idiomaNotifier.value = idioma;

  // MULTI-PERFIL: migração idempotente (cria perfil 'Principal' ligado ao
  // financas.db original na primeira execução) + carregamento do ativo.
  await MigrationService.migrar();
  await ProfileService.instance.carregarNotifiersDoPerfilAtivo();

  runApp(const FinancasApp());
}

/// Gate central: decide entre o seletor de perfis e a app principal.
/// Reconstrói sempre que o perfil ativo muda (troca de perfil em runtime).
class PerfilGate extends StatelessWidget {
  const PerfilGate({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Perfil?>(
      valueListenable: perfilAtivoNotifier,
      builder: (context, perfil, _) {
        if (perfil == null) {
          // Nenhum perfil escolhido (arranque com vários perfis ou nenhum
          // perfil gravado) → mostra o seletor sem possibilidade de saltar.
          return const PerfilPickerPage(podeCancelar: false);
        }
        // key força o HomeSwitcher a reconstruir do zero na troca de perfil,
        // resetando todo o estado (dados, mes atual, categorias, controllers).
        return HomeSwitcher(key: ValueKey(perfil.id));
      },
    );
  }
}

class FinancasApp extends StatelessWidget {
  const FinancasApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: temaNotifier,
      builder: (_, modoAtual, _) {
        return ValueListenableBuilder<Color>(
          valueListenable: corNotifier,
          builder: (_, corAtual, _) {
            return ValueListenableBuilder<String>(
              valueListenable: idiomaNotifier,
              builder: (_, idiomaAtual, _) {
                return MaterialApp(
                  title: 'O meu Saldo',
                  theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: corAtual, brightness: Brightness.light), useMaterial3: true),
                  darkTheme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: corAtual, brightness: Brightness.dark), useMaterial3: true),
                  themeMode: modoAtual,
                  debugShowCheckedModeBanner: false,
                  locale: Locale(idiomaAtual),
                  supportedLocales: const [Locale('pt'), Locale('en')],
                  localizationsDelegates: [
                    L10nDelegate(),
                    GlobalMaterialLocalizations.delegate,
                    GlobalWidgetsLocalizations.delegate,
                    GlobalCupertinoLocalizations.delegate,
                  ],
                  home: const PerfilGate(),
                );
              },
            );
          },
        );
      },
    );
  }
}

class HomeSwitcher extends StatefulWidget {
  const HomeSwitcher({super.key});

  @override
  State<HomeSwitcher> createState() => _HomeSwitcherState();
}

class _HomeSwitcherState extends State<HomeSwitcher> {
  int _indiceAtual = 0;
  final PageController _pageController = PageController();
  final TextEditingController _pesquisaController = TextEditingController();
  String _termoPesquisa = '';
  bool _verificandoAtualizacao = false;
  bool _verificacaoManualPendente = false;

  final TextEditingController _descController = TextEditingController();
  final TextEditingController _valorController = TextEditingController();

  String _tipoSelecionado = 'Despesa';
  String _categoriaSelecionada = 'Geral';

  List<String> _categorias = ['Geral'];
  List<Map<String, dynamic>> _movimentos = [];

  int _saldoCents = 0;
  int _receitasCents = 0;
  int _despesasCents = 0;
  int _poupancaMesCents = 0;
  int _mealheiroTotalCents = 0;
  Map<String, int> _dadosGraficoCents = {};
  Map<String, int> _limitesCategoriasCents = {};
  Map<String, int> _pendentesFixasPorCategoriaCents = {};
  int _outrasPendentesImpactoCents = 0;
  int _impactoFixasPendentesCents = 0;

  DateTime _mesAtual = DateTime.now();

  /// Token de sequência para descartar respostas antigas de [_carregarDados]
  /// (navegação rápida entre meses / cargas concorrentes).
  int _carregarSeq = 0;

  Future<void>? _inicioEmAndamento;
  bool _inicioPendente = false;
  bool _importando = false;
  bool _exportando = false;
  bool _formularioMovimentoAberto = false;

  final List<Color> _opcoesCores = [
    Colors.teal, Colors.green, Colors.blue, Colors.indigo,
    Colors.deepPurple, Colors.pink, Colors.red, Colors.orange,
  ];

  @override
  void initState() {
    super.initState();
    _ajustarMesAtualParaCiclo();
    _iniciarApp();
  }

  @override
  void dispose() {
    _pageController.dispose();
    _pesquisaController.dispose();
    _descController.dispose();
    _valorController.dispose();
    super.dispose();
  }

  String _fmtCents(int cents) => (cents / 100).toStringAsFixed(2);

  String _valorInputFromCents(int cents) {
    final negative = cents < 0;
    final abs = cents.abs();
    final integerPart = abs ~/ 100;
    final fraction = abs % 100;
    final prefix = negative ? '-' : '';
    if (fraction == 0) return '$prefix$integerPart';
    return '$prefix$integerPart.${fraction.toString().padLeft(2, '0')}';
  }

  String _categoriaPadrao() {
    if (_categorias.contains('Geral')) return 'Geral';
    if (_categorias.isNotEmpty) return _categorias.first;
    return 'Geral';
  }

  void _mostrarMensagem(String texto) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(texto)),
    );
  }

  /// Início do ciclo cujo mês/ano é [_mesAtual], com o dia de corte limitado
  /// ao tamanho do mês.
  DateTime _inicioCicloDoMes(DateTime mes, int diaCorte) {
    final year = mes.year;
    final month = mes.month;
    final last = cycle.daysInMonth(year, month);
    final day = diaCorte < 1 ? 1 : (diaCorte > last ? last : diaCorte);
    return DateTime(year, month, day);
  }

  void _ajustarMesAtualParaCiclo({int? diaCorte}) {
    final cutoff = diaCorte ?? diaCorteNotifier.value;
    final inicio = cycle.cycleStart(DateTime.now(), cutoff);
    _mesAtual = DateTime(inicio.year, inicio.month, 1);
  }

  /// Rótulo legível do ciclo que começa em [inicioCiclo].
  String _formatarCiclo(DateTime inicioCiclo) {
    final l10n = L10n.of(context);
    final diaCorte = diaCorteNotifier.value;
    final inicio = cycle.dateOnly(inicioCiclo);
    final range = cycle.cycleRange(inicio, diaCorte);
    // Aritmética de calendário (não Duration) para não errar o dia em
    // transições DST (ex.: Europe/Lisbon 2026-03-29).
    final fim = cycle.previousCalendarDay(range.endExclusive);

    final mesInicio = l10n.meses[inicio.month - 1];
    final mesFim = l10n.meses[fim.month - 1];

    if (diaCorte == 1) {
      return '$mesInicio ${inicio.year}';
    } else {
      return '${inicio.day} $mesInicio - ${fim.day} $mesFim';
    }
  }

  String _getMesAnoFormatado() {
    final diaCorte = diaCorteNotifier.value;
    final inicio = _inicioCicloDoMes(_mesAtual, diaCorte);
    return _formatarCiclo(inicio);
  }

  /// Formata uma data como `dd/MM/yyyy` (sem hora).
  String _formatarDataCurta(DateTime d) {
    final data = cycle.dateOnly(d);
    return '${data.day.toString().padLeft(2, '0')}/${data.month.toString().padLeft(2, '0')}/${data.year}';
  }

  /// Evita execuções concorrentes de `_iniciarApp`. Se for pedido enquanto
  /// uma execução está em curso, agenda uma única reexecução no fim.
  Future<void> _iniciarApp() {
    if (!mounted) return Future<void>.value();
    final atual = _inicioEmAndamento;
    if (atual != null) {
      _inicioPendente = true;
      return atual;
    }
    final future = _executarInicioApp();
    _inicioEmAndamento = future;
    future.whenComplete(() {
      if (identical(_inicioEmAndamento, future)) {
        _inicioEmAndamento = null;
      }
      if (_inicioPendente) {
        _inicioPendente = false;
        if (mounted) {
          unawaited(_iniciarApp());
        }
      }
    });
    return future;
  }

  Future<void> _executarInicioApp() async {
    if (!mounted) return;
    final helper = DatabaseHelper.instance;
    try {
      // Sincroniza o dia de corte com as definições estritas do perfil ativo
      // (o perfil já foi publicado pelo ProfileService/selecionarPerfil).
      var diaCorte = diaCorteNotifier.value;
      try {
        final corteAtivo = await SettingsService.getDiaCorte();
        if (corteAtivo != diaCorte) {
          diaCorte = corteAtivo;
          diaCorteNotifier.value = corteAtivo;
        }
      } catch (_) {
        // Mantém o valor em memória.
      }
      // Alinhar _mesAtual com o ciclo do perfil ativo após sincronizar o corte.
      _ajustarMesAtualParaCiclo(diaCorte: diaCorte);
      // Ordem coerente: materializar contas fixas e só depois arrastar saldo.
      await helper.processarDespesasFixas(diaCorte);
      await helper.processarSaldosAnteriores(diaCorte);
      await _carregarDados();
    } catch (e, st) {
      debugPrint('Erro ao carregar dados da app: $e\n$st');
      if (mounted) {
        _mostrarMensagem(L10n.of(context).erroCarregarDados);
      }
    }

    // AUTO-UPDATE: apenas Android. A verificação automática corre no máximo
    // uma vez por sessão e respeita o intervalo/versão ignorada persistidos
    // em SettingsService (a verificação manual ignora sempre estes limites).
    if (UpdateService.isPlatformSupported) {
      try {
        await UpdateService.carregarVersaoLocal();
        await _verificarAtualizacoes(silencioso: true);
      } catch (e, st) {
        debugPrint('Erro ao verificar atualizações: $e\n$st');
      }
    }
  }

  /// Verifica atualizações no GitHub. Em modo silencioso só mostra o diálogo
  /// se existir nova versão; manual mostra feedback de "já atualizada",
  /// ausência de releases ou a mensagem de erro real.
  Future<void> _verificarAtualizacoes({bool silencioso = false}) async {
    if (_verificandoAtualizacao) {
      if (!silencioso) _verificacaoManualPendente = true;
      return;
    }
    _verificandoAtualizacao = true;
    try {
      final resultado =
          await UpdateService.verificarAtualizacao(manual: !silencioso);
      if (!mounted) return;
      switch (resultado) {
        case UpdateAvailable(:final info):
          await showDialog(
            context: context,
            barrierDismissible: false,
            builder: (_) => UpdateDialog(info: info),
          );
        case UpdateUpToDate():
          if (!silencioso) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(L10n.of(context).versaoAtualizada)),
            );
          }
        case UpdateNoRelease(:final message):
          if (!silencioso) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(message)),
            );
          }
        case UpdateNotApplicable(:final reason):
          if (!silencioso) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(reason)),
            );
          }
        case UpdateCheckError(:final message):
          if (!silencioso) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(message)),
            );
          }
        case UpdateCheckSkipped():
          break;
      }
    } finally {
      _verificandoAtualizacao = false;
      if (_verificacaoManualPendente) {
        _verificacaoManualPendente = false;
        if (mounted) {
          unawaited(_verificarAtualizacoes(silencioso: false));
        }
      }
    }
  }

  Future<void> _carregarDados() async {
    final seq = ++_carregarSeq;
    final helper = DatabaseHelper.instance;
    final diaCorte = diaCorteNotifier.value;
    final inicio = _inicioCicloDoMes(_mesAtual, diaCorte);
    final range = cycle.cycleRange(inicio, diaCorte);

    final movimentos =
        await helper.readTransactionsRange(range.start, range.endExclusive);
    final resumo =
        await helper.getResumoRange(range.start, range.endExclusive);
    final categoriasBD = await helper.getCategorias();
    final dadosGraficoDb =
        await helper.getDespesasPorCategoriaRange(range.start, range.endExclusive);
    final pendentes =
        await helper.getContasFixasPendentes(range.start, diaCorte);
    final poupancaInicial = await SettingsService.getPoupancaInicial();

    final limitesCents = <String, int>{
      for (final c in categoriasBD)
        if (c['nome'] is String)
          c['nome'] as String: centsFromDb(c['limite']),
    };
    final dadosGraficoCents = <String, int>{
      for (final entry in dadosGraficoDb.entries)
        entry.key: centsFromDb(entry.value),
    };

    final receitasCents = centsFromDb(resumo['receitas']);
    final despesasCents = centsFromDb(resumo['despesas']);
    final saldoCents = centsFromDb(resumo['saldo']);
    final poupancaMesCents = centsFromDb(resumo['poupanca_mes']);
    final poupancaGlobalCents = centsFromDb(resumo['poupanca_total']);
    final mealheiroCents = mealheiroTotalCents(
      poupancaInicialCents: centsFromDb(poupancaInicial),
      poupancaGlobalLiquidaCents: poupancaGlobalCents,
    );

    final categorias = categoriasBD
        .map((c) => c['nome'])
        .whereType<String>()
        .toList(growable: false);
    final categoriasFinais = categorias.isEmpty ? <String>['Geral'] : categorias;
    final categoriaAnterior = _categoriaSelecionada;

    if (!mounted || seq != _carregarSeq) return;
    setState(() {
      _movimentos = movimentos;
      _saldoCents = saldoCents;
      _receitasCents = receitasCents;
      _despesasCents = despesasCents;
      _poupancaMesCents = poupancaMesCents;
      _mealheiroTotalCents = mealheiroCents;
      _dadosGraficoCents = dadosGraficoCents;
      _limitesCategoriasCents = limitesCents;
      _pendentesFixasPorCategoriaCents = pendentes.despesasPorCategoriaCents;
      _outrasPendentesImpactoCents = pendentes.outrasImpactoCents;
      _impactoFixasPendentesCents = pendentes.impactoCents;
      _categorias = List<String>.from(categoriasFinais);
      if (!_categorias.contains(categoriaAnterior)) {
        _categoriaSelecionada = _categoriaPadrao();
      }
    });
  }

  /// Confirma e apaga um movimento, recalcula o saldo anterior e recarrega.
  /// Devolve true se apagou.
  Future<bool> _confirmarEApagarMovimento(
    BuildContext sheetContext,
    DatabaseHelper helper,
    Map<String, dynamic> mov,
  ) async {
    final l10n = L10n.of(sheetContext);
    if (isDerivedCarryRow(mov)) {
      _mostrarMensagem(l10n.movimentoAutomaticoNaoEditavel);
      return false;
    }
    final idRaw = mov['id'];
    if (idRaw is! num) return false;

    final confirmar = await showDialog<bool>(
      context: sheetContext,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.apagar),
        content: Text(l10n.confirmarApagarMovimento),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancelar),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.apagar),
          ),
        ],
      ),
    );
    if (confirmar != true) return false;

    try {
      await helper.deleteTransaction(idRaw.toInt());
    } on DerivedCarryException catch (e) {
      _mostrarMensagem(e.toString());
      return false;
    } catch (e, st) {
      debugPrint('Erro ao apagar movimento: $e\n$st');
      _mostrarMensagem(l10n.erroGuardar);
      return false;
    }

    try {
      await helper.processarSaldosAnteriores(diaCorteNotifier.value);
    } catch (e, st) {
      debugPrint('Erro ao recalcular saldo anterior: $e\n$st');
    }
    await _carregarDados();
    return true;
  }

  Future<void> _importarDeCSV(BuildContext context) async {
    if (_importando) return;
    final l10n = L10n.of(context);
    // MULTI-PERFIL: a importação afeta apenas o perfil ativo — pedir confirmação.
    final perfil = perfilAtivoNotifier.value;
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.restaurarBackup),
        content: Text(
          '${l10n.importarParaPerfil} ${perfil?.nome ?? ''}\n\n${l10n.avisoSubstituicao}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(l10n.cancelar)),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, true), child: Text(l10n.importar)),
        ],
      ),
    );
    if (confirmar != true) return;
    if (_importando) return;

    final List<PlatformFile> result;
    try {
      result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
      );
    } catch (e, st) {
      debugPrint('Erro ao abrir ficheiro CSV: $e\n$st');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.erroImportar)),
        );
      }
      return;
    }
    if (result.isEmpty || result.single.path == null) return;

    _importando = true;
    if (mounted) setState(() {});
    try {
      final file = File(result.single.path!);
      final content = await file.readAsString();

      // Validação completa em memória antes de tocar na BD/preferências.
      final BackupImportData data;
      try {
        data = decodeBackupCsv(content);
      } on BackupFormatException catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('${l10n.erroImportar}\n$e')),
          );
        }
        return;
      } catch (e, st) {
        debugPrint('Erro ao validar backup: $e\n$st');
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.erroImportar)),
          );
        }
        return;
      }

      final helper = DatabaseHelper.instance;
      final prefs = await SharedPreferences.getInstance();
      final perfilId = ProfileService.instance.perfilAtivo?.id ?? perfil?.id;
      final oldIsDark = prefs.getBool('isDarkMode') ?? false;
      final oldColor = prefs.getInt('appColor') ?? Colors.teal.toARGB32();
      final oldDiaCorte = diaCorteNotifier.value;
      final oldPoupancaInicial = await SettingsService.getPoupancaInicial();

      // 1) Importação atómica na BD (commit único).
      await helper.importarBackupAtomicamente(data);

      // 2) Definições só depois do commit, com rollback em caso de falha.
      var diaCorteFinal = oldDiaCorte;
      var erroDefinicoes = false;
      try {
        final novoDiaCorte = data.settings.diaCorte ?? oldDiaCorte;
        final novaPoupancaCents =
            data.settings.poupancaInicialCents ?? centsFromDb(oldPoupancaInicial);
        final novoIsDark = data.settings.isDarkMode ?? oldIsDark;
        final novaCor = data.settings.appColor ?? oldColor;

        await prefs.setBool('isDarkMode', novoIsDark);
        await prefs.setInt('appColor', novaCor);
        if (perfilId != null) {
          await SettingsService.setDiaCorteDoPerfil(perfilId, novoDiaCorte);
          await SettingsService.setPoupancaInicialDoPerfil(
            perfilId,
            dbValueFromCents(novaPoupancaCents),
          );
        } else {
          await SettingsService.setDiaCorte(novoDiaCorte);
          await SettingsService.setPoupancaInicial(
            dbValueFromCents(novaPoupancaCents),
          );
        }
        diaCorteFinal = novoDiaCorte;
        temaNotifier.value = novoIsDark ? ThemeMode.dark : ThemeMode.light;
        corNotifier.value = Color(novaCor);
      } catch (e, st) {
        debugPrint('Erro ao aplicar definições do backup: $e\n$st');
        erroDefinicoes = true;
        try {
          await prefs.setBool('isDarkMode', oldIsDark);
          await prefs.setInt('appColor', oldColor);
          if (perfilId != null) {
            await SettingsService.setDiaCorteDoPerfil(perfilId, oldDiaCorte);
            await SettingsService.setPoupancaInicialDoPerfil(
              perfilId,
              oldPoupancaInicial,
            );
          } else {
            await SettingsService.setDiaCorte(oldDiaCorte);
            await SettingsService.setPoupancaInicial(oldPoupancaInicial);
          }
        } catch (rollbackError) {
          debugPrint('Falha ao restaurar definições: $rollbackError');
        }
        temaNotifier.value = oldIsDark ? ThemeMode.dark : ThemeMode.light;
        corNotifier.value = Color(oldColor);
        diaCorteFinal = oldDiaCorte;
      }

      // 3) Recalcular saldo anterior com o cutoff final e sincronizar a UI.
      await helper.processarSaldosAnteriores(diaCorteFinal);
      diaCorteNotifier.value = diaCorteFinal;
      _ajustarMesAtualParaCiclo(diaCorte: diaCorteFinal);
      await _carregarDados();

      if (context.mounted) {
        final aviso = erroDefinicoes
            ? '\n${l10n.backupRestauradoAvisoDefinicoes}'
            : '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${data.transacoes.length} ${l10n.restauradosSucesso}$aviso',
            ),
          ),
        );
      }
    } catch (e, st) {
      debugPrint('Erro ao importar backup: $e\n$st');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.erroImportar)),
        );
      }
    } finally {
      _importando = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _exportarParaCSV(BuildContext context) async {
    if (_exportando) return;
    _exportando = true;
    final l10n = L10n.of(context);
    try {
      final helper = DatabaseHelper.instance;
      final todosMovimentos = await helper.readAllTransactions('', '');
      final prefs = await SharedPreferences.getInstance();
      // MULTI-PERFIL: exportação reflete apenas o perfil ativo (tema/cor continuam globais).
      final poupancaInicial = await SettingsService.getPoupancaInicial();
      final isDark = prefs.getBool('isDarkMode') ?? false;
      final appColor = prefs.getInt('appColor') ?? Colors.teal.toARGB32();
      final diaCorte = diaCorteNotifier.value;
      final categorias = await helper.getCategorias();
      final recorrentes = await helper.getRecurringTasks();
      final dicionario = await helper.getDictionaryEntries();
      final ocorrencias = await helper.getRecurringOccurrences();

      final resultadoBackup = encodeBackupCsvReport(
        BackupExportData(
          categorias: categorias,
          dicionario: dicionario,
          tarefasRecorrentes: recorrentes,
          ocorrencias: ocorrencias,
          transacoes: todosMovimentos,
          poupancaInicial: poupancaInicial,
          isDarkMode: isDark,
          appColor: appColor,
          diaCorte: diaCorte,
        ),
      );
      final csv = resultadoBackup.csv;

      final dir = await getTemporaryDirectory();
      // MULTI-PERFIL: nome do ficheiro inclui o perfil ativo.
      final perfil = perfilAtivoNotifier.value;
      final nomePerfil = (perfil?.nome ?? 'Principal')
          .trim()
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
          .replaceAll(RegExp(r'\s+'), '_');
      final path = '${dir.path}/backup_financas_$nomePerfil.csv';
      final file = File(path);
      await file.writeAsString(csv, flush: true);

      if (!context.mounted) return;
      if (resultadoBackup.transacoesIgnoradas > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l10n.backupTransacoesIgnoradas(
                resultadoBackup.transacoesIgnoradas,
              ),
            ),
          ),
        );
      }
      await SharePlus.instance.share(ShareParams(files: [XFile(path)], text: l10n.backupFinancas));
    } catch (e, st) {
      debugPrint('Erro ao exportar backup: $e\n$st');
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.erroExportar)));
      }
    } finally {
      _exportando = false;
    }
  }

  void _mostrarSeletorDeCores(BuildContext context) {
    final l10n = L10n.of(context);
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(l10n.escolherCor),
          content: Wrap(
            spacing: 15, runSpacing: 15, alignment: WrapAlignment.center,
            children: _opcoesCores.map((cor) {
              return GestureDetector(
                onTap: () async {
                  corNotifier.value = cor;
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setInt('appColor', cor.toARGB32());
                  if (!dialogContext.mounted) return;
                  Navigator.pop(dialogContext);
                },
                child: CircleAvatar(backgroundColor: cor, radius: 25, child: corNotifier.value == cor ? const Icon(Icons.check, color: Colors.white) : null),
              );
            }).toList(),
          ),
        );
      },
    );
  }

  Future<void> _mostrarSeletorDiaCorte(BuildContext context) async {
    final TextEditingController diaController =
        TextEditingController(text: diaCorteNotifier.value.toString());
    String? erro;
    bool guardando = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final l10n = L10n.of(dialogContext);
            return AlertDialog(
              title: Text(l10n.diaInicioMes),
              content: TextField(
                controller: diaController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: l10n.diaPagamento,
                  border: const OutlineInputBorder(),
                  errorText: erro,
                ),
              ),
              actions: [
                TextButton(
                  onPressed: guardando ? null : () => Navigator.pop(dialogContext),
                  child: Text(l10n.cancelar),
                ),
                ElevatedButton(
                  onPressed: guardando
                      ? null
                      : () async {
                          if (guardando) return;
                          final texto = diaController.text.trim();
                          final novoDia = int.tryParse(texto);
                          if (novoDia == null || novoDia < 1 || novoDia > 31) {
                            setDialogState(() => erro = l10n.diaInvalido);
                            return;
                          }
                          setDialogState(() {
                            erro = null;
                            guardando = true;
                          });
                          try {
                            final helper = DatabaseHelper.instance;
                            // MULTI-PERFIL: grava no prefixo do perfil ativo.
                            await SettingsService.setDiaCorte(novoDia);
                            diaCorteNotifier.value = novoDia;
                            var erroProcessamento = false;
                            try {
                              await helper.processarDespesasFixas(novoDia);
                              await helper.processarSaldosAnteriores(novoDia);
                            } catch (e, st) {
                              erroProcessamento = true;
                              debugPrint('Erro ao processar dados com novo diaCorte: $e\n$st');
                            }
                            if (!dialogContext.mounted) return;
                            Navigator.pop(dialogContext);
                            if (!mounted) return;
                            _ajustarMesAtualParaCiclo(diaCorte: novoDia);
                            final l10nPagina = L10n.of(context);
                            await _carregarDados();
                            if (erroProcessamento && mounted) {
                              _mostrarMensagem(l10nPagina.erroCarregarDados);
                            }
                          } catch (e, st) {
                            debugPrint('Erro ao guardar diaCorte: $e\n$st');
                            if (!dialogContext.mounted) return;
                            setDialogState(() {
                              erro = L10n.of(dialogContext).erroGuardar;
                              guardando = false;
                            });
                          }
                        },
                  child: Text(L10n.of(dialogContext).gravar),
                ),
              ],
            );
          },
        );
      },
    );
    diaController.dispose();
  }

  Future<void> _mostrarAjusteMealheiroInicial(BuildContext context) async {
    final valorAtual = await SettingsService.getPoupancaInicial();
    if (!mounted || !context.mounted) return;
    final TextEditingController valorController = TextEditingController(
      text: _valorInputFromCents(centsFromDb(valorAtual)),
    );
    String? erro;
    bool guardando = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final l10n = L10n.of(dialogContext);
            return AlertDialog(
              title: Text(l10n.mealheiroInicial),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l10n.mealheiroIntro, style: const TextStyle(fontSize: 13, color: Colors.grey)),
                  const SizedBox(height: 15),
                  TextField(
                    controller: valorController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: l10n.valorGuardado,
                      border: const OutlineInputBorder(),
                      errorText: erro,
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: guardando ? null : () => Navigator.pop(dialogContext),
                  child: Text(l10n.cancelar),
                ),
                ElevatedButton(
                  onPressed: guardando
                      ? null
                      : () async {
                          if (guardando) return;
                          final int cents;
                          try {
                            cents = parseMoneyToCents(
                              valorController.text,
                              allowZero: true,
                            );
                          } on MoneyFormatException catch (e) {
                            setDialogState(() => erro = e.message.toString());
                            return;
                          }
                          setDialogState(() {
                            erro = null;
                            guardando = true;
                          });
                          try {
                            // MULTI-PERFIL: mealheiro inicial é uma definição por perfil.
                            await SettingsService.setPoupancaInicial(
                              dbValueFromCents(cents),
                            );
                            if (!dialogContext.mounted) return;
                            Navigator.pop(dialogContext);
                            if (!mounted) return;
                            await _carregarDados();
                          } catch (e, st) {
                            debugPrint('Erro ao guardar mealheiro inicial: $e\n$st');
                            if (!dialogContext.mounted) return;
                            setDialogState(() {
                              erro = L10n.of(dialogContext).erroGuardar;
                              guardando = false;
                            });
                          }
                        },
                  child: Text(L10n.of(dialogContext).gravar),
                ),
              ],
            );
          },
        );
      },
    );
    valorController.dispose();
  }

  Future<void> _mostrarFormularioEditar(
    BuildContext context,
    Map<String, dynamic> mov,
  ) async {
    final l10n = L10n.of(context);
    if (isDerivedCarryRow(mov)) {
      _mostrarMensagem(l10n.movimentoAutomaticoNaoEditavel);
      return;
    }
    if (_formularioMovimentoAberto) return;
    _formularioMovimentoAberto = true;

    final helper = DatabaseHelper.instance;
    final descEditarController = TextEditingController(
      text: '${mov['descricao'] ?? ''}',
    );
    final valorEditarController = TextEditingController(
      text: _valorInputFromCents(centsFromDb(mov['valor'])),
    );
    String tipoEditar = mov['tipo'] is String ? mov['tipo'] as String : 'Despesa';
    String categoriaEditar =
        mov['categoria'] is String ? mov['categoria'] as String : 'Geral';

    // Data original do movimento (preservada se o utilizador não a alterar).
    final String dataOriginalRaw = '${mov['data_efetiva'] ?? ''}';
    final DateTime dataOriginal = cycle.dateOnly(
      cycle.tryParseDbDate(dataOriginalRaw) ?? DateTime.now(),
    );
    DateTime dataEditar = dataOriginal;

    // Categoria órfã: incluir a categoria atual no dropdown em vez de a
    // substituir silenciosamente pela primeira.
    final categoriasEditar = List<String>.from(_categorias);
    if (categoriaEditar.trim().isNotEmpty &&
        !categoriasEditar.contains(categoriaEditar)) {
      categoriasEditar.add(categoriaEditar);
    }
    if (categoriasEditar.isEmpty) categoriasEditar.add('Geral');
    if (!categoriasEditar.contains(categoriaEditar)) {
      categoriaEditar =
          categoriasEditar.contains('Geral') ? 'Geral' : categoriasEditar.first;
    }

    String? erroValor;
    String? erroDescricao;
    bool guardando = false;
    bool apagando = false;

    try {
      await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setModalState) {
            final ocupado = guardando || apagando;
            final l10nModal = L10n.of(sheetContext);

            return Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.of(sheetContext).viewInsets.bottom, left: 20, right: 20, top: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(l10nModal.editarMovimento, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                      IconButton(
                        icon: const Icon(Icons.delete, color: Colors.red),
                        onPressed: ocupado
                            ? null
                            : () async {
                                if (ocupado) return;
                                if (isDerivedCarryRow(mov)) {
                                  _mostrarMensagem(l10nModal.movimentoAutomaticoNaoEditavel);
                                  return;
                                }
                                setModalState(() => apagando = true);
                                try {
                                  final apagado = await _confirmarEApagarMovimento(
                                    sheetContext,
                                    helper,
                                    mov,
                                  );
                                  if (apagado && sheetContext.mounted) {
                                    Navigator.pop(sheetContext);
                                    _mostrarMensagem(l10nModal.movimentoApagado);
                                  }
                                } finally {
                                  if (sheetContext.mounted) {
                                    setModalState(() => apagando = false);
                                  }
                                }
                              },
                      ),
                    ],
                  ),
                  const SizedBox(height: 15),
                  Row(
                    children: [
                      Expanded(
                        child: InputDecorator(
                          decoration: InputDecoration(border: const OutlineInputBorder(), labelText: l10nModal.tipoLabel, contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5)),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: tipoEditar, isExpanded: true,
                              items: l10nModal.tiposTransacao.asMap().entries.map((e) => DropdownMenuItem<String>(value: e.value, child: Text(l10nModal.tipoDisplayLabel(e.value)))).toList(),
                              onChanged: ocupado ? null : (novoValor) { setModalState(() { tipoEditar = novoValor!; }); },
                            ),
                          ),
                        ),
                      ),
                      if (tipoEditar != 'Poupança' && tipoEditar != 'Retirar Poupança') ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: InputDecorator(
                            decoration: InputDecoration(border: const OutlineInputBorder(), labelText: l10nModal.categoriaLabel, contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5)),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: categoriaEditar, isExpanded: true,
                                items: categoriasEditar.map((String v) => DropdownMenuItem<String>(value: v, child: Text(l10nModal.traduzirCategoria(v)))).toList(),
                                onChanged: ocupado ? null : (novoValor) { setModalState(() { categoriaEditar = novoValor!; }); },
                              ),
                            ),
                          ),
                        ),
                      ]
                    ],
                  ),
                  if (l10nModal.ajudaParaTipo(tipoEditar) != null) ...[
                    const SizedBox(height: 8),
                    _construirAjudaTipo(sheetContext, l10nModal.ajudaParaTipo(tipoEditar)!),
                  ],
                  const SizedBox(height: 15),
                  TextField(
                    controller: descEditarController,
                    enabled: !ocupado,
                    decoration: InputDecoration(
                      labelText: l10nModal.descricaoLabel,
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.edit),
                      errorText: erroDescricao,
                    ),
                  ),
                  const SizedBox(height: 15),
                  TextField(
                    controller: valorEditarController,
                    enabled: !ocupado,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: l10nModal.valorLabel,
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.euro),
                      errorText: erroValor,
                    ),
                  ),
                  const SizedBox(height: 15),
                  InkWell(
                    onTap: ocupado
                        ? null
                        : () async {
                            final firstDate = DateTime(2000);
                            final lastDate = DateTime(2100);
                            final initialDate = dataEditar.isBefore(firstDate)
                                ? firstDate
                                : (dataEditar.isAfter(lastDate)
                                    ? lastDate
                                    : dataEditar);
                            final escolhida = await showDatePicker(
                              context: sheetContext,
                              initialDate: initialDate,
                              firstDate: firstDate,
                              lastDate: lastDate,
                            );
                            if (escolhida == null || !sheetContext.mounted) return;
                            final normalizada =
                                cycle.tryParseDateKey(cycle.dateKey(escolhida));
                            if (normalizada == null) return;
                            setModalState(() => dataEditar = normalizada);
                          },
                    child: InputDecorator(
                      decoration: InputDecoration(
                        labelText: l10nModal.dataLabel,
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.calendar_month),
                        helperText: '${l10nModal.cicloLabel}: '
                            '${_formatarCiclo(cycle.cycleStart(dataEditar, diaCorteNotifier.value))}',
                      ),
                      child: Text(_formatarDataCurta(dataEditar)),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity, height: 50,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: Theme.of(sheetContext).colorScheme.primary, foregroundColor: Colors.white),
                      onPressed: ocupado
                          ? null
                          : () async {
                              if (ocupado) return;
                              if (isDerivedCarryRow(mov)) {
                                _mostrarMensagem(l10nModal.movimentoAutomaticoNaoEditavel);
                                return;
                              }
                              final descricao = descEditarController.text.trim();
                              if (descricao.isEmpty) {
                                setModalState(() => erroDescricao = l10nModal.descricaoObrigatoria);
                                return;
                              }
                              final int valorCents;
                              try {
                                valorCents = parseMoneyToCents(valorEditarController.text);
                              } on MoneyFormatException catch (e) {
                                setModalState(() => erroValor = e.message.toString());
                                return;
                              }
                              setModalState(() {
                                erroValor = null;
                                erroDescricao = null;
                                guardando = true;
                              });
                              try {
                                final isPoupanca = tipoEditar == 'Poupança' || tipoEditar == 'Retirar Poupança';
                                final categoriaNova = isPoupanca ? 'Mealheiro' : categoriaEditar;
                                final oldDesc = '${mov['descricao'] ?? ''}';
                                final oldCat = '${mov['categoria'] ?? ''}';
                                final dataAlterada =
                                    cycle.dateKey(dataEditar) !=
                                        cycle.dateKey(dataOriginal);
                                final dataEfetivaEditar =
                                    !dataAlterada && dataOriginalRaw.trim().isNotEmpty
                                        ? dataOriginalRaw
                                        : cycle.isoDbDateTime(
                                            DateTime(
                                              dataEditar.year,
                                              dataEditar.month,
                                              dataEditar.day,
                                              12,
                                            ),
                                          );
                                await helper.updateTransaction({
                                  'id': mov['id'],
                                  'valor': dbValueFromCents(valorCents),
                                  'tipo': tipoEditar,
                                  'categoria': categoriaNova,
                                  'descricao': descricao,
                                  'data_efetiva': dataEfetivaEditar,
                                });
                                final relevanteAlterado = descricao != oldDesc || categoriaNova != oldCat;
                                if (!isPoupanca && relevanteAlterado) {
                                  await helper.aprenderPalavra(descricao, categoriaNova);
                                }
                                await helper.processarSaldosAnteriores(diaCorteNotifier.value);
                                if (!sheetContext.mounted) return;
                                Navigator.pop(sheetContext);
                                if (mounted) await _carregarDados();
                              } on DerivedCarryException catch (e) {
                                if (sheetContext.mounted) {
                                  setModalState(() {
                                    erroValor = e.toString();
                                    guardando = false;
                                  });
                                }
                              } catch (e, st) {
                                debugPrint('Erro ao atualizar movimento: $e\n$st');
                                if (sheetContext.mounted) {
                                  setModalState(() {
                                    erroValor = l10nModal.erroGuardar;
                                    guardando = false;
                                  });
                                }
                              }
                            },
                      child: Text(l10nModal.guardarAlteracoes, style: const TextStyle(fontSize: 16)),
                    ),
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            );
          },
        );
      },
    );
    } finally {
      descEditarController.dispose();
      valorEditarController.dispose();
      _formularioMovimentoAberto = false;
    }
  }

  Future<void> _mostrarFormularioAdicionar(BuildContext context) async {
    if (_formularioMovimentoAberto) return;
    _formularioMovimentoAberto = true;
    final helper = DatabaseHelper.instance;
    final diaCorte = diaCorteNotifier.value;
    // Ciclo atualmente visualizado (setas ‹ ›) e respetivo intervalo.
    final inicioCicloVisualizado = _inicioCicloDoMes(_mesAtual, diaCorte);
    final rangeVisualizado = cycle.cycleRange(inicioCicloVisualizado, diaCorte);
    final ultimoDiaVisualizado =
        cycle.previousCalendarDay(rangeVisualizado.endExclusive);
    // Data por omissão dentro do ciclo visualizado (hoje no ciclo atual).
    DateTime dataSelecionada = cycle.defaultTransactionDateForCycle(
      inicioCicloVisualizado,
      diaCorte,
      DateTime.now(),
    );
    bool isFixa = false;
    final TextEditingController diaController = TextEditingController(text: dataSelecionada.day.toString());
    int sugestaoSeq = 0;
    bool categoriaManual = false;
    bool formFechado = false;

    if (!_categorias.contains(_categoriaSelecionada)) {
      _categoriaSelecionada = _categoriaPadrao();
    }
    String? erroDescricao;
    String? erroValor;
    String? erroDia;
    bool guardando = false;

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        builder: (sheetContext) {
          return StatefulBuilder(
            builder: (sheetContext, setModalState) {
              final l10n = L10n.of(sheetContext);

              return Padding(
                padding: EdgeInsets.only(bottom: MediaQuery.of(sheetContext).viewInsets.bottom, left: 20, right: 20, top: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.novoMovimento, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 15),
                    Row(
                      children: [
                        Expanded(
                          child: InputDecorator(
                            decoration: InputDecoration(border: const OutlineInputBorder(), labelText: l10n.tipoLabel, contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5)),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<String>(
                                value: _tipoSelecionado, isExpanded: true,
                                items: l10n.tiposTransacao.asMap().entries.map((e) => DropdownMenuItem<String>(value: e.value, child: Text(l10n.tipoDisplayLabel(e.value)))).toList(),
                                onChanged: guardando ? null : (novoValor) { sugestaoSeq++; setModalState(() { _tipoSelecionado = novoValor!; }); },
                              ),
                            ),
                          ),
                        ),
                        if (_tipoSelecionado != 'Poupança' && _tipoSelecionado != 'Retirar Poupança') ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: InputDecorator(
                              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: l10n.categoriaLabel, contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5)),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  value: _categorias.contains(_categoriaSelecionada) ? _categoriaSelecionada : _categoriaPadrao(),
                                  isExpanded: true,
                                  items: _categorias.map((String v) => DropdownMenuItem<String>(value: v, child: Text(l10n.traduzirCategoria(v)))).toList(),
                                  onChanged: guardando ? null : (novoValor) {
                                    sugestaoSeq++;
                                    categoriaManual = true;
                                    setModalState(() { _categoriaSelecionada = novoValor!; });
                                  },
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.add_circle, size: 30),
                            color: Theme.of(sheetContext).colorScheme.primary,
                            onPressed: guardando
                                ? null
                                : () async {
                                    final atualizou = await Navigator.push(sheetContext, MaterialPageRoute(builder: (_) => const NovaCategoriaPage()));
                                    if (atualizou == true) {
                                      await _carregarDados();
                                      if (sheetContext.mounted) setModalState(() {});
                                    }
                                  },
                          ),
                        ]
                      ],
                    ),
                    if (l10n.ajudaParaTipo(_tipoSelecionado) != null) ...[
                      const SizedBox(height: 8),
                      _construirAjudaTipo(sheetContext, l10n.ajudaParaTipo(_tipoSelecionado)!),
                    ],
                    const SizedBox(height: 15),
                    TextField(
                      controller: _descController,
                      enabled: !guardando,
                      decoration: InputDecoration(
                        labelText: l10n.descricaoLabel,
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.edit),
                        errorText: erroDescricao,
                      ),
                      onChanged: (texto) async {
                        if (_tipoSelecionado == 'Poupança' || _tipoSelecionado == 'Retirar Poupança') return;
                        final token = ++sugestaoSeq;
                        if (texto.trim().length <= 2) return;
                        final catGuardada = await helper.getCategoriaDaPalavra(texto);
                        if (!mounted || formFechado || !sheetContext.mounted) return;
                        if (token != sugestaoSeq || categoriaManual) return;
                        if (catGuardada != null && catGuardada != _categoriaSelecionada && _categorias.contains(catGuardada)) {
                          setModalState(() { _categoriaSelecionada = catGuardada; });
                        }
                      },
                    ),
                    const SizedBox(height: 15),
                    TextField(
                      controller: _valorController,
                      enabled: !guardando,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: l10n.valorLabel,
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.euro),
                        errorText: erroValor,
                      ),
                    ),
                    const SizedBox(height: 15),
                    InkWell(
                      onTap: guardando
                          ? null
                          : () async {
                              final escolhida = await showDatePicker(
                                context: sheetContext,
                                initialDate: dataSelecionada,
                                firstDate: rangeVisualizado.start,
                                lastDate: ultimoDiaVisualizado,
                              );
                              if (escolhida == null || !sheetContext.mounted) return;
                              final normalizada =
                                  cycle.tryParseDateKey(cycle.dateKey(escolhida));
                              if (normalizada == null) return;
                              if (!cycle.isDateInCycle(
                                normalizada,
                                inicioCicloVisualizado,
                                diaCorte,
                              )) {
                                return;
                              }
                              setModalState(() {
                                dataSelecionada = normalizada;
                                diaController.text = normalizada.day.toString();
                                erroDia = null;
                              });
                            },
                      child: InputDecorator(
                        decoration: InputDecoration(
                          labelText: l10n.dataLabel,
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.calendar_month),
                          helperText: '${l10n.cicloLabel}: '
                              '${_formatarCiclo(inicioCicloVisualizado)}',
                        ),
                        child: Text(_formatarDataCurta(dataSelecionada)),
                      ),
                    ),
                    CheckboxListTile(
                      title: Text(l10n.repetirTodosMeses, style: const TextStyle(fontWeight: FontWeight.w500)),
                      contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, activeColor: Theme.of(sheetContext).colorScheme.primary,
                      value: isFixa,
                      onChanged: guardando ? null : (bool? value) { setModalState(() { isFixa = value ?? false; }); },
                    ),
                    if (isFixa) ...[
                      TextField(
                        controller: diaController,
                        enabled: !guardando,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: l10n.diaPagamentoLabel,
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.calendar_today),
                          errorText: erroDia,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity, height: 50,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: Theme.of(sheetContext).colorScheme.primary, foregroundColor: Colors.white),
                        onPressed: guardando
                            ? null
                            : () async {
                                if (guardando) return;
                                final descricao = _descController.text.trim();
                                if (descricao.isEmpty) {
                                  setModalState(() => erroDescricao = l10n.descricaoObrigatoria);
                                  return;
                                }
                                final int valorCents;
                                try {
                                  valorCents = parseMoneyToCents(_valorController.text);
                                } on MoneyFormatException catch (e) {
                                  setModalState(() => erroValor = e.message.toString());
                                  return;
                                }
                                int? diaDoMes;
                                if (isFixa) {
                                  final parsedDia = int.tryParse(diaController.text.trim());
                                  if (parsedDia == null || parsedDia < 1 || parsedDia > 31) {
                                    setModalState(() => erroDia = l10n.diaInvalido);
                                    return;
                                  }
                                  diaDoMes = parsedDia;
                                }
                                setModalState(() {
                                  erroDescricao = null;
                                  erroValor = null;
                                  erroDia = null;
                                  guardando = true;
                                });
                                try {
                                  final isPoupanca = _tipoSelecionado == 'Poupança' || _tipoSelecionado == 'Retirar Poupança';
                                  final categoria = isPoupanca ? 'Mealheiro' : _categoriaSelecionada;
                                  // Usa a data escolhida (dentro do ciclo
                                  // visualizado) em vez de "hoje".
                                  final dataEfetiva = cycle.isoDbDateTime(
                                    DateTime(
                                      dataSelecionada.year,
                                      dataSelecionada.month,
                                      dataSelecionada.day,
                                      12,
                                    ),
                                  );
                                  final transacao = <String, dynamic>{
                                    'valor': dbValueFromCents(valorCents),
                                    'tipo': _tipoSelecionado,
                                    'categoria': categoria,
                                    'descricao': descricao,
                                    'data_efetiva': dataEfetiva,
                                  };
                                  if (isFixa) {
                                    final tarefa = <String, dynamic>{
                                      'valor': dbValueFromCents(valorCents),
                                      'tipo': _tipoSelecionado,
                                      'categoria': categoria,
                                      'descricao': descricao,
                                      'dia_do_mes': diaDoMes!,
                                      'data_especifica': null,
                                      'ultimo_mes_processado': '',
                                    };
                                    // Se a data escolhida pertence ao ciclo
                                    // corrente mantém o comportamento atual;
                                    // num ciclo passado/futuro marca a
                                    // ocorrência desse ciclo (não a do ciclo
                                    // corrente) para não suprimir a despesa
                                    // fixa atual nem duplicar no futuro.
                                    final cicloSelecionadoStart =
                                        cycle.cycleStart(dataSelecionada, diaCorte);
                                    final cicloAtualStart = cycle.cycleStart(
                                      DateTime.now(),
                                      diaCorte,
                                    );
                                    final noCicloAtual = cycle.dateKey(
                                          cicloSelecionadoStart,
                                        ) ==
                                        cycle.dateKey(cicloAtualStart);
                                    await helper.salvarMovimentoComRecorrencia(
                                      transacao: transacao,
                                      tarefaRecorrente: tarefa,
                                      marcarOcorrenciaAtual: true,
                                      diaCorte: diaCorte,
                                      cicloReferencia:
                                          noCicloAtual ? null : dataSelecionada,
                                    );
                                  } else {
                                    await helper.insertTransaction(transacao);
                                  }

                                  if (!isPoupanca) {
                                    await helper.aprenderPalavra(descricao, categoria);
                                  }
                                  await helper.processarSaldosAnteriores(diaCorteNotifier.value);

                                  if (!mounted) return;
                                  _descController.clear();
                                  _valorController.clear();
                                  _tipoSelecionado = 'Despesa';
                                  _categoriaSelecionada = _categoriaPadrao();
                                  // Mantém o ciclo visualizado: não saltar
                                  // para o ciclo corrente após gravar.
                                  if (sheetContext.mounted) Navigator.pop(sheetContext);
                                  await _carregarDados();
                                } catch (e, st) {
                                  debugPrint('Erro ao gravar movimento: $e\n$st');
                                  if (sheetContext.mounted) {
                                    setModalState(() {
                                      erroValor = l10n.erroGuardar;
                                      guardando = false;
                                    });
                                  }
                                }
                              },
                        child: Text(l10n.gravarMovimento, style: const TextStyle(fontSize: 16)),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              );
            },
          );
        },
      );
    } finally {
      formFechado = true;
      sugestaoSeq++;
      diaController.dispose();
      _formularioMovimentoAberto = false;
      if (mounted) {
        _descController.clear();
        _valorController.clear();
        _tipoSelecionado = 'Despesa';
        _categoriaSelecionada = _categoriaPadrao();
      }
    }
  }

  void _mostrarGastosCategoria(BuildContext context, String categoria) {
    final l10n = L10n.of(context);
    final corPrimaria = Theme.of(context).colorScheme.primary;
    final gastosCategoria = _movimentos.where((m) => m['tipo'] == 'Despesa' && m['categoria'] == categoria).toList();
    final totalGastoCents = gastosCategoria.fold<int>(
      0,
      (soma, m) => soma + centsFromDb(m['valor']),
    );
    final isPrivacidade = privacidadeNotifier.value;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetContext) {
        return DraggableScrollableSheet(
          initialChildSize: 0.6,
          minChildSize: 0.3,
          maxChildSize: 0.9,
          expand: false,
          builder: (sheetContext, scrollController) {
            return Column(
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 10),
                  width: 40, height: 5,
                  decoration: BoxDecoration(color: Colors.grey.withValues(alpha: 0.3), borderRadius: BorderRadius.circular(3)),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Text(l10n.gastosCategoria(l10n.traduzirCategoria(categoria)), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      Text(
                        isPrivacidade ? '${l10n.totalGasto}: ••••••' : '${l10n.totalGasto}: −${_fmtCents(totalGastoCents)} €',
                        style: TextStyle(fontSize: 14, color: corPrimaria, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: gastosCategoria.isEmpty
                    ? Center(child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(l10n.semGastosCategoria, textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey)),
                      ))
                    : ListView.builder(
                        controller: scrollController,
                        itemCount: gastosCategoria.length,
                        itemBuilder: (sheetContext, index) {
                          final mov = gastosCategoria[index];
                          return ListTile(
                            onTap: () {
                              if (isDerivedCarryRow(mov)) {
                                _mostrarMensagem(l10n.movimentoAutomaticoNaoEditavel);
                                return;
                              }
                              Navigator.pop(sheetContext);
                              _mostrarFormularioEditar(this.context, mov);
                            },
                            leading: CircleAvatar(
                              backgroundColor: Colors.red.withValues(alpha: 0.2),
                              child: const Icon(Icons.arrow_downward, color: Colors.red),
                            ),
                            title: Text('${mov['descricao'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
                            subtitle: Text(_formatarDataHora('${mov['data_efetiva'] ?? ''}'), style: const TextStyle(fontSize: 11, color: Colors.grey)),
                            trailing: Text(
                              isPrivacidade ? '••••••' : '−${_fmtCents(centsFromDb(mov['valor']))} €',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.red),
                            ),
                          );
                        },
                      ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _construirDashboard() {
    final l10n = L10n.of(context);
    final corPrimaria = Theme.of(context).colorScheme.primary;

    final categoriasComDados = <String>{
      ..._dadosGraficoCents.keys,
      ..._limitesCategoriasCents.keys.where((k) => (_limitesCategoriasCents[k] ?? 0) > 0),
      ..._pendentesFixasPorCategoriaCents.keys,
    };
    final listaOrcamentos = categoriasComDados.toList()..sort();

    final saldoPrevistoCents = calcularSaldoPrevistoCents(
      receitasCents: _receitasCents,
      poupancaMesCents: _poupancaMesCents,
      gastoPorCategoriaCents: _dadosGraficoCents,
      limitePorCategoriaCents: _limitesCategoriasCents,
      pendingExpensePorCategoriaCents: _pendentesFixasPorCategoriaCents,
      outrasPendentesImpactoCents: _outrasPendentesImpactoCents,
    );

    final dadosPie = <String, double>{
      for (final entry in _dadosGraficoCents.entries)
        if (entry.value > 0) entry.key: dbValueFromCents(entry.value),
    };

    return ValueListenableBuilder<bool>(
      valueListenable: privacidadeNotifier,
      builder: (context, isPrivacidade, _) {
        String valorOcultavelCents(int cents) => isPrivacidade ? '••••••' : '${_fmtCents(cents)} €';
        final poupadoTexto = _poupancaMesCents >= 0
            ? '- ${_fmtCents(_poupancaMesCents)} €'
            : '+ ${_fmtCents(-_poupancaMesCents)} €';

        return Padding(
          padding: const EdgeInsets.all(16.0),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  elevation: 4, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                  child: Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(15), gradient: LinearGradient(colors: [corPrimaria, corPrimaria.withValues(alpha: 0.6)], begin: Alignment.topLeft, end: Alignment.bottomRight)),
                    child: Column(
                      children: [
                        Text(l10n.saldoAtual, style: const TextStyle(color: Colors.white70, fontSize: 16)),
                        Text(valorOcultavelCents(_saldoCents), style: const TextStyle(color: Colors.white, fontSize: 36, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(20)),
                          child: Text(isPrivacidade ? '${l10n.previstoFinal}: ••••••' : '${l10n.previstoFinal}: ${_fmtCents(saldoPrevistoCents)} €', style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                        ),
                        if (_impactoFixasPendentesCents != 0 && !isPrivacidade)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              _impactoFixasPendentesCents > 0
                                  ? '+${_fmtCents(_impactoFixasPendentesCents)} € ${l10n.contasFixasPendentes}'
                                  : '${_fmtCents(_impactoFixasPendentesCents)} € ${l10n.contasFixasPendentes}',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 11, fontStyle: FontStyle.italic),
                            ),
                          ),
                        const Divider(color: Colors.white54, height: 30),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(children: [Text(l10n.receitasLabel, style: const TextStyle(color: Colors.white70)), Text(isPrivacidade ? '+ ••••••' : '+ ${_fmtCents(_receitasCents)} €', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))]),
                            Column(children: [Text(l10n.despesasLabel, style: const TextStyle(color: Colors.white70)), Text(isPrivacidade ? '- ••••••' : '- ${_fmtCents(_despesasCents)} €', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))]),
                            Column(children: [Text(l10n.poupado, style: const TextStyle(color: Colors.white70)), Text(isPrivacidade ? '- ••••••' : poupadoTexto, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))]),
                          ],
                        )
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 15),
                Card(
                  elevation: 2, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                  child: ListTile(
                    leading: Icon(Icons.savings, color: corPrimaria, size: 40),
                    title: Text(l10n.meuMealheiro, style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(l10n.poupadoDesdeInicio),
                    trailing: Text(valorOcultavelCents(_mealheiroTotalCents), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20, color: corPrimaria)),
                  ),
                ),
                const SizedBox(height: 30),
                Text(l10n.despesasPorCategoria, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
                const SizedBox(height: 20),
                if (dadosPie.isNotEmpty)
                  PieChart(
                    dataMap: dadosPie, animationDuration: const Duration(milliseconds: 800), chartLegendSpacing: 32,
                    chartRadius: MediaQuery.of(context).size.width / 2.5, initialAngleInDegree: 0, chartType: ChartType.ring, ringStrokeWidth: 32,
                    legendOptions: const LegendOptions(showLegendsInRow: false, legendPosition: LegendPosition.right, showLegends: true, legendShape: BoxShape.circle, legendTextStyle: TextStyle(fontWeight: FontWeight.bold)),
                    chartValuesOptions: const ChartValuesOptions(showChartValueBackground: true, showChartValues: true, showChartValuesInPercentage: true, showChartValuesOutside: false, decimalPlaces: 1),
                  ),
                const SizedBox(height: 30),
                Text(l10n.orcamentos, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
                const SizedBox(height: 15),
                listaOrcamentos.isEmpty
                  ? Center(child: Text(l10n.semOrcamentos))
                  : Column(
                      children: listaOrcamentos.map((cat) {
                        final gasto = _dadosGraficoCents[cat] ?? 0;
                        final limite = _limitesCategoriasCents[cat] ?? 0;
                        double percentagem = 0.0;
                        if (limite > 0) percentagem = gasto / limite;
                        Color corBarra = Colors.green;
                        if (limite > 0 && gasto >= limite) {
                          corBarra = Colors.red;
                        } else if (limite > 0 && gasto * 5 >= limite * 4) {
                          corBarra = Colors.orange;
                        }
                        String? disponibilidadeTexto;
                        Color? disponibilidadeCor;
                        if (limite > 0) {
                          final diferenca = limite - gasto;
                          if (diferenca > 0) {
                            disponibilidadeTexto = '(${_fmtCents(diferenca)}€ ${l10n.disponivel})';
                            disponibilidadeCor = Colors.green;
                          } else if (diferenca < 0) {
                            disponibilidadeTexto = '(${_fmtCents(-diferenca)}€ ${l10n.excedido})';
                            disponibilidadeCor = Colors.red;
                          }
                        }
                        return InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => _mostrarGastosCategoria(context, cat),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Row(
                                      children: [
                                        Text(l10n.traduzirCategoria(cat), style: const TextStyle(fontWeight: FontWeight.bold)),
                                        const SizedBox(width: 4),
                                        Icon(Icons.chevron_right, size: 18, color: Theme.of(context).colorScheme.primary),
                                      ],
                                    ),
                                    Text(
                                      limite > 0 ? (isPrivacidade ? '•••••• / ••••••' : '${_fmtCents(gasto)}€ / ${_fmtCents(limite)}€') : (isPrivacidade ? '••••••' : '${_fmtCents(gasto)}€'),
                                      style: TextStyle(color: limite > 0 && gasto >= limite ? Colors.red : null, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                                if (disponibilidadeTexto != null && !isPrivacidade)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2.0),
                                    child: Text(disponibilidadeTexto, style: TextStyle(fontSize: 12, color: disponibilidadeCor, fontWeight: FontWeight.w500)),
                                  ),
                                const SizedBox(height: 5),
                                if (limite > 0)
                                  LinearProgressIndicator(
                                    value: percentagem > 1.0 ? 1.0 : percentagem,
                                    backgroundColor: Colors.grey.withValues(alpha: 0.2),
                                    color: corBarra, minHeight: 8, borderRadius: BorderRadius.circular(10),
                                  )
                                else
                                  Text(l10n.semLimiteDefinido, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Linha de ajuda contextual mostrada sob o seletor de tipo quando o
  /// movimento é uma transferência de/para o Mealheiro.
  Widget _construirAjudaTipo(BuildContext context, String texto) {
    final cor = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, size: 16, color: cor),
        const SizedBox(width: 6),
        Expanded(
          child: Text(texto, style: TextStyle(fontSize: 12, color: cor)),
        ),
      ],
    );
  }

  String _formatarDataHora(String isoDate) {
    final dt = cycle.tryParseDbDate(isoDate);
    if (dt == null) return isoDate;
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  Widget _construirListaMovimentos(String tipoFiltro) {
    final l10n = L10n.of(context);
    final movimentosDoTipo = _movimentos.where((m) {
      if (tipoFiltro == 'Poupança') return m['tipo'] == 'Poupança' || m['tipo'] == 'Retirar Poupança';
      return m['tipo'] == tipoFiltro;
    }).toList();

    final movimentosFiltrados = movimentosDoTipo.where((m) {
      if (_termoPesquisa.isEmpty) return true;
      final termo = _termoPesquisa.toLowerCase();
      return m['descricao'].toString().toLowerCase().contains(termo) ||
             m['categoria'].toString().toLowerCase().contains(termo);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12.0),
          child: TextField(
            controller: _pesquisaController,
            decoration: InputDecoration(
              labelText: '${l10n.pesquisarEm} ${l10n.traduzirTipo(tipoFiltro)}...',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _termoPesquisa.isNotEmpty
                ? IconButton(icon: const Icon(Icons.clear), onPressed: () { setState(() { _pesquisaController.clear(); _termoPesquisa = ''; }); })
                : null,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(15)),
              contentPadding: const EdgeInsets.symmetric(vertical: 0),
            ),
            onChanged: (valor) { setState(() { _termoPesquisa = valor; }); },
          ),
        ),
        Expanded(
          child: movimentosDoTipo.isEmpty
            ? Center(child: Text('${l10n.semRegistos} ${l10n.traduzirTipo(tipoFiltro)} ${l10n.nesteCiclo}'))
            : (movimentosFiltrados.isEmpty
                ? Center(child: Text(l10n.nenhumaResultado))
                : ListView.builder(
                    itemCount: movimentosFiltrados.length,
                    itemBuilder: (context, index) {
                      final mov = movimentosFiltrados[index];
                      final isDespesa = mov['tipo'] == 'Despesa';
                      final isPoupancaDepositada = mov['tipo'] == 'Poupança';
                      final isPoupancaRetirada = mov['tipo'] == 'Retirar Poupança';

                      Color iconeCor = isDespesa ? Colors.red : (isPoupancaDepositada ? Colors.blue : (isPoupancaRetirada ? Colors.orange : Colors.green));
                      IconData iconeFundo = isDespesa ? Icons.arrow_downward : (isPoupancaDepositada ? Icons.savings : (isPoupancaRetirada ? Icons.money_off : Icons.arrow_upward));
                      String sinal = (isDespesa || isPoupancaDepositada) ? "-" : "+";

                      return Card(
                        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        child: ListTile(
                          onTap: () {
                            if (isDerivedCarryRow(mov)) {
                              _mostrarMensagem(l10n.movimentoAutomaticoNaoEditavel);
                              return;
                            }
                            _mostrarFormularioEditar(context, mov);
                          },
                          leading: CircleAvatar(backgroundColor: iconeCor.withValues(alpha: 0.2), child: Icon(iconeFundo, color: iconeCor)),
                          title: Text('${mov['descricao'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text((isPoupancaDepositada || isPoupancaRetirada) ? l10n.tipoDisplayLabel('${mov['tipo']}') : l10n.traduzirCategoria('${mov['categoria'] ?? ''}')),
                              Text(_formatarDataHora('${mov['data_efetiva'] ?? ''}'), style: TextStyle(fontSize: 11, color: Colors.grey)),
                            ],
                          ),
                          trailing: Text('$sinal${_fmtCents(centsFromDb(mov['valor']))} €', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: iconeCor)),
                        ),
                      );
                    },
                  )),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(icon: const Icon(Icons.chevron_left), onPressed: () { setState(() { _mesAtual = DateTime(_mesAtual.year, _mesAtual.month - 1, 1); }); _carregarDados(); }),
            Text(_getMesAnoFormatado(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
            IconButton(icon: const Icon(Icons.chevron_right), onPressed: () { setState(() { _mesAtual = DateTime(_mesAtual.year, _mesAtual.month + 1, 1); }); _carregarDados(); }),
          ],
        ),
        centerTitle: true,
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          IconButton(icon: const Icon(Icons.palette), onPressed: () => _mostrarSeletorDeCores(context)),
          ValueListenableBuilder<ThemeMode>(
            valueListenable: temaNotifier,
            builder: (context, modoAtual, child) {
              return IconButton(
                icon: Icon(modoAtual == ThemeMode.light ? Icons.dark_mode : Icons.light_mode),
                onPressed: () async {
                  final novoModo = modoAtual == ThemeMode.light ? ThemeMode.dark : ThemeMode.light;
                  temaNotifier.value = novoModo;
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool('isDarkMode', novoModo == ThemeMode.dark);
                },
              );
            },
          ),
        ],
      ),
      drawer: Drawer(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            DrawerHeader(
              decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  // Perfil ativo no cabeçalho do drawer
                  ValueListenableBuilder<Perfil?>(
                    valueListenable: perfilAtivoNotifier,
                    builder: (context, perfil, _) {
                      if (perfil == null) {
                        return Text(l10n.appTitle, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold));
                      }
                      return Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: Colors.white.withValues(alpha: 0.25),
                            child: Text(perfil.emoji, style: const TextStyle(fontSize: 22)),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(l10n.appTitle, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                                Text(perfil.nome, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.manage_accounts),
              title: Text(l10n.gestaoPerfis),
              onTap: () async {
                Navigator.pop(context);
                await Navigator.push(context, MaterialPageRoute(builder: (context) => const GestaoPerfisPage()));
              },
            ),
            ListTile(
              leading: const Icon(Icons.switch_account),
              title: Text(l10n.trocarPerfil),
              onTap: () async {
                Navigator.pop(context);
                await Navigator.push(context, MaterialPageRoute(builder: (context) => const PerfilPickerPage(podeCancelar: true)));
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.autorenew),
              title: Text(l10n.contasFixasPoupancas),
              onTap: () async {
                Navigator.pop(context);
                await Navigator.push(context, MaterialPageRoute(builder: (context) => DespesasFixasPage(categorias: _categorias)));
                if (!mounted) return;
                await _iniciarApp();
              },
            ),
            ListTile(
              leading: const Icon(Icons.category),
              title: Text(l10n.gerirCategorias),
              onTap: () async {
                Navigator.pop(context);
                final atualizou = await Navigator.push(context, MaterialPageRoute(builder: (context) => const NovaCategoriaPage()));
                if (atualizou == true && mounted) { await _carregarDados(); }
              },
            ),
            ListTile(
              leading: const Icon(Icons.calendar_month),
              title: Text(l10n.diaInicioMes),
              subtitle: Text('${l10n.atualmenteDia} ${diaCorteNotifier.value}'),
              onTap: () { Navigator.pop(context); _mostrarSeletorDiaCorte(context); },
            ),
            ListTile(
              leading: const Icon(Icons.account_balance),
              title: Text(l10n.ajustarMealheiroInicial),
              onTap: () { Navigator.pop(context); _mostrarAjusteMealheiroInicial(context); },
            ),
            ValueListenableBuilder<bool>(
              valueListenable: privacidadeNotifier,
              builder: (context, isPrivacidade, _) {
                return ListTile(
                  leading: Icon(isPrivacidade ? Icons.visibility_off : Icons.visibility),
                  title: Text(l10n.modoPrivacidade),
                  subtitle: Text(isPrivacidade ? l10n.ativoLabel : l10n.inativoLabel),
                  trailing: Switch(
                    value: isPrivacidade,
                    onChanged: (novoValor) async {
                      privacidadeNotifier.value = novoValor;
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool('isPrivacidadeAtiva', novoValor);
                    },
                  ),
                );
              },
            ),
            ValueListenableBuilder<String>(
              valueListenable: idiomaNotifier,
              builder: (context, idioma, _) {
                return ListTile(
                  leading: const Icon(Icons.language),
                  title: Text(l10n.idiomaApp),
                  subtitle: Text(idioma == 'pt' ? l10n.portugues : l10n.english),
                  trailing: Switch(
                    value: idioma == 'en',
                    onChanged: (novoValor) async {
                      final novoIdioma = novoValor ? 'en' : 'pt';
                      idiomaNotifier.value = novoIdioma;
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setString('idiomaApp', novoIdioma);
                    },
                  ),
                );
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.download),
              title: Text(l10n.exportarBackup),
              onTap: () { Navigator.pop(context); _exportarParaCSV(context); },
            ),
            ListTile(
              leading: const Icon(Icons.upload),
              title: Text(l10n.restaurarBackup),
              onTap: () { Navigator.pop(context); _importarDeCSV(context); },
            ),
            if (UpdateService.isPlatformSupported) ...[
              const Divider(),
              ListTile(
                leading: const Icon(Icons.system_update_alt),
                title: Text(l10n.verificarAtualizacoes),
                subtitle: Text('${l10n.versaoAtual}: ${UpdateService.versaoLocal}'),
                onTap: () { Navigator.pop(context); _verificarAtualizacoes(); },
              ),
            ],
          ],
        ),
      ),
      body: Stack(
        children: [
          PageView(
            controller: _pageController,
            onPageChanged: (index) {
              setState(() { _indiceAtual = index; _pesquisaController.clear(); _termoPesquisa = ''; });
            },
            children: [
              _construirDashboard(),
              _construirListaMovimentos('Despesa'),
              _construirListaMovimentos('Receita'),
              _construirListaMovimentos('Poupança'),
            ],
          ),
          if (_importando) ...[
            const Positioned.fill(
              child: ModalBarrier(dismissible: false, color: Colors.black26),
            ),
            Positioned.fill(
              child: Center(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        Text(l10n.aImportar),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _importando ? null : () => _mostrarFormularioAdicionar(context),
        child: const Icon(Icons.add),
      ),
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        currentIndex: _indiceAtual,
        onTap: (index) { _pageController.animateToPage(index, duration: const Duration(milliseconds: 300), curve: Curves.easeInOut); },
        items: [
          BottomNavigationBarItem(icon: const Icon(Icons.dashboard), label: l10n.resumo),
          BottomNavigationBarItem(icon: const Icon(Icons.money_off), label: l10n.tabDespesas),
          BottomNavigationBarItem(icon: const Icon(Icons.attach_money), label: l10n.tabReceitas),
          BottomNavigationBarItem(icon: const Icon(Icons.savings), label: l10n.tabPoupanca),
        ],
      ),
    );
  }
}
