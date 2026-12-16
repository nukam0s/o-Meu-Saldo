import 'package:shared_preferences/shared_preferences.dart';
import 'profile_service.dart';

/// Única via de acesso às definições financeiras POR PERFIL.
///
/// Chaves prefixadas: `perfil_<id>_diaCorte`, `perfil_<id>_poupancaInicial`.
/// Preferências globais do dispositivo (tema, cor, idioma, privacidade)
/// continuam nas chaves originais, fora daqui.
class SettingsService {
  SettingsService._();

  /// Prefixo do perfil ativo. Sem perfil ativo (pré-seleção com vários
  /// perfis) devolve '' → usa as chaves globais legadas como padrão.
  static String _prefixo() {
    final id = ProfileService.instance.perfilAtivo?.id;
    return id != null ? 'perfil_${id}_' : '';
  }

  // ---------------- diaCorte ----------------

  static Future<int> getDiaCorte() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('${_prefixo()}diaCorte') ?? prefs.getInt('diaCorte') ?? 1;
  }

  static Future<void> setDiaCorte(int dia) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('${_prefixo()}diaCorte', dia);
  }

  // ------------- poupancaInicial -------------

  static Future<double> getPoupancaInicial() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble('${_prefixo()}poupancaInicial') ?? prefs.getDouble('poupancaInicial') ?? 0.0;
  }

  static Future<void> setPoupancaInicial(double valor) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('${_prefixo()}poupancaInicial', valor);
  }

  // ------------- auto-update (definições globais do dispositivo) -------------
  // Não são por perfil: dizem respeito à instalação da app neste dispositivo.

  static const String _chaveUltimaVerificacao = 'update_lastCheckAt';
  static const String _chaveVersaoIgnorada = 'update_skipVersion';

  static Future<DateTime?> getUltimaVerificacaoAtualizacao() async {
    final prefs = await SharedPreferences.getInstance();
    final millis = prefs.getInt(_chaveUltimaVerificacao);
    if (millis == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(millis);
  }

  static Future<void> setUltimaVerificacaoAtualizacao(DateTime data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_chaveUltimaVerificacao, data.millisecondsSinceEpoch);
  }

  static Future<String?> getVersaoIgnoradaAtualizacao() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_chaveVersaoIgnorada);
  }

  static Future<void> setVersaoIgnoradaAtualizacao(String chaveVersao) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_chaveVersaoIgnorada, chaveVersao);
  }

  static Future<void> limparVersaoIgnoradaAtualizacao() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_chaveVersaoIgnorada);
  }
}
