import 'package:flutter/material.dart';
import 'database_helper.dart';
import 'localizations.dart';
import 'services/app_state.dart';
import 'services/settings_service.dart';
import 'utils/cycle_math.dart' as cycle;
import 'utils/money.dart';

class DespesasFixasPage extends StatefulWidget {
  final List<String> categorias;
  const DespesasFixasPage({super.key, required this.categorias});

  @override
  State<DespesasFixasPage> createState() => _DespesasFixasPageState();
}

class _DespesasFixasPageState extends State<DespesasFixasPage> {
  List<Map<String, dynamic>> _tarefas = [];
  bool _formularioAberto = false;

  @override
  void initState() {
    super.initState();
    _carregarTarefas();
  }

  String _str(dynamic value) => value == null ? '' : value.toString();

  int? _parseIntOrNull(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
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

  Future<void> _carregarTarefas() async {
    final helper = DatabaseHelper.instance;
    try {
      final dados = await helper.getRecurringTasks();
      if (!mounted) return;
      setState(() => _tarefas = dados);
    } catch (e, st) {
      debugPrint('Erro ao carregar contas fixas: $e\n$st');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(L10n.of(context).erroCarregarDados)),
        );
      }
    }
  }

  Future<int> _diaCorteAtivo() async {
    try {
      return await SettingsService.getDiaCorte();
    } catch (_) {
      return diaCorteNotifier.value;
    }
  }

  void _mostrarMensagem(String texto) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto)));
  }

  // --- AUXILIAR: Cores e ícones por tipo ---
  Color _corPorTipo(String tipo) {
    switch (tipo) {
      case 'Despesa':
        return Colors.red;
      case 'Receita':
        return Colors.green;
      case 'Poupança':
        return Colors.blue;
      case 'Retirar Poupança':
        return Colors.orange;
      default:
        return Colors.teal;
    }
  }

  IconData _iconePorTipo(String tipo) {
    switch (tipo) {
      case 'Despesa':
        return Icons.arrow_downward;
      case 'Receita':
        return Icons.arrow_upward;
      case 'Poupança':
        return Icons.savings;
      case 'Retirar Poupança':
        return Icons.money_off;
      default:
        return Icons.autorenew;
    }
  }

  /// Linha de ajuda contextual mostrada sob o seletor de tipo quando a conta
  /// fixa é uma transferência de/para o Mealheiro.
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

  String _formatarDataEspecifica(String dataIso) {
    final parsed = cycle.tryParseDbDate(dataIso);
    if (parsed == null) return dataIso;
    return '${parsed.day.toString().padLeft(2, '0')}/${parsed.month.toString().padLeft(2, '0')}/${parsed.year}';
  }

  String _subtituloPorTipo(Map<String, dynamic> t, L10n l10n) {
    final tipo = _str(t['tipo']);
    final dia = _str(t['dia_do_mes']);
    final dataEspecifica = _str(t['data_especifica']).trim();
    final categoria = _str(t['categoria']);

    // Se tem data específica, mostra a data formatada
    if (dataEspecifica.isNotEmpty) {
      final dataFormatada = _formatarDataEspecifica(dataEspecifica);
      if (tipo == 'Poupança' || tipo == 'Retirar Poupança') {
        return '${l10n.poupancaAutomatica} $dataFormatada';
      }
      return '${l10n.traduzirCategoria(categoria)} - $dataFormatada';
    }

    if (tipo == 'Poupança' || tipo == 'Retirar Poupança') {
      return '${l10n.poupancaAutomatica} $dia';
    }
    return '${l10n.traduzirCategoria(categoria)} - ${l10n.deCadaMes} $dia';
  }

  // --- FORMULÁRIO UNIFICADO: Adicionar (tarefa == null) ou Editar ---
  Future<void> _mostrarFormulario(
    BuildContext context, {
    Map<String, dynamic>? tarefa,
  }) async {
    if (_formularioAberto) return;
    _formularioAberto = true;
    final bool isEdicao = tarefa != null;
    final helper = DatabaseHelper.instance;

    final descController = TextEditingController(
      text: isEdicao ? _str(tarefa['descricao']) : '',
    );
    final valorController = TextEditingController(
      text: isEdicao
          ? _valorInputFromCents(centsFromDb(tarefa['valor']))
          : '',
    );
    final diaAtual = isEdicao ? _parseIntOrNull(tarefa['dia_do_mes']) : null;
    final diaController = TextEditingController(
      text: diaAtual != null ? diaAtual.toString() : '',
    );

    String tipoSelecionado =
        isEdicao && _str(tarefa['tipo']).isNotEmpty
            ? _str(tarefa['tipo'])
            : 'Despesa';
    if (!const {'Despesa', 'Receita', 'Poupança', 'Retirar Poupança'}
        .contains(tipoSelecionado)) {
      tipoSelecionado = 'Despesa';
    }

    // Categorias disponíveis (perfil/BD) + categoria atual órfã quando em
    // edição. Nunca substituir silenciosamente por "primeira".
    final categoriasDisponiveis = List<String>.from(widget.categorias);
    String categoriaSelecionada;
    if (isEdicao) {
      categoriaSelecionada = _str(tarefa['categoria']);
      if (categoriaSelecionada.trim().isNotEmpty &&
          !categoriasDisponiveis.contains(categoriaSelecionada)) {
        categoriasDisponiveis.add(categoriaSelecionada);
      }
    } else {
      categoriaSelecionada = categoriasDisponiveis.contains('Geral')
          ? 'Geral'
          : (categoriasDisponiveis.isNotEmpty
              ? categoriasDisponiveis.first
              : 'Geral');
    }
    if (categoriasDisponiveis.isEmpty) categoriasDisponiveis.add('Geral');
    if (!categoriasDisponiveis.contains(categoriaSelecionada)) {
      categoriaSelecionada = categoriasDisponiveis.contains('Geral')
          ? 'Geral'
          : categoriasDisponiveis.first;
    }

    // Determina se está em modo data específica ou recorrente mensal
    final dataEspRaw = isEdicao ? _str(tarefa['data_especifica']).trim() : '';
    bool isDataEspecifica = isEdicao && dataEspRaw.isNotEmpty;
    DateTime? dataEspecificaSelecionada;
    if (isDataEspecifica) {
      final parsed = cycle.tryParseDbDate(dataEspRaw);
      if (parsed != null) {
        dataEspecificaSelecionada = cycle.dateOnly(parsed);
      } else {
        isDataEspecifica = false;
      }
    }

    String? erroDescricao;
    String? erroValor;
    String? erroDia;
    String? erroFormulario;
    bool guardando = false;
    bool apagando = false;

    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (sheetContext) {
          return StatefulBuilder(
            builder: (sheetContext, setModalState) {
              final ocupado = guardando || apagando;
              final l10n = L10n.of(sheetContext);

              return Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
                  left: 20,
                  right: 20,
                  top: 20,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            isEdicao ? l10n.editarContaFixa : l10n.novaRegra,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (isEdicao)
                            IconButton(
                              icon: const Icon(Icons.delete, color: Colors.red),
                              onPressed: ocupado
                                  ? null
                                  : () async {
                                      if (ocupado) return;
                                      final confirmar = await showDialog<bool>(
                                        context: sheetContext,
                                        builder: (dialogContext) => AlertDialog(
                                          title: Text(l10n.apagar),
                                          content: Text(l10n.confirmarApagarContaFixa),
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
                                      if (confirmar != true) return;
                                      if (!sheetContext.mounted) return;
                                      setModalState(() => apagando = true);
                                      try {
                                        final id = tarefa['id'];
                                        if (id is! num) {
                                          throw StateError('Tarefa sem id.');
                                        }
                                        await helper.deleteRecurringTask(id.toInt());
                                        if (!sheetContext.mounted) return;
                                        Navigator.pop(sheetContext);
                                        if (mounted) {
                                          await _carregarTarefas();
                                          _mostrarMensagem(l10n.contaFixaApagada);
                                        }
                                      } catch (e, st) {
                                        debugPrint('Erro ao apagar conta fixa: $e\n$st');
                                        if (sheetContext.mounted) {
                                          setModalState(() {
                                            erroFormulario = l10n.erroGuardar;
                                            apagando = false;
                                          });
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
                            child: DropdownButtonFormField<String>(
                              initialValue: tipoSelecionado,
                              decoration: InputDecoration(
                                border: const OutlineInputBorder(),
                                labelText: l10n.tipoLabel,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                              ),
                              items: l10n.tiposTransacao.asMap().entries.map(
                                    (e) => DropdownMenuItem(
                                      value: e.value,
                                      child: Text(l10n.tipoDisplayLabel(e.value)),
                                    ),
                                  ).toList(),
                              onChanged: ocupado
                                  ? null
                                  : (novoValor) {
                                      setModalState(() {
                                        tipoSelecionado = novoValor!;
                                      });
                                    },
                            ),
                          ),
                          if (tipoSelecionado != 'Poupança' &&
                              tipoSelecionado != 'Retirar Poupança') ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: categoriaSelecionada,
                                decoration: InputDecoration(
                                  border: const OutlineInputBorder(),
                                  labelText: l10n.categoriaLabel,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                ),
                                items: categoriasDisponiveis
                                    .map((String v) => DropdownMenuItem(
                                          value: v,
                                          child: Text(l10n.traduzirCategoria(v)),
                                        ))
                                    .toList(),
                                onChanged: ocupado
                                    ? null
                                    : (novoValor) {
                                        setModalState(() {
                                          categoriaSelecionada = novoValor!;
                                        });
                                      },
                              ),
                            ),
                          ]
                        ],
                      ),
                      if (l10n.ajudaParaTipo(tipoSelecionado) != null) ...[
                        const SizedBox(height: 8),
                        _construirAjudaTipo(sheetContext, l10n.ajudaParaTipo(tipoSelecionado)!),
                      ],
                      const SizedBox(height: 15),
                      TextField(
                        controller: descController,
                        enabled: !ocupado,
                        decoration: InputDecoration(
                          labelText: l10n.descricaoExemplo,
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.edit),
                          errorText: erroDescricao,
                        ),
                      ),
                      const SizedBox(height: 15),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: valorController,
                              enabled: !ocupado,
                              keyboardType: const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: InputDecoration(
                                labelText: l10n.valorLabel,
                                border: const OutlineInputBorder(),
                                prefixIcon: const Icon(Icons.euro),
                                errorText: erroValor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: diaController,
                              enabled: !ocupado && !isDataEspecifica,
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: l10n.diaDoMes,
                                border: const OutlineInputBorder(),
                                prefixIcon: const Icon(Icons.calendar_today),
                                errorText: erroDia,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 15),
                      // Toggle entre Recorrente Mensal e Data Específica
                      SegmentedButton<bool>(
                        segments: [
                          ButtonSegment<bool>(
                            value: false,
                            label: Text(l10n.recorrenteMensal),
                            icon: const Icon(Icons.repeat),
                          ),
                          ButtonSegment<bool>(
                            value: true,
                            label: Text(l10n.dataEspecifica),
                            icon: const Icon(Icons.event),
                          ),
                        ],
                        selected: {isDataEspecifica},
                        onSelectionChanged: ocupado
                            ? null
                            : (newSelection) {
                                setModalState(() {
                                  isDataEspecifica = newSelection.first;
                                });
                              },
                      ),
                      const SizedBox(height: 15),
                      // Campo de data específica (só visível se selecionado)
                      if (isDataEspecifica)
                        InkWell(
                          onTap: ocupado
                              ? null
                              : () async {
                                  final dataEscolhida = await showDatePicker(
                                    context: sheetContext,
                                    initialDate:
                                        dataEspecificaSelecionada ?? DateTime.now(),
                                    firstDate: DateTime(2000),
                                    lastDate: DateTime(2100),
                                  );
                                  if (dataEscolhida != null && sheetContext.mounted) {
                                    setModalState(() {
                                      dataEspecificaSelecionada = dataEscolhida;
                                    });
                                  }
                                },
                          child: InputDecorator(
                            decoration: InputDecoration(
                              labelText: l10n.selecionarData,
                              border: const OutlineInputBorder(),
                              prefixIcon: const Icon(Icons.calendar_today),
                            ),
                            child: Text(
                              dataEspecificaSelecionada != null
                                  ? _formatarDataEspecifica(
                                      cycle.dateKey(dataEspecificaSelecionada!),
                                    )
                                  : l10n.nenhumaDataSelecionada,
                              style: TextStyle(
                                color: dataEspecificaSelecionada != null
                                    ? Theme.of(sheetContext).textTheme.bodyLarge?.color
                                    : Colors.grey,
                              ),
                            ),
                          ),
                        ),
                      if (erroFormulario != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            erroFormulario!,
                            style: const TextStyle(color: Colors.red, fontSize: 12),
                          ),
                        ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Theme.of(sheetContext).colorScheme.primary,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: ocupado
                              ? null
                              : () async {
                                  if (ocupado) return;
                                  final descricao = descController.text.trim();
                                  if (descricao.isEmpty) {
                                    setModalState(
                                      () => erroDescricao = l10n.descricaoObrigatoria,
                                    );
                                    return;
                                  }
                                  final int valorCents;
                                  try {
                                    valorCents = parseMoneyToCents(valorController.text);
                                  } on MoneyFormatException catch (e) {
                                    setModalState(
                                      () => erroValor = e.message.toString(),
                                    );
                                    return;
                                  }

                                  if (isDataEspecifica && dataEspecificaSelecionada == null) {
                                    setModalState(
                                      () => erroFormulario = l10n.selecionarData,
                                    );
                                    return;
                                  }

                                  int diaDoMes;
                                  if (isDataEspecifica) {
                                    diaDoMes = dataEspecificaSelecionada!.day;
                                  } else {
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
                                    erroFormulario = null;
                                    guardando = true;
                                  });

                                  try {
                                    final cutoff = await _diaCorteAtivo();
                                    final isPoupanca = tipoSelecionado == 'Poupança' ||
                                        tipoSelecionado == 'Retirar Poupança';
                                    final categoriaFinal =
                                        isPoupanca ? 'Mealheiro' : categoriaSelecionada;
                                    final dataEspecificaStr = isDataEspecifica &&
                                            dataEspecificaSelecionada != null
                                        ? cycle.dateKey(dataEspecificaSelecionada!)
                                        : null;

                                    final dados = <String, dynamic>{
                                      'valor': dbValueFromCents(valorCents),
                                      'tipo': tipoSelecionado,
                                      'categoria': categoriaFinal,
                                      'descricao': descricao,
                                      'dia_do_mes': diaDoMes,
                                      'data_especifica': dataEspecificaStr,
                                      'ultimo_mes_processado': isEdicao
                                          ? _str(tarefa['ultimo_mes_processado'])
                                          : '',
                                    };

                                    if (isEdicao) {
                                      dados['id'] = tarefa['id'];
                                      await helper.updateRecurringTask(dados);
                                      await helper.processarDespesasFixas(cutoff);
                                    } else if (isDataEspecifica) {
                                      await helper.insertRecurringTask(dados);
                                      await helper.processarDespesasFixas(cutoff);
                                    } else {
                                      final ocorrenciaKey = DatabaseHelper.ocorrenciaAtualDaTarefa(
                                        dataEspecifica: null,
                                        diaDoMes: diaDoMes,
                                        diaCorte: cutoff,
                                      );
                                      if (ocorrenciaKey == null) {
                                        // Sem ocorrência neste ciclo (dia limitado
                                        // cai na fronteira do ciclo seguinte):
                                        // criar tarefa sem marcar ocorrência.
                                        await helper.insertRecurringTask(dados);
                                        await helper.processarDespesasFixas(cutoff);
                                      } else {
                                        final occurrenceDate = cycle.tryParseDateKey(ocorrenciaKey);
                                        final hoje = cycle.dateOnly(DateTime.now());
                                        final noFuturoOuHoje = occurrenceDate != null &&
                                            !occurrenceDate.isBefore(hoje);

                                        bool incluirNesteCiclo = false;
                                        if (noFuturoOuHoje) {
                                          if (!sheetContext.mounted) return;
                                          final resultado = await showDialog<bool>(
                                            context: sheetContext,
                                            barrierDismissible: false,
                                            builder: (ctx) => AlertDialog(
                                              title: Text(l10n.novaRegra),
                                              content: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(l10n.contaFixaNoCiclo(diaDoMes)),
                                                  const SizedBox(height: 8),
                                                  Text(l10n.perguntaCicloAtual),
                                                ],
                                              ),
                                              actions: [
                                                TextButton(
                                                  onPressed: () => Navigator.pop(ctx, false),
                                                  child: Text(l10n.comecarProximoCiclo),
                                                ),
                                                FilledButton(
                                                  onPressed: () => Navigator.pop(ctx, true),
                                                  child: Text(l10n.adicionarNesteCiclo),
                                                ),
                                              ],
                                            ),
                                          );
                                          if (resultado == null) {
                                            // Dismiss = cancelar.
                                            if (sheetContext.mounted) {
                                              setModalState(() => guardando = false);
                                            }
                                            return;
                                          }
                                          incluirNesteCiclo = resultado;
                                        }
                                        // Se o dia já passou neste ciclo, começa no
                                        // próximo (marca a ocorrência atual como saltada).
                                        await helper.criarTarefaRecorrente(
                                          tarefa: dados,
                                          ocorrenciaKey: ocorrenciaKey,
                                          incluirTransacaoNaOcorrencia: incluirNesteCiclo,
                                        );
                                        await helper.processarDespesasFixas(cutoff);
                                      }
                                    }

                                    if (!sheetContext.mounted) return;
                                    Navigator.pop(sheetContext);
                                    if (mounted) await _carregarTarefas();
                                  } catch (e, st) {
                                    debugPrint('Erro ao guardar conta fixa: $e\n$st');
                                    if (sheetContext.mounted) {
                                      setModalState(() {
                                        erroFormulario = l10n.erroGuardar;
                                        guardando = false;
                                      });
                                    }
                                  }
                                },
                          child: Text(
                            isEdicao ? l10n.guardarAlteracoes : l10n.gravarRegra,
                            style: const TextStyle(fontSize: 16),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } finally {
      descController.dispose();
      valorController.dispose();
      diaController.dispose();
      _formularioAberto = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.contasFixasPoupancas)),
      body: _tarefas.isEmpty
          ? Center(child: Text(l10n.semMovimentosFixos))
          : ListView.builder(
              itemCount: _tarefas.length,
              itemBuilder: (context, index) {
                final t = _tarefas[index];
                final tipo = _str(t['tipo']);
                final cor = _corPorTipo(tipo);
                final icone = _iconePorTipo(tipo);
                final valorCents = centsFromDb(t['valor']);

                return Card(
                  margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: ListTile(
                    onTap: () => _mostrarFormulario(context, tarefa: t),
                    leading: CircleAvatar(
                      backgroundColor: cor.withValues(alpha: 0.2),
                      child: Icon(icone, color: cor),
                    ),
                    title: Text(
                      _str(t['descricao']),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(_subtituloPorTipo(t, l10n)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${_fmtCents(valorCents)} €',
                          style: TextStyle(fontWeight: FontWeight.bold, color: cor),
                        ),
                        const SizedBox(width: 8),
                        const Icon(Icons.edit, size: 20, color: Colors.grey),
                      ],
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _mostrarFormulario(context),
        child: const Icon(Icons.add),
      ),
    );
  }
}
