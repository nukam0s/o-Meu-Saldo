import 'package:flutter/material.dart';
import 'database_helper.dart';
import 'localizations.dart';

class NovaCategoriaPage extends StatefulWidget {
  const NovaCategoriaPage({super.key});

  @override
  State<NovaCategoriaPage> createState() => _NovaCategoriaPageState();
}

class _NovaCategoriaPageState extends State<NovaCategoriaPage> {
  final TextEditingController _catController = TextEditingController();
  List<Map<String, dynamic>> _categorias = [];

  @override
  void initState() {
    super.initState();
    _carregarCategorias();
  }

  Future<void> _carregarCategorias() async {
    final catBD = await DatabaseHelper.instance.getCategorias();
    setState(() { _categorias = catBD; });
  }

  Future<void> _adicionarCategoria() async {
    final nova = _catController.text.trim();
    if (nova.isNotEmpty) {
      await DatabaseHelper.instance.insertCategory(nova);
      _catController.clear();
      _carregarCategorias();
    }
  }

  Future<void> _apagarCategoria(String nome) async {
    final l10n = L10n.of(context);
    if (nome == 'Geral') {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.categoriaGeralNaoApaga)));
      return;
    }
    await DatabaseHelper.instance.deleteCategory(nome);
    _carregarCategorias();
  }

  void _definirLimite(String nome, double limiteAtual) {
    final TextEditingController limiteController = TextEditingController(text: limiteAtual > 0 ? limiteAtual.toString() : '');

    showDialog(
      context: context,
      builder: (context) {
        final l10nDialog = L10n.of(context);
        return AlertDialog(
          title: Text('${l10nDialog.orcamento}: ${l10nDialog.traduzirCategoria(nome)}'),
          content: TextField(
            controller: limiteController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: l10nDialog.limiteMensal, hintText: 'Ex: 150.00', border: const OutlineInputBorder()),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(l10nDialog.cancelar)),
            ElevatedButton(
              onPressed: () async {
                double novoLimite = double.tryParse(limiteController.text.replaceAll(',', '.')) ?? 0.0;
                await DatabaseHelper.instance.updateCategoryLimit(nome, novoLimite);
                if (!context.mounted) return;
                Navigator.pop(context);
                _carregarCategorias();
              },
              child: Text(l10nDialog.gravar),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.gerirCategoriasTitulo), leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context, true))),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(child: TextField(controller: _catController, decoration: InputDecoration(labelText: l10n.novaCategoria, border: const OutlineInputBorder()), onSubmitted: (_) => _adicionarCategoria())),
                const SizedBox(width: 10),
                ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 18)), onPressed: _adicionarCategoria, child: Text(l10n.adicionar)),
              ],
            ),
            const SizedBox(height: 20),
            Text(l10n.tocarParaDefinirLimite, style: const TextStyle(color: Colors.grey, fontSize: 13)),
            const Divider(),
            Expanded(
              child: _categorias.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.builder(
                      itemCount: _categorias.length,
                      itemBuilder: (context, index) {
                        final cat = _categorias[index];
                        final nome = cat['nome'] as String;
                        final limite = (cat['limite'] ?? 0.0) as double;

                        return ListTile(
                          onTap: () => _definirLimite(nome, limite),
                          leading: const Icon(Icons.label_outline),
                          title: Text(l10n.traduzirCategoria(nome), style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: limite > 0 ? Text('${l10n.limiteAtual} ${limite.toStringAsFixed(2)} €', style: const TextStyle(color: Colors.green)) : Text(l10n.semLimite),
                          trailing: nome == 'Geral'
                              ? null
                              : IconButton(icon: const Icon(Icons.delete, color: Colors.red), onPressed: () => _apagarCategoria(nome)),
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