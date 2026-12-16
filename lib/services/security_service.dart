import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import '../models/perfil.dart';
import 'profile_service.dart';

/// Segurança de perfis: PIN com hash salgado (SHA-256 iterado) e
/// lockout progressivo (1s, 2s, 4s ... cap 60s).
///
/// Nota: o PIN é proteção de conveniência contra curiosos no dispositivo
/// partilhado — não é cifra dos dados em repouso.
class SecurityService {
  SecurityService._();

  static const int _rounds = 10000;
  static const int _maxLockoutSegundos = 60;

  /// Salt aleatório criptograficamente seguro (32 chars hex).
  static String gerarSalt() {
    final rnd = Random.secure();
    return List.generate(16, (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  /// Hash determinístico: 10k iterações de SHA-256 sobre 'salt:pin'.
  static String gerarHash(String pin, String salt) {
    var bytes = Uint8List.fromList(utf8.encode('$salt:$pin'));
    for (int i = 0; i < _rounds; i++) {
      bytes = Uint8List.fromList(sha256.convert(bytes).bytes);
    }
    return sha256.convert(bytes).toString();
  }

  /// Atraso de lockout para um número de falhas (0 = sem bloqueio).
  static int lockoutPara(int falhas) {
    if (falhas <= 0) return 0;
    return min(pow(2, falhas - 1).toInt(), _maxLockoutSegundos);
  }

  /// Verifica o PIN de um perfil.
  /// Retorna o lockout a aplicar (0 = sucesso imediato).
  /// Em falha, incrementa o contador persistido no registo.
  static Future<int> verificarPin(Perfil perfil, String pin) async {
    final bloqueioAtual = lockoutPara(perfil.falhasPin);
    if (bloqueioAtual > 0) return bloqueioAtual;

    final hash = gerarHash(pin, perfil.pinSalt ?? '');
    if (hash == perfil.pinHash) {
      await _registarFalhas(perfil, 0); // reset em sucesso
      return 0;
    }
    final novas = perfil.falhasPin + 1;
    await _registarFalhas(perfil, novas);
    return lockoutPara(novas);
  }

  static Future<void> _registarFalhas(Perfil perfil, int falhas) async {
    await ProfileService.instance
        .atualizarPerfil(perfil.copyWith(falhasPin: falhas));
  }

  /// Define/altera o PIN de um perfil.
  static Future<void> definirPin(Perfil perfil, String pin) async {
    final salt = gerarSalt();
    final hash = gerarHash(pin, salt);
    await ProfileService.instance.atualizarPerfil(perfil.copyWith(
      pinHash: () => hash,
      pinSalt: () => salt,
      falhasPin: 0,
    ));
  }

  /// Remove o PIN de um perfil.
  static Future<void> removerPin(Perfil perfil) async {
    await ProfileService.instance.atualizarPerfil(perfil.copyWith(
      pinHash: () => null,
      pinSalt: () => null,
      falhasPin: 0,
    ));
  }
}
