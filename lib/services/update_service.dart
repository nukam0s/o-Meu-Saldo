import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/app_update_info.dart';
import '../models/app_version.dart';
import '../utils/update_security.dart';
import 'settings_service.dart';

/// Resultado tipado de uma verificação de atualizações.
sealed class UpdateCheckResult {
  const UpdateCheckResult();
}

/// Existe uma versão mais recente disponível.
class UpdateAvailable extends UpdateCheckResult {
  final AppUpdateInfo info;

  const UpdateAvailable(this.info);
}

/// A aplicação já está na versão mais recente.
class UpdateUpToDate extends UpdateCheckResult {
  final String versaoLocal;

  const UpdateUpToDate(this.versaoLocal);
}

/// O repositório não tem releases publicados (HTTP 404).
class UpdateNoRelease extends UpdateCheckResult {
  final String message;

  const UpdateNoRelease(this.message);
}

/// A verificação não se aplica a esta plataforma (apenas Android).
class UpdateNotApplicable extends UpdateCheckResult {
  final String reason;

  const UpdateNotApplicable(this.reason);
}

/// A verificação foi suprimida (sessão, intervalo ou versão ignorada).
class UpdateCheckSkipped extends UpdateCheckResult {
  final String reason;

  const UpdateCheckSkipped(this.reason);
}

enum UpdateErrorKind {
  network,
  timeout,
  rateLimited,
  notFound,
  httpError,
  malformedResponse,
  invalidVersion,
  releaseInvalid,
  unsupportedPlatform,
  unknown,
}

/// Falha real ao verificar atualizações (nunca confundir com "atualizado").
class UpdateCheckError extends UpdateCheckResult {
  final String message;
  final UpdateErrorKind kind;
  final int? statusCode;

  const UpdateCheckError(
    this.message, {
    this.kind = UpdateErrorKind.unknown,
    this.statusCode,
  });

  @override
  String toString() => 'UpdateCheckError($kind, status: $statusCode): $message';
}

/// Progresso do download do APK.
class UpdateDownloadProgress {
  /// Percentagem 0–100, ou `null` quando o tamanho total é desconhecido.
  final int? percentagem;
  final int bytesRecebidos;
  final int? totalBytes;

  const UpdateDownloadProgress({
    required this.percentagem,
    required this.bytesRecebidos,
    required this.totalBytes,
  });

  bool get indeterminado => percentagem == null;
}

/// Token de cancelamento cooperativo para o download em curso.
class UpdateCancelToken {
  bool _cancelado = false;
  final Completer<void> _cancelCompleter = Completer<void>();

  bool get cancelado => _cancelado;

  Future<void> get quandoCancelado => _cancelCompleter.future;

  void cancelar() {
    if (_cancelado) return;
    _cancelado = true;
    if (!_cancelCompleter.isCompleted) {
      _cancelCompleter.complete();
    }
  }
}

enum UpdateDownloadErrorKind {
  unsupportedPlatform,
  invalidUrl,
  missingDigest,
  network,
  timeout,
  httpError,
  sizeMismatch,
  digestMismatch,
  installFailed,
  fileError,
  unknown,
}

sealed class UpdateDownloadResult {
  const UpdateDownloadResult();
}

/// Download verificado concluído e instalador Android aberto.
class UpdateDownloadInstallerOpened extends UpdateDownloadResult {
  final String apkPath;

  const UpdateDownloadInstallerOpened(this.apkPath);
}

/// Download cancelado pelo utilizador.
class UpdateDownloadCancelled extends UpdateDownloadResult {
  const UpdateDownloadCancelled();
}

class UpdateDownloadFailed extends UpdateDownloadResult {
  final String message;
  final UpdateDownloadErrorKind kind;
  final int? statusCode;

  const UpdateDownloadFailed(
    this.message, {
    this.kind = UpdateDownloadErrorKind.unknown,
    this.statusCode,
  });
}

class _DownloadFailureException implements Exception {
  final String message;
  final UpdateDownloadErrorKind kind;
  final int? statusCode;
  final bool transient;

  const _DownloadFailureException(
    this.message, {
    this.kind = UpdateDownloadErrorKind.unknown,
    this.statusCode,
    this.transient = false,
  });
}

class _DownloadCancelledException implements Exception {
  const _DownloadCancelledException();
}

/// Serviço de Auto-Update via GitHub Releases públicos (sem autenticação).
///
/// Fluxo:
///  1. [verificarAtualizacao] consulta a API pública do GitHub (sem token)
///     e compara a versão semântica do release mais recente com a versão
///     instalada (PackageInfo) usando `pub_semver`.
///  2. [descarregarEInstalar] obtém o APK pelo endpoint do asset com
///     `Accept: application/octet-stream`, calcula SHA-256 em streaming,
///     valida o digest antes de renomear `.part` → `.apk` e abre o
///     instalador Android.
///
/// Não existe qualquer token/segredo embutido na aplicação.
class UpdateService {
  UpdateService._();

  static const Duration _timeoutPedido = Duration(seconds: 15);
  static const Duration _timeoutConexaoDownload = Duration(seconds: 30);
  static const Duration _timeoutOciosoStream = Duration(seconds: 20);
  static const Duration _timeoutTotalDownload = Duration(minutes: 10);
  static const Duration _intervaloVerificacaoAutomatica = Duration(hours: 24);
  static const int _maxTentativasDownload = 3;
  static const Duration _intervaloMinimoProgresso = Duration(milliseconds: 200);

  static const String _userAgent =
      'o-Meu-Saldo-Updater/1.0 (+https://github.com/$kAtualizacaoOwner/$kAtualizacaoRepo)';

  /// Cabeçalhos da API pública do GitHub, sem qualquer autenticação.
  static const Map<String, String> _cabecalhosApi = {
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    'User-Agent': _userAgent,
  };

  static final http.Client _cliente = http.Client();

  static bool _verificacaoAutomaticaFeita = false;
  static AppVersion? _versaoLocalApp;
  static String _versaoLocalTexto = '?';

  /// Auto-update só existe no Android (APK).
  static bool get isPlatformSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Versão instalada, pronta para apresentação (ex.: `1.0.0 (1)`).
  static String get versaoLocal => _versaoLocalTexto;

  /// Carrega a versão local para fins de apresentação (não lança).
  static Future<void> carregarVersaoLocal() async {
    if (_versaoLocalApp != null) return;
    try {
      await _obterVersaoLocal();
    } on VersionParseException catch (e) {
      _versaoLocalTexto = '?';
      debugPrint('Versão local inválida: ${e.message}');
    } catch (e) {
      _versaoLocalTexto = '?';
      debugPrint('Falha ao obter versão local: $e');
    }
  }

  static Future<AppVersion> _obterVersaoLocal() async {
    final existente = _versaoLocalApp;
    if (existente != null) return existente;

    final info = await PackageInfo.fromPlatform();
    final parsed = UpdateVersion.parseLocal(info.version, info.buildNumber);
    _versaoLocalApp = parsed;
    final build = info.buildNumber.trim();
    _versaoLocalTexto =
        (build.isEmpty || build == '0') ? info.version : '${info.version} ($build)';
    return parsed;
  }

  /// Consulta o release mais recente.
  ///
  /// [manual] = `true` ignora o limite de sessão/intervalo/versão ignorada.
  /// A verificação automática corre no máximo uma vez por sessão, respeita
  /// um intervalo persistido de 24h e a versão "Mais Tarde" do utilizador.
  static Future<UpdateCheckResult> verificarAtualizacao({
    bool manual = false,
  }) async {
    if (!isPlatformSupported) {
      return const UpdateNotApplicable(
        'A atualização automática só está disponível no Android.',
      );
    }

    if (!manual) {
      if (_verificacaoAutomaticaFeita) {
        return const UpdateCheckSkipped(
          'Verificação automática já realizada nesta sessão.',
        );
      }
      _verificacaoAutomaticaFeita = true;

      try {
        final ultima = await SettingsService.getUltimaVerificacaoAtualizacao();
        if (ultima != null &&
            DateTime.now().difference(ultima) <
                _intervaloVerificacaoAutomatica) {
          return const UpdateCheckSkipped(
            'Verificação automática recente (intervalo de 24h).',
          );
        }
      } catch (e) {
        debugPrint('Falha ao ler última verificação de atualização: $e');
      }
    }

    final AppVersion local;
    try {
      local = await _obterVersaoLocal();
    } on VersionParseException catch (e) {
      return UpdateCheckError(
        e.message,
        kind: UpdateErrorKind.invalidVersion,
      );
    } catch (e) {
      return UpdateCheckError(
        'Não foi possível obter a versão instalada: $e',
      );
    }

    final resultado = await _consultarUltimoRelease(local);

    if (!manual && resultado is UpdateAvailable) {
      try {
        final ignorada =
            await SettingsService.getVersaoIgnoradaAtualizacao();
        if (ignorada != null && ignorada == resultado.info.chaveVersao) {
          return const UpdateCheckSkipped(
            'Esta versão foi ignorada pelo utilizador.',
          );
        }
      } catch (e) {
        debugPrint('Falha ao ler versão ignorada: $e');
      }
    }

    if (!manual && resultado is! UpdateCheckError) {
      try {
        await SettingsService.setUltimaVerificacaoAtualizacao(DateTime.now());
      } catch (e) {
        debugPrint('Falha ao guardar última verificação: $e');
      }
    }

    return resultado;
  }

  /// Guarda a versão atual como "ignorada" (botão "Mais Tarde").
  static Future<void> ignorarVersao(AppUpdateInfo info) async {
    try {
      await SettingsService.setVersaoIgnoradaAtualizacao(info.chaveVersao);
    } catch (e) {
      debugPrint('Falha ao guardar versão ignorada: $e');
    }
  }

  static Future<UpdateCheckResult> _consultarUltimoRelease(
    AppVersion local,
  ) async {
    final uri = Uri.parse('$kAtualizacaoApiBase/releases/latest');
    try {
      final resposta = await _cliente
          .get(uri, headers: _cabecalhosApi)
          .timeout(_timeoutPedido);

      final status = resposta.statusCode;
      if (status == 404) {
        return const UpdateNoRelease(
          'Ainda não existe nenhum release publicado.',
        );
      }
      if (status == 403) {
        if (_eRateLimit(resposta)) {
          return const UpdateCheckError(
            'Limite de pedidos à API do GitHub atingido. Tenta novamente mais tarde.',
            kind: UpdateErrorKind.rateLimited,
            statusCode: 403,
          );
        }
        return const UpdateCheckError(
          'Acesso negado pela API do GitHub (HTTP 403).',
          kind: UpdateErrorKind.httpError,
          statusCode: 403,
        );
      }
      if (status == 401) {
        return const UpdateCheckError(
          'A API do GitHub recusou o pedido (HTTP 401).',
          kind: UpdateErrorKind.httpError,
          statusCode: 401,
        );
      }
      if (status != 200) {
        return UpdateCheckError(
          'A API do GitHub respondeu com HTTP $status.',
          kind: UpdateErrorKind.httpError,
          statusCode: status,
        );
      }

      final parsed = AppUpdateInfo.parseGitHubResponseBody(resposta.body);
      switch (parsed) {
        case ReleaseParseSuccess(:final info):
          if (UpdateVersion.remotaMaisRecente(
            local: local,
            remota: info.versaoApp,
          )) {
            return UpdateAvailable(info);
          }
          return UpdateUpToDate(local.versaoBase);
        case ReleaseParseFailure(:final kind, :final message):
          return UpdateCheckError(
            message,
            kind: _mapearErroParse(kind),
          );
      }
    } on TimeoutException {
      return const UpdateCheckError(
        'Tempo esgotado ao contactar o GitHub.',
        kind: UpdateErrorKind.timeout,
      );
    } on SocketException catch (e) {
      return UpdateCheckError(
        'Sem ligação à Internet ou erro de rede: ${e.message}',
        kind: UpdateErrorKind.network,
      );
    } on HandshakeException catch (e) {
      return UpdateCheckError(
        'Erro de ligação segura (TLS): ${e.message}',
        kind: UpdateErrorKind.network,
      );
    } on http.ClientException catch (e) {
      return UpdateCheckError(
        'Erro de rede ao contactar o GitHub: ${e.message}',
        kind: UpdateErrorKind.network,
      );
    } catch (e) {
      return UpdateCheckError(
        'Erro inesperado ao verificar atualizações: $e',
        kind: UpdateErrorKind.unknown,
      );
    }
  }

  static UpdateErrorKind _mapearErroParse(ReleaseParseErrorKind kind) {
    switch (kind) {
      case ReleaseParseErrorKind.invalidJson:
        return UpdateErrorKind.malformedResponse;
      case ReleaseParseErrorKind.invalidVersion:
        return UpdateErrorKind.invalidVersion;
      case ReleaseParseErrorKind.invalidTag:
      case ReleaseParseErrorKind.invalidField:
      case ReleaseParseErrorKind.missingApkAsset:
      case ReleaseParseErrorKind.invalidApkAsset:
      case ReleaseParseErrorKind.invalidUrl:
      case ReleaseParseErrorKind.missingDigest:
      case ReleaseParseErrorKind.invalidDigest:
        return UpdateErrorKind.releaseInvalid;
    }
  }

  static bool _eRateLimit(http.Response resposta) {
    final restante = resposta.headers['x-ratelimit-remaining'];
    if (restante == '0') return true;
    if (resposta.headers.containsKey('retry-after')) return true;
    final corpo = resposta.body.toLowerCase();
    return corpo.contains('rate limit') || corpo.contains('rate_limit');
  }

  // ==========================================================================
  // DOWNLOAD + VERIFICAÇÃO + INSTALAÇÃO
  // ==========================================================================

  /// Descarrega o APK de forma verificada, com retry limitado para erros
  /// transitórios, cancelamento cooperativo e progresso com throttle.
  ///
  /// O ficheiro é escrito em `.part`, o SHA-256 é calculado durante o
  /// streaming e só é renomeado para `.apk` após verificação bem-sucedida.
  static Future<UpdateDownloadResult> descarregarEInstalar({
    required AppUpdateInfo info,
    required void Function(UpdateDownloadProgress progresso) noProgresso,
    UpdateCancelToken? cancelToken,
  }) async {
    if (!isPlatformSupported) {
      return const UpdateDownloadFailed(
        'A atualização automática só está disponível no Android.',
        kind: UpdateDownloadErrorKind.unsupportedPlatform,
      );
    }
    if (!isAllowedUpdateUrl(info.apkUrl)) {
      return const UpdateDownloadFailed(
        'URL de download do APK inválida ou não permitida.',
        kind: UpdateDownloadErrorKind.invalidUrl,
      );
    }

    File? ficheiroFinal;
    File? ficheiroPart;

    try {
      // Resolve o digest esperado (asset.digest ou fallback .apk.sha256).
      String? digestEsperado = info.apkSha256;
      if (digestEsperado == null) {
        final fallbackUrl = info.sha256FallbackUrl;
        if (fallbackUrl == null || !isAllowedUpdateUrl(fallbackUrl)) {
          return const UpdateDownloadFailed(
            'O release não tem um digest SHA-256 válido para o APK; '
            'instalação recusada por segurança.',
            kind: UpdateDownloadErrorKind.missingDigest,
          );
        }
        digestEsperado = await _obterDigestFallback(fallbackUrl, cancelToken);
      }

      final dir = await getTemporaryDirectory();
      final nomeFicheiro = buildTempApkFileName(
        versao: info.versao,
        buildNumber: info.buildNumber,
      );
      final caminhoFinal = p.join(dir.path, nomeFicheiro);
      final raiz = p.canonicalize(dir.path);
      if (!p.isWithin(raiz, p.canonicalize(caminhoFinal))) {
        return const UpdateDownloadFailed(
          'Nome de ficheiro temporário inválido.',
          kind: UpdateDownloadErrorKind.fileError,
        );
      }

      ficheiroFinal = File(caminhoFinal);
      ficheiroPart = File('$caminhoFinal.part');
      await _apagarSeguro(ficheiroFinal);
      await _apagarSeguro(ficheiroPart);

      _DownloadFailureException? ultimoErro;
      for (var tentativa = 1;
          tentativa <= _maxTentativasDownload;
          tentativa++) {
        if (cancelToken?.cancelado ?? false) {
          await _apagarSeguro(ficheiroPart);
          return const UpdateDownloadCancelled();
        }
        try {
          await _descarregarTentativa(
            info: info,
            digestEsperado: digestEsperado,
            ficheiroPart: ficheiroPart,
            noProgresso: noProgresso,
            cancelToken: cancelToken,
          );
          ultimoErro = null;
          break;
        } on _DownloadCancelledException {
          await _apagarSeguro(ficheiroPart);
          return const UpdateDownloadCancelled();
        } on _DownloadFailureException catch (e) {
          await _apagarSeguro(ficheiroPart);
          ultimoErro = e;
          if (!e.transient || tentativa >= _maxTentativasDownload) {
            return _falhaDownload(e);
          }
          await _esperarOuCancelar(
            Duration(milliseconds: 1000 * tentativa),
            cancelToken,
          );
          if (cancelToken?.cancelado ?? false) {
            await _apagarSeguro(ficheiroPart);
            return const UpdateDownloadCancelled();
          }
        } catch (e) {
          await _apagarSeguro(ficheiroPart);
          return UpdateDownloadFailed(
            'Erro inesperado ao descarregar a atualização: $e',
          );
        }
      }
      if (ultimoErro != null) {
        return _falhaDownload(ultimoErro);
      }

      // Só depois de verificar o digest é que o ficheiro passa a .apk.
      try {
        if (await ficheiroFinal.exists()) {
          await ficheiroFinal.delete();
        }
        await ficheiroPart.rename(ficheiroFinal.path);
      } catch (e) {
        await _apagarSeguro(ficheiroPart);
        await _apagarSeguro(ficheiroFinal);
        return UpdateDownloadFailed(
          'Não foi possível preparar o ficheiro da atualização: $e',
          kind: UpdateDownloadErrorKind.fileError,
        );
      }

      try {
        final resultado = await OpenFilex.open(ficheiroFinal.path);
        if (resultado.type == ResultType.done) {
          return UpdateDownloadInstallerOpened(ficheiroFinal.path);
        }
        await _apagarSeguro(ficheiroFinal);
        if (resultado.type == ResultType.permissionDenied) {
          return const UpdateDownloadFailed(
            'Permissão negada para instalar a atualização. Ativa a opção '
            '"Instalar apps desconhecidas" para a app O Meu Saldo nas '
            'definições do Android e tenta novamente.',
            kind: UpdateDownloadErrorKind.installFailed,
          );
        }
        return UpdateDownloadFailed(
          'Não foi possível abrir o instalador de atualizações: '
          '${resultado.message}',
          kind: UpdateDownloadErrorKind.installFailed,
        );
      } catch (e) {
        await _apagarSeguro(ficheiroFinal);
        return UpdateDownloadFailed(
          'Não foi possível abrir o instalador de atualizações: $e',
          kind: UpdateDownloadErrorKind.installFailed,
        );
      }
    } on _DownloadCancelledException {
      await _apagarSeguro(ficheiroPart);
      return const UpdateDownloadCancelled();
    } on _DownloadFailureException catch (e) {
      await _apagarSeguro(ficheiroPart);
      return _falhaDownload(e);
    } catch (e) {
      await _apagarSeguro(ficheiroPart);
      return UpdateDownloadFailed(
        'Erro ao preparar o download da atualização: $e',
      );
    }
  }

  static UpdateDownloadFailed _falhaDownload(_DownloadFailureException e) {
    return UpdateDownloadFailed(
      e.message,
      kind: e.kind,
      statusCode: e.statusCode,
    );
  }

  static Future<String> _obterDigestFallback(
    String url,
    UpdateCancelToken? cancelToken,
  ) async {
    if (cancelToken?.cancelado ?? false) {
      throw const _DownloadCancelledException();
    }
    final uri = Uri.parse(url);
    final cabecalhos = <String, String>{
      'Accept': uri.host.toLowerCase() == 'api.github.com'
          ? 'application/octet-stream'
          : 'text/plain',
      'User-Agent': _userAgent,
    };
    try {
      final resposta =
          await _cliente.get(uri, headers: cabecalhos).timeout(_timeoutPedido);
      if (resposta.statusCode != 200) {
        final transitorio = _statusTransitorio(resposta.statusCode);
        throw _DownloadFailureException(
          'Não foi possível obter o ficheiro .sha256 do APK '
          '(HTTP ${resposta.statusCode}).',
          kind: transitorio
              ? UpdateDownloadErrorKind.network
              : UpdateDownloadErrorKind.httpError,
          statusCode: resposta.statusCode,
          transient: transitorio,
        );
      }
      if (resposta.bodyBytes.length > 4096) {
        throw const _DownloadFailureException(
          'O ficheiro .sha256 do APK tem um tamanho inesperado.',
          kind: UpdateDownloadErrorKind.missingDigest,
        );
      }
      final digest = parseSha256SumFile(
        utf8.decode(resposta.bodyBytes, allowMalformed: false),
      );
      if (digest == null) {
        throw const _DownloadFailureException(
          'O ficheiro .sha256 do APK não contém um digest SHA-256 válido.',
          kind: UpdateDownloadErrorKind.missingDigest,
        );
      }
      return digest;
    } on _DownloadFailureException {
      rethrow;
    } on TimeoutException {
      throw const _DownloadFailureException(
        'Tempo esgotado ao obter o digest SHA-256 do APK.',
        kind: UpdateDownloadErrorKind.timeout,
        transient: true,
      );
    } on SocketException catch (e) {
      throw _DownloadFailureException(
        'Erro de rede ao obter o digest SHA-256: ${e.message}',
        kind: UpdateDownloadErrorKind.network,
        transient: true,
      );
    } on HandshakeException catch (e) {
      throw _DownloadFailureException(
        'Erro de ligação segura (TLS) ao obter o digest SHA-256: ${e.message}',
        kind: UpdateDownloadErrorKind.network,
        transient: true,
      );
    } on http.ClientException catch (e) {
      throw _DownloadFailureException(
        'Erro de rede ao obter o digest SHA-256: ${e.message}',
        kind: UpdateDownloadErrorKind.network,
        transient: true,
      );
    } on FormatException catch (e) {
      throw _DownloadFailureException(
        'Conteúdo inválido no ficheiro .sha256 do APK: ${e.message}',
        kind: UpdateDownloadErrorKind.missingDigest,
      );
    }
  }

  static Future<void> _descarregarTentativa({
    required AppUpdateInfo info,
    required String digestEsperado,
    required File ficheiroPart,
    required void Function(UpdateDownloadProgress progresso) noProgresso,
    UpdateCancelToken? cancelToken,
  }) async {
    if (cancelToken?.cancelado ?? false) {
      throw const _DownloadCancelledException();
    }

    final uri = Uri.parse(info.apkUrl);
    final pedido = http.Request('GET', uri);
    pedido.headers.addAll({
      'Accept': 'application/octet-stream',
      'User-Agent': _userAgent,
    });

    final http.StreamedResponse resposta;
    final envio = _cliente.send(pedido).timeout(_timeoutConexaoDownload);
    try {
      if (cancelToken != null) {
        final resultado = await Future.any<Object?>([
          envio,
          cancelToken.quandoCancelado
              .then<Object?>((_) => const _DownloadCancelledException()),
        ]);
        if (resultado is _DownloadCancelledException) {
          unawaited(envio.then<void>((resp) async {
            await _cancelarStream(resp.stream);
          }, onError: (Object _) {}));
          throw const _DownloadCancelledException();
        }
        resposta = resultado as http.StreamedResponse;
      } else {
        resposta = await envio;
      }
    } on TimeoutException {
      throw const _DownloadFailureException(
        'Tempo esgotado ao ligar ao servidor de download.',
        kind: UpdateDownloadErrorKind.timeout,
        transient: true,
      );
    } on SocketException catch (e) {
      throw _DownloadFailureException(
        'Erro de rede ao descarregar a atualização: ${e.message}',
        kind: UpdateDownloadErrorKind.network,
        transient: true,
      );
    } on HandshakeException catch (e) {
      throw _DownloadFailureException(
        'Erro de ligação segura (TLS) ao descarregar: ${e.message}',
        kind: UpdateDownloadErrorKind.network,
        transient: true,
      );
    } on http.ClientException catch (e) {
      throw _DownloadFailureException(
        'Erro de rede ao descarregar a atualização: ${e.message}',
        kind: UpdateDownloadErrorKind.network,
        transient: true,
      );
    }

    final status = resposta.statusCode;
    if (status != 200) {
      await _cancelarStream(resposta.stream);
      final transitorio = _statusTransitorio(status);
      if (status == 403) {
        throw const _DownloadFailureException(
          'Acesso negado ao descarregar a atualização (HTTP 403).',
          kind: UpdateDownloadErrorKind.httpError,
          statusCode: 403,
        );
      }
      if (status == 404) {
        throw const _DownloadFailureException(
          'O ficheiro da atualização já não está disponível (HTTP 404).',
          kind: UpdateDownloadErrorKind.httpError,
          statusCode: 404,
        );
      }
      throw _DownloadFailureException(
        'O servidor de atualizações respondeu com HTTP $status.',
        kind: transitorio
            ? UpdateDownloadErrorKind.network
            : UpdateDownloadErrorKind.httpError,
        statusCode: status,
        transient: transitorio,
      );
    }

    if (cancelToken?.cancelado ?? false) {
      await _cancelarStream(resposta.stream);
      throw const _DownloadCancelledException();
    }

    final contentLength = resposta.contentLength;
    final tamanhoEsperado =
        (info.apkSize != null && info.apkSize! > 0) ? info.apkSize : null;
    if (tamanhoEsperado != null &&
        contentLength != null &&
        contentLength != tamanhoEsperado) {
      await _cancelarStream(resposta.stream);
      throw _DownloadFailureException(
        'O tamanho anunciado do APK ($contentLength bytes) não corresponde '
        'ao esperado ($tamanhoEsperado bytes).',
        kind: UpdateDownloadErrorKind.sizeMismatch,
      );
    }

    final totalBytes = (contentLength != null && contentLength > 0)
        ? contentLength
        : tamanhoEsperado;
    final progressoDeterminado = totalBytes != null && totalBytes > 0;

    await _apagarSeguro(ficheiroPart);
    final sink = ficheiroPart.openWrite();
    final verificador = Sha256Verifier();
    var recebidos = 0;
    var sinkFechado = false;
    var ultimoEnvio = DateTime.fromMillisecondsSinceEpoch(0);
    int? ultimaPercentagem;
    final inicio = DateTime.now();

    try {
      noProgresso(
        UpdateDownloadProgress(
          percentagem: progressoDeterminado ? 0 : null,
          bytesRecebidos: 0,
          totalBytes: totalBytes,
        ),
      );

      final iterator = StreamIterator<List<int>>(
        resposta.stream.timeout(_timeoutOciosoStream),
      );
      try {
        while (true) {
          if (cancelToken?.cancelado ?? false) {
            throw const _DownloadCancelledException();
          }
          if (DateTime.now().difference(inicio) > _timeoutTotalDownload) {
            throw const _DownloadFailureException(
              'O download da atualização excedeu o tempo máximo permitido.',
              kind: UpdateDownloadErrorKind.timeout,
            );
          }

          final bool temProximo;
          final moveNextFuture = iterator.moveNext();
          if (cancelToken != null) {
            final resultado = await Future.any<Object?>([
              moveNextFuture.then<Object?>((v) => v),
              cancelToken.quandoCancelado
                  .then<Object?>((_) => const _DownloadCancelledException()),
            ]);
            if (resultado is _DownloadCancelledException) {
              throw const _DownloadCancelledException();
            }
            temProximo = resultado as bool;
          } else {
            temProximo = await moveNextFuture;
          }
          if (!temProximo) break;
          if (cancelToken?.cancelado ?? false) {
            throw const _DownloadCancelledException();
          }

          final bloco = iterator.current;
          recebidos += bloco.length;
          if (tamanhoEsperado != null && recebidos > tamanhoEsperado) {
            throw const _DownloadFailureException(
              'O ficheiro recebido excede o tamanho esperado do APK.',
              kind: UpdateDownloadErrorKind.sizeMismatch,
            );
          }

          sink.add(bloco);
          verificador.add(bloco);

          final agora = DateTime.now();
          final percentagem = progressoDeterminado
              ? ((recebidos * 100) / totalBytes).clamp(0, 100).floor()
              : null;
          if (_deveEmitirProgresso(
            agora: agora,
            ultimoEnvio: ultimoEnvio,
            percentagem: percentagem,
            ultimaPercentagem: ultimaPercentagem,
          )) {
            ultimoEnvio = agora;
            ultimaPercentagem = percentagem;
            noProgresso(
              UpdateDownloadProgress(
                percentagem: percentagem,
                bytesRecebidos: recebidos,
                totalBytes: totalBytes,
              ),
            );
          }
        }
      } finally {
        await iterator.cancel();
      }

      await sink.flush();
      await sink.close();
      sinkFechado = true;
    } on TimeoutException {
      throw const _DownloadFailureException(
        'O download parou de receber dados (tempo esgotado).',
        kind: UpdateDownloadErrorKind.timeout,
        transient: true,
      );
    } on SocketException catch (e) {
      throw _DownloadFailureException(
        'Ligação interrompida durante o download: ${e.message}',
        kind: UpdateDownloadErrorKind.network,
        transient: true,
      );
    } on HttpException catch (e) {
      throw _DownloadFailureException(
        'Erro de comunicação durante o download: ${e.message}',
        kind: UpdateDownloadErrorKind.network,
        transient: true,
      );
    } on http.ClientException catch (e) {
      throw _DownloadFailureException(
        'Erro de rede durante o download: ${e.message}',
        kind: UpdateDownloadErrorKind.network,
        transient: true,
      );
    } finally {
      if (!sinkFechado) {
        try {
          await sink.close();
        } catch (e) {
          debugPrint('Falha ao fechar o ficheiro temporário: $e');
        }
      }
    }

    if (recebidos == 0) {
      throw const _DownloadFailureException(
        'O ficheiro da atualização está vazio.',
        kind: UpdateDownloadErrorKind.sizeMismatch,
      );
    }
    if (tamanhoEsperado != null && recebidos != tamanhoEsperado) {
      throw _DownloadFailureException(
        'O tamanho do APK descarregado ($recebidos bytes) não corresponde '
        'ao esperado ($tamanhoEsperado bytes).',
        kind: UpdateDownloadErrorKind.sizeMismatch,
        transient: true,
      );
    }

    final digestObtido = verificador.close();
    if (!digestsMatch(digestEsperado, digestObtido)) {
      throw const _DownloadFailureException(
        'A verificação SHA-256 do APK falhou. O ficheiro pode estar '
        'corrompido ou adulterado; a instalação foi cancelada.',
        kind: UpdateDownloadErrorKind.digestMismatch,
      );
    }

    noProgresso(
      UpdateDownloadProgress(
        percentagem: progressoDeterminado ? 100 : null,
        bytesRecebidos: recebidos,
        totalBytes: totalBytes,
      ),
    );
  }

  static bool _deveEmitirProgresso({
    required DateTime agora,
    required DateTime ultimoEnvio,
    required int? percentagem,
    required int? ultimaPercentagem,
  }) {
    if (agora.difference(ultimoEnvio) >= _intervaloMinimoProgresso) {
      return true;
    }
    if (percentagem != null &&
        percentagem != ultimaPercentagem &&
        (percentagem - (ultimaPercentagem ?? -1)).abs() >= 2) {
      return true;
    }
    return false;
  }

  static bool _statusTransitorio(int status) {
    return status == 408 || status == 429 || (status >= 500 && status < 600);
  }

  static Future<void> _esperarOuCancelar(
    Duration espera,
    UpdateCancelToken? token,
  ) async {
    if (token == null) {
      await Future<void>.delayed(espera);
      return;
    }
    if (token.cancelado) return;
    await Future.any<void>([
      Future<void>.delayed(espera),
      token.quandoCancelado,
    ]);
  }

  static Future<void> _cancelarStream(Stream<List<int>> stream) async {
    try {
      final sub = stream.listen((_) {}, onError: (Object _) {});
      await sub.cancel();
    } catch (e) {
      debugPrint('Falha ao cancelar stream de resposta: $e');
    }
  }

  static Future<void> _apagarSeguro(File? ficheiro) async {
    if (ficheiro == null) return;
    try {
      if (await ficheiro.exists()) {
        await ficheiro.delete();
      }
    } catch (e) {
      debugPrint(
        'Não foi possível apagar o ficheiro temporário ${ficheiro.path}: $e',
      );
    }
  }
}
