import 'package:flutter/material.dart';

import '../localizations.dart';
import '../models/app_update_info.dart';
import '../services/update_service.dart';

/// Diálogo de atualização: mostra a nova versão, changelog e uma barra de
/// progresso durante o download. Ao concluir, abre o instalador do Android.
class UpdateDialog extends StatefulWidget {
  final AppUpdateInfo info;

  const UpdateDialog({super.key, required this.info});

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  int? _progresso = 0;
  bool _progressoIndeterminado = false;
  bool _aDescarregar = false;
  bool _aInstalar = false;
  String? _erro;
  UpdateCancelToken? _cancelToken;
  bool _fecharAposCancelar = false;

  @override
  void dispose() {
    // Garante que nenhum download fica a correr em background.
    _cancelToken?.cancelar();
    _cancelToken = null;
    super.dispose();
  }

  Future<void> _iniciarDownload() async {
    if (_aDescarregar) return;
    final token = UpdateCancelToken();
    _cancelToken = token;
    _fecharAposCancelar = false;
    setState(() {
      _aDescarregar = true;
      _aInstalar = false;
      _erro = null;
      _progresso = 0;
      _progressoIndeterminado = false;
    });

    UpdateDownloadResult resultado;
    try {
      resultado = await UpdateService.descarregarEInstalar(
        info: widget.info,
        cancelToken: token,
        noProgresso: (progresso) {
          if (!mounted || _cancelToken != token) return;
          setState(() {
            _progresso = progresso.percentagem;
            _progressoIndeterminado = progresso.indeterminado;
          });
        },
      );
    } catch (e) {
      resultado = UpdateDownloadFailed('Erro inesperado ao atualizar: $e');
    }

    if (!mounted || _cancelToken != token) return;
    _cancelToken = null;

    switch (resultado) {
      case UpdateDownloadInstallerOpened():
        setState(() {
          _aDescarregar = false;
          _aInstalar = true;
          _progresso = 100;
          _progressoIndeterminado = false;
        });
      case UpdateDownloadCancelled():
        if (_fecharAposCancelar) {
          _fecharAposCancelar = false;
          setState(() {
            _aDescarregar = false;
            _progresso = 0;
            _progressoIndeterminado = false;
          });
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              Navigator.of(context).pop();
            }
          });
          return;
        }
        setState(() {
          _aDescarregar = false;
          _progresso = 0;
          _progressoIndeterminado = false;
        });
      case UpdateDownloadFailed(:final message):
        setState(() {
          _aDescarregar = false;
          _aInstalar = false;
          _erro = message;
        });
    }
  }

  void _cancelarDownload({bool fechar = false}) {
    final token = _cancelToken;
    if (token == null) return;
    _fecharAposCancelar = fechar;
    token.cancelar();
  }

  Future<void> _maisTarde() async {
    await UpdateService.ignorarVersao(widget.info);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final corPrimaria = Theme.of(context).colorScheme.primary;

    final double? valorProgresso;
    if (_aInstalar || _progressoIndeterminado) {
      valorProgresso = null;
    } else {
      valorProgresso = ((_progresso ?? 0) / 100).clamp(0.0, 1.0).toDouble();
    }

    return PopScope(
      canPop: !_aDescarregar,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_aDescarregar) {
          // Voltar durante o download cancela-o e fecha o diálogo.
          _cancelarDownload(fechar: true);
        }
      },
      child: AlertDialog(
        title: Row(
          children: [
            Icon(Icons.system_update, color: corPrimaria),
            const SizedBox(width: 10),
            Expanded(child: Text(l10n.novaVersaoDisponivel)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${l10n.versaoDisponivel} ${widget.info.versao}'
              '${widget.info.buildNumber > 0 ? ' (${widget.info.buildNumber})' : ''}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (widget.info.changelog.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                l10n.novidades,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey[600],
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 150),
                child: SingleChildScrollView(
                  child: Text(
                    widget.info.changelog.trim(),
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
            ],
            if (_aDescarregar || _aInstalar) ...[
              const SizedBox(height: 16),
              Text(
                _aInstalar ? l10n.aInstalar : l10n.aDescarregar,
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: valorProgresso),
              if (!_aInstalar && !_progressoIndeterminado)
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    '${_progresso ?? 0}%',
                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                  ),
                ),
            ],
            if (_erro != null) ...[
              const SizedBox(height: 12),
              Text(
                _erro!,
                style: const TextStyle(color: Colors.red, fontSize: 13),
              ),
            ],
          ],
        ),
        actions: [
          if (_aDescarregar)
            TextButton(
              onPressed: () => _cancelarDownload(),
              child: Text(l10n.cancelar),
            ),
          if (!_aDescarregar && !_aInstalar) ...[
            if (_erro == null)
              TextButton(
                onPressed: _maisTarde,
                child: Text(l10n.maisTarde),
              )
            else
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.ok),
              ),
            ElevatedButton(
              onPressed: _iniciarDownload,
              child: Text(l10n.atualizarAgora),
            ),
          ],
          if (_aInstalar)
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.ok),
            ),
        ],
      ),
    );
  }
}
