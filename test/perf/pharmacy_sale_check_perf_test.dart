// La revisión de farmacia al agregar un producto a la factura lee lotes de
// la base local. Debe ir por el índice de producto y no hacer lenta la
// factura: < 20 ms con 20.000 lotes en el equipo.
//
// Siempre en una carpeta temporal. Tamaño con BAUDEX_PERF_BATCHES.
import 'dart:ffi';
import 'dart:io';

import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:baudex_desktop/features/inventory/data/pharmacy_lots.dart';
import 'package:baudex_desktop/features/inventory/domain/rules/batch_expiry_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';

void main() {
  final count =
      int.tryParse(Platform.environment['BAUDEX_PERF_BATCHES'] ?? '') ?? 20000;
  const products = 2500; // 8 lotes por producto

  test('revisión de venta con $count lotes en el equipo', () async {
    final lib = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/'
        'isar_flutter_libs-3.1.0+1/macos/libisar.dylib';
    await Isar.initializeIsarCore(libraries: {Abi.current(): lib});
    final dir = await Directory.systemTemp.createTemp('isar_farmacia_perf');
    final isar = await Isar.open([IsarInventoryBatchSchema],
        directory: dir.path, maxSizeMiB: 1024);
    addTearDown(() async {
      await isar.close();
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    final today = DateTime(2026, 12, 3);
    for (var start = 0; start < count; start += 2000) {
      final rows = <IsarInventoryBatch>[];
      for (var i = start; i < start + 2000 && i < count; i++) {
        final entry = DateTime(2026, 1, 1).add(Duration(hours: i));
        rows.add(IsarInventoryBatch.create(
          serverId: 'batch-$i',
          productId: 'prod-${i % products}',
          productName: 'Producto ${i % products}',
          productSku: 'SKU-${i % products}',
          batchNumber: 'BATCH-$i',
          originalQuantity: 20,
          currentQuantity: i % 7 == 0 ? 0 : 12,
          consumedQuantity: i % 7 == 0 ? 20 : 8,
          unitCost: 1500,
          totalCost: 18000,
          entryDate: entry,
          expiryDate: DateTime(2026, 6, 1).add(Duration(days: i % 700)),
          status: i % 7 == 0
              ? IsarInventoryBatchStatus.depleted
              : IsarInventoryBatchStatus.active,
          supplierLotNumber: 'L$i',
          createdAt: entry,
          updatedAt: entry,
          isSynced: true,
        ));
      }
      await isar.writeTxn(() => isar.isarInventoryBatchs.putAll(rows));
    }
    expect(await isar.isarInventoryBatchs.count(), count);

    Future<PharmacySaleCheck> check(String productId) async {
      final lots = await pharmacyLotsOf(isar, productId);
      return checkPharmacySale(3, 96, lots, today);
    }

    // Primera lectura (base recién abierta): también cuenta.
    final cold = Stopwatch()..start();
    final first = await check('prod-1234');
    cold.stop();
    expect(first.expiredQty + first.sellable, greaterThan(0));

    // 300 productos distintos, como una jornada de caja.
    final times = <int>[];
    for (var i = 0; i < 300; i++) {
      final watch = Stopwatch()..start();
      await check('prod-${(i * 37) % products}');
      watch.stop();
      times.add(watch.elapsedMicroseconds);
    }
    times.sort();
    final median = times[times.length ~/ 2] / 1000;
    final p95 = times[(times.length * 0.95).floor()] / 1000;
    final worst = times.last / 1000;
    final lotsRead = (await pharmacyLotsOf(isar, 'prod-10')).length;

    // ignore: avoid_print
    print('FARMACIA_PERF lotes=$count porProducto=$lotsRead '
        'primera=${(cold.elapsedMicroseconds / 1000).toStringAsFixed(2)}ms '
        'mediana=${median.toStringAsFixed(2)}ms p95=${p95.toStringAsFixed(2)}ms '
        'peor=${worst.toStringAsFixed(2)}ms');

    expect(lotsRead, count ~/ products, reason: 'solo los lotes del producto');
    // La primera lectura incluye abrir la consulta: margen para equipos
    // ocupados (medido: ~14 ms). Las demás, < 20 ms.
    expect(cold.elapsedMilliseconds, lessThan(60));
    expect(p95, lessThan(20));
    expect(worst, lessThan(20));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
