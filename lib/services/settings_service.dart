import 'package:shared_preferences/shared_preferences.dart';
import 'profile_service.dart';

/// Única via de acesso às definições financeiras POR PERFIL.
///
/// Chaves prefixadas: `perfil_<id>_diaCorte`, `perfil_<id>_poupancaInicial`.
///
/// NUNCA há fallback para as chaves globais legadas (`diaCorte`,
/// `poupancaInicial`): se a chave prefixada do perfil não existir, devolve-se
/// o valor por omissão do perfil ([diaCortePadrao] / [poupancaInicialPadrao]).
/// As chaves legadas são copiadas uma única vez para o primeiro perfil pelo
/// [MigrationService] e removidas de seguida.
///
/// Preferências globais do dispositivo (tema, cor, idioma, privacidade) e de
/// auto-update (ver abaixo) continuam nas chaves originais, fora do âmbito
/// financeiro por perfil.
class SettingsService {
  SettingsService._();

  /// Valor por omissão do dia de corte quando o perfil não tem definição.
  static const int diaCortePadrao = 1;

  /// Valor por omissão do mealheiro inicial quando o perfil não tem definição.
  static const double poupancaInicialPadrao = 0.0;

  static const String _campoDiaCorte = 'diaCorte';
  static const String _campoPoupancaInicial = 'poupancaInicial';

  static String _chave(int perfilId, String campo) =>
      'perfil_${perfilId}_$campo';

  static int? _idPerfilAtivo() => ProfileService.instance.perfilAtivo?.id;

  // ------------------------------------------------------------------
  // API explícita por id de perfil (não depende do perfil ativo)
  // ------------------------------------------------------------------

  static Future<int> getDiaCorteDoPerfil(int perfilId) async {
    final prefs = await SharedPreferences.getInstance();
    final valor = prefs.get(_chave(perfilId, _campoDiaCorte));
    return valor is num ? valor.toInt() : diaCortePadrao;
  }

  static Future<void> setDiaCorteDoPerfil(int perfilId, int dia) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_chave(perfilId, _campoDiaCorte), dia);
  }

  static Future<double> getPoupancaInicialDoPerfil(int perfilId) async {
    final prefs = await SharedPreferences.getInstance();
    final valor = prefs.get(_chave(perfilId, _campoPoupancaInicial));
    return valor is num ? valor.toDouble() : poupancaInicialPadrao;
  }

  static Future<void> setPoupancaInicialDoPerfil(
    int perfilId,
    double valor,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_chave(perfilId, _campoPoupancaInicial), valor);
  }

  /// Remove as definições financeiras prefixadas de um perfil (usado ao
  /// eliminar o perfil). Nunca toca nas chaves globais do dispositivo.
  static Future<void> removerDefinicoesDoPerfil(int perfilId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_chave(perfilId, _campoDiaCorte));
    await prefs.remove(_chave(perfilId, _campoPoupancaInicial));
  }

  // ------------------------------------------------------------------
  // API do perfil ativo (leitura estrita por perfil, sem chaves globais)
  // ------------------------------------------------------------------

  static Future<int> getDiaCorte() async {
    final id = _idPerfilAtivo();
    if (id == null) return diaCortePadrao;
    return getDiaCorteDoPerfil(id);
  }

  static Future<void> setDiaCorte(int dia) async {
    final id = _idPerfilAtivo();
    if (id == null) {
      throw StateError('Sem perfil ativo: não é possível gravar diaCorte.');
    }
    await setDiaCorteDoPerfil(id, dia);
  }

  static Future<double> getPoupancaInicial() async {
    final id = _idPerfilAtivo();
    if (id == null) return poupancaInicialPadrao;
    return getPoupancaInicialDoPerfil(id);
  }

  static Future<void> setPoupancaInicial(double valor) async {
    final id = _idPerfilAtivo();
    if (id == null) {
      throw StateError(
        'Sem perfil ativo: não é possível gravar poupancaInicial.',
      );
    }
    await setPoupancaInicialDoPerfil(id, valor);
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
