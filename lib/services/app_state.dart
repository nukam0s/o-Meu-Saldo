import 'package:flutter/foundation.dart';
import '../models/perfil.dart';

/// Estado de sessão global: perfil atualmente em uso.
/// Null = nenhum perfil selecionado (mostra o picker quando existem vários).
final ValueNotifier<Perfil?> perfilAtivoNotifier = ValueNotifier(null);

/// Dia de corte do ciclo mensal, atualizado ao trocar de perfil.
/// Vive aqui (e não em main.dart) para evitar dependências circulares.
final ValueNotifier<int> diaCorteNotifier = ValueNotifier(1);

/// Publica o estado de sessão na ordem correta: primeiro o dia de corte do
/// novo perfil, depois o perfil ativo. Assim qualquer listener de
/// [perfilAtivoNotifier] (ex.: HomeSwitcher) já observa o dia de corte certo.
void publicarPerfilAtivo(Perfil? perfil, {required int diaCorte}) {
  diaCorteNotifier.value = diaCorte;
  perfilAtivoNotifier.value = perfil;
}

/// Sequência de troca de perfil extraída para testes e reutilização.
///
/// 1. lê o dia de corte do perfil selecionado (por id, sem alterar o ativo);
/// 2. só depois ativa o perfil no service (BD + preferência persistida);
/// 3. publica [diaCorteNotifier] ANTES de [perfilAtivoNotifier].
///
/// Se [lerDiaCorte] falhar, nada muda. Se [definirPerfilAtivo] falhar, os
/// notifiers também não são alterados.
Future<void> selecionarPerfil({
  required Perfil perfil,
  required Future<int> Function(int perfilId) lerDiaCorte,
  required Future<void> Function(int perfilId) definirPerfilAtivo,
  ValueNotifier<Perfil?>? notifierPerfil,
  ValueNotifier<int>? notifierDiaCorte,
}) async {
  final id = perfil.id;
  if (id == null) {
    throw ArgumentError('Perfil sem id não pode ser selecionado.');
  }

  final diaCorte = await lerDiaCorte(id);
  await definirPerfilAtivo(id);

  // Ordem importante: diaCorte primeiro, perfil ativo por último.
  (notifierDiaCorte ?? diaCorteNotifier).value = diaCorte;
  (notifierPerfil ?? perfilAtivoNotifier).value = perfil;
}
