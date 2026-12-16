import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Hosts permitidos para metadados e ficheiros de atualização.
const Set<String> kAllowedUpdateHosts = {
  'github.com',
  'api.github.com',
  'objects.githubusercontent.com',
};

/// Valida que [rawUrl] é uma URL absoluta HTTPS para um host permitido.
///
/// Rejeita esquemas diferentes de `https`, credenciais no URL, portas
/// diferentes de 443 e hosts fora da lista permitida.
bool isAllowedUpdateUrl(String? rawUrl) {
  if (rawUrl == null) return false;
  final uri = Uri.tryParse(rawUrl);
  if (uri == null) return false;
  if (!uri.isAbsolute) return false;
  if (uri.scheme.toLowerCase() != 'https') return false;
  if (uri.host.isEmpty) return false;
  if (uri.userInfo.isNotEmpty) return false;
  if (uri.hasPort && uri.port != 443) return false;
  return kAllowedUpdateHosts.contains(uri.host.toLowerCase());
}

/// Faz parse de um digest de asset do GitHub no formato `sha256:<64 hex>`.
///
/// Devolve o hex em minúsculas ou `null` se estiver ausente/mal formado.
String? parseSha256Digest(Object? digest) {
  if (digest is! String) return null;
  final match = RegExp(r'^sha256:([0-9a-fA-F]{64})$').firstMatch(digest.trim());
  return match?.group(1)?.toLowerCase();
}

/// Faz parse do conteúdo de um ficheiro `.sha256` (hex puro ou formato
/// `sha256sum`: `<hex>  <nome-do-ficheiro>`).
String? parseSha256SumFile(String content) {
  final tokens = content.trim().split(RegExp(r'\s+'));
  if (tokens.isEmpty) return null;
  final token = tokens.first;
  if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(token)) return null;
  return token.toLowerCase();
}

/// Sanitiza uma versão/tag para uso como componente de nome de ficheiro.
///
/// Apenas `[A-Za-z0-9._+-]` são permitidos; todos os outros caracteres
/// (incluindo separadores de caminho) são substituídos por `_`. Sequências
/// `..` são neutralizadas e nunca é devolvido um nome vazio.
String sanitizeVersionForFileName(String version) {
  final cleaned = version.trim().replaceAll(RegExp(r'[^A-Za-z0-9._+-]'), '_');
  final semTraversal = cleaned.replaceAll('..', '_');
  final semPrefixo = semTraversal.replaceFirst(RegExp(r'^[._-]+'), '');
  if (semPrefixo.isEmpty) return 'desconhecida';
  return semPrefixo;
}

/// Constrói um nome de ficheiro temporário seguro para o APK.
String buildTempApkFileName({required String versao, int? buildNumber}) {
  final safeVersion = sanitizeVersionForFileName(versao);
  final safeBuild =
      (buildNumber != null && buildNumber >= 0) ? '_$buildNumber' : '';
  return 'atualizacao_$safeVersion$safeBuild.apk';
}

/// Compara dois digests SHA-256 em hex em tempo constante.
bool digestsMatch(String expectedHex, String actualHex) {
  final a = expectedHex.toLowerCase();
  final b = actualHex.toLowerCase();
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

/// Calcula SHA-256 incrementalmente à medida que os blocos são recebidos.
class Sha256Verifier {
  Sha256Verifier() {
    _sink = sha256.startChunkedConversion(_digestSink);
  }

  final _DigestSink _digestSink = _DigestSink();
  late final ByteConversionSink _sink;
  bool _fechado = false;

  /// Adiciona um bloco de bytes ao cálculo do hash.
  void add(List<int> chunk) {
    if (_fechado) {
      throw StateError('O verificador SHA-256 já foi finalizado.');
    }
    _sink.add(chunk);
  }

  /// Finaliza o cálculo e devolve o hash em hex minúsculo.
  String close() {
    if (_fechado) {
      throw StateError('O verificador SHA-256 já foi finalizado.');
    }
    _fechado = true;
    _sink.close();
    final digest = _digestSink.value;
    if (digest == null) {
      throw StateError('Não foi possível calcular o SHA-256.');
    }
    return digest.toString().toLowerCase();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}
