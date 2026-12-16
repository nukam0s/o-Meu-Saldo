import 'dart:convert';

import 'package:app_fina/models/app_update_info.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _releaseJson({
  Object? tagName = 'v1.2.0+3',
  Object? body = 'Novidades desta versão',
  Object? htmlUrl =
      'https://github.com/nukam0s/o-Meu-Saldo/releases/tag/v1.2.0%2B3',
  Object? publishedAt = '2026-01-02T03:04:05Z',
  Object? assets,
}) {
  return {
    'tag_name': tagName,
    'body': body,
    'html_url': htmlUrl,
    'published_at': publishedAt,
    'assets': assets ??
        [
          {
            'id': 11,
            'name': 'README.txt',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1.2.0/README.txt',
          },
          {
            'id': 42,
            'name': 'app-release.apk',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1.2.0/app-release.apk',
            'digest': 'sha256:${'a' * 64}',
            'size': 12345,
          },
        ],
  };
}

AppUpdateInfo _sucesso(ReleaseParseResult result) {
  expect(result, isA<ReleaseParseSuccess>());
  return (result as ReleaseParseSuccess).info;
}

ReleaseParseFailure _falha(ReleaseParseResult result) {
  expect(result, isA<ReleaseParseFailure>());
  return result as ReleaseParseFailure;
}

void main() {
  group('AppUpdateInfo.parseGitHubJson (sucesso)', () {
    test('faz parse de todos os campos e valida o asset APK', () {
      final info = _sucesso(
        AppUpdateInfo.parseGitHubJson(_releaseJson()),
      );

      expect(info.tagName, 'v1.2.0+3');
      expect(info.versao, '1.2.0');
      expect(info.buildNumber, 3);
      expect(info.changelog, 'Novidades desta versão');
      expect(
        info.releaseUrl,
        'https://github.com/nukam0s/o-Meu-Saldo/releases/tag/v1.2.0%2B3',
      );
      expect(info.assetId, 42);
      expect(info.assetName, 'app-release.apk');
      expect(
        info.browserDownloadUrl,
        'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1.2.0/app-release.apk',
      );
      expect(
        info.apkUrl,
        'https://api.github.com/repos/nukam0s/o-Meu-Saldo/releases/assets/42',
      );
      expect(info.apkSha256, 'a' * 64);
      expect(info.sha256FallbackUrl, isNull);
      expect(info.apkSize, 12345);
      expect(info.publicadaEm, isNotNull);
      expect(info.chaveVersao, '1.2.0+3');
    });

    test('escolhe o primeiro asset terminado em .apk', () {
      final json = _releaseJson(
        assets: [
          {
            'id': 1,
            'name': 'notas.txt',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/notas.txt',
          },
          {
            'id': 2,
            'name': 'primeiro.apk',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/primeiro.apk',
            'digest': 'sha256:${'b' * 64}',
            'size': 100,
          },
          {
            'id': 3,
            'name': 'segundo.apk',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/segundo.apk',
            'digest': 'sha256:${'c' * 64}',
            'size': 200,
          },
        ],
      );

      final info = _sucesso(AppUpdateInfo.parseGitHubJson(json));
      expect(info.assetId, 2);
      expect(info.assetName, 'primeiro.apk');
      expect(info.apkSha256, 'b' * 64);
    });

    test('normaliza digest para minúsculas', () {
      final json = _releaseJson(
        assets: [
          {
            'id': 42,
            'name': 'app.apk',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/app.apk',
            'digest': 'sha256:${'A' * 64}',
          },
        ],
      );
      final info = _sucesso(AppUpdateInfo.parseGitHubJson(json));
      expect(info.apkSha256, 'a' * 64);
      expect(info.apkSize, isNull);
      expect(info.sha256FallbackUrl, isNull);
    });

    test('sem digest usa asset irmão .apk.sha256 como fallback', () {
      final json = _releaseJson(
        assets: [
          {
            'id': 42,
            'name': 'app-release.apk',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/app-release.apk',
            'digest': null,
            'size': 500,
          },
          {
            'id': 43,
            'name': 'app-release.apk.sha256',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/app-release.apk.sha256',
            'size': 70,
          },
        ],
      );
      final info = _sucesso(AppUpdateInfo.parseGitHubJson(json));
      expect(info.apkSha256, isNull);
      expect(
        info.sha256FallbackUrl,
        'https://api.github.com/repos/nukam0s/o-Meu-Saldo/releases/assets/43',
      );
    });

    test('faz parse do corpo JSON cru', () {
      final body = jsonEncode(_releaseJson());
      final info = _sucesso(AppUpdateInfo.parseGitHubResponseBody(body));
      expect(info.versao, '1.2.0');
      expect(info.buildNumber, 3);
    });
  });

  group('AppUpdateInfo.parseGitHubJson (rejeições)', () {
    test('JSON malformado é erro de parse', () {
      expect(
        _falha(AppUpdateInfo.parseGitHubResponseBody('{isto não é json')).kind,
        ReleaseParseErrorKind.invalidJson,
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubResponseBody('')).kind,
        ReleaseParseErrorKind.invalidJson,
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubResponseBody('[]')).kind,
        ReleaseParseErrorKind.invalidJson,
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(null)).kind,
        ReleaseParseErrorKind.invalidJson,
      );
    });

    test('tag_name ausente/inválida', () {
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(_releaseJson(tagName: null))).kind,
        ReleaseParseErrorKind.invalidTag,
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(_releaseJson(tagName: ''))).kind,
        ReleaseParseErrorKind.invalidTag,
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(_releaseJson(tagName: 'v1.0'))).kind,
        ReleaseParseErrorKind.invalidVersion,
      );
    });

    test('assets ausentes ou sem APK', () {
      expect(
        _falha(
          AppUpdateInfo.parseGitHubJson(
            _releaseJson(assets: [
              {
                'id': 1,
                'name': 'notas.txt',
                'browser_download_url':
                    'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/notas.txt',
              },
            ]),
          ),
        ).kind,
        ReleaseParseErrorKind.missingApkAsset,
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(_releaseJson(assets: 'x'))).kind,
        ReleaseParseErrorKind.missingApkAsset,
      );
    });

    test('APK sem digest e sem fallback é rejeitado', () {
      final json = _releaseJson(
        assets: [
          {
            'id': 42,
            'name': 'app-release.apk',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/app-release.apk',
            'digest': null,
            'size': 500,
          },
        ],
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(json)).kind,
        ReleaseParseErrorKind.missingDigest,
      );
    });

    test('digest mal formado é rejeitado', () {
      final json = _releaseJson(
        assets: [
          {
            'id': 42,
            'name': 'app-release.apk',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/app-release.apk',
            'digest': 'sha256:1234',
            'size': 500,
          },
        ],
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(json)).kind,
        ReleaseParseErrorKind.invalidDigest,
      );
    });

    test('URLs não HTTPS ou hosts não permitidos são rejeitados', () {
      final naoHttps = _releaseJson(
        assets: [
          {
            'id': 42,
            'name': 'app.apk',
            'browser_download_url':
                'http://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/app.apk',
            'digest': 'sha256:${'a' * 64}',
          },
        ],
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(naoHttps)).kind,
        ReleaseParseErrorKind.invalidUrl,
      );

      final hostErrado = _releaseJson(
        assets: [
          {
            'id': 42,
            'name': 'app.apk',
            'browser_download_url':
                'https://evil.example.com/app.apk',
            'digest': 'sha256:${'a' * 64}',
          },
        ],
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(hostErrado)).kind,
        ReleaseParseErrorKind.invalidUrl,
      );

      final releaseUrlInvalida = _releaseJson(
        htmlUrl: 'https://evil.example.com/release',
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(releaseUrlInvalida)).kind,
        ReleaseParseErrorKind.invalidUrl,
      );
    });

    test('asset APK com id/size inválidos é rejeitado', () {
      final semId = _releaseJson(
        assets: [
          {
            'name': 'app.apk',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/app.apk',
            'digest': 'sha256:${'a' * 64}',
          },
        ],
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(semId)).kind,
        ReleaseParseErrorKind.invalidApkAsset,
      );

      final sizeZero = _releaseJson(
        assets: [
          {
            'id': 42,
            'name': 'app.apk',
            'browser_download_url':
                'https://github.com/nukam0s/o-Meu-Saldo/releases/download/v1/app.apk',
            'digest': 'sha256:${'a' * 64}',
            'size': 0,
          },
        ],
      );
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(sizeZero)).kind,
        ReleaseParseErrorKind.invalidApkAsset,
      );
    });

    test('campos com tipos inesperados são rejeitados defensivamente', () {
      final bodyInvalido = _releaseJson(body: 123);
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(bodyInvalido)).kind,
        ReleaseParseErrorKind.invalidField,
      );
      final dataInvalida = _releaseJson(publishedAt: 123);
      expect(
        _falha(AppUpdateInfo.parseGitHubJson(dataInvalida)).kind,
        ReleaseParseErrorKind.invalidField,
      );
    });
  });
}
