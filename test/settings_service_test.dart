import 'package:app_fina/models/perfil.dart';
import 'package:app_fina/services/profile_service.dart';
import 'package:app_fina/services/settings_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const perfil1 = Perfil(
    id: 1,
    nome: 'P1',
    dbFile: 'perfil_1.db',
    criadoEm: '2026-01-01T00:00:00.000',
  );
  const perfil2 = Perfil(
    id: 2,
    nome: 'P2',
    dbFile: 'perfil_2.db',
    criadoEm: '2026-01-01T00:00:00.000',
  );

  tearDown(() {
    ProfileService.instance.definirPerfilAtivoParaTestes(null);
  });

  group('SettingsService — isolamento por perfil', () {
    test('perfil 1 com 15/500 e perfil 2 com defaults 1/0', () async {
      SharedPreferences.setMockInitialValues({
        'perfil_1_diaCorte': 15,
        'perfil_1_poupancaInicial': 500.0,
      });

      expect(await SettingsService.getDiaCorteDoPerfil(1), 15);
      expect(await SettingsService.getPoupancaInicialDoPerfil(1), 500.0);
      expect(await SettingsService.getDiaCorteDoPerfil(2), 1);
      expect(await SettingsService.getPoupancaInicialDoPerfil(2), 0.0);
    });

    test('chaves globais legadas NÃO vazam para perfis novos', () async {
      SharedPreferences.setMockInitialValues({
        'diaCorte': 15,
        'poupancaInicial': 500.0,
      });

      // Leitura explícita por id: nunca usa chaves globais.
      expect(await SettingsService.getDiaCorteDoPerfil(1), 1);
      expect(await SettingsService.getPoupancaInicialDoPerfil(1), 0.0);
      expect(await SettingsService.getDiaCorteDoPerfil(2), 1);
      expect(await SettingsService.getPoupancaInicialDoPerfil(2), 0.0);

      // Leitura do perfil ativo (id 2) também não usa chaves globais.
      ProfileService.instance.definirPerfilAtivoParaTestes(perfil2);
      expect(await SettingsService.getDiaCorte(), 1);
      expect(await SettingsService.getPoupancaInicial(), 0.0);
    });

    test('atualizações num perfil não afetam outro', () async {
      SharedPreferences.setMockInitialValues({
        'perfil_1_diaCorte': 15,
        'perfil_1_poupancaInicial': 500.0,
      });

      ProfileService.instance.definirPerfilAtivoParaTestes(perfil1);
      expect(await SettingsService.getDiaCorte(), 15);
      expect(await SettingsService.getPoupancaInicial(), 500.0);

      ProfileService.instance.definirPerfilAtivoParaTestes(perfil2);
      expect(await SettingsService.getDiaCorte(), 1);
      expect(await SettingsService.getPoupancaInicial(), 0.0);
      await SettingsService.setDiaCorte(25);
      await SettingsService.setPoupancaInicial(250.5);

      ProfileService.instance.definirPerfilAtivoParaTestes(perfil1);
      expect(await SettingsService.getDiaCorte(), 15);
      expect(await SettingsService.getPoupancaInicial(), 500.0);

      ProfileService.instance.definirPerfilAtivoParaTestes(perfil2);
      expect(await SettingsService.getDiaCorte(), 25);
      expect(await SettingsService.getPoupancaInicial(), 250.5);
    });

    test('sem perfil ativo lê defaults e escrever falha', () async {
      SharedPreferences.setMockInitialValues({
        'diaCorte': 10,
        'poupancaInicial': 99.0,
      });
      ProfileService.instance.definirPerfilAtivoParaTestes(null);

      expect(await SettingsService.getDiaCorte(), 1);
      expect(await SettingsService.getPoupancaInicial(), 0.0);
      await expectLater(
        SettingsService.setDiaCorte(5),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        SettingsService.setPoupancaInicial(5.0),
        throwsA(isA<StateError>()),
      );
    });

    test('removerDefinicoesDoPerfil remove só as chaves do perfil', () async {
      SharedPreferences.setMockInitialValues({
        'perfil_1_diaCorte': 15,
        'perfil_1_poupancaInicial': 500.0,
        'perfil_2_diaCorte': 20,
        'perfil_2_poupancaInicial': 900.0,
        'diaCorte': 7,
      });

      await SettingsService.removerDefinicoesDoPerfil(1);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('perfil_1_diaCorte'), isFalse);
      expect(prefs.containsKey('perfil_1_poupancaInicial'), isFalse);
      expect(prefs.getInt('perfil_2_diaCorte'), 20);
      expect(prefs.getDouble('perfil_2_poupancaInicial'), 900.0);
      expect(prefs.getInt('diaCorte'), 7);
    });
  });
}
