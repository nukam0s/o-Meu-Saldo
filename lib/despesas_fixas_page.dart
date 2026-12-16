import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'database_helper.dart';
import 'localizations.dart';

class DespesasFixasPage extends StatefulWidget {
  final List<String> categorias;
  const DespesasFixasPage({super.key, required this.categorias});

  @override
  State<DespesasFixasPage> createState() => _DespesasFixasPageState();
}

class _DespesasFixasPageState extends State<DespesasFixasPage> {
  List<Map<String, dynamic>> _tarefas = [];

  @override
  void initState() {
    super.initState();
    _carregarTarefas();
  }

  Future<void> _carregarTarefas() async {
    final dados = await DatabaseHelper.instance.getRecurringTasks();
    setState(() => _tarefas = dados);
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

  String _formatarDataEspecifica(String dataIso) {
    try {
      final partes = dataIso.split('-');
      if (partes.length == 3) {
        return '${partes[2]}/${partes[1]}/${partes[0]}';
      }
    } catch (_) {}
    return dataIso;
  }

  String _subtituloPorTipo(Map<String, dynamic> t, L10n l10n) {
    final tipo = t['tipo'] as String;
    final dia = t['dia_do_mes'];
    final String? dataEspecifica = t['data_especifica'] as String?;

    // Se tem data específica, mostra a data formatada
    if (dataEspecifica != null && dataEspecifica.isNotEmpty) {
      final dataFormatada = _formatarDataEspecifica(dataEspecifica);
      if (tipo == 'Poupança' || tipo == 'Retirar Poupança') {
        return '${l10n.poupancaAutomatica} $dataFormatada';
      }
      return '${l10n.traduzirCategoria(t['categoria'] as String)} - $dataFormatada';
    }

    if (tipo == 'Poupança' || tipo == 'Retirar Poupança') {
      return '${l10n.poupancaAutomatica} $dia';
    }
    return '${l10n.traduzirCategoria(t['categoria'] as String)} - ${l10n.deCadaMes} $dia';
  }

  // --- FORMULÁRIO UNIFICADO: Adicionar (tarefa == null) ou Editar ---
  void _mostrarFormulario(BuildContext context, {Map<String, dynamic>? tarefa}) {
    final bool isEdicao = tarefa != null;

    final TextEditingController descController =
        TextEditingController(text: isEdicao ? tarefa['descricao'] as String : '');
    final TextEditingController valorController = TextEditingController(
        text: isEdicao ? (tarefa['valor'] as double).toString() : '');
    final TextEditingController diaController = TextEditingController(
        text: isEdicao ? (tarefa['dia_do_mes'] as int).toString() : '');

    String tipoSelecionado = isEdicao ? tarefa['tipo'] as String : 'Despesa';
    String categoriaSelecionada = isEdicao
        ? (tarefa['categoria'] as String)
        : (widget.categorias.isNotEmpty ? widget.categorias.first : 'Geral');
    if (tipoSelecionado != 'Poupança' &&
        tipoSelecionado != 'Retirar Poupança' &&
        !widget.categorias.contains(categoriaSelecionada)) {
      categoriaSelecionada =
          widget.categorias.isNotEmpty ? widget.categorias.first : 'Geral';
    }

    // Determina se está em modo data específica ou recorrente mensal
    bool isDataEspecifica = isEdicao &&
        (tarefa['data_especifica'] != null &&
            (tarefa['data_especifica'] as String).isNotEmpty);
    DateTime? dataEspecificaSelecionada;
    if (isDataEspecifica && isEdicao) {
      try {
        final partes = (tarefa['data_especifica'] as String).split('-');
        if (partes.length == 3) {
          dataEspecificaSelecionada = DateTime(
            int.parse(partes[0]),
            int.parse(partes[1]),
            int.parse(partes[2]),
          );
        }
      } catch (_) {}
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final l10n = L10n.of(context);
            return Padding(
              padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).viewInsets.bottom,
                  left: 20,
                  right: 20,
                  top: 20),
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
                              fontSize: 20, fontWeight: FontWeight.bold),
                        ),
                        if (isEdicao)
                          IconButton(
                            icon: const Icon(Icons.delete, color: Colors.red),
                            onPressed: () async {
                              await DatabaseHelper.instance
                                  .deleteRecurringTask(tarefa['id'] as int);
                              if (!context.mounted) return;
                              Navigator.pop(context);
                              _carregarTarefas();
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                    content: Text(l10n.contaFixaApagada)),
                              );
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
                                    horizontal: 10, vertical: 5)),
                            items: l10n.tiposTraduzidos.asMap().entries.map((e) =>
                                DropdownMenuItem(value: l10n.tiposTransacao[e.key], child: Text(e.value)))
                                .toList(),
                            onChanged: (novoValor) {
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
                                      horizontal: 10, vertical: 5)),
                              items: widget.categorias
                                  .map((String v) => DropdownMenuItem(
                                      value: v, child: Text(l10n.traduzirCategoria(v))))
                                  .toList(),
                              onChanged: (novoValor) {
                                setModalState(() {
                                  categoriaSelecionada = novoValor!;
                                });
                              },
                            ),
                          ),
                        ]
                      ],
                    ),
                    const SizedBox(height: 15),
                    TextField(
                        controller: descController,
                        decoration: InputDecoration(
                            labelText: l10n.descricaoExemplo,
                            border: const OutlineInputBorder(),
                            prefixIcon: const Icon(Icons.edit))),
                    const SizedBox(height: 15),
                    Row(
                      children: [
                        Expanded(
                            child: TextField(
                                controller: valorController,
                                keyboardType: const TextInputType.numberWithOptions(
                                    decimal: true),
                                decoration: InputDecoration(
                                    labelText: l10n.valorLabel,
                                    border: const OutlineInputBorder(),
                                    prefixIcon: const Icon(Icons.euro)))),
                        const SizedBox(width: 10),
                        Expanded(
                            child: TextField(
                                controller: diaController,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                    labelText: l10n.diaDoMes,
                                    border: const OutlineInputBorder(),
                                    prefixIcon: const Icon(Icons.calendar_today)))),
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
                      onSelectionChanged: (newSelection) {
                        setModalState(() {
                          isDataEspecifica = newSelection.first;
                        });
                      },
                    ),
                    const SizedBox(height: 15),
                    // Campo de data específica (só visível se selecionado)
                    if (isDataEspecifica)
                      InkWell(
                        onTap: () async {
                          final dataEscolhida = await showDatePicker(
                            context: context,
                            initialDate: dataEspecificaSelecionada ?? DateTime.now(),
                            firstDate: DateTime(2000),
                            lastDate: DateTime(2100),
                          );
                          if (dataEscolhida != null) {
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
                                    '${dataEspecificaSelecionada!.year}-${dataEspecificaSelecionada!.month.toString().padLeft(2, '0')}-${dataEspecificaSelecionada!.day.toString().padLeft(2, '0')}')
                                : l10n.nenhumaDataSelecionada,
                            style: TextStyle(
                              color: dataEspecificaSelecionada != null
                                  ? Theme.of(context).textTheme.bodyLarge?.color
                                  : Colors.grey,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                            backgroundColor:
                                Theme.of(context).colorScheme.primary,
                            foregroundColor: Colors.white),
                        onPressed: () async {
                          if (descController.text.isEmpty ||
                              valorController.text.isEmpty) {
                            return;
                          }
                          // Validar: se for data específica, tem de ter data; se for recorrente, tem de ter dia
                          if (isDataEspecifica && dataEspecificaSelecionada == null) {
                            return;
                          }
                          if (!isDataEspecifica && diaController.text.isEmpty) {
                            return;
                          }

                          String? dataEspecificaStr;
                          if (isDataEspecifica && dataEspecificaSelecionada != null) {
                            dataEspecificaStr =
                                '${dataEspecificaSelecionada!.year}-${dataEspecificaSelecionada!.month.toString().padLeft(2, '0')}-${dataEspecificaSelecionada!.day.toString().padLeft(2, '0')}';
                          }

                          int diaDoMes = isDataEspecifica
                              ? dataEspecificaSelecionada!.day
                              : (int.tryParse(diaController.text) ?? 1);

                          String ultimoMesProcessado = isEdicao
                              ? (tarefa['ultimo_mes_processado'] as String? ?? '')
                              : '';

                          // Se é uma tarefa NOVA recorrente mensal, verificar se o dia ainda
                          // está no ciclo atual — perguntar ao utilizador se quer incluir agora
                          if (!isEdicao && !isDataEspecifica) {
                            final prefs = await SharedPreferences.getInstance();
                            final diaCorte = prefs.getInt('diaCorte') ?? 1;
                            final cicloKey = DatabaseHelper.verificarCicloAtual(diaDoMes, diaCorte);
                            if (cicloKey != null && context.mounted) {
                              // O dia é HOJE ou futuro neste ciclo — perguntar
                              final l10n = L10n.of(context);
                              final resultado = await showDialog<bool>(
                                context: context,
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
                              // Se o utilizador escolheu "próximo ciclo", marcar como já processado
                              if (resultado == false) {
                                ultimoMesProcessado = cicloKey;
                              }
                            }
                          }

                          final dados = <String, dynamic>{
                            'valor': double.tryParse(
                                    valorController.text.replaceAll(',', '.')) ??
                                0.0,
                            'tipo': tipoSelecionado,
                            'categoria': (tipoSelecionado == 'Poupança' ||
                                    tipoSelecionado == 'Retirar Poupança')
                                ? 'Mealheiro'
                                : categoriaSelecionada,
                            'descricao': descController.text,
                            'dia_do_mes': diaDoMes,
                            'data_especifica': dataEspecificaStr,
                            'ultimo_mes_processado': ultimoMesProcessado,
                          };
                          if (isEdicao) {
                            dados['id'] = tarefa['id'] as int;
                          }

                          if (isEdicao) {
                            await DatabaseHelper.instance
                                .updateRecurringTask(dados);
                          } else {
                            await DatabaseHelper.instance
                                .insertRecurringTask(dados);
                          }

                          if (!context.mounted) return;
                          Navigator.pop(context);
                          _carregarTarefas();
                        },
                        child: Text(
                            isEdicao ? l10n.guardarAlteracoes : l10n.gravarRegra,
                            style: const TextStyle(fontSize: 16)),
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
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.contasFixasPoupancas)),
      body: _tarefas.isEmpty
          ? Center(
              child: Text(l10n.semMovimentosFixos))
          : ListView.builder(
              itemCount: _tarefas.length,
              itemBuilder: (context, index) {
                final t = _tarefas[index];
                final tipo = t['tipo'] as String;
                final cor = _corPorTipo(tipo);
                final icone = _iconePorTipo(tipo);

                return Card(
                  margin:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  child: ListTile(
                    onTap: () => _mostrarFormulario(context, tarefa: t),
                    leading: CircleAvatar(
                      backgroundColor: cor.withValues(alpha: 0.2),
                      child: Icon(icone, color: cor),
                    ),
                    title: Text(t['descricao'],
                        style:
                            const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(_subtituloPorTipo(t, l10n)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${(t['valor'] as double).toStringAsFixed(2)} €',
                            style: TextStyle(
                                fontWeight: FontWeight.bold, color: cor)),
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