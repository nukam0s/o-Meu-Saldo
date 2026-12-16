/// Entidade Perfil — representa um utilizador da app no dispositivo.
/// Cada perfil aponta para o seu próprio ficheiro de base de dados,
/// garantindo isolamento físico total dos dados financeiros.
class Perfil {
  final int? id;
  final String nome;
  final String emoji;
  final int cor; // ARGB int
  final String dbFile; // 'financas.db' (perfil principal) ou 'perfil_<id>.db'
  final String? pinHash; // null = sem PIN
  final String? pinSalt; // null = sem PIN
  final int falhasPin; // contador para lockout progressivo
  final String criadoEm; // ISO8601
  final int ordem; // ordenação no picker

  const Perfil({
    this.id,
    required this.nome,
    this.emoji = '👤',
    this.cor = 0xFF00897B,
    required this.dbFile,
    this.pinHash,
    this.pinSalt,
    this.falhasPin = 0,
    required this.criadoEm,
    this.ordem = 0,
  });

  bool get temPin => pinHash != null && pinHash!.isNotEmpty;

  /// Cria um [Perfil] a partir de uma linha do registo (perfiles.db).
  factory Perfil.fromMap(Map<String, dynamic> map) {
    return Perfil(
      id: map['id'] as int?,
      nome: map['nome'] as String,
      emoji: (map['emoji'] as String?) ?? '👤',
      cor: (map['cor'] as int?) ?? 0xFF00897B,
      dbFile: (map['db_file'] as String?) ?? '',
      pinHash: map['pin_hash'] as String?,
      pinSalt: map['pin_salt'] as String?,
      falhasPin: (map['falhas_pin'] as int?) ?? 0,
      criadoEm: (map['criado_em'] as String?) ?? DateTime.now().toIso8601String(),
      ordem: (map['ordem'] as int?) ?? 0,
    );
  }

  /// Converte para linha do registo. [incluirId] = false em inserts.
  Map<String, dynamic> toMap({bool incluirId = false}) {
    final map = <String, dynamic>{
      'nome': nome,
      'emoji': emoji,
      'cor': cor,
      'db_file': dbFile,
      'pin_hash': pinHash,
      'pin_salt': pinSalt,
      'falhas_pin': falhasPin,
      'criado_em': criadoEm,
      'ordem': ordem,
    };
    if (incluirId && id != null) map['id'] = id;
    return map;
  }

  Perfil copyWith({
    int? id,
    String? nome,
    String? emoji,
    int? cor,
    String? dbFile,
    String? Function()? pinHash,
    String? Function()? pinSalt,
    int? falhasPin,
    String? criadoEm,
    int? ordem,
  }) {
    return Perfil(
      id: id ?? this.id,
      nome: nome ?? this.nome,
      emoji: emoji ?? this.emoji,
      cor: cor ?? this.cor,
      dbFile: dbFile ?? this.dbFile,
      pinHash: pinHash != null ? pinHash() : this.pinHash,
      pinSalt: pinSalt != null ? pinSalt() : this.pinSalt,
      falhasPin: falhasPin ?? this.falhasPin,
      criadoEm: criadoEm ?? this.criadoEm,
      ordem: ordem ?? this.ordem,
    );
  }

  @override
  String toString() => 'Perfil($id, $nome, $dbFile)';
}
