import 'dart:convert';

import 'package:app_fina/utils/update_security.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isAllowedUpdateUrl', () {
    test('aceita URLs HTTPS nos hosts permitidos', () {
      expect(
        isAllowedUpdateUrl('https://github.com/nukam0s/o-Meu-Saldo/releases'),
        isTrue,
      );
      expect(
        isAllowedUpdateUrl('https://api.github.com/repos/nukam0s/o-Meu-Saldo/releases/assets/1'),
        isTrue,
      );
      expect(
        isAllowedUpdateUrl('https://objects.githubusercontent.com/github-production-release-asset/x'),
        isTrue,
      );
    });

    test('rejeita esquemas, hosts e formatos não permitidos', () {
      const invalidas = [
        'http://api.github.com/repos/nukam0s/o-Meu-Saldo/releases/latest',
        'ftp://github.com/ficheiro.apk',
        'javascript:alert(1)',
        'file:///etc/passwd',
        'https://evil.example.com/app.apk',
        'https://github.com.evil.com/app.apk',
        'https://raw.githubusercontent.com/nukam0s/o-Meu-Saldo/main/a.apk',
        'https://user:pass@github.com/app.apk',
        'https://github.com:8443/app.apk',
        '/releases/download/v1/app.apk',
        'app.apk',
        '',
      ];
      for (final url in invalidas) {
        expect(
          isAllowedUpdateUrl(url),
          isFalse,
          reason: 'URL devia ser rejeitada: "$url"',
        );
      }
      expect(isAllowedUpdateUrl(null), isFalse);
    });
  });

  group('digests SHA-256', () {
    final hex = 'a' * 64;

    test('parseSha256Digest aceita formato sha256:<hex>', () {
      expect(parseSha256Digest('sha256:$hex'), hex);
      expect(parseSha256Digest('sha256:${'A' * 64}'), hex);
      expect(parseSha256Digest('  sha256:$hex  '), hex);
    });

    test('parseSha256Digest rejeita formatos inválidos', () {
      expect(parseSha256Digest(null), isNull);
      expect(parseSha256Digest(''), isNull);
      expect(parseSha256Digest('sha256:1234'), isNull);
      expect(parseSha256Digest('sha256:${'g' * 64}'), isNull);
      expect(parseSha256Digest('md5:$hex'), isNull);
      expect(parseSha256Digest(123), isNull);
      expect(parseSha256Digest(hex), isNull);
    });

    test('parseSha256SumFile aceita hex puro e formato sha256sum', () {
      expect(parseSha256SumFile(hex), hex);
      expect(parseSha256SumFile('${'B' * 64}  app-release.apk\n'), 'b' * 64);
      expect(parseSha256SumFile('  $hex *app-release.apk'), hex);
      expect(parseSha256SumFile('não é um hash'), isNull);
      expect(parseSha256SumFile(''), isNull);
    });

    test('digestsMatch compara em tempo constante (case-insensitive)', () {
      expect(digestsMatch(hex, 'A' * 64), isTrue);
      expect(digestsMatch(hex, 'b' * 64), isFalse);
      expect(digestsMatch(hex, 'a' * 63), isFalse);
    });
  });

  group('Sha256Verifier', () {
    test('calcula o SHA-256 conhecido de "abc"', () {
      final verifier = Sha256Verifier();
      verifier.add(utf8.encode('abc'));
      expect(
        verifier.close(),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('resultado é igual independentemente da divisão em blocos', () {
      final dados = utf8.encode('O Meu Saldo - atualização verificada');
      final inteiro = Sha256Verifier()..add(dados);
      final porPartes = Sha256Verifier();
      for (var i = 0; i < dados.length; i += 3) {
        final fim = (i + 3 > dados.length) ? dados.length : i + 3;
        porPartes.add(dados.sublist(i, fim));
      }
      expect(porPartes.close(), inteiro.close());
    });

    test('rejeita utilização depois de fechado', () {
      final verifier = Sha256Verifier()..add([1, 2, 3]);
      verifier.close();
      expect(() => verifier.add([4]), throwsStateError);
      expect(verifier.close, throwsStateError);
    });
  });

  group('sanitização de nomes de ficheiro', () {
    test('mantém versões seguras', () {
      expect(sanitizeVersionForFileName('1.0.5'), '1.0.5');
      expect(sanitizeVersionForFileName('1.0.5+7'), '1.0.5+7');
      expect(sanitizeVersionForFileName('v2.0.0-beta.1'), 'v2.0.0-beta.1');
    });

    test('neutraliza path traversal e caracteres perigosos', () {
      const entradas = [
        '../../etc/passwd',
        r'..\..\windows\system32\evil',
        '1.0.5/../../x',
        '1.0.5..',
        '..',
        '.',
        '///',
        'versão com espaços',
        'a;b&c|d',
      ];
      for (final entrada in entradas) {
        final seguro = sanitizeVersionForFileName(entrada);
        expect(seguro.contains('/'), isFalse, reason: 'Entrada: $entrada');
        expect(seguro.contains(r'\'), isFalse, reason: 'Entrada: $entrada');
        expect(seguro.contains('..'), isFalse, reason: 'Entrada: $entrada');
        expect(seguro.contains(' '), isFalse, reason: 'Entrada: $entrada');
        expect(seguro, isNotEmpty, reason: 'Entrada: $entrada');
      }
      expect(sanitizeVersionForFileName('../../etc/passwd'), 'etc_passwd');
      expect(sanitizeVersionForFileName(''), 'desconhecida');
      expect(sanitizeVersionForFileName('...'), 'desconhecida');
    });

    test('buildTempApkFileName usa nome fixo com versão sanitizada', () {
      final nome = buildTempApkFileName(
        versao: '../../1.0.5/evil',
        buildNumber: 7,
      );
      expect(nome.startsWith('atualizacao_'), isTrue);
      expect(nome.endsWith('_7.apk'), isTrue);
      expect(nome.contains('/'), isFalse);
      expect(nome.contains('..'), isFalse);

      expect(
        buildTempApkFileName(versao: '1.0.5', buildNumber: 7),
        'atualizacao_1.0.5_7.apk',
      );
    });
  });
}
