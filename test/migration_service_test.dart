import 'dart:io';

import 'package:app_fina/services/migration_service.dart';
import 'package:app_fina/services/profile_service.dart';
import 'package:app_fina/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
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
      'o_meu_saldo_migration_test_',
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
  });

  tearDown(() async {
    await limparBasesDeDados();
  });

  test('copia legado para o primeiro perfil e remove chaves globais', () async {
    SharedPreferences.setMockInitialValues({
      'diaCorte': 15,
      'poupancaInicial': 500.0,
    });

    await MigrationService.migrar();

    final perfis = await ProfileService.instance.listarPerfis();
    expect(perfis, hasLength(1));
    final id = perfis.first.id!;
    expect(perfis.first.dbFile, 'financas.db');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('perfil_${id}_diaCorte'), 15);
    expect(prefs.getDouble('perfil_${id}_poupancaInicial'), 500.0);
    expect(prefs.containsKey('diaCorte'), isFalse);
    expect(prefs.containsKey('poupancaInicial'), isFalse);
    expect(prefs.getBool('perfisMigrado_v1'), isTrue);

    expect(await SettingsService.getDiaCorteDoPerfil(id), 15);
    expect(await SettingsService.getPoupancaInicialDoPerfil(id), 500.0);
  });

  test('re-executar migração não sobrescreve valores prefixados', () async {
    SharedPreferences.setMockInitialValues({
      'diaCorte': 15,
      'poupancaInicial': 500.0,
    });
    await MigrationService.migrar();

    final perfil = (await ProfileService.instance.listarPerfis()).first;
    final prefs = await SharedPreferences.getInstance();

    // Altera os prefixados e reintroduz legado diferente (rerun/crash).
    await prefs.setInt('perfil_${perfil.id}_diaCorte', 20);
    await prefs.setDouble('perfil_${perfil.id}_poupancaInicial', 999.0);
    await prefs.setInt('diaCorte', 2);
    await prefs.setDouble('poupancaInicial', 111.0);

    await MigrationService.migrar();

    expect(await SettingsService.getDiaCorteDoPerfil(perfil.id!), 20);
    expect(
      await SettingsService.getPoupancaInicialDoPerfil(perfil.id!),
      999.0,
    );
    expect(prefs.containsKey('diaCorte'), isFalse);
    expect(prefs.containsKey('poupancaInicial'), isFalse);
    expect(await ProfileService.instance.listarPerfis(), hasLength(1));
  });

  test(
      'perfis já existentes (flags v1=true): migra settings parciais '
      'sem sobrescrever o que já existe', () async {
    // Registo já existente (simula migração anterior / crash).
    final existente = await ProfileService.instance.criarPerfil(
      nome: 'Principal',
      dbFile: 'financas.db',
    );

    SharedPreferences.setMockInitialValues({
      'perfisMigrado_v1': true,
      'diaCorte': 12,
      'poupancaInicial': 300.0,
      'perfil_${existente.id}_diaCorte': 20, // já copiado antes do crash
    });

    await MigrationService.migrar();

    expect(await ProfileService.instance.listarPerfis(), hasLength(1));
    // diaCorte prefixado existente mantém-se (não é sobrescrito pelo legado).
    expect(await SettingsService.getDiaCorteDoPerfil(existente.id!), 20);
    // poupancaInicial em falta é completada a partir do legado.
    expect(
      await SettingsService.getPoupancaInicialDoPerfil(existente.id!),
      300.0,
    );

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('diaCorte'), isFalse);
    expect(prefs.containsKey('poupancaInicial'), isFalse);
  });

  test('sem legado: principal e novo perfil usam defaults 1/0', () async {
    SharedPreferences.setMockInitialValues({});

    await MigrationService.migrar();

    final principal = (await ProfileService.instance.listarPerfis()).first;
    expect(await SettingsService.getDiaCorteDoPerfil(principal.id!), 1);
    expect(
      await SettingsService.getPoupancaInicialDoPerfil(principal.id!),
      0.0,
    );

    final novo = await ProfileService.instance.criarPerfil(nome: 'Novo');
    expect(await SettingsService.getDiaCorteDoPerfil(novo.id!), 1);
    expect(await SettingsService.getPoupancaInicialDoPerfil(novo.id!), 0.0);

    final prefs = await SharedPreferences.getInstance();
    // Novos perfis não herdam chaves globais nem ganham chaves supérfluas.
    expect(prefs.containsKey('diaCorte'), isFalse);
    expect(prefs.containsKey('perfil_${novo.id}_diaCorte'), isFalse);
  });
}
