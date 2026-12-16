import 'package:flutter/foundation.dart';
import '../models/perfil.dart';

/// Estado de sessão global: perfil atualmente em uso.
/// Null = nenhum perfil selecionado (mostra o picker quando existem vários).
final ValueNotifier<Perfil?> perfilAtivoNotifier = ValueNotifier(null);

/// Dia de corte do ciclo mensal, atualizado ao trocar de perfil.
/// Vive aqui (e não em main.dart) para evitar dependências circulares.
final ValueNotifier<int> diaCorteNotifier = ValueNotifier(1);
