import 'dart:convert';

import '../utils/update_security.dart';
import 'app_version.dart';

/// Dono do repositório público de releases.
const String kAtualizacaoOwner = 'nukam0s';

/// Nome do repositório público de releases.
const String kAtualizacaoRepo = 'o-Meu-Saldo';

/// Base da API de releases do GitHub.
const String kAtualizacaoApiBase =
    'https://api.github.com/repos/$kAtualizacaoOwner/$kAtualizacaoRepo';

enum ReleaseParseErrorKind {
  invalidJson,
  invalidTag,
  invalidVersion,
  invalidField,
  missingApkAsset,
  invalidApkAsset,
  invalidUrl,
  missingDigest,
  invalidDigest,
}

sealed class ReleaseParseResult {
  const ReleaseParseResult();
}

class ReleaseParseSuccess extends ReleaseParseResult {
  final AppUpdateInfo info;

  const ReleaseParseSuccess(this.info);
}

class ReleaseParseFailure extends ReleaseParseResult {
  final ReleaseParseErrorKind kind;
  final String message;

  const ReleaseParseFailure(this.kind, this.message);
}

/// Informação sobre uma atualização disponível, extraída do GitHub Release.
class AppUpdateInfo {
  /// Tag original do release (ex.: `v1.0.5+7`).
  final String tagName;

  /// Versão semântica + build number já validados.
  final AppVersion versaoApp;

  /// Texto do changelog do release.
  final String changelog;

  /// URL HTTPS da página do release (`html_url`).
  final String releaseUrl;

  /// ID do asset APK na API do GitHub.
  final int assetId;

  /// Nome original do asset APK.
  final String assetName;

  /// URL `browser_download_url` do asset APK (validada).
  final String browserDownloadUrl;

  /// URL preferida para download: endpoint da API do asset
  /// (`/releases/assets/<id>`) com `Accept: application/octet-stream`.
  final String apkUrl;

  /// Digest SHA-256 esperado (hex minúsculo de 64 caracteres) ou `null`
  /// quando o release só disponibiliza o asset irmão `.apk.sha256`.
  final String? apkSha256;

  /// URL da API para o asset irmão `.apk.sha256`, quando usado como fallback.
  final String? sha256FallbackUrl;

  /// Tamanho esperado do APK em bytes, se indicado pelo GitHub.
  final int? apkSize;

  /// Data de publicação do release, se disponível.
  final DateTime? publicadaEm;

  const AppUpdateInfo({
    required this.tagName,
    required this.versaoApp,
    required this.changelog,
    required this.releaseUrl,
    required this.assetId,
    required this.assetName,
    required this.browserDownloadUrl,
    required this.apkUrl,
    required this.apkSha256,
    required this.sha256FallbackUrl,
    required this.apkSize,
    required this.publicadaEm,
  });

  /// Versão a mostrar ao utilizador (sem build metadata).
  String get versao => versaoApp.versaoBase;

  /// Build number (versionCode) do release.
  int get buildNumber => versaoApp.buildNumber;

  /// Identificador único para a funcionalidade "ignorar esta versão".
  String get chaveVersao => '${versaoApp.versaoBase}+${versaoApp.buildNumber}';

  /// Faz o parse do corpo JSON devolvido pela API do GitHub.
  static ReleaseParseResult parseGitHubResponseBody(String body) {
    if (body.trim().isEmpty) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.invalidJson,
        'Resposta vazia do GitHub.',
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (e) {
      return ReleaseParseFailure(
        ReleaseParseErrorKind.invalidJson,
        'Resposta JSON inválida do GitHub: ${e.message}',
      );
    }
    return parseGitHubJson(decoded);
  }

  /// Faz o parse e validação defensiva do JSON de um release do GitHub.
  ///
  /// Nunca lança exceções para dados mal formados: devolve sempre um
  /// [ReleaseParseSuccess] ou [ReleaseParseFailure] com a razão.
  static ReleaseParseResult parseGitHubJson(Object? json) {
    if (json is! Map) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.invalidJson,
        'A resposta do GitHub não é um objeto JSON válido.',
      );
    }
    final map = _asStringMap(json);
    if (map == null) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.invalidJson,
        'A resposta do GitHub não é um objeto JSON válido.',
      );
    }

    final tagRaw = map['tag_name'];
    if (tagRaw is! String || tagRaw.trim().isEmpty) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.invalidTag,
        'O release não contém uma tag_name válida.',
      );
    }
    final AppVersion appVersion;
    try {
      appVersion = UpdateVersion.parseTag(tagRaw);
    } on VersionParseException catch (e) {
      return ReleaseParseFailure(ReleaseParseErrorKind.invalidVersion, e.message);
    }

    final bodyRaw = map['body'];
    if (bodyRaw != null && bodyRaw is! String) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.invalidField,
        'O campo body do release é inválido.',
      );
    }
    final changelog = (bodyRaw as String?) ?? '';

    final htmlUrlRaw = map['html_url'];
    if (htmlUrlRaw is! String || !isAllowedUpdateUrl(htmlUrlRaw)) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.invalidUrl,
        'A URL do release (html_url) é inválida ou não permitida.',
      );
    }
    final releaseUrl = htmlUrlRaw;

    DateTime? publicadaEm;
    final pubRaw = map['published_at'];
    if (pubRaw != null) {
      if (pubRaw is! String) {
        return const ReleaseParseFailure(
          ReleaseParseErrorKind.invalidField,
          'O campo published_at do release é inválido.',
        );
      }
      publicadaEm = DateTime.tryParse(pubRaw)?.toLocal();
    }

    final assetsRaw = map['assets'];
    if (assetsRaw is! List) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.missingApkAsset,
        'O release não contém uma lista de assets válida.',
      );
    }

    // Procura o primeiro asset terminado em .apk.
    Map<String, dynamic>? apkAsset;
    for (final assetRaw in assetsRaw) {
      final asset = _asStringMap(assetRaw);
      if (asset == null) continue;
      final nome = asset['name'];
      if (nome is String && nome.toLowerCase().endsWith('.apk')) {
        apkAsset = asset;
        break;
      }
    }
    if (apkAsset == null) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.missingApkAsset,
        'O release não contém nenhum ficheiro .apk.',
      );
    }

    final nomeRaw = apkAsset['name'];
    if (nomeRaw is! String || nomeRaw.trim().isEmpty) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.invalidApkAsset,
        'O asset APK não tem um nome válido.',
      );
    }
    final assetName = nomeRaw.trim();

    final idRaw = apkAsset['id'];
    if (idRaw is! int || idRaw <= 0) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.invalidApkAsset,
        'O asset APK não tem um id válido.',
      );
    }
    final assetId = idRaw;

    final browserUrlRaw = apkAsset['browser_download_url'];
    if (browserUrlRaw is! String || !isAllowedUpdateUrl(browserUrlRaw)) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.invalidUrl,
        'A URL de download do APK é inválida ou não permitida.',
      );
    }
    final browserDownloadUrl = browserUrlRaw;

    int? apkSize;
    final sizeRaw = apkAsset['size'];
    if (sizeRaw != null) {
      if (sizeRaw is! int || sizeRaw <= 0) {
        return const ReleaseParseFailure(
          ReleaseParseErrorKind.invalidApkAsset,
          'O tamanho do asset APK é inválido.',
        );
      }
      apkSize = sizeRaw;
    }

    String? apkSha256;
    final digestRaw = apkAsset['digest'];
    if (digestRaw != null) {
      if (digestRaw is! String) {
        return const ReleaseParseFailure(
          ReleaseParseErrorKind.invalidDigest,
          'O digest do APK é inválido.',
        );
      }
      apkSha256 = parseSha256Digest(digestRaw);
      if (apkSha256 == null) {
        return const ReleaseParseFailure(
          ReleaseParseErrorKind.invalidDigest,
          'O digest do APK não está no formato sha256:<hex>.',
        );
      }
    }

    String? sha256FallbackUrl;
    if (apkSha256 == null) {
      // Fallback opcional: asset irmão `<nome>.apk.sha256`.
      final nomeFallback = '${assetName.toLowerCase()}.sha256';
      for (final assetRaw in assetsRaw) {
        final asset = _asStringMap(assetRaw);
        if (asset == null) continue;
        final nome = asset['name'];
        if (nome is! String || nome.toLowerCase() != nomeFallback) continue;

        final fallbackId = asset['id'];
        final fallbackBrowserUrl = asset['browser_download_url'];
        if (fallbackId is! int ||
            fallbackId <= 0 ||
            fallbackBrowserUrl is! String ||
            !isAllowedUpdateUrl(fallbackBrowserUrl)) {
          return const ReleaseParseFailure(
            ReleaseParseErrorKind.invalidUrl,
            'O asset .sha256 do APK tem dados inválidos.',
          );
        }
        sha256FallbackUrl =
            '$kAtualizacaoApiBase/releases/assets/$fallbackId';
        break;
      }
      if (sha256FallbackUrl == null) {
        return const ReleaseParseFailure(
          ReleaseParseErrorKind.missingDigest,
          'O APK do release não tem digest SHA-256; a atualização foi '
          'rejeitada por segurança.',
        );
      }
    }

    final apkApiUrl = '$kAtualizacaoApiBase/releases/assets/$assetId';
    if (!isAllowedUpdateUrl(apkApiUrl)) {
      return const ReleaseParseFailure(
        ReleaseParseErrorKind.invalidUrl,
        'Não foi possível construir uma URL de download válida para o APK.',
      );
    }

    return ReleaseParseSuccess(
      AppUpdateInfo(
        tagName: tagRaw.trim(),
        versaoApp: appVersion,
        changelog: changelog,
        releaseUrl: releaseUrl,
        assetId: assetId,
        assetName: assetName,
        browserDownloadUrl: browserDownloadUrl,
        apkUrl: apkApiUrl,
        apkSha256: apkSha256,
        sha256FallbackUrl: sha256FallbackUrl,
        apkSize: apkSize,
        publicadaEm: publicadaEm,
      ),
    );
  }

  static Map<String, dynamic>? _asStringMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      final out = <String, dynamic>{};
      for (final entry in value.entries) {
        final key = entry.key;
        if (key is String) out[key] = entry.value;
      }
      return out;
    }
    return null;
  }
}
