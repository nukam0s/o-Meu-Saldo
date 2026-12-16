import 'package:app_fina/models/app_version.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pub_semver/pub_semver.dart';

void main() {
  group('UpdateVersion.parseTag', () {
    test('faz parse de tag estável com prefixo v', () {
      final v = UpdateVersion.parseTag('v1.0.5');
      expect(v.version, Version(1, 0, 5));
      expect(v.buildNumber, 0);
      expect(v.versaoBase, '1.0.5');
    });

    test('faz parse de tag sem prefixo v', () {
      final v = UpdateVersion.parseTag('1.2.10');
      expect(v.version, Version(1, 2, 10));
      expect(v.buildNumber, 0);
    });

    test('extrai build number de v1.0.5+7', () {
      final v = UpdateVersion.parseTag('v1.0.5+7');
      expect(v.version.major, 1);
      expect(v.version.minor, 0);
      expect(v.version.patch, 5);
      expect(v.buildNumber, 7);
      expect(v.versaoBase, '1.0.5');
    });

    test('suporta pré-release e build metadata', () {
      final v = UpdateVersion.parseTag('v2.1.0-beta.2+15');
      expect(v.version.isPreRelease, isTrue);
      expect(v.versaoBase, '2.1.0-beta.2');
      expect(v.buildNumber, 15);
    });

    test('build metadata não numérico resulta em build 0', () {
      final v = UpdateVersion.parseTag('1.2.3+sha.abc');
      expect(v.version.major, 1);
      expect(v.version.minor, 2);
      expect(v.version.patch, 3);
      expect(v.versaoBase, '1.2.3');
      expect(v.buildNumber, 0);
    });

    test('rejeita tags/versões inválidas', () {
      const invalidas = [
        '',
        '   ',
        'v',
        'abc',
        '1.0',
        '1.2.3.4',
        'v1.2.3-',
        'v1',
        'versão',
      ];
      for (final raw in invalidas) {
        expect(
          () => UpdateVersion.parseTag(raw),
          throwsA(isA<VersionParseException>()),
          reason: 'Tag devia ser inválida: "$raw"',
        );
      }
    });
  });

  group('UpdateVersion.parseLocal', () {
    test('faz parse de version + buildNumber do PackageInfo', () {
      final v = UpdateVersion.parseLocal('1.0.0', '1');
      expect(v.version, Version(1, 0, 0));
      expect(v.buildNumber, 1);
      expect(v.versaoBase, '1.0.0');
    });

    test('buildNumber vazio usa metadados de build ou 0', () {
      expect(UpdateVersion.parseLocal('1.0.0', '').buildNumber, 0);
      expect(UpdateVersion.parseLocal('1.0.0+4', '').buildNumber, 4);
    });

    test('versão local inválida lança erro (não assume 0)', () {
      expect(
        () => UpdateVersion.parseLocal('abc', '1'),
        throwsA(isA<VersionParseException>()),
      );
      expect(
        () => UpdateVersion.parseLocal('1.0', '1'),
        throwsA(isA<VersionParseException>()),
      );
      expect(
        () => UpdateVersion.parseLocal('', '1'),
        throwsA(isA<VersionParseException>()),
      );
    });

    test('buildNumber local inválido lança erro', () {
      expect(
        () => UpdateVersion.parseLocal('1.0.0', 'abc'),
        throwsA(isA<VersionParseException>()),
      );
      expect(
        () => UpdateVersion.parseLocal('1.0.0', '-1'),
        throwsA(isA<VersionParseException>()),
      );
    });
  });

  group('UpdateVersion.comparar / remotaMaisRecente', () {
    AppVersion v(String tag) => UpdateVersion.parseTag(tag);

    test('compara major.minor.patch corretamente', () {
      expect(UpdateVersion.comparar(v('v1.2.10'), v('v1.2.9')), greaterThan(0));
      expect(UpdateVersion.comparar(v('v1.2.9'), v('v1.2.10')), lessThan(0));
      expect(UpdateVersion.comparar(v('v1.2.3'), v('v1.2.3')), 0);
      expect(UpdateVersion.comparar(v('v2.0.0'), v('v1.9.9')), greaterThan(0));
    });

    test('pré-release é anterior à versão estável', () {
      expect(
        UpdateVersion.comparar(v('v1.0.5-beta'), v('v1.0.5')),
        lessThan(0),
      );
      expect(
        UpdateVersion.comparar(v('v1.0.5'), v('v1.0.5-beta')),
        greaterThan(0),
      );
      expect(
        UpdateVersion.comparar(v('v1.0.5-beta.2'), v('v1.0.5-beta.1')),
        greaterThan(0),
      );
    });

    test('mesmo core: decide pelo build number', () {
      expect(UpdateVersion.comparar(v('v1.0.5+7'), v('v1.0.5+6')), greaterThan(0));
      expect(UpdateVersion.comparar(v('v1.0.5+6'), v('v1.0.5+7')), lessThan(0));
      expect(UpdateVersion.comparar(v('v1.0.5+7'), v('v1.0.5+7')), 0);
    });

    test('desempata por build number mesmo com build metadata semver', () {
      final remota = v('v1.0.5+3');
      final local = v('v1.0.5+7');
      expect(UpdateVersion.comparar(remota, local), lessThan(0));
    });

    test('remotaMaisRecente cobre cenários comuns', () {
      expect(
        UpdateVersion.remotaMaisRecente(
          local: UpdateVersion.parseLocal('1.0.0', '1'),
          remota: v('v1.0.1'),
        ),
        isTrue,
      );
      expect(
        UpdateVersion.remotaMaisRecente(
          local: UpdateVersion.parseLocal('1.0.0', '1'),
          remota: v('v1.0.0+2'),
        ),
        isTrue,
      );
      expect(
        UpdateVersion.remotaMaisRecente(
          local: UpdateVersion.parseLocal('1.0.0', '1'),
          remota: v('v1.0.0+1'),
        ),
        isFalse,
      );
      expect(
        UpdateVersion.remotaMaisRecente(
          local: UpdateVersion.parseLocal('1.0.0', '1'),
          remota: v('v1.0.0'),
        ),
        isFalse,
      );
      expect(
        UpdateVersion.remotaMaisRecente(
          local: UpdateVersion.parseLocal('1.0.0', '99'),
          remota: v('v1.0.1'),
        ),
        isTrue,
      );
      expect(
        UpdateVersion.remotaMaisRecente(
          local: UpdateVersion.parseLocal('1.0.5', '2'),
          remota: v('v1.0.5-beta.1+9'),
        ),
        isFalse,
      );
    });
  });
}
