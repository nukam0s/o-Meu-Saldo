import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../database_helper.dart';
import '../models/perfil.dart';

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
    if (perfis.isEmpty) return null;

    // Com um único perfil, é automaticamente o ativo (comportamento atual).
    if (perfis.length == 1) {
      _perfilAtivo = perfis.first;
    } else {
      final prefs = await SharedPreferences.getInstance();
      final idGravado = prefs.getInt(_keyPerfilAtivoId);
      final gravado = perfis.where((p) => p.id == idGravado).firstOrNull;
      if (gravado == null) return null; // → mostrar PerfilPickerPage
      _perfilAtivo = gravado;
    }

    DatabaseHelper.definirPerfilAtivo(_perfilAtivo!.dbFile);
    return _perfilAtivo;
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

    return Perfil(id: id, nome: nomeLimpo, emoji: emoji, cor: cor,
        dbFile: ficheiro, criadoEm: perfil.criadoEm, ordem: novaOrdem);
  }

  Future<void> atualizarPerfil(Perfil perfil) async {
    final db = await _registo;
    await db.update('perfis', perfil.toMap(incluirId: true),
        where: 'id = ?', whereArgs: [perfil.id]);
  }

  /// Elimina o perfil e o seu ficheiro de BD.
  /// Protege: nunca eliminar o último perfil restante.
  /// Lança [StateError] se for o único perfil.
  Future<void> eliminarPerfil(int id) async {
    final db = await _registo;
    final perfis = await listarPerfis();
    if (perfis.length <= 1) {
      throw StateError('Não é possível eliminar o único perfil.');
    }

    final alvo = perfis.where((p) => p.id == id).firstOrNull;
    if (alvo == null) return;

    // Fecha a ligação antes de apagar o ficheiro.
    await DatabaseHelper.fechar(alvo.dbFile);

    final dbPath = await getDatabasesPath();
    final caminho = join(dbPath, alvo.dbFile);
    await databaseFactory.deleteDatabase(caminho);

    await db.delete('perfis', where: 'id = ?', whereArgs: [id]);

    // Se eliminámos o ativo, troca para o primeiro restante.
    if (_perfilAtivo?.id == id) {
      final restantes = await listarPerfis();
      if (restantes.isNotEmpty) {
        await definirPerfilAtivo(restantes.first.id!);
      }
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

  /// Limpa cache em memória (usado em testes).
  void resetCache() {
    _perfilAtivo = null;
    _registoDb = null;
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
