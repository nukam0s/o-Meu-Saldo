import 'package:flutter/material.dart';
import '../models/perfil.dart';
import '../services/app_state.dart';
import '../services/profile_service.dart';
import '../services/security_service.dart';
import '../services/settings_service.dart';
import '../localizations.dart';

/// Ecrã de escolha de perfil (gate de arranque ou troca manual).
/// Perfis com PIN exigem o código antes de entrar.
class PerfilPickerPage extends StatefulWidget {
  final bool podeCancelar; // false no arranque; true ao trocar do drawer

  const PerfilPickerPage({super.key, this.podeCancelar = false});

  @override
  State<PerfilPickerPage> createState() => _PerfilPickerPageState();
}

class _PerfilPickerPageState extends State<PerfilPickerPage> {
  List<Perfil> _perfis = [];
  bool _aCarregar = true;
  bool _aSelecionar = false;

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

  Future<void> _selecionar(Perfil perfil) async {
    if (_aSelecionar) return;
    setState(() { _aSelecionar = true; });
    try {
      if (perfil.temPin) {
        final ok = await _pedirPin(perfil);
        if (!ok) return;
      }
      if (!mounted) return;

      // Ordem corrigida: lê o diaCorte do perfil selecionado pelo id ANTES
      // de o ativar; depois ativa o perfil (BD + pref) e publica
      // diaCorteNotifier ANTES de perfilAtivoNotifier, para o HomeSwitcher
      // nascer já com o corte certo (ver selecionarPerfil em app_state.dart).
      await selecionarPerfil(
        perfil: perfil,
        lerDiaCorte: SettingsService.getDiaCorteDoPerfil,
        definirPerfilAtivo: ProfileService.instance.definirPerfilAtivo,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      final l10n = L10n.of(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.erroSelecionarPerfil)),
      );
    } finally {
      if (mounted) {
        setState(() { _aSelecionar = false; });
      }
    }
  }

  Future<bool> _pedirPin(Perfil perfil) async {
    var resultado = false;
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PinDialog(perfil: perfil, onOk: () => resultado = true),
    );
    return resultado;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final corPrimaria = Theme.of(context).colorScheme.primary;

    return PopScope(
      canPop: widget.podeCancelar,
      child: Scaffold(
        appBar: widget.podeCancelar
            ? AppBar(title: Text(l10n.trocarPerfil))
            : AppBar(title: Text(l10n.appTitle), automaticallyImplyLeading: false),
        body: _aCarregar
            ? const Center(child: CircularProgressIndicator())
            : SafeArea(
                child: Column(
                  children: [
                    const Spacer(),
                    Icon(Icons.people_alt, size: 64, color: corPrimaria),
                    const SizedBox(height: 16),
                    Text(l10n.escolherPerfil,
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 30),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Wrap(
                        spacing: 20,
                        runSpacing: 20,
                        alignment: WrapAlignment.center,
                        children: _perfis.map((p) => _cardPerfil(p, corPrimaria)).toList(),
                      ),
                    ),
                    const Spacer(),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _cardPerfil(Perfil perfil, Color corPrimaria) {
    final cor = Color(perfil.cor);
    final ativo = perfilAtivoNotifier.value?.id == perfil.id;

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: _aSelecionar ? null : () => _selecionar(perfil),
      child: Column(
        children: [
          Stack(
            children: [
              CircleAvatar(
                radius: 38,
                backgroundColor: cor.withValues(alpha: 0.2),
                child: Text(perfil.emoji, style: const TextStyle(fontSize: 34)),
              ),
              if (perfil.temPin)
                Positioned(
                  right: 0, bottom: 0,
                  child: CircleAvatar(
                    radius: 11,
                    backgroundColor: cor,
                    child: const Icon(Icons.lock, size: 13, color: Colors.white),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text(perfil.nome, style: const TextStyle(fontWeight: FontWeight.bold)),
            if (ativo) ...[
              const SizedBox(width: 4),
              Icon(Icons.check_circle, size: 14, color: corPrimaria),
            ],
          ]),
        ],
      ),
    );
  }
}

/// Diálogo de introdução de PIN com teclado numérico embutido
/// e lockout progressivo.
class _PinDialog extends StatefulWidget {
  final Perfil perfil;
  final VoidCallback onOk;

  const _PinDialog({required this.perfil, required this.onOk});

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  String _pin = '';
  String? _erro;
  int _bloqueadoAte = 0;
  bool _aValidar = false;

  Future<void> _verificar() async {
    if (_pin.length != 4 || _aValidar) return;
    setState(() { _aValidar = true; _erro = null; });

    final l10n = L10n.of(context);
    final lockout = await SecurityService.verificarPin(widget.perfil, _pin);
    if (!mounted) return;

    // lockout == 0 → sucesso; > 0 → falha com atraso para a próxima tentativa.
    if (lockout == 0) {
      widget.onOk();
      if (mounted) Navigator.pop(context);
      return;
    }

    final novasFalhas = widget.perfil.falhasPin;
    final bloqueioImediato = SecurityService.lockoutPara(novasFalhas);
    setState(() {
      _aValidar = false;
      _pin = '';
      if (bloqueioImediato > 1) {
        _erro = l10n.pinBloqueado(bloqueioImediato);
        _bloqueadoAte = DateTime.now().millisecondsSinceEpoch + bloqueioImediato * 1000;
      } else {
        _erro = l10n.pinErrado;
      }
    });
  }

  bool get _estaBloqueado => DateTime.now().millisecondsSinceEpoch < _bloqueadoAte;

  void _tecla(String d) {
    if (_estaBloqueado || _aValidar) return;
    if (d == 'del') {
      setState(() { _pin = _pin.isNotEmpty ? _pin.substring(0, _pin.length - 1) : ''; _erro = null; });
      return;
    }
    if (_pin.length < 4) {
      setState(() { _pin += d; _erro = null; });
      if (_pin.length == 4) _verificar();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final cor = Color(widget.perfil.cor);

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(children: [
        Text(widget.perfil.emoji, style: const TextStyle(fontSize: 24)),
        const SizedBox(width: 8),
        Expanded(child: Text(widget.perfil.nome, style: const TextStyle(fontSize: 18))),
      ]),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.introduzirPin, style: const TextStyle(fontSize: 13, color: Colors.grey)),
          const SizedBox(height: 16),
          // Indicador de dígitos
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(4, (i) => Container(
              margin: const EdgeInsets.symmetric(horizontal: 6),
              width: 16, height: 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < _pin.length ? cor : Colors.grey.withValues(alpha: 0.3),
              ),
            )),
          ),
          const SizedBox(height: 10),
          if (_erro != null)
            Text(_erro!, style: const TextStyle(color: Colors.red, fontSize: 12), textAlign: TextAlign.center),
          const SizedBox(height: 12),
          // Teclado numérico 3x4
          _teclado(cor),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancelar)),
      ],
    );
  }

  Widget _teclaWidget(String rotulo, Color cor, {IconData? icone}) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Material(
          color: _estaBloqueado ? Colors.grey.withValues(alpha: 0.15) : cor.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _tecla(rotulo),
            child: SizedBox(
              height: 52,
              child: Center(
                child: icone != null
                    ? Icon(icone, color: cor)
                    : Text(rotulo, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: cor)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _teclado(Color cor) {
    return Column(
      children: [
        Row(children: [_teclaWidget('1', cor), _teclaWidget('2', cor), _teclaWidget('3', cor)]),
        Row(children: [_teclaWidget('4', cor), _teclaWidget('5', cor), _teclaWidget('6', cor)]),
        Row(children: [_teclaWidget('7', cor), _teclaWidget('8', cor), _teclaWidget('9', cor)]),
        Row(children: [
          const Expanded(child: SizedBox()),
          _teclaWidget('0', cor),
          _teclaWidget('del', cor, icone: Icons.backspace_outlined),
        ]),
      ],
    );
  }
}
