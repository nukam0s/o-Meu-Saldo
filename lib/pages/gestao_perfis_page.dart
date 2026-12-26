import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/perfil.dart';
import '../services/app_state.dart';
import '../services/profile_service.dart';
import '../services/security_service.dart';
import '../localizations.dart';

/// Gestão de perfis: criar, editar (nome/avatar/cor), definir/remover PIN
/// e eliminar com confirmação dupla.
class GestaoPerfisPage extends StatefulWidget {
  const GestaoPerfisPage({super.key});

  @override
  State<GestaoPerfisPage> createState() => _GestaoPerfisPageState();
}

class _GestaoPerfisPageState extends State<GestaoPerfisPage> {
  List<Perfil> _perfis = [];
  bool _aCarregar = true;
  bool _aEliminar = false;

  static const List<String> _emojis = ['👤', '👩', '👨', '👧', '👦', '🧑', '👴', '👵', '🐱', '🐶', '🌟', '💼', '🏠', '🎮', '📚', '🎯'];
  static const List<Color> _cores = [
    Color(0xFF00897B), Color(0xFF1E88E5), Color(0xFF8E24AA), Color(0xFFE53935),
    Color(0xFFF4511E), Color(0xFF43A047), Color(0xFF6D4C41), Color(0xFF3949AB),
  ];

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    final perfis = await ProfileService.instance.listarPerfis();
    if (!mounted) return;
    setState(() { _perfis = perfis; _aCarregar = false; });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.gestaoPerfis), leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context, true))),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _dialogoPerfil(),
        child: const Icon(Icons.person_add),
      ),
      body: _aCarregar
          ? const Center(child: CircularProgressIndicator())
          : ListView.builder(
              padding: const EdgeInsets.all(8),
              itemCount: _perfis.length,
              itemBuilder: (context, i) {
                final p = _perfis[i];
                final ativo = perfilAtivoNotifier.value?.id == p.id;
                return Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: Color(p.cor).withValues(alpha: 0.2),
                      child: Text(p.emoji, style: const TextStyle(fontSize: 22)),
                    ),
                    title: Row(children: [
                      Text(p.nome, style: const TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(width: 6),
                      if (ativo)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(l10n.perfilAtivoLabel, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold)),
                        ),
                      if (p.temPin) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.lock, size: 13, color: Colors.grey),
                      ],
                    ]),
                    subtitle: Text(p.dbFile, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                    onTap: () => _dialogoPerfil(perfil: p),
                  ),
                );
              },
            ),
    );
  }

  // ------------------------------------------------------------------
  // Criar / Editar
  // ------------------------------------------------------------------

  void _dialogoPerfil({Perfil? perfil}) {
    if (perfil == null) {
      _dialogoDados(perfil: null);
      return;
    }
    final l10n = L10n.of(context);
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.edit),
                title: Text(l10n.editarPerfil),
                onTap: () {
                  Navigator.pop(context);
                  _dialogoDados(perfil: perfil);
                },
              ),
              ListTile(
                leading: const Icon(Icons.password),
                title: Text(perfil.temPin ? l10n.alterarPin : l10n.definirPin),
                onTap: () {
                  Navigator.pop(context);
                  _dialogoPin(perfil, novo: true);
                },
              ),
              if (perfil.temPin)
                ListTile(
                  leading: const Icon(Icons.lock_open),
                  title: Text(l10n.removerPin),
                  onTap: () async {
                    Navigator.pop(context);
                    await SecurityService.removerPin(perfil);
                    _carregar();
                  },
                ),
              ListTile(
                leading: const Icon(Icons.delete, color: Colors.red),
                title: Text(l10n.eliminarPerfil, style: const TextStyle(color: Colors.red)),
                onTap: () {
                  Navigator.pop(context);
                  _confirmarEliminar(perfil);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  void _dialogoDados({Perfil? perfil}) {
    final l10n = L10n.of(context);
    final nomeController = TextEditingController(text: perfil?.nome ?? '');
    String emojiSel = perfil?.emoji ?? _emojis.first;
    Color corSel = Color(perfil?.cor ?? _cores.first.toARGB32());
    bool aGuardar = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            return AlertDialog(
              title: Text(perfil == null ? l10n.novoPerfil : l10n.editarPerfil),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: nomeController,
                      decoration: InputDecoration(labelText: l10n.nomeDoPerfil, border: const OutlineInputBorder()),
                      maxLength: 20,
                    ),
                    const SizedBox(height: 8),
                    Text(l10n.escolherAvatar, style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6, runSpacing: 6,
                      children: _emojis.map((e) => InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => setDialogState(() { emojiSel = e; }),
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: emojiSel == e ? corSel.withValues(alpha: 0.25) : null,
                            border: emojiSel == e ? Border.all(color: corSel, width: 2) : null,
                          ),
                          child: Text(e, style: const TextStyle(fontSize: 22)),
                        ),
                      )).toList(),
                    ),
                    const SizedBox(height: 12),
                    Text(l10n.escolherCorPerfil, style: const TextStyle(fontSize: 12, color: Colors.grey)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: _cores.map((c) => GestureDetector(
                        onTap: () => setDialogState(() { corSel = c; }),
                        child: CircleAvatar(
                          radius: 16,
                          backgroundColor: c,
                          child: corSel == c ? const Icon(Icons.check, size: 16, color: Colors.white) : null,
                        ),
                      )).toList(),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(dialogCtx), child: Text(l10n.cancelar)),
                ElevatedButton(
                  onPressed: aGuardar
                      ? null
                      : () async {
                          if (aGuardar) return;
                          final nome = nomeController.text.trim();
                          if (nome.isEmpty) return;
                          aGuardar = true;
                          setDialogState(() {});
                          try {
                            if (perfil == null) {
                              await ProfileService.instance.criarPerfil(nome: nome, emoji: emojiSel, cor: corSel.toARGB32());
                              if (!dialogCtx.mounted) return;
                              ScaffoldMessenger.of(dialogCtx).showSnackBar(SnackBar(content: Text(l10n.perfilCriado)));
                            } else {
                              await ProfileService.instance.atualizarPerfil(perfil.copyWith(nome: nome, emoji: emojiSel, cor: corSel.toARGB32()));
                            }
                            if (!dialogCtx.mounted) return;
                            Navigator.pop(dialogCtx);
                            _carregar();
                          } on ArgumentError {
                            if (!dialogCtx.mounted) return;
                            ScaffoldMessenger.of(dialogCtx).showSnackBar(SnackBar(content: Text(l10n.perfilDuplicado)));
                          } catch (e) {
                            // Inclui erros UNIQUE da BD não apanhados pela pré-verificação.
                            if (!dialogCtx.mounted) return;
                            final duplicado = e.toString().toUpperCase().contains('UNIQUE');
                            ScaffoldMessenger.of(dialogCtx).showSnackBar(
                              SnackBar(content: Text(duplicado ? l10n.perfilDuplicado : l10n.erroGuardar)),
                            );
                          } finally {
                            aGuardar = false;
                            if (dialogCtx.mounted) setDialogState(() {});
                          }
                        },
                  child: Text(perfil == null ? l10n.criar : l10n.gravar),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // ------------------------------------------------------------------
  // PIN
  // ------------------------------------------------------------------

  void _dialogoPin(Perfil perfil, {required bool novo}) {
    final l10n = L10n.of(context);
    final pinController = TextEditingController();
    String? erro;
    bool oculto = false;
    bool aGuardar = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            return AlertDialog(
              title: Text(l10n.pinPerfil),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: pinController,
                    keyboardType: TextInputType.number,
                    obscureText: oculto,
                    obscuringCharacter: '•',
                    maxLength: 4,
                    autofocus: true,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: l10n.introduzirPin,
                      border: const OutlineInputBorder(),
                      counterText: '',
                      suffixIcon: IconButton(
                        icon: Icon(oculto ? Icons.visibility : Icons.visibility_off),
                        onPressed: () => setDialogState(() { oculto = !oculto; }),
                      ),
                    ),
                    onChanged: (_) => setDialogState(() { erro = null; }),
                  ),
                  if (erro != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(erro!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                    ),
                ],
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(dialogCtx), child: Text(l10n.cancelar)),
                ElevatedButton(
                  onPressed: aGuardar
                      ? null
                      : () async {
                          if (aGuardar) return;
                          final pin = pinController.text;
                          if (pin.length != 4) {
                            setDialogState(() { erro = l10n.pinInvalido; });
                            return;
                          }
                          aGuardar = true;
                          setDialogState(() { erro = null; });
                          try {
                            await SecurityService.definirPin(perfil, pin);
                            if (!dialogCtx.mounted) return;
                            Navigator.pop(dialogCtx);
                            _carregar();
                          } catch (e) {
                            if (!dialogCtx.mounted) return;
                            setDialogState(() {
                              erro = l10n.erroGuardar;
                              aGuardar = false;
                            });
                          }
                        },
                  child: Text(l10n.gravar),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // ------------------------------------------------------------------
  // Eliminar (dupla confirmação)
  // ------------------------------------------------------------------

  Future<void> _confirmarEliminar(Perfil perfil) async {
    // Guarda contra duplo toque / fluxos de eliminação concorrentes.
    if (_aEliminar) return;
    _aEliminar = true;
    final l10n = L10n.of(context);
    try {
      final perfis = await ProfileService.instance.listarPerfis();
      if (!mounted) return;
      if (perfis.length <= 1) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.ultimoPerfil)));
        return;
      }

      // 1.ª confirmação
      var aFecharPrimeira = false;
      final primeira = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.eliminarPerfil),
          content: Text(l10n.confirmarEliminarPerfil(perfil.nome)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancelar)),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
              onPressed: () {
                if (aFecharPrimeira) return;
                aFecharPrimeira = true;
                Navigator.pop(ctx, true);
              },
              child: Text(l10n.apagar),
            ),
          ],
        ),
      );
      if (primeira != true || !mounted) return;

      // 2.ª confirmação: escrever o nome do perfil
      final controller = TextEditingController();
      var aFecharSegunda = false;
      final segunda = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l10n.eliminarPerfil),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${l10n.escolherPerfil} "${perfil.nome}"'),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                decoration: InputDecoration(labelText: perfil.nome, border: const OutlineInputBorder()),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l10n.cancelar)),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
              onPressed: () {
                if (aFecharSegunda) return;
                aFecharSegunda = true;
                Navigator.pop(ctx, controller.text.trim() == perfil.nome);
              },
              child: Text(l10n.apagar),
            ),
          ],
        ),
      );
      if (segunda != true || !mounted) return;

      // O service trata de fechar/apagar a BD com segurança e, se o perfil
      // eliminado era o ativo, troca o perfil ativo e publica os notifiers
      // (diaCorte + perfilAtivo) para a UI reconstruir com o novo perfil.
      await ProfileService.instance.eliminarPerfil(perfil.id!);
      if (!mounted) return;
      await _carregar();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.perfilEliminado)));
    } on StateError {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.ultimoPerfil)));
    } finally {
      _aEliminar = false;
    }
  }
}
