// lib/features/inventory/presentation/controllers/pharmacy_expiry_counter.dart
//
// Farmacia: conteo de lotes vencidos y por vencer para el menú lateral y el
// tablero. Usa la MISMA lectura y la MISMA regla que la tarjeta de
// Inventario (readPharmacyExpiryRows + pharmacyCounts), así los números
// coinciden. Lee la base del equipo: funciona sin internet.
//
// En un negocio que no es farmacia no lee nada y el conteo queda en 0.
import 'dart:async';

import 'package:get/get.dart';

import '../../../../app/core/mixins/sync_auto_refresh_mixin.dart';
import '../../../../app/core/services/business_profile_service.dart';
import '../../../../app/data/local/isar_database.dart';
import '../../../../app/data/local/sync_service.dart';
import '../../data/pharmacy_expiry_reader.dart';
import '../../domain/rules/pharmacy_expiry_rows.dart';

class PharmacyExpiryCounter extends GetxController with SyncAutoRefreshMixin {
  PharmacyExpiryCounter({
    Future<List<PharmacyExpiryRow>> Function()? reader,
    bool Function()? isPharmacy,
  })  : _reader = reader ??
            (() => readPharmacyExpiryRows(IsarDatabase.instance.database)),
        _isPharmacy = isPharmacy ?? (() => BusinessProfileService.isPharmacy);

  final Future<List<PharmacyExpiryRow>> Function() _reader;
  final bool Function() _isPharmacy;

  /// Instancia única de la app (se crea al primer uso).
  static PharmacyExpiryCounter instance() {
    if (Get.isRegistered<PharmacyExpiryCounter>()) {
      return Get.find<PharmacyExpiryCounter>();
    }
    return Get.put(PharmacyExpiryCounter(), permanent: true);
  }

  final RxInt expired = 0.obs;
  final RxInt quarantine = 0.obs;

  /// Vencidos + por vencer (lo que muestra la insignia).
  int get total => expired.value + quarantine.value;

  Worker? _pendingWorker;
  int _lastPending = 0;
  bool _loading = false;
  bool _again = false;

  @override
  void onInit() {
    super.onInit();
    setupSyncListener();
    // Una baja o una venta guardada sin internet sube la cola: recalcular.
    try {
      final sync = Get.find<SyncService>();
      _lastPending = sync.pendingOperationsCount;
      _pendingWorker = ever<int>(sync.pendingOperationsCountObs, (n) {
        if (n > _lastPending) requestSyncRefresh();
        _lastPending = n;
      });
    } catch (_) {
      // Sin SyncService (pruebas).
    }
  }

  @override
  void onReady() {
    super.onReady();
    unawaited(refreshCounts());
  }

  @override
  Future<void> onSyncCompleted() => refreshCounts();

  /// Vuelve a contar desde la base del equipo.
  Future<void> refreshCounts() async {
    if (!_isPharmacy()) {
      expired.value = 0;
      quarantine.value = 0;
      return;
    }
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    try {
      final rows = await _reader();
      final counts = pharmacyCounts(
        rows,
        BusinessProfileService.today(),
        BusinessProfileService.quarantineDays,
      );
      if (isClosed) return;
      expired.value = counts.expired;
      quarantine.value = counts.quarantine;
    } catch (_) {
      // Sin base local: se deja el último conteo.
    } finally {
      _loading = false;
      if (_again && !isClosed) {
        _again = false;
        unawaited(refreshCounts());
      }
    }
  }

  @override
  void onClose() {
    _pendingWorker?.dispose();
    super.onClose();
  }
}
