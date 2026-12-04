// Interruptor de farmacia: de dónde sale, qué pasa con un servidor anterior
// y que sigue respondiendo sin internet después de reiniciar la app.
import 'dart:ffi';
import 'dart:io';

import 'package:baudex_desktop/app/core/services/business_profile_service.dart';
import 'package:baudex_desktop/app/data/local/isar_database.dart';
import 'package:baudex_desktop/features/settings/data/models/isar/isar_organization.dart';
import 'package:baudex_desktop/features/settings/data/models/organization_model.dart';
import 'package:baudex_desktop/features/settings/data/repositories/organization_offline_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';

/// Respuesta de `GET /organizations/current`. [extra] = campos de primer
/// nivel que agrega el servidor nuevo.
Map<String, dynamic> serverOrganization({
  Map<String, dynamic> extra = const {},
  Map<String, dynamic> settings = const {},
}) =>
    {
      'id': 'org-1',
      'name': 'Droguería La Salud',
      'slug': 'drogueria-la-salud',
      'settings': {'cashRegisterEnabled': true, ...settings},
      'subscriptionPlan': 'basic',
      'subscriptionStatus': 'active',
      'isActive': true,
      'currency': 'COP',
      'locale': 'es',
      'timezone': 'America/Bogota',
      'createdAt': '2026-01-01T00:00:00.000Z',
      'updatedAt': '2026-12-01T00:00:00.000Z',
      ...extra,
    };

void main() {
  late Directory dir;
  late Isar isar;
  late OrganizationOfflineRepository offline;

  setUpAll(() async {
    final lib = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/'
        'isar_flutter_libs-3.1.0+1/macos/libisar.dylib';
    await Isar.initializeIsarCore(libraries: {Abi.current(): lib});
  });

  Future<Isar> open() =>
      Isar.open([IsarOrganizationSchema], directory: dir.path);

  setUp(() async {
    Get.testMode = true;
    dir = await Directory.systemTemp.createTemp('isar_farmacia_perfil');
    isar = await open();
    IsarDatabase.debugSetDatabase(isar);
    offline = OrganizationOfflineRepository();
  });

  tearDown(() async {
    Get.reset();
    IsarDatabase.debugSetDatabase(null);
    await isar.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  Future<BusinessProfileService> start() async {
    final service = BusinessProfileService(isar);
    Get.put<BusinessProfileService>(service, permanent: true);
    await service.init();
    return service;
  }

  Future<void> saveFromServer(Map<String, dynamic> json) async {
    final result =
        await offline.cacheOrganization(OrganizationModel.fromJson(json));
    expect(result.isRight(), isTrue, reason: '$result');
    // El aviso de Isar llega en otro turno del reloj.
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  test('sin servicio registrado: negocio general, 90 días', () {
    expect(Get.isRegistered<BusinessProfileService>(), isFalse);
    expect(BusinessProfileService.isPharmacy, isFalse);
    expect(BusinessProfileService.quarantineDays, 90);
  });

  test('sin organización guardada: general', () async {
    await start();
    expect(BusinessProfileService.isPharmacy, isFalse);
    expect(BusinessProfileService.quarantineDays, 90);
  });

  test('servidor anterior (no envía el campo de primer nivel): general, '
      'aunque settings lo traiga', () async {
    await start();
    await saveFromServer(serverOrganization(settings: {
      'businessProfile': 'pharmacy',
      'expiryQuarantineDays': 30,
    }));
    expect(BusinessProfileService.isPharmacy, isFalse,
        reason: 'la app nunca lee settings.businessProfile');
    expect(BusinessProfileService.quarantineDays, 90);
  });

  test('perfil general del servidor nuevo: general', () async {
    await start();
    await saveFromServer(serverOrganization(
        extra: {'businessProfile': 'general', 'expiryQuarantineDays': 90}));
    expect(BusinessProfileService.isPharmacy, isFalse);
  });

  test('farmacia: se enciende al guardar la organización, con sus días',
      () async {
    await start();
    expect(BusinessProfileService.isPharmacy, isFalse);
    await saveFromServer(serverOrganization(
        extra: {'businessProfile': 'pharmacy', 'expiryQuarantineDays': 60}));
    expect(BusinessProfileService.isPharmacy, isTrue);
    expect(BusinessProfileService.quarantineDays, 60);
  });

  test('valores raros no encienden nada: "Pharmacy", "farmacia", número',
      () async {
    await start();
    for (final raro in ['Pharmacy', 'farmacia', 'PHARMACY', '', 7]) {
      await saveFromServer(serverOrganization(
          extra: {'businessProfile': raro, 'expiryQuarantineDays': 0}));
      expect(BusinessProfileService.isPharmacy, isFalse, reason: '$raro');
      expect(BusinessProfileService.quarantineDays, 90,
          reason: 'días fuera de 1..365 vuelven a 90');
    }
  });

  test('Baudity apaga el perfil: la app vuelve a general sin versión nueva',
      () async {
    await start();
    await saveFromServer(
        serverOrganization(extra: {'businessProfile': 'pharmacy'}));
    expect(BusinessProfileService.isPharmacy, isTrue);
    await saveFromServer(
        serverOrganization(extra: {'businessProfile': 'general'}));
    expect(BusinessProfileService.isPharmacy, isFalse);
  });

  test('el negocio vuelve a un servidor anterior: general', () async {
    await start();
    await saveFromServer(
        serverOrganization(extra: {'businessProfile': 'pharmacy'}));
    await saveFromServer(serverOrganization());
    expect(BusinessProfileService.isPharmacy, isFalse);
  });

  test('sin internet tras reiniciar: sale de Isar', () async {
    await offline.cacheOrganization(OrganizationModel.fromJson(
        serverOrganization(extra: {
      'businessProfile': 'pharmacy',
      'expiryQuarantineDays': 45,
    })));
    // "Reinicio": se cierra la base, se pierde todo lo que había en memoria
    // y no hay ninguna llamada al servidor.
    await isar.close();
    Get.reset();
    isar = await open();
    IsarDatabase.debugSetDatabase(isar);

    expect(BusinessProfileService.isPharmacy, isFalse,
        reason: 'antes de arrancar el servicio');
    await start();
    expect(BusinessProfileService.isPharmacy, isTrue);
    expect(BusinessProfileService.quarantineDays, 45);
  });

  test('editar ajustes del negocio en este equipo no apaga el perfil',
      () async {
    await start();
    await saveFromServer(serverOrganization(
        extra: {'businessProfile': 'pharmacy', 'expiryQuarantineDays': 60}));
    // Cambio local (sin cola registrada el repositorio avisa, pero guarda).
    await offline.updateCurrentOrganization({
      'name': 'Droguería La Salud 2',
      'settings': {'cashRegisterEnabled': false},
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(BusinessProfileService.isPharmacy, isTrue);
    expect(BusinessProfileService.quarantineDays, 60);
  });

  test('el modelo no devuelve el perfil al servidor', () {
    final model = OrganizationModel.fromJson(serverOrganization(
        extra: {'businessProfile': 'pharmacy', 'expiryQuarantineDays': 60}));
    expect(model.businessProfile, 'pharmacy');
    expect(model.toJson().containsKey('businessProfile'), isFalse);
    expect(model.toJson().containsKey('expiryQuarantineDays'), isFalse);
  });
}
