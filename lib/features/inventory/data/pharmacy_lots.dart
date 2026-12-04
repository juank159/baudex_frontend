// lib/features/inventory/data/pharmacy_lots.dart
//
// Puente entre los lotes guardados en el equipo (Isar) y la regla pura de
// vencimiento. Todo se lee de la base local: funciona sin internet.
import 'package:isar/isar.dart';

import '../domain/rules/batch_expiry_rules.dart';
import 'models/isar/isar_inventory_batch.dart';

/// Un lote del equipo, visto por la regla de vencimiento.
ExpiryLot<IsarInventoryBatch> expiryLotOf(IsarInventoryBatch batch) =>
    ExpiryLot<IsarInventoryBatch>(
      id: batch.serverId,
      // Para el cajero, el lote es el del fabricante (el que está en la
      // caja); si no se registró, el número interno.
      lotNumber: (batch.supplierLotNumber?.trim().isNotEmpty ?? false)
          ? batch.supplierLotNumber
          : batch.batchNumber,
      expirationDate: batch.expiryDate,
      entryDate: batch.entryDate,
      status: batch.status.name,
      currentQuantity: batch.currentQty,
      source: batch,
    );

/// Lotes de un producto, por el índice de producto (no recorre la tabla).
Future<List<ExpiryLot<IsarInventoryBatch>>> pharmacyLotsOf(
  Isar isar,
  String productId,
) async {
  final batches = await isar.isarInventoryBatchs
      .where()
      .productIdEqualTo(productId)
      .filter()
      .deletedAtIsNull()
      .findAll();
  return [for (final batch in batches) expiryLotOf(batch)];
}

/// Lotes en el orden en que se consumen en farmacia (primero el que vence
/// antes, sin vencidos ni bloqueados), ya como lotes de Isar.
List<IsarInventoryBatch> pharmacyConsumptionOrder(
  Iterable<IsarInventoryBatch> batches,
  DateTime today,
) =>
    [
      for (final lot in consumptionOrder(batches.map(expiryLotOf), today))
        lot.source!,
    ];
