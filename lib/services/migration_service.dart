import 'package:shared_preferences/shared_preferences.dart';
import 'profile_service.dart';

/// Migração única e idempotente para multi-perfil.
///
/// Garante que existe sempre, no mínimo, o perfil "Principal" apontando
/// para o 'financas.db' original. NÃO DESTRUTIVA: nunca apaga nem move
/// dados; apenas cria o registo e copia (não move) preferências.
class MigrationService {
  MigrationService._();

  static const String _keyMigrado = 'perfisMigrado_v1';

  /// Executa a migração se necessário. Pode ser chamada em todos os
  /// arranques — se perfis já existirem, é um no-op.
  static Future<void> migrar() async {
    final prefs = await SharedPreferences.getInstance();

    final perfis = await ProfileService.instance.listarPerfis();

    // REPARAÇÃO (v1.1): uma versão anterior gravava 'db_file' vazio ao criar
    // o perfil "Principal" → SQLITE_CANTOPEN ("Is a directory") no arranque
    // seguinte. Corrige linhas com caminho vazio apontando-as ao ficheiro
    // correto (Principal → financas.db; restantes → perfil_<id>.db).
    final aReparar = perfis.where((p) => p.dbFile.trim().isEmpty).toList();
    for (final p in aReparar) {
      final correto = p.nome.trim().toLowerCase() == 'principal'
          ? 'financas.db'
          : 'perfil_${p.id}.db';
      await ProfileService.instance.atualizarPerfil(p.copyWith(dbFile: correto));
    }

    // Idempotência: se já existem perfis registados, nada mais a fazer.
    if (perfis.isNotEmpty) {
      if (prefs.getBool(_keyMigrado) != true) {
        await prefs.setBool(_keyMigrado, true);
      }
      return;
    }

    // Cria o perfil principal ligado à base de dados original.
    // A primeira abertura do 'financas.db' garante onCreate/onUpgrade
    // (exatamente como acontecia antes) — zero perda de dados.
    final principal = await ProfileService.instance.criarPerfil(
      nome: 'Principal',
      emoji: '👤',
      dbFile: 'financas.db',
    );

    // Copia (não move) as definições financeiras para chaves prefixadas.
    // As chaves globais antigas mantêm-se intactas como rede de segurança.
    final diaCorte = prefs.getInt('diaCorte') ?? 1;
    final poupancaInicial = prefs.getDouble('poupancaInicial') ?? 0.0;
    final prefixo = 'perfil_${principal.id}_';
    await prefs.setInt('${prefixo}diaCorte', diaCorte);
    await prefs.setDouble('${prefixo}poupancaInicial', poupancaInicial);

    await prefs.setBool(_keyMigrado, true);
  }
}
