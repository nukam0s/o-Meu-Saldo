import 'dart:io';

import 'package:app_fina/database_helper.dart';
import 'package:app_fina/services/app_state.dart';
import 'package:app_fina/services/profile_service.dart';
import 'package:app_fina/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    // Diretório isolado por ficheiro de teste (execução paralela segura).
    tempDir = await Directory.systemTemp.createTemp(
      'o_meu_saldo_lifecycle_test_',
    );
    await databaseFactory.setDatabasesPath(tempDir.path);
  });

  tearDownAll(() async {
    await ProfileService.instance.resetParaTestes();
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {
      // Cleanup best-effort.
    }
  });

  Future<void> limparBasesDeDados() async {
    await ProfileService.instance.resetParaTestes();
    if (!await tempDir.exists()) return;
    await for (final entity in tempDir.list()) {
      try {
        await entity.delete(recursive: true);
      } catch (_) {
        // Ficheiro já removido ou bloqueado — ignorar no cleanup.
      }
    }
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await limparBasesDeDados();
    perfilAtivoNotifier.value = null;
    diaCorteNotifier.value = 1;
  });

  tearDown(() async {
    perfilAtivoNotifier.value = null;
    diaCorteNotifier.value = 1;
    await limparBasesDeDados();
  });

  test(
      'eliminar perfil ativo troca perfil/BD e publica diaCorte antes de '
      'perfilAtivo', () async {
    final a = await ProfileService.instance.criarPerfil(nome: 'A');
    final b = await ProfileService.instance.criarPerfil(nome: 'B');
    await SettingsService.setDiaCorteDoPerfil(a.id!, 10);
    await SettingsService.setDiaCorteDoPerfil(b.id!, 25);
    await SettingsService.setPoupancaInicialDoPerfil(b.id!, 77.5);

    await ProfileService.instance.definirPerfilAtivo(a.id!);
    publicarPerfilAtivo(a, diaCorte: 10);
    expect(DatabaseHelper.instance.dbFile, a.dbFile);

    int? diaCorteVistoNoListener;
    void listener() {
      diaCorteVistoNoListener = diaCorteNotifier.value;
    }

    perfilAtivoNotifier.addListener(listener);
    addTearDown(() => perfilAtivoNotifier.removeListener(listener));

    await ProfileService.instance.eliminarPerfil(a.id!);

    expect(perfilAtivoNotifier.value?.id, b.id);
    expect(ProfileService.instance.perfilAtivo?.id, b.id);
    expect(diaCorteNotifier.value, 25);
    // Quando o listener de perfilAtivo disparou, diaCorte já era o novo.
    expect(diaCorteVistoNoListener, 25);
    expect(DatabaseHelper.instance.dbFile, b.dbFile);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('perfilAtivoId'), b.id);
    expect(prefs.containsKey('perfil_${a.id}_diaCorte'), isFalse);
    expect(prefs.containsKey('perfil_${a.id}_poupancaInicial'), isFalse);

    final dbPath = await getDatabasesPath();
    expect(File(p.join(dbPath, a.dbFile)).existsSync(), isFalse);
    expect(File(p.join(dbPath, b.dbFile)).existsSync(), isTrue);

    // Acesso tardio ao ficheiro eliminado falha e NÃO o recria.
    await expectLater(
      DatabaseHelper.instanceFor(a.dbFile).database,
      throwsA(isA<StateError>()),
    );
    expect(File(p.join(dbPath, a.dbFile)).existsSync(), isFalse);
  });

  test('eliminar perfil não ativo não altera ativo nem notifiers', () async {
    final a = await ProfileService.instance.criarPerfil(nome: 'A');
    final b = await ProfileService.instance.criarPerfil(nome: 'B');
    await SettingsService.setDiaCorteDoPerfil(a.id!, 10);
    await SettingsService.setDiaCorteDoPerfil(b.id!, 25);

    await ProfileService.instance.definirPerfilAtivo(a.id!);
    publicarPerfilAtivo(a, diaCorte: 10);

    await ProfileService.instance.eliminarPerfil(b.id!);

    expect(ProfileService.instance.perfilAtivo?.id, a.id);
    expect(perfilAtivoNotifier.value?.id, a.id);
    expect(diaCorteNotifier.value, 10);
    expect(DatabaseHelper.instance.dbFile, a.dbFile);
    expect(await ProfileService.instance.listarPerfis(), hasLength(1));

    final dbPath = await getDatabasesPath();
    expect(File(p.join(dbPath, b.dbFile)).existsSync(), isFalse);
  });

  test('eliminar o único perfil é bloqueado', () async {
    final solo = await ProfileService.instance.criarPerfil(nome: 'Solo');

    await expectLater(
      ProfileService.instance.eliminarPerfil(solo.id!),
      throwsA(isA<StateError>()),
    );

    expect(await ProfileService.instance.listarPerfis(), hasLength(1));
    final dbPath = await getDatabasesPath();
    expect(File(p.join(dbPath, solo.dbFile)).existsSync(), isTrue);
  });

  test('carregarNotifiersDoPerfilAtivo publica diaCorte antes do perfil',
      () async {
    final a = await ProfileService.instance.criarPerfil(nome: 'A');
    final b = await ProfileService.instance.criarPerfil(nome: 'B');
    await SettingsService.setDiaCorteDoPerfil(a.id!, 10);
    await SettingsService.setDiaCorteDoPerfil(b.id!, 25);

    // Persiste A como último perfil ativo.
    await ProfileService.instance.definirPerfilAtivo(a.id!);

    perfilAtivoNotifier.value = null;
    diaCorteNotifier.value = 1;

    int? diaCorteVistoNoListener;
    void listener() {
      diaCorteVistoNoListener = diaCorteNotifier.value;
    }

    perfilAtivoNotifier.addListener(listener);
    addTearDown(() => perfilAtivoNotifier.removeListener(listener));

    final perfil =
        await ProfileService.instance.carregarNotifiersDoPerfilAtivo();

    expect(perfil?.id, a.id);
    expect(perfilAtivoNotifier.value?.id, a.id);
    expect(diaCorteNotifier.value, 10);
    expect(diaCorteVistoNoListener, 10);
    expect(DatabaseHelper.instance.dbFile, a.dbFile);
  });

  test(
      'editar perfil ativo atualiza notifier; nome duplicado é rejeitado',
      () async {
    final a = await ProfileService.instance.criarPerfil(
      nome: 'A',
      emoji: '👤',
      cor: 0xFF00897B,
    );
    final b = await ProfileService.instance.criarPerfil(nome: 'B');
    await ProfileService.instance.definirPerfilAtivo(a.id!);
    publicarPerfilAtivo(a, diaCorte: 1);

    final editado = a.copyWith(
      nome: 'A2',
      emoji: '🌟',
      cor: 0xFF1E88E5,
    );
    await ProfileService.instance.atualizarPerfil(editado);

    expect(ProfileService.instance.perfilAtivo?.nome, 'A2');
    expect(ProfileService.instance.perfilAtivo?.emoji, '🌟');
    expect(perfilAtivoNotifier.value?.nome, 'A2');
    expect(perfilAtivoNotifier.value?.emoji, '🌟');

    await expectLater(
      ProfileService.instance.atualizarPerfil(editado.copyWith(nome: 'B')),
      throwsA(isA<ArgumentError>()),
    );
    expect(ProfileService.instance.perfilAtivo?.nome, 'A2');
    expect(perfilAtivoNotifier.value?.nome, 'A2');

    // Editar perfil não ativo não altera o perfil ativo publicado.
    await ProfileService.instance.atualizarPerfil(b.copyWith(nome: 'B2'));
    expect(perfilAtivoNotifier.value?.id, a.id);
    expect(perfilAtivoNotifier.value?.nome, 'A2');
  });
}
