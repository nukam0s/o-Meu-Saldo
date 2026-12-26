import 'package:flutter/material.dart';
import 'database_helper.dart';
import 'localizations.dart';
import 'utils/money.dart';

class NovaCategoriaPage extends StatefulWidget {
  const NovaCategoriaPage({super.key});

  @override
  State<NovaCategoriaPage> createState() => _NovaCategoriaPageState();
}

class _NovaCategoriaPageState extends State<NovaCategoriaPage> {
  final TextEditingController _catController = TextEditingController();
  List<Map<String, dynamic>> _categorias = [];
  String? _erroCategoria;
  bool _aAdicionar = false;
  bool _apagarEmAndamento = false;

  @override
  void initState() {
    super.initState();
    _carregarCategorias();
  }

  @override
  void dispose() {
    _catController.dispose();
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

  bool _isProtegida(String nome) =>
      nome == 'Geral' || nome == 'Saldo anterior';

  Future<void> _carregarCategorias() async {
    final helper = DatabaseHelper.instance;
    try {
      final catBD = await helper.getCategorias();
      if (!mounted) return;
      setState(() => _categorias = catBD);
    } catch (e, st) {
      debugPrint('Erro ao carregar categorias: $e\n$st');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(L10n.of(context).erroCarregarDados)),
        );
      }
    }
  }

  Future<void> _adicionarCategoria() async {
    if (_aAdicionar) return;
    final l10n = L10n.of(context);
    final nova = _catController.text.trim();
    if (nova.isEmpty) {
      setState(() => _erroCategoria = l10n.categoriaVazia);
      return;
    }
    setState(() {
      _aAdicionar = true;
      _erroCategoria = null;
    });
    try {
      final helper = DatabaseHelper.instance;
      final inseriu = await helper.insertCategory(nova);
      if (!mounted) return;
      if (!inseriu) {
        setState(() => _erroCategoria = l10n.categoriaDuplicada);
        return;
      }
      _catController.clear();
      await _carregarCategorias();
    } catch (e, st) {
      debugPrint('Erro ao adicionar categoria: $e\n$st');
      if (mounted) {
        setState(() => _erroCategoria = l10n.erroGuardar);
      }
    } finally {
      if (mounted) {
        setState(() => _aAdicionar = false);
      }
    }
  }

  Future<void> _apagarCategoria(String nome) async {
    if (_apagarEmAndamento) return;
    final l10n = L10n.of(context);
    if (_isProtegida(nome)) {
      final mensagem = nome == 'Geral'
          ? l10n.categoriaGeralNaoApaga
          : l10n.categoriaProtegidaNaoApaga;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(mensagem)),
      );
      return;
    }

    setState(() => _apagarEmAndamento = true);
    try {
      final confirmar = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(l10n.apagar),
          content: Text(l10n.confirmarApagarCategoria(l10n.traduzirCategoria(nome))),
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
      if (!mounted) return;

      final helper = DatabaseHelper.instance;
      await helper.deleteCategory(nome);
      if (!mounted) return;
      await _carregarCategorias();
    } on CategoryInUseException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    } catch (e, st) {
      debugPrint('Erro ao apagar categoria: $e\n$st');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.erroGuardar)),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _apagarEmAndamento = false);
      }
    }
  }

  Future<void> _definirLimite(String nome, int limiteAtualCents) async {
    final TextEditingController limiteController = TextEditingController(
      text: limiteAtualCents > 0 ? _valorInputFromCents(limiteAtualCents) : '',
    );
    String? erro;
    bool guardando = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final l10nDialog = L10n.of(dialogContext);
            return AlertDialog(
              title: Text(
                '${l10nDialog.orcamento}: ${l10nDialog.traduzirCategoria(nome)}',
              ),
              content: TextField(
                controller: limiteController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: l10nDialog.limiteMensal,
                  hintText: 'Ex: 150.00',
                  border: const OutlineInputBorder(),
                  errorText: erro,
                ),
              ),
              actions: [
                TextButton(
                  onPressed: guardando ? null : () => Navigator.pop(dialogContext),
                  child: Text(l10nDialog.cancelar),
                ),
                ElevatedButton(
                  onPressed: guardando
                      ? null
                      : () async {
                          if (guardando) return;
                          final int cents;
                          try {
                            cents = parseMoneyToCents(
                              limiteController.text,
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
                            final helper = DatabaseHelper.instance;
                            await helper.updateCategoryLimit(
                              nome,
                              dbValueFromCents(cents),
                            );
                            if (!dialogContext.mounted) return;
                            Navigator.pop(dialogContext);
                            if (!mounted) return;
                            await _carregarCategorias();
                          } catch (e, st) {
                            debugPrint('Erro ao guardar limite: $e\n$st');
                            if (!dialogContext.mounted) return;
                            setDialogState(() {
                              erro = L10n.of(dialogContext).erroGuardar;
                              guardando = false;
                            });
                          }
                        },
                  child: Text(l10nDialog.gravar),
                ),
              ],
            );
          },
        );
      },
    );
    limiteController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.gerirCategoriasTitulo),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context, true),
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _catController,
                    enabled: !_aAdicionar,
                    decoration: InputDecoration(
                      labelText: l10n.novaCategoria,
                      border: const OutlineInputBorder(),
                      errorText: _erroCategoria,
                    ),
                    onChanged: (_) {
                      if (_erroCategoria != null) {
                        setState(() => _erroCategoria = null);
                      }
                    },
                    onSubmitted: (_) => _adicionarCategoria(),
                  ),
                ),
                const SizedBox(width: 10),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 18),
                  ),
                  onPressed: _aAdicionar ? null : _adicionarCategoria,
                  child: Text(l10n.adicionar),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              l10n.tocarParaDefinirLimite,
              style: const TextStyle(color: Colors.grey, fontSize: 13),
            ),
            const Divider(),
            Expanded(
              child: _categorias.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.builder(
                      itemCount: _categorias.length,
                      itemBuilder: (context, index) {
                        final cat = _categorias[index];
                        final nome = '${cat['nome'] ?? ''}';
                        final limiteCents = centsFromDb(cat['limite']);

                        return ListTile(
                          onTap: () => _definirLimite(nome, limiteCents),
                          leading: const Icon(Icons.label_outline),
                          title: Text(
                            l10n.traduzirCategoria(nome),
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: limiteCents > 0
                              ? Text(
                                  '${l10n.limiteAtual} ${_fmtCents(limiteCents)} €',
                                  style: const TextStyle(color: Colors.green),
                                )
                              : Text(l10n.semLimite),
                          trailing: _isProtegida(nome)
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.delete, color: Colors.red),
                                  onPressed: _apagarEmAndamento
                                      ? null
                                      : () => _apagarCategoria(nome),
                                ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
