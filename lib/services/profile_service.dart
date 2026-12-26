import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../database_helper.dart';
import '../models/perfil.dart';
import 'app_state.dart';
import 'settings_service.dart';

/// Serviço central de gestão de perfis.
/// Única fonte de verdade para: listagem, criação, edição, eliminação
/// e perfil ativo em sessão.
class ProfileService {
  ProfileService._();
  static final ProfileService instance = ProfileService._();

  static const String _registoFile = 'perfiles.db';
  static const String _keyPerfilAtivoId = 'perfilAtivoId';

  Database? _registoDb;

  Perfil? _perfilAtivo;

  /// Perfil em uso nesta sessão. Null até [inicializar]/[definirPerfilAtivo].
  Perfil? get perfilAtivo => _perfilAtivo;

  // ------------------------------------------------------------------
  // Registo (perfiles.db)
  // ------------------------------------------------------------------

  Future<Database> get _registo async {
    if (_registoDb != null && _registoDb!.isOpen) return _registoDb!;
    final dbPath = await getDatabasesPath();
    _registoDb = await openDatabase(
      join(dbPath, _registoFile),
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE perfis (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            nome TEXT NOT NULL UNIQUE,
            emoji TEXT,
            cor INTEGER,
            db_file TEXT NOT NULL UNIQUE,
            pin_hash TEXT,
            pin_salt TEXT,
            falhas_pin INTEGER DEFAULT 0,
            criado_em TEXT,
            ordem INTEGER DEFAULT 0
          )
        ''');
      },
    );
    return _registoDb!;
  }

  // ------------------------------------------------------------------
  // Leitura
  // ------------------------------------------------------------------

  /// Lista todos os perfis ordenados por [Perfil.ordem].
  Future<List<Perfil>> listarPerfis() async {
    final db = await _registo;
    final rows = await db.query('perfis', orderBy: 'ordem ASC, id ASC');
    return rows.map(Perfil.fromMap).toList();
  }

  Future<Perfil?> obterPerfil(int id) async {
    final db = await _registo;
    final rows = await db.query('perfis', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return Perfil.fromMap(rows.first);
  }

  /// Carrega o perfil ativo gravado nas prefs. Retorna null quando o
  /// utilizador deve escolher no picker (vários perfis sem escolha gravada).
  Future<Perfil?> carregarPerfilAtivo() async {
    final perfis = await listarPerfis();
    if (perfis.isEmpty) {
      _perfilAtivo = null;
      return null;
    }

    // Com um único perfil, é automaticamente o ativo (comportamento atual).
    if (perfis.length == 1) {
      _perfilAtivo = perfis.first;
    } else {
      final prefs = await SharedPreferences.getInstance();
      final idGravado = prefs.getInt(_keyPerfilAtivoId);
      final gravado = perfis.where((p) => p.id == idGravado).firstOrNull;
      if (gravado == null) {
        _perfilAtivo = null;
        return null; // → mostrar PerfilPickerPage
      }
      _perfilAtivo = gravado;
    }

    DatabaseHelper.definirPerfilAtivo(_perfilAtivo!.dbFile);
    return _perfilAtivo;
  }

  /// Carrega o perfil ativo e sincroniza os notifiers de sessão pela ordem
  /// correta: lê as definições do perfil antes de publicar e define
  /// [diaCorteNotifier] antes de [perfilAtivoNotifier]. Disponível para o
  /// arranque/Phase 2B sem obrigar `main.dart` a conhecer estes detalhes.
  Future<Perfil?> carregarNotifiersDoPerfilAtivo() async {
    final perfil = await carregarPerfilAtivo();
    if (perfil == null) {
      publicarPerfilAtivo(null, diaCorte: SettingsService.diaCortePadrao);
      return null;
    }
    final diaCorte = await SettingsService.getDiaCorteDoPerfil(perfil.id!);
    publicarPerfilAtivo(perfil, diaCorte: diaCorte);
    return perfil;
  }

  // ------------------------------------------------------------------
  // Escrita
  // ------------------------------------------------------------------

  /// Cria um perfil novo com a sua base de dados dedicada.
  /// Lança [ArgumentError] se o nome já existir.
  /// [dbFile] permite criar o perfil principal apontando ao 'financas.db'
  /// original (usado pela migração); perfis normais omitem este parâmetro.
  Future<Perfil> criarPerfil({
    required String nome,
    String emoji = '👤',
    int cor = 0xFF00897B,
    String? dbFile,
  }) async {
    final nomeLimpo = nome.trim();
    if (nomeLimpo.isEmpty) throw ArgumentError('Nome do perfil não pode ser vazio.');

    final db = await _registo;

    // Verifica duplicado (UNIQUE já protege, mas o erro SQFlite não é amigável)
    final dup = await db.query('perfis',
        where: 'LOWER(nome) = ?', whereArgs: [nomeLimpo.toLowerCase()], limit: 1);
    if (dup.isNotEmpty) {
      throw ArgumentError('Já existe um perfil com o nome "$nomeLimpo".');
    }

    final maxOrdem = await db.rawQuery('SELECT COALESCE(MAX(ordem), -1) as m FROM perfis');
    final novaOrdem = ((maxOrdem.first['m'] as int?) ?? -1) + 1;

    final perfil = Perfil(
      nome: nomeLimpo,
      emoji: emoji,
      cor: cor,
      dbFile: '', // preenchido após insert (usa o id)
      criadoEm: DateTime.now().toIso8601String(),
      ordem: novaOrdem,
    );

    final id = await db.insert('perfis', perfil.toMap());
    final ficheiro = dbFile ?? 'perfil_$id.db';
    // Grava SEMPRE o caminho resolvido (a linha foi inserida com 'db_file'
    // vazio — só atualizar quando dbFile == null deixava o Principal vazio).
    await db.update('perfis', {'db_file': ficheiro}, where: 'id = ?', whereArgs: [id]);

    // Cria a base de dados do perfil já com as categorias base.
    await DatabaseHelper.instanceFor(ficheiro).database;

    // NOTA: as definições financeiras por perfil (diaCorte=1,
    // poupancaInicial=0.0) NÃO são escritas aqui. SettingsService devolve
    // esses valores por omissão quando a chave prefixada não existe, de forma
    // consistente com a migração (que só copia chaves legadas para o
    // primeiro perfil).

    return Perfil(id: id, nome: nomeLimpo, emoji: emoji, cor: cor,
        dbFile: ficheiro, criadoEm: perfil.criadoEm, ordem: novaOrdem);
  }

  Future<void> atualizarPerfil(Perfil perfil) async {
    final db = await _registo;
    final id = perfil.id;
    if (id == null) {
      throw ArgumentError('Perfil sem id não pode ser atualizado.');
    }
    final nomeLimpo = perfil.nome.trim();
    if (nomeLimpo.isEmpty) {
      throw ArgumentError('Nome do perfil não pode ser vazio.');
    }
    // Verifica duplicado (exclui o próprio perfil).
    final dup = await db.query(
      'perfis',
      where: 'LOWER(nome) = ? AND id != ?',
      whereArgs: [nomeLimpo.toLowerCase(), id],
      limit: 1,
    );
    if (dup.isNotEmpty) {
      throw ArgumentError('Já existe um perfil com o nome "$nomeLimpo".');
    }

    final atualizado = perfil.copyWith(nome: nomeLimpo);
    await db.update(
      'perfis',
      atualizado.toMap(incluirId: true),
      where: 'id = ?',
      whereArgs: [id],
    );

    // Se o perfil editado está ativo, atualizar sessão + notifier para o
    // cabeçalho/UI refletirem o novo nome/avatar/cor.
    if (_perfilAtivo?.id == id) {
      _perfilAtivo = atualizado;
      perfilAtivoNotifier.value = atualizado;
    }
  }

  /// Elimina o perfil e o seu ficheiro de BD.
  ///
  /// Protege: nunca eliminar o último perfil restante (lança [StateError]).
  ///
  /// Se o perfil eliminado for o ativo, troca de forma coordenada para o
  /// primeiro perfil restante:
  /// 1. lê o diaCorte do substituto antes de o ativar;
  /// 2. fecha a ligação BD do perfil eliminado (aguardando escritas em fila e
  ///    impedindo novas escritas) antes de apagar o ficheiro;
  /// 3. apaga o ficheiro e a linha do registo + definições prefixadas;
  /// 4. atualiza `_perfilAtivo`, a BD ativa e a preferência persistida;
  /// 5. publica [diaCorteNotifier] e depois [perfilAtivoNotifier].
  Future<void> eliminarPerfil(int id) async {
    final db = await _registo;
    final perfis = await listarPerfis();
    if (perfis.length <= 1) {
      throw StateError('Não é possível eliminar o único perfil.');
    }

    final alvo = perfis.where((p) => p.id == id).firstOrNull;
    if (alvo == null) return;

    final eraAtivo = _perfilAtivo?.id == id;
    Perfil? substituto;
    int? diaCorteSubstituto;
    if (eraAtivo) {
      substituto = perfis.where((p) => p.id != id).firstOrNull;
      if (substituto != null) {
        diaCorteSubstituto =
            await SettingsService.getDiaCorteDoPerfil(substituto.id!);
      }
    }

    // Fecha a ligação antes de apagar o ficheiro (a fila de escrita é
    // drenada, a instância fica encerrada e o ficheiro marcado como
    // eliminado — operações pendentes/tardias não podem escrever nem
    // recriar a BD eliminada).
    await DatabaseHelper.eliminarLigacao(alvo.dbFile);

    try {
      final dbPath = await getDatabasesPath();
      final caminho = join(dbPath, alvo.dbFile);
      await databaseFactory.deleteDatabase(caminho);

      await db.delete('perfis', where: 'id = ?', whereArgs: [id]);
    } catch (_) {
      // A eliminação falhou antes de o registo ser removido: permite voltar
      // a abrir o ficheiro do perfil (que continua registado e ativo).
      DatabaseHelper.permitirReabertura(alvo.dbFile);
      rethrow;
    }

    // Limpa as definições financeiras prefixadas do perfil eliminado.
    await SettingsService.removerDefinicoesDoPerfil(id);

    // Se eliminámos o ativo, troca para o primeiro restante de forma atómica:
    // estado de sessão + BD ativa + prefs, e só depois publica notifiers.
    if (eraAtivo && substituto != null) {
      _perfilAtivo = substituto;
      DatabaseHelper.definirPerfilAtivo(substituto.dbFile);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_keyPerfilAtivoId, substituto.id!);

      publicarPerfilAtivo(
        substituto,
        diaCorte: diaCorteSubstituto ?? SettingsService.diaCortePadrao,
      );
    }
  }

  /// Define o perfil ativo em sessão e persiste a escolha nas prefs.
  Future<void> definirPerfilAtivo(int id) async {
    final perfil = await obterPerfil(id);
    if (perfil == null) throw StateError('Perfil $id não encontrado.');

    _perfilAtivo = perfil;
    DatabaseHelper.definirPerfilAtivo(perfil.dbFile);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyPerfilAtivoId, id);
  }

  /// Define apenas o perfil ativo em memória, sem BD/registo. Uso em testes
  /// de SettingsService que precisam de um perfil ativo sem abrir ficheiros.
  @visibleForTesting
  void definirPerfilAtivoParaTestes(Perfil? perfil) {
    _perfilAtivo = perfil;
  }

  /// Limpa cache em memória (usado em testes).
  void resetCache() {
    _perfilAtivo = null;
    _registoDb = null;
  }

  /// Fecha o registo e as ligações BD conhecidas e limpa o estado em memória.
  /// Uso exclusivo em testes (permite apagar ficheiros de BD com segurança).
  @visibleForTesting
  Future<void> resetParaTestes() async {
    final db = _registoDb;
    _registoDb = null;
    _perfilAtivo = null;
    if (db != null && db.isOpen) {
      await db.close();
    }
    await DatabaseHelper.fecharTodasAsLigacoesParaTestes();
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
