import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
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
  final perfilAtivo = await ProfileService.instance.carregarPerfilAtivo();
  perfilAtivoNotifier.value = perfilAtivo;
  if (perfilAtivo != null) {
    diaCorteNotifier.value = await SettingsService.getDiaCorte();
  }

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

  Map<String, double> _resumo = {'saldo': 0.0, 'receitas': 0.0, 'despesas': 0.0, 'poupanca_mes': 0.0, 'poupanca_total': 0.0};
  Map<String, double> _dadosGrafico = {};
  Map<String, double> _limitesCategorias = {};
  double _impactoFixasPendentes = 0.0;

  DateTime _mesAtual = DateTime.now();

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

  void _ajustarMesAtualParaCiclo() {
    final agora = DateTime.now();
    final diaCorte = diaCorteNotifier.value;
    if (agora.day < diaCorte) {
      _mesAtual = DateTime(agora.year, agora.month - 1, 1);
    } else {
      _mesAtual = DateTime(agora.year, agora.month, 1);
    }
  }

  String _getMesAnoFormatado() {
    final l10n = L10n.of(context);
    int diaCorte = diaCorteNotifier.value;
    DateTime inicio = DateTime(_mesAtual.year, _mesAtual.month, diaCorte);
    DateTime fim = DateTime(_mesAtual.year, _mesAtual.month + 1, diaCorte).subtract(const Duration(days: 1));

    String mesInicio = l10n.meses[inicio.month - 1];
    String mesFim = l10n.meses[fim.month - 1];

    if (diaCorte == 1) {
      return '$mesInicio ${inicio.year}';
    } else {
      return '${inicio.day} $mesInicio - ${fim.day} $mesFim';
    }
  }

  Future<void> _iniciarApp() async {
    await DatabaseHelper.instance.processarDespesasFixas(diaCorteNotifier.value);
    await DatabaseHelper.instance.processarSaldosAnteriores(diaCorteNotifier.value);
    await _carregarDados();
    // AUTO-UPDATE: apenas Android. A verificação automática corre no máximo
    // uma vez por sessão e respeita o intervalo/versão ignorada persistidos
    // em SettingsService (a verificação manual ignora sempre estes limites).
    if (UpdateService.isPlatformSupported) {
      await UpdateService.carregarVersaoLocal();
      _verificarAtualizacoes(silencioso: true);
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
    int diaCorte = diaCorteNotifier.value;
    DateTime dataInicioDt = DateTime(_mesAtual.year, _mesAtual.month, diaCorte);
    DateTime dataFimDt = DateTime(_mesAtual.year, _mesAtual.month + 1, diaCorte).subtract(const Duration(seconds: 1));

    String dataInicioStr = dataInicioDt.toIso8601String();
    String dataFimStr = dataFimDt.toIso8601String();

    final movimentos = await DatabaseHelper.instance.readAllTransactions(dataInicioStr, dataFimStr);
    final resumo = await DatabaseHelper.instance.getResumo(dataInicioStr, dataFimStr);
    final categoriasBD = await DatabaseHelper.instance.getCategorias();
    _limitesCategorias = {for (var c in categoriasBD) c['nome'] as String: (c['limite'] ?? 0.0) as double};
    final dadosGrafico = await DatabaseHelper.instance.getDespesasPorCategoria(dataInicioStr, dataFimStr);
    final impactoFixas = await DatabaseHelper.instance.getImpactoContasFixasPendentes(dataInicioDt, dataFimDt, diaCorte);

    // MULTI-PERFIL: poupança inicial é uma definição por perfil.
    final poupancaInicial = await SettingsService.getPoupancaInicial();
    resumo['poupanca_total'] = (resumo['poupanca_total'] ?? 0.0) + poupancaInicial;

    setState(() {
      _movimentos = movimentos;
      _resumo = resumo;
      _dadosGrafico = dadosGrafico;
      _impactoFixasPendentes = impactoFixas;
      _categorias = categoriasBD.map((c) => c['nome'] as String).toList();
      if (_categorias.isEmpty) _categorias = ['Geral'];
      if (!_categorias.contains(_categoriaSelecionada)) _categoriaSelecionada = _categorias.first;
    });
  }

  Future<void> _apagarMovimento(int id) async {
    await DatabaseHelper.instance.deleteTransaction(id);
    _carregarDados();
  }

  Future<void> _importarDeCSV(BuildContext context) async {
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
    try {
      List<PlatformFile> result = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['csv']);

      if (result.isNotEmpty && result.single.path != null) {
        final file = File(result.single.path!);
        final content = await file.readAsString();
        final linhas = content.split('\n');

        if (linhas.isEmpty) return;

        // ── Validação: garante que o ficheiro tem pelo menos 1 linha de dados ──
        int linhasDados = 0;
        for (int i = 1; i < linhas.length; i++) {
          final l = linhas[i].trim();
          if (l.isNotEmpty && l.split(';').length >= 5) linhasDados++;
        }
        if (linhasDados == 0) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.erroImportar)));
          return;
        }

        // ── 1ª fase: aplicar definições globais (fora da transação BD) ──
        final prefs = await SharedPreferences.getInstance();
        for (int i = 1; i < linhas.length; i++) {
          final linha = linhas[i].trim();
          if (linha.isEmpty) continue;
          final colunas = linha.split(';');
          if (colunas.length < 5 || colunas[0] != 'META') continue;
          switch (colunas[1]) {
            case 'PoupancaInicial':
              await SettingsService.setPoupancaInicial(double.tryParse(colunas[4].replaceAll(',', '.')) ?? 0.0);
              break;
            case 'IsDarkMode':
              final isDark = colunas[4] == 'true';
              await prefs.setBool('isDarkMode', isDark);
              temaNotifier.value = isDark ? ThemeMode.dark : ThemeMode.light;
              break;
            case 'AppColor':
              final corValor = int.tryParse(colunas[4]) ?? Colors.teal.toARGB32();
              await prefs.setInt('appColor', corValor);
              corNotifier.value = Color(corValor);
              break;
            case 'DiaCorte':
              final dia = int.tryParse(colunas[4]) ?? 1;
              await SettingsService.setDiaCorte(dia);
              diaCorteNotifier.value = dia;
              break;
          }
        }

        // ── 2ª fase: limpar dados do perfil e reinserir — tudo dentro de uma transação ──
        int contador = 0;
        final db = await DatabaseHelper.instance.database;
        await DatabaseHelper.instance.limparDadosDoPerfil();

        await db.transaction((txn) async {
          for (int i = 1; i < linhas.length; i++) {
            final linha = linhas[i].trim();
            if (linha.isEmpty) continue;

            final colunas = linha.split(';');
            if (colunas.length >= 5) {
              if (colunas[0] == 'META') {
                switch (colunas[1]) {
                  case 'CategoriaLimite':
                    final nomeCat = colunas[2];
                    final limiteCat = double.tryParse(colunas[4].replaceAll(',', '.')) ?? 0.0;
                    await txn.insert('categorias', {'nome': nomeCat, 'limite': limiteCat},
                        conflictAlgorithm: ConflictAlgorithm.ignore);
                    break;
                  case 'Recorrente':
                    final categoriaRec = colunas[2];
                    final descricaoRec = colunas[3];
                    final partes = colunas[4].split('|');
                    if (partes.length >= 3) {
                      final valorRec = double.tryParse(partes[0]) ?? 0.0;
                      final tipoRec = partes[1];
                      final diaRec = int.tryParse(partes[2]) ?? 1;
                      String? dataEspecificaRec;
                      if (partes.length >= 4 && partes[3].isNotEmpty) {
                        dataEspecificaRec = partes[3];
                      }
                      await txn.insert('recurring_tasks', {
                        'valor': valorRec, 'tipo': tipoRec, 'categoria': categoriaRec,
                        'descricao': descricaoRec, 'dia_do_mes': diaRec,
                        'data_especifica': dataEspecificaRec, 'ultimo_mes_processado': '',
                      });
                    }
                    break;
                  case 'Dicionario':
                    final categoriaDic = colunas[2];
                    final palavraDic = colunas[4];
                    await txn.insert('dictionary', {'palavra_chave': palavraDic, 'categoria': categoriaDic});
                    break;
                }
                continue;
              }

              final dataStr = colunas[0];
              final tipo = colunas[1];
              final categoria = colunas[2];
              final descricao = colunas[3];
              final valorStr = colunas[4].replaceAll(',', '.');
              final valor = double.tryParse(valorStr) ?? 0.0;

              String dataEfetiva = dataStr;
              if (!dataEfetiva.contains('T')) {
                dataEfetiva = '${dataEfetiva}T12:00:00.000';
              }

              await txn.insert('transactions', {
                'valor': valor, 'tipo': tipo, 'categoria': categoria,
                'descricao': descricao, 'data_efetiva': dataEfetiva,
              });

              await txn.insert('categorias', {'nome': categoria},
                  conflictAlgorithm: ConflictAlgorithm.ignore);
              contador++;
            }
          }
        });

        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$contador ${l10n.restauradosSucesso}')));
        await DatabaseHelper.instance.processarSaldosAnteriores(diaCorteNotifier.value);
        _carregarDados();
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.erroImportar)));
    }
  }

  Future<void> _exportarParaCSV(BuildContext context) async {
    final l10n = L10n.of(context);
    try {
      final todosMovimentos = await DatabaseHelper.instance.readAllTransactions('', '');
      final prefs = await SharedPreferences.getInstance();
      // MULTI-PERFIL: exportação reflete apenas o perfil ativo (tema/cor continuam globais).
      final poupancaInicial = await SettingsService.getPoupancaInicial();
      final isDark = prefs.getBool('isDarkMode') ?? false;
      final appColor = prefs.getInt('appColor') ?? Colors.teal.toARGB32();
      final diaCorte = diaCorteNotifier.value;

      List<List<dynamic>> linhas = [];
      linhas.add(["Data", "Tipo", "Categoria", "Descrição", "Valor"]);
      linhas.add(["META", "PoupancaInicial", "", "", poupancaInicial.toString().replaceAll('.', ',')]);
      linhas.add(["META", "IsDarkMode", "", "", isDark.toString()]);
      linhas.add(["META", "AppColor", "", "", appColor.toString()]);
      linhas.add(["META", "DiaCorte", "", "", diaCorte.toString()]);

      final categorias = await DatabaseHelper.instance.getCategorias();
      for (var cat in categorias) {
        final limite = (cat['limite'] ?? 0.0) as double;
        if (limite > 0) {
          linhas.add(["META", "CategoriaLimite", cat['nome'], "", limite.toString().replaceAll('.', ',')]);
        }
      }

      final recorrentes = await DatabaseHelper.instance.getRecurringTasks();
      for (var t in recorrentes) {
        linhas.add(["META", "Recorrente", t['categoria'], t['descricao'], "${t['valor']}|${t['tipo']}|${t['dia_do_mes']}|${t['data_especifica'] ?? ''}"]);
      }

      final db = await DatabaseHelper.instance.database;
      final dicionario = await db.query('dictionary');
      for (var d in dicionario) {
        linhas.add(["META", "Dicionario", d['categoria'], "", d['palavra_chave']]);
      }

      for (var mov in todosMovimentos) {
        linhas.add([
          mov['data_efetiva'].toString().split('T')[0], mov['tipo'], mov['categoria'],
          mov['descricao'], mov['valor'].toString().replaceAll('.', ','),
        ]);
      }

      String csv = linhas.map((linha) => linha.join(';')).join('\n');
      final dir = await getTemporaryDirectory();
      // MULTI-PERFIL: nome do ficheiro inclui o perfil ativo.
      final perfil = perfilAtivoNotifier.value;
      final nomePerfil = (perfil?.nome ?? 'Principal')
          .trim()
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
          .replaceAll(RegExp(r'\s+'), '_');
      final path = '${dir.path}/backup_financas_$nomePerfil.csv';
      final file = File(path);
      await file.writeAsString(csv);

      if (!context.mounted) return;
      await SharePlus.instance.share(ShareParams(files: [XFile(path)], text: l10n.backupFinancas));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.erroExportar)));
    }
  }

  void _mostrarSeletorDeCores(BuildContext context) {
    final l10n = L10n.of(context);
    showDialog(
      context: context,
      builder: (BuildContext context) {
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
                  if (!context.mounted) return;
                  Navigator.pop(context);
                },
                child: CircleAvatar(backgroundColor: cor, radius: 25, child: corNotifier.value == cor ? const Icon(Icons.check, color: Colors.white) : null),
              );
            }).toList(),
          ),
        );
      },
    );
  }

  void _mostrarSeletorDiaCorte(BuildContext context) {
    final l10n = L10n.of(context);
    final TextEditingController diaController = TextEditingController(text: diaCorteNotifier.value.toString());

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(l10n.diaInicioMes),
          content: TextField(
            controller: diaController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: l10n.diaPagamento, border: const OutlineInputBorder()),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancelar)),
            ElevatedButton(
              onPressed: () async {
                int novoDia = int.tryParse(diaController.text) ?? 1;
                if (novoDia < 1) novoDia = 1;
                if (novoDia > 31) novoDia = 31;
                diaCorteNotifier.value = novoDia;
                // MULTI-PERFIL: grava no prefixo do perfil ativo.
                await SettingsService.setDiaCorte(novoDia);
                await DatabaseHelper.instance.processarSaldosAnteriores(novoDia);
                if (!context.mounted) return;
                Navigator.pop(context);
                _ajustarMesAtualParaCiclo();
                _carregarDados();
              },
              child: Text(l10n.gravar),
            ),
          ],
        );
      },
    );
  }

  void _mostrarAjusteMealheiroInicial(BuildContext context) async {
    final l10n = L10n.of(context);
    // MULTI-PERFIL: mealheiro inicial é uma definição por perfil.
    final valorAtual = await SettingsService.getPoupancaInicial();
    final TextEditingController valorController = TextEditingController(text: valorAtual.toString());

    if (!context.mounted) return;

    showDialog(
      context: context,
      builder: (context) {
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
                decoration: InputDecoration(labelText: l10n.valorGuardado, border: const OutlineInputBorder()),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancelar)),
            ElevatedButton(
              onPressed: () async {
                double novoValor = double.tryParse(valorController.text.replaceAll(',', '.')) ?? 0.0;
                await SettingsService.setPoupancaInicial(novoValor);
                if (!context.mounted) return;
                Navigator.pop(context);
                _carregarDados();
              },
              child: Text(l10n.gravar),
            ),
          ],
        );
      },
    );
  }

  void _mostrarFormularioEditar(BuildContext context, Map<String, dynamic> mov) {
    final l10n = L10n.of(context);
    final TextEditingController descEditarController = TextEditingController(text: mov['descricao']);
    final TextEditingController valorEditarController = TextEditingController(text: mov['valor'].toString());
    String tipoEditar = mov['tipo'];
    String categoriaEditar = mov['categoria'];
    if (!_categorias.contains(categoriaEditar)) categoriaEditar = _categorias.first;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setModalState) {
            final l10nModal = L10n.of(context);
            return Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom, left: 20, right: 20, top: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(l10nModal.editarMovimento, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                      IconButton(
                        icon: const Icon(Icons.delete, color: Colors.red),
                        onPressed: () async {
                          await _apagarMovimento(mov['id']);
                          if (!context.mounted) return;
                          Navigator.pop(context);
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.movimentoApagado)));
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
                              items: l10nModal.tiposTraduzidos.asMap().entries.map((e) => DropdownMenuItem<String>(value: l10nModal.tiposTransacao[e.key], child: Text(e.value))).toList(),
                              onChanged: (novoValor) { setModalState(() { tipoEditar = novoValor!; }); },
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
                                items: _categorias.map((String v) => DropdownMenuItem<String>(value: v, child: Text(l10nModal.traduzirCategoria(v)))).toList(),
                                onChanged: (novoValor) { setModalState(() { categoriaEditar = novoValor!; }); },
                              ),
                            ),
                          ),
                        ),
                      ]
                    ],
                  ),
                  const SizedBox(height: 15),
                  TextField(controller: descEditarController, decoration: InputDecoration(labelText: l10nModal.descricaoLabel, border: const OutlineInputBorder(), prefixIcon: const Icon(Icons.edit))),
                  const SizedBox(height: 15),
                  TextField(controller: valorEditarController, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: l10nModal.valorLabel, border: const OutlineInputBorder(), prefixIcon: const Icon(Icons.euro))),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity, height: 50,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.primary, foregroundColor: Colors.white),
                      onPressed: () async {
                        if (descEditarController.text.isEmpty || valorEditarController.text.isEmpty) return;
                        await DatabaseHelper.instance.updateTransaction({
                          'id': mov['id'],
                          'valor': double.tryParse(valorEditarController.text.replaceAll(',', '.')) ?? 0.0,
                          'tipo': tipoEditar,
                          'categoria': (tipoEditar == 'Poupança' || tipoEditar == 'Retirar Poupança') ? 'Mealheiro' : categoriaEditar,
                          'descricao': descEditarController.text,
                          'data_efetiva': mov['data_efetiva'],
                        });
                        if (tipoEditar != 'Poupança' && tipoEditar != 'Retirar Poupança') {
                          await DatabaseHelper.instance.aprenderPalavra(descEditarController.text, categoriaEditar);
                        }
                        if (!context.mounted) return;
                        Navigator.pop(context);
                        _carregarDados();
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
  }

  void _mostrarFormularioAdicionar(BuildContext context) {
    bool isFixa = false;
    final TextEditingController diaController = TextEditingController(text: DateTime.now().day.toString());

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setModalState) {
            final l10n = L10n.of(context);
            return Padding(
              padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom, left: 20, right: 20, top: 20),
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
                              items: l10n.tiposTraduzidos.asMap().entries.map((e) => DropdownMenuItem<String>(value: l10n.tiposTransacao[e.key], child: Text(e.value))).toList(),
                              onChanged: (novoValor) { setModalState(() { _tipoSelecionado = novoValor!; }); },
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
                                value: _categoriaSelecionada, isExpanded: true,
                                items: _categorias.map((String v) => DropdownMenuItem<String>(value: v, child: Text(l10n.traduzirCategoria(v)))).toList(),
                                onChanged: (novoValor) { setModalState(() { _categoriaSelecionada = novoValor!; }); },
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.add_circle, size: 30),
                          color: Theme.of(context).colorScheme.primary,
                          onPressed: () async {
                            final atualizou = await Navigator.push(context, MaterialPageRoute(builder: (context) => const NovaCategoriaPage()));
                            if (atualizou == true) { await _carregarDados(); setModalState(() {}); }
                          },
                        ),
                      ]
                    ],
                  ),
                  const SizedBox(height: 15),
                  TextField(
                    controller: _descController,
                    decoration: InputDecoration(labelText: l10n.descricaoLabel, border: const OutlineInputBorder(), prefixIcon: const Icon(Icons.edit)),
                    onChanged: (texto) async {
                      if (_tipoSelecionado != 'Poupança' && _tipoSelecionado != 'Retirar Poupança' && texto.trim().length > 2) {
                        final catGuardada = await DatabaseHelper.instance.getCategoriaDaPalavra(texto);
                        if (catGuardada != null && catGuardada != _categoriaSelecionada && _categorias.contains(catGuardada)) {
                          setModalState(() { _categoriaSelecionada = catGuardada; });
                        }
                      }
                    },
                  ),
                  const SizedBox(height: 15),
                  TextField(
                    controller: _valorController,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: l10n.valorLabel, border: const OutlineInputBorder(), prefixIcon: const Icon(Icons.euro)),
                  ),
                  CheckboxListTile(
                    title: Text(l10n.repetirTodosMeses, style: const TextStyle(fontWeight: FontWeight.w500)),
                    contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, activeColor: Theme.of(context).colorScheme.primary,
                    value: isFixa, onChanged: (bool? value) { setModalState(() { isFixa = value ?? false; }); },
                  ),
                  if (isFixa) ...[
                    TextField(controller: diaController, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: l10n.diaPagamentoLabel, border: const OutlineInputBorder(), prefixIcon: const Icon(Icons.calendar_today))),
                  ],
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity, height: 50,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.primary, foregroundColor: Colors.white),
                      onPressed: () async {
                        if (_descController.text.isEmpty || _valorController.text.isEmpty) return;
                        final descricao = _descController.text;
                        final valor = double.tryParse(_valorController.text.replaceAll(',', '.')) ?? 0.0;
                        final dataHoje = DateTime.now();

                        await DatabaseHelper.instance.insertTransaction({
                          'valor': valor, 'tipo': _tipoSelecionado,
                          'categoria': (_tipoSelecionado == 'Poupança' || _tipoSelecionado == 'Retirar Poupança') ? 'Mealheiro' : _categoriaSelecionada,
                          'descricao': descricao, 'data_efetiva': dataHoje.toIso8601String()
                        });

                        if (isFixa) {
                          final mesAnoAtual = '${dataHoje.year}-${dataHoje.month.toString().padLeft(2, '0')}';
                          await DatabaseHelper.instance.insertRecurringTask({
                            'valor': valor, 'tipo': _tipoSelecionado,
                            'categoria': (_tipoSelecionado == 'Poupança' || _tipoSelecionado == 'Retirar Poupança') ? 'Mealheiro' : _categoriaSelecionada,
                            'descricao': descricao, 'dia_do_mes': int.tryParse(diaController.text) ?? dataHoje.day,
                            'data_especifica': null,
                            'ultimo_mes_processado': mesAnoAtual
                          });
                        }

                        if (_tipoSelecionado != 'Poupança' && _tipoSelecionado != 'Retirar Poupança') {
                          await DatabaseHelper.instance.aprenderPalavra(descricao, _categoriaSelecionada);
                        }

                        _descController.clear(); _valorController.clear(); _tipoSelecionado = 'Despesa'; _categoriaSelecionada = _categorias.first;
                        if (!context.mounted) return;
                        _ajustarMesAtualParaCiclo();
                        Navigator.pop(context);
                        _carregarDados();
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
  }

  void _mostrarGastosCategoria(BuildContext context, String categoria) {
    final l10n = L10n.of(context);
    final corPrimaria = Theme.of(context).colorScheme.primary;
    final gastosCategoria = _movimentos.where((m) => m['tipo'] == 'Despesa' && m['categoria'] == categoria).toList();
    final totalGasto = gastosCategoria.fold<double>(0.0, (soma, m) => soma + (m['valor'] as num).toDouble());
    final isPrivacidade = privacidadeNotifier.value;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) {
        return DraggableScrollableSheet(
          initialChildSize: 0.6,
          minChildSize: 0.3,
          maxChildSize: 0.9,
          expand: false,
          builder: (context, scrollController) {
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
                        isPrivacidade ? '${l10n.totalGasto}: ••••••' : '${l10n.totalGasto}: −${totalGasto.toStringAsFixed(2)} €',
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
                        itemBuilder: (context, index) {
                          final mov = gastosCategoria[index];
                          return ListTile(
                            onTap: () {
                              Navigator.pop(context);
                              _mostrarFormularioEditar(context, mov);
                            },
                            leading: CircleAvatar(
                              backgroundColor: Colors.red.withValues(alpha: 0.2),
                              child: const Icon(Icons.arrow_downward, color: Colors.red),
                            ),
                            title: Text(mov['descricao'], style: const TextStyle(fontWeight: FontWeight.bold)),
                            subtitle: Text(_formatarDataHora(mov['data_efetiva']), style: const TextStyle(fontSize: 11, color: Colors.grey)),
                            trailing: Text(
                              isPrivacidade ? '••••••' : '−${(mov['valor'] as num).toStringAsFixed(2)} €',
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

    Set<String> categoriasComDados = {..._dadosGrafico.keys, ..._limitesCategorias.keys.where((k) => _limitesCategorias[k]! > 0)};
    List<String> listaOrcamentos = categoriasComDados.toList()..sort();

    double despesasPrevistas = 0.0;
    for (String cat in categoriasComDados) {
      double gastoReal = _dadosGrafico[cat] ?? 0.0;
      double limiteDefinido = _limitesCategorias[cat] ?? 0.0;
      despesasPrevistas += (limiteDefinido > gastoReal) ? limiteDefinido : gastoReal;
    }

    double receitas = _resumo['receitas'] ?? 0.0;
    double poupancaMes = _resumo['poupanca_mes'] ?? 0.0;
    double saldoPrevisto = receitas - despesasPrevistas - poupancaMes + _impactoFixasPendentes;

    return ValueListenableBuilder<bool>(
      valueListenable: privacidadeNotifier,
      builder: (context, isPrivacidade, _) {
        String valorOcultavel(double? v) => isPrivacidade ? '••••••' : '${v?.toStringAsFixed(2)} €';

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
                        Text(valorOcultavel(_resumo['saldo']), style: const TextStyle(color: Colors.white, fontSize: 36, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(20)),
                          child: Text(isPrivacidade ? '${l10n.previstoFinal}: ••••••' : '${l10n.previstoFinal}: ${saldoPrevisto.toStringAsFixed(2)} €', style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                        ),
                        if (_impactoFixasPendentes != 0 && !isPrivacidade)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              _impactoFixasPendentes > 0
                                  ? '+${_impactoFixasPendentes.toStringAsFixed(2)} € ${l10n.contasFixasPendentes}'
                                  : '${_impactoFixasPendentes.toStringAsFixed(2)} € ${l10n.contasFixasPendentes}',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 11, fontStyle: FontStyle.italic),
                            ),
                          ),
                        const Divider(color: Colors.white54, height: 30),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(children: [Text(l10n.receitasLabel, style: const TextStyle(color: Colors.white70)), Text(isPrivacidade ? '+ ••••••' : '+ ${_resumo['receitas']?.toStringAsFixed(2)} €', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))]),
                            Column(children: [Text(l10n.despesasLabel, style: const TextStyle(color: Colors.white70)), Text(isPrivacidade ? '- ••••••' : '- ${_resumo['despesas']?.toStringAsFixed(2)} €', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))]),
                            Column(children: [Text(l10n.poupado, style: const TextStyle(color: Colors.white70)), Text(isPrivacidade ? '- ••••••' : '- ${_resumo['poupanca_mes']?.toStringAsFixed(2)} €', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))]),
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
                    trailing: Text(valorOcultavel(_resumo['poupanca_total']), style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20, color: corPrimaria)),
                  ),
                ),
                const SizedBox(height: 30),
                Text(l10n.despesasPorCategoria, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
                const SizedBox(height: 20),
                if (_dadosGrafico.isNotEmpty)
                  PieChart(
                    dataMap: _dadosGrafico, animationDuration: const Duration(milliseconds: 800), chartLegendSpacing: 32,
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
                        double gasto = _dadosGrafico[cat] ?? 0.0;
                        double limite = _limitesCategorias[cat] ?? 0.0;
                        double percentagem = 0.0;
                        if (limite > 0) percentagem = gasto / limite;
                        Color corBarra = Colors.green;
                        if (percentagem >= 1.0) { corBarra = Colors.red; } else if (percentagem >= 0.8) { corBarra = Colors.orange; }
                        String? disponibilidadeTexto;
                        Color? disponibilidadeCor;
                        if (limite > 0) {
                          double diferenca = limite - gasto;
                          if (diferenca > 0) {
                            disponibilidadeTexto = '(${diferenca.toStringAsFixed(2)}€ ${l10n.disponivel})';
                            disponibilidadeCor = Colors.green;
                          } else if (diferenca < 0) {
                            disponibilidadeTexto = '(${(-diferenca).toStringAsFixed(2)}€ ${l10n.excedido})';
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
                                      limite > 0 ? (isPrivacidade ? '•••••• / ••••••' : '${gasto.toStringAsFixed(2)}€ / ${limite.toStringAsFixed(2)}€') : (isPrivacidade ? '••••••' : '${gasto.toStringAsFixed(2)}€'),
                                      style: TextStyle(color: limite > 0 && percentagem >= 1.0 ? Colors.red : null, fontWeight: FontWeight.bold),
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

  String _formatarDataHora(String isoDate) {
    try {
      final dt = DateTime.parse(isoDate);
      return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return isoDate;
    }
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
                          onTap: () => _mostrarFormularioEditar(context, mov),
                          leading: CircleAvatar(backgroundColor: iconeCor.withValues(alpha: 0.2), child: Icon(iconeFundo, color: iconeCor)),
                          title: Text(mov['descricao'], style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text((isPoupancaDepositada || isPoupancaRetirada) ? l10n.transferencia : l10n.traduzirCategoria(mov['categoria'])),
                              Text(_formatarDataHora(mov['data_efetiva']), style: TextStyle(fontSize: 11, color: Colors.grey)),
                            ],
                          ),
                          trailing: Text('$sinal${mov['valor'].toStringAsFixed(2)} €', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: iconeCor)),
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
                _iniciarApp();
              },
            ),
            ListTile(
              leading: const Icon(Icons.category),
              title: Text(l10n.gerirCategorias),
              onTap: () async {
                Navigator.pop(context);
                final atualizou = await Navigator.push(context, MaterialPageRoute(builder: (context) => const NovaCategoriaPage()));
                if (atualizou == true) { _carregarDados(); }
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
      body: PageView(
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
      floatingActionButton: FloatingActionButton(
        onPressed: () => _mostrarFormularioAdicionar(context),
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