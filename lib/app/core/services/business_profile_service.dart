// lib/app/core/services/business_profile_service.dart
//
// Interruptor único de las funciones de farmacia.
//
// El perfil del negocio lo decide Baudity en el servidor y llega en el primer
// nivel de `GET /organizations/current`. La app lo guarda en Isar con la
// organización, así que este servicio responde igual con o sin internet.
//
// Todo negocio que no sea exactamente `'pharmacy'` (o un servidor anterior,
// que no envía el campo) es un negocio general: ningún código de farmacia se
// ejecuta.
import 'dart:async';

import 'package:get/get.dart';
import 'package:isar/isar.dart';

import '../../../features/settings/data/models/isar/isar_organization.dart';
import 'tenant_datetime_service.dart';

class BusinessProfileService extends GetxService {
  BusinessProfileService(this._isar);

  final Isar _isar;
  StreamSubscription<void>? _watch;

  static const String pharmacy = 'pharmacy';
  static const String general = 'general';
  static const int defaultQuarantineDays = 90;

  final RxString _profile = general.obs;
  final RxInt _quarantineDays = defaultQuarantineDays.obs;

  /// Perfil actual (`'general'` o `'pharmacy'`), observable.
  String get profile => _profile.value;
  int get days => _quarantineDays.value;

  /// `true` solo si el servicio está registrado y el perfil es exactamente
  /// `'pharmacy'`. Leerlo dentro de un `Obx` hace que la pantalla se
  /// actualice cuando cambia.
  static bool get isPharmacy {
    if (!Get.isRegistered<BusinessProfileService>()) return false;
    return Get.find<BusinessProfileService>()._profile.value == pharmacy;
  }

  /// Días de cuarentena antes del vencimiento (90 si no está configurado).
  static int get quarantineDays {
    if (!Get.isRegistered<BusinessProfileService>()) {
      return defaultQuarantineDays;
    }
    return Get.find<BusinessProfileService>()._quarantineDays.value;
  }

  /// Hoy, como día de calendario del negocio (reloj del equipo en la zona
  /// del negocio).
  static DateTime today() {
    try {
      if (Get.isRegistered<TenantDateTimeService>()) {
        return Get.find<TenantDateTimeService>().startOfToday();
      }
    } catch (_) {}
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  /// Carga el perfil desde Isar y queda atento a cada guardado de la
  /// organización (descarga, ajustes, cambio de negocio, cierre de sesión).
  Future<BusinessProfileService> init() async {
    await reload();
    try {
      _watch = _isar.isarOrganizations.watchLazy().listen((_) => reload());
    } catch (_) {}
    return this;
  }

  /// Vuelve a leer el perfil guardado en el equipo.
  Future<void> reload() async {
    try {
      final organization = await _isar.isarOrganizations
          .filter()
          .deletedAtIsNull()
          .findFirst();
      apply(
        organization?.businessProfile,
        organization?.expiryQuarantineDays,
      );
    } catch (_) {
      // Sin base local no hay perfil: negocio general.
      apply(null, null);
    }
  }

  /// Aplica un perfil ya leído. Cualquier valor que no sea `'pharmacy'` es
  /// general; días fuera de 1..365 vuelven a 90.
  void apply(String? businessProfile, int? expiryQuarantineDays) {
    _profile.value = businessProfile == pharmacy ? pharmacy : general;
    final days = expiryQuarantineDays;
    _quarantineDays.value =
        (days != null && days >= 1 && days <= 365) ? days : defaultQuarantineDays;
  }

  @override
  void onClose() {
    _watch?.cancel();
    super.onClose();
  }
}
