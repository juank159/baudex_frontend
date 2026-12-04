// Orden de consumo de lotes en el equipo (base Isar real, sin internet):
// en farmacia sale primero lo que vence antes y nunca un lote vencido; en
// un negocio general, el orden de siempre (por fecha de entrada).
import 'dart:ffi';
import 'dart:io';

import 'package:baudex_desktop/app/data/local/isar_database.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:baudex_desktop/features/inventory/data/pharmacy_lots.dart';
import 'package:baudex_desktop/features/inventory/data/repositories/inventory_offline_repository.dart';
import 'package:baudex_desktop/features/inventory/domain/rules/batch_expiry_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';

import '../pharmacy/pharmacy_profile_helper.dart';

void main() {
  late Directory dir;
  late Isar isar;
  late InventoryOfflineRepository repo;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  setUpAll(() async {
    final lib = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/'
        'isar_flutter_libs-3.1.0+1/macos/libisar.dylib';
    await Isar.initializeIsarCore(libraries: {Abi.current(): lib});
  });

  IsarInventoryBatch batch(
    String id, {
    required DateTime entry,
    int? expiresIn,
    int qty = 10,
    IsarInventoryBatchStatus status = IsarInventoryBatchStatus.active,
    String productId = 'prod-1',
  }) =>
      IsarInventoryBatch.create(
        serverId: id,
        productId: productId,
        productName: 'Acetaminofén',
        productSku: 'ACE',
        batchNumber: 'BATCH-$id',
        originalQuantity: qty,
        currentQuantity: qty,
        consumedQuantity: 0,
        unitCost: 100,
        totalCost: 100.0 * qty,
        entryDate: entry,
        expiryDate: expiresIn == null
            ? null
            : DateTime(today.year, today.month, today.day + expiresIn),
        status: status,
        createdAt: entry,
        updatedAt: entry,
        isSynced: true,
        supplierLotNumber: 'L-$id',
      );

  setUp(() async {
    Get.testMode = true;
    dir = await Directory.systemTemp.createTemp('isar_farmacia_fefo');
    isar = await Isar.open([IsarInventoryBatchSchema], directory: dir.path);
    IsarDatabase.debugSetDatabase(isar);
    repo = InventoryOfflineRepository();
    // A: entró primero pero vence después. B: entró después y vence antes.
    // C: sin fecha. D: vencido (y es el más antiguo).
    await isar.writeTxn(() => isar.isarInventoryBatchs.putAll([
          batch('A', entry: DateTime(2026, 1, 10), expiresIn: 300),
          batch('B', entry: DateTime(2026, 3, 10), expiresIn: 20),
          batch('C', entry: DateTime(2026, 2, 10)),
          batch('D', entry: DateTime(2025, 12, 1), expiresIn: -5),
          batch('X', entry: DateTime(2025, 1, 1), productId: 'otro'),
        ]));
  });

  tearDown(() async {
    Get.reset();
    IsarDatabase.debugSetDatabase(null);
    await isar.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  Future<List<String>> consumed(int quantity) async {
    final result = await repo.calculateFifoConsumption('prod-1', quantity);
    return result.fold(
      (failure) => ['FALLA: ${failure.message}'],
      (list) => [
        for (final c in list) '${c.lot.lotNumber}:${c.quantityConsumed}',
      ],
    );
  }

  group('negocio general: por fecha de entrada, como siempre', () {
    for (final profile in <String?>['sin servicio', 'general', null]) {
      test('perfil: ${profile ?? 'servidor anterior'}', () async {
        if (profile != 'sin servicio') useBusinessProfile(profile);
        // D (vencido, el más antiguo) sale primero: así es hoy.
        expect(await consumed(35),
            ['BATCH-D:10', 'BATCH-A:10', 'BATCH-C:10', 'BATCH-B:5']);
        expect(await consumed(4), ['BATCH-D:4']);
      });
    }
  });

  group('farmacia: FEFO saltando vencidos', () {
    setUp(() => useBusinessProfile('pharmacy'));

    test('primero el que vence antes; sin fecha al final; el vencido no sale',
        () async {
      expect(await consumed(4), ['BATCH-B:4']);
      expect(await consumed(25), ['BATCH-B:10', 'BATCH-A:10', 'BATCH-C:5']);
    });

    test('si lo no vencido no alcanza, falla y no toma el lote vencido',
        () async {
      final result = await consumed(31);
      expect(result.single, startsWith('FALLA'));
    });

    test('dos lotes que vencen igual: sale primero el que entró antes',
        () async {
      await isar.writeTxn(() => isar.isarInventoryBatchs.put(
          batch('E', entry: DateTime(2026, 2, 1), expiresIn: 20)));
      expect(await consumed(12), ['BATCH-E:10', 'BATCH-B:2']);
    });

    test('lote bloqueado no sale', () async {
      await isar.writeTxn(() => isar.isarInventoryBatchs.put(batch('F',
          entry: DateTime(2026, 2, 1),
          expiresIn: 5,
          status: IsarInventoryBatchStatus.blocked)));
      expect(await consumed(4), ['BATCH-B:4']);
    });
  });

  test('lectura de lotes para la revisión de venta: por producto, con el lote '
      'del fabricante y la cantidad exacta', () async {
    final lots = await pharmacyLotsOf(isar, 'prod-1');
    expect(lots.map((l) => l.id).toSet(), {'A', 'B', 'C', 'D'});
    final d = lots.firstWhere((l) => l.id == 'D');
    expect(d.lotNumber, 'L-D');
    expect(d.currentQuantity, 10.0);
    expect(d.status, 'active');

    final check = checkPharmacySale(31, 40, lots, today);
    expect(check.code, kNotEnoughUnexpired);
    expect(check.sellable, 30);
    expect(check.firstExpiredLot!.id, 'D');
    expect(checkPharmacySale(30, 40, lots, today).blocked, isFalse);
  });

  test('orden de farmacia sobre lotes de Isar (espejo de la venta en línea)',
      () async {
    final all = await isar.isarInventoryBatchs
        .where()
        .productIdEqualTo('prod-1')
        .findAll();
    expect(pharmacyConsumptionOrder(all, today).map((b) => b.serverId),
        ['B', 'A', 'C']);
  });
}
