import 'package:shared_preferences/shared_preferences.dart';
import '../database_helper.dart';
import 'profile_service.dart';

/// Migração única e idempotente para multi-perfil.
///
/// Garante que existe sempre, no mínimo, o perfil "Principal" apontando
/// para o 'financas.db' original. NÃO DESTRUTIVA para dados financeiros:
/// nunca apaga nem move bases de dados; apenas cria o registo, copia as
/// preferências financeiras legadas para o primeiro perfil e, só depois de
/// copiadas com sucesso, remove as chaves globais legadas para que não
/// possam "vazar" para outros perfis.
class MigrationService {
  MigrationService._();

  static const String _keyMigrado = 'perfisMigrado_v1';

  static const String _chaveLegadaDiaCorte = 'diaCorte';
  static const String _chaveLegadaPoupancaInicial = 'poupancaInicial';

  /// Executa a migração se necessário. Pode ser chamada em todos os
  /// arranques:
  /// - cria o perfil Principal apenas se não existir nenhum perfil;
  /// - repara caminhos `db_file` vazios (v1.1);
  /// - migra definições legadas mesmo que os perfis já existam (idempotente
  ///   e seguro após crash/parcial), sem sobrescrever chaves prefixadas
  ///   existentes; só remove a chave legada depois de a cópia estar feita.
  static Future<void> migrar() async {
    final prefs = await SharedPreferences.getInstance();

    var perfis = await ProfileService.instance.listarPerfis();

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
    if (aReparar.isNotEmpty) {
      perfis = await ProfileService.instance.listarPerfis();
    }

    if (perfis.isEmpty) {
      // Cria o perfil principal ligado à base de dados original.
      // A primeira abertura do 'financas.db' garante onCreate/onUpgrade
      // (exatamente como acontecia antes) — zero perda de dados.
      final principal = await ProfileService.instance.criarPerfil(
        nome: 'Principal',
        emoji: '👤',
        dbFile: 'financas.db',
      );
      perfis = [principal];
    }

    final primeiroPerfil = perfis.first;

    // Antes de remover a chave legada `diaCorte`, garante que a BD do
    // primeiro perfil (antigo utilizador) é aberta/atualizada: a migração
    // de esquema v5→v6 lê o diaCorte legado. Se a abertura falhar, não
    // impede a cópia para a chave prefixada (que também serve de fallback).
    if (prefs.containsKey(_chaveLegadaDiaCorte) &&
        primeiroPerfil.dbFile.trim().isNotEmpty) {
      try {
        await DatabaseHelper.instanceFor(primeiroPerfil.dbFile).database;
      } catch (_) {
        // A BD será aberta normalmente pelo fluxo da app.
      }
    }

    // Cópia idempotente das definições financeiras legadas para o primeiro
    // perfil; remove as chaves globais só depois de a cópia existir.
    await _migrarDefinicoesLegadas(prefs, primeiroPerfil.id!);

    if (prefs.getBool(_keyMigrado) != true) {
      await prefs.setBool(_keyMigrado, true);
    }
  }

  /// Copia `diaCorte`/`poupancaInicial` globais para `perfil_<id>_*` apenas
  /// se a chave prefixada ainda não existir. Remove a chave global depois de
  /// garantida a existência da prefixada (cópia bem-sucedida ou já existente).
  ///
  /// Idempotente e seguro em crash a meio: cada chave é tratada
  /// independentemente, pelo que um estado parcial é completado no rerun.
  static Future<void> _migrarDefinicoesLegadas(
    SharedPreferences prefs,
    int perfilId,
  ) async {
    final prefixo = 'perfil_${perfilId}_';

    // ---- diaCorte ----
    final chaveDiaPrefixo = '${prefixo}diaCorte';
    if (prefs.containsKey(_chaveLegadaDiaCorte)) {
      final legado = prefs.get(_chaveLegadaDiaCorte);
      if (!prefs.containsKey(chaveDiaPrefixo)) {
        if (legado is num) {
          await prefs.setInt(chaveDiaPrefixo, legado.toInt());
        } else {
          // Valor legado inválido: descarta-o para não vazar.
          await prefs.remove(_chaveLegadaDiaCorte);
        }
      }
      if (prefs.containsKey(chaveDiaPrefixo)) {
        await prefs.remove(_chaveLegadaDiaCorte);
      }
    }

    // ---- poupancaInicial ----
    final chavePoupPrefixo = '${prefixo}poupancaInicial';
    if (prefs.containsKey(_chaveLegadaPoupancaInicial)) {
      final legado = prefs.get(_chaveLegadaPoupancaInicial);
      if (!prefs.containsKey(chavePoupPrefixo)) {
        if (legado is num) {
          await prefs.setDouble(chavePoupPrefixo, legado.toDouble());
        } else {
          // Valor legado inválido: descarta-o para não vazar.
          await prefs.remove(_chaveLegadaPoupancaInicial);
        }
      }
      if (prefs.containsKey(chavePoupPrefixo)) {
        await prefs.remove(_chaveLegadaPoupancaInicial);
      }
    }
  }
}
