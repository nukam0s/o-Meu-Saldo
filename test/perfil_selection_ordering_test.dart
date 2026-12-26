import 'package:app_fina/models/perfil.dart';
import 'package:app_fina/services/app_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const antigo = Perfil(
    id: 1,
    nome: 'Antigo',
    dbFile: 'perfil_1.db',
    criadoEm: '2026-01-01T00:00:00.000',
  );
  const novo = Perfil(
    id: 2,
    nome: 'Novo',
    dbFile: 'perfil_2.db',
    criadoEm: '2026-01-01T00:00:00.000',
  );

  test(
      'lê diaCorte do perfil antes de o ativar e publica diaCorte antes '
      'de perfilAtivo', () async {
    final notifierPerfil = ValueNotifier<Perfil?>(antigo);
    final notifierDia = ValueNotifier<int>(1);
    final eventos = <String>[];
    final notificacoes = <String>[];
    int? diaCorteVistoPeloListener;

    notifierDia.addListener(() => notificacoes.add('dia:${notifierDia.value}'));
    notifierPerfil.addListener(() {
      notificacoes.add('perfil:${notifierPerfil.value?.id}');
      diaCorteVistoPeloListener = notifierDia.value;
    });

    await selecionarPerfil(
      perfil: novo,
      lerDiaCorte: (id) async {
        eventos.add('lerDiaCorte:$id');
        return 25;
      },
      definirPerfilAtivo: (id) async {
        eventos.add('definirPerfilAtivo:$id');
      },
      notifierPerfil: notifierPerfil,
      notifierDiaCorte: notifierDia,
    );

    expect(eventos, ['lerDiaCorte:2', 'definirPerfilAtivo:2']);
    expect(notificacoes, ['dia:25', 'perfil:2']);
    expect(diaCorteVistoPeloListener, 25);
    expect(notifierPerfil.value?.id, 2);
    expect(notifierDia.value, 25);

    notifierPerfil.dispose();
    notifierDia.dispose();
  });

  test('erro a ler definições não ativa perfil nem altera notifiers',
      () async {
    final notifierPerfil = ValueNotifier<Perfil?>(antigo);
    final notifierDia = ValueNotifier<int>(10);
    var ativou = false;

    await expectLater(
      selecionarPerfil(
        perfil: novo,
        lerDiaCorte: (id) async => throw StateError('falhou'),
        definirPerfilAtivo: (id) async {
          ativou = true;
        },
        notifierPerfil: notifierPerfil,
        notifierDiaCorte: notifierDia,
      ),
      throwsA(isA<StateError>()),
    );

    expect(ativou, isFalse);
    expect(notifierPerfil.value?.id, 1);
    expect(notifierDia.value, 10);

    notifierPerfil.dispose();
    notifierDia.dispose();
  });

  test('erro a ativar perfil não altera notifiers', () async {
    final notifierPerfil = ValueNotifier<Perfil?>(antigo);
    final notifierDia = ValueNotifier<int>(10);

    await expectLater(
      selecionarPerfil(
        perfil: novo,
        lerDiaCorte: (id) async => 25,
        definirPerfilAtivo: (id) async => throw StateError('bd falhou'),
        notifierPerfil: notifierPerfil,
        notifierDiaCorte: notifierDia,
      ),
      throwsA(isA<StateError>()),
    );

    expect(notifierPerfil.value?.id, 1);
    expect(notifierDia.value, 10);

    notifierPerfil.dispose();
    notifierDia.dispose();
  });
}
