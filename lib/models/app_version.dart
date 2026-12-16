import 'package:pub_semver/pub_semver.dart';

/// Erro de parsing de uma versão ou tag de release.
class VersionParseException implements Exception {
  final String message;

  const VersionParseException(this.message);

  @override
  String toString() => 'VersionParseException: $message';
}

/// Versão da aplicação: versão semântica + build number (versionCode).
class AppVersion {
  final Version version;
  final int buildNumber;

  const AppVersion({required this.version, required this.buildNumber});

  /// Versão sem metadados de build (ex.: `1.0.5` ou `1.0.5-beta.1`).
  String get versaoBase {
    final pre = version.preRelease.isNotEmpty
        ? version.preRelease.join('.')
        : null;
    return Version(
      version.major,
      version.minor,
      version.patch,
      pre: pre,
    ).toString();
  }

  @override
  String toString() => '$versaoBase+$buildNumber';
}

/// Parsing e comparação de versões (semver) usadas pelo auto-update.
class UpdateVersion {
  UpdateVersion._();

  static final RegExp _leadingV = RegExp(r'^[vV]');

  /// Faz parse de uma tag do GitHub (`v1.0.5`, `1.0.5`, `v1.0.5+7`,
  /// `v1.0.5-beta.1+7`). Lança [VersionParseException] para valores inválidos.
  static AppVersion parseTag(String rawTag) {
    final tag = rawTag.trim();
    if (tag.isEmpty) {
      throw const VersionParseException('Tag de versão vazia.');
    }
    final semV = tag.replaceFirst(_leadingV, '');
    if (semV.isEmpty) {
      throw VersionParseException('Tag de versão inválida: "$rawTag".');
    }
    final Version parsed;
    try {
      parsed = Version.parse(semV);
    } on FormatException catch (e) {
      throw VersionParseException('Versão inválida "$rawTag": ${e.message}');
    }
    return AppVersion(
      version: parsed,
      buildNumber: _extrairBuildNumber(parsed),
    );
  }

  /// Faz parse da versão local obtida via `package_info_plus`
  /// (`PackageInfo.version` + `PackageInfo.buildNumber`).
  static AppVersion parseLocal(String version, String buildNumber) {
    final rawVersion = version.trim();
    if (rawVersion.isEmpty) {
      throw const VersionParseException('Versão local vazia.');
    }
    final Version parsed;
    try {
      parsed = Version.parse(rawVersion.replaceFirst(_leadingV, ''));
    } on FormatException catch (e) {
      throw VersionParseException(
        'Versão local inválida "$version": ${e.message}',
      );
    }

    final rawBuild = buildNumber.trim();
    if (rawBuild.isEmpty) {
      // Algumas plataformas podem não devolver build number; usa o build
      // metadata da própria versão, se existir.
      return AppVersion(
        version: parsed,
        buildNumber: _extrairBuildNumber(parsed),
      );
    }

    final parsedBuild = int.tryParse(rawBuild);
    if (parsedBuild == null || parsedBuild < 0) {
      throw VersionParseException(
        'Build number local inválido: "$buildNumber".',
      );
    }
    return AppVersion(version: parsed, buildNumber: parsedBuild);
  }

  static int _extrairBuildNumber(Version version) {
    if (version.build.isEmpty) return 0;
    // Build metadata numérico simples (`1.0.5+7`) define o build number.
    if (version.build.length == 1 && version.build.first is int) {
      return version.build.first as int;
    }
    return 0;
  }

  /// Compara duas versões: primeiro major.minor.patch e pré-release (ignorando
  /// metadados de build semver), depois o build number.
  static int comparar(AppVersion a, AppVersion b) {
    final cmp = _semBuild(a.version).compareTo(_semBuild(b.version));
    if (cmp != 0) return cmp;
    return a.buildNumber.compareTo(b.buildNumber);
  }

  /// `true` se [remota] for mais recente do que [local].
  static bool remotaMaisRecente({
    required AppVersion local,
    required AppVersion remota,
  }) {
    return comparar(remota, local) > 0;
  }

  static Version _semBuild(Version v) {
    return Version(
      v.major,
      v.minor,
      v.patch,
      pre: v.preRelease.isNotEmpty ? v.preRelease.join('.') : null,
    );
  }
}
