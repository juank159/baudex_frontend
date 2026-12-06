// QA 1.0.33: agregar el estado `closed` al enum de órdenes NO cambia el
// estado de las órdenes ya guardadas en los equipos. Isar guarda el estado
// por NOMBRE (`@Enumerated(EnumType.name)`), no por posición.
//
// Se guardan órdenes con TODOS los estados que existían antes (incluido
// `rejected`, que ya no se usa) con el esquema 1.0.27 y se leen con el
// esquema actual. Siempre en una carpeta temporal (nunca el Isar real).
import 'dart:ffi';
import 'dart:io';

import 'package:baudex_desktop/app/data/local/enums/isar_enums.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/isar/isar_purchase_order.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/isar/isar_purchase_order_item.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/entities/purchase_order.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';

import '../pharmacy/schema_1_0_27/isar_purchase_order.dart' as v27;
import '../pharmacy/schema_1_0_27/isar_purchase_order_item.dart' as v27;

void main() {
  late Directory dir;

  // Estados tal como estaban antes de 1.0.33 (en ese orden).
  const oldNames = [
    'draft', 'pending', 'approved', 'rejected', 'sent',
    'partiallyReceived', 'received', 'cancelled',
  ];

  setUpAll(() async {
    final lib = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/'
        'isar_flutter_libs-3.1.0+1/macos/libisar.dylib';
    await Isar.initializeIsarCore(libraries: {Abi.current(): lib});
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('isar_po_estado');
  });

  tearDown(() async {
    await Isar.getInstance()?.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  test('el enum conserva nombres y orden viejos; closed va al final', () {
    final names = IsarPurchaseOrderStatus.values.map((e) => e.name).toList();
    expect(names.sublist(0, oldNames.length), oldNames);
    expect(names.last, 'closed');
  });

  test('órdenes guardadas con la versión vieja se leen con su mismo estado',
      () async {
    final day = DateTime(2026, 11, 1);
    final old = await Isar.open(
        [v27.IsarPurchaseOrderSchema, v27.IsarPurchaseOrderItemSchema],
        directory: dir.path);
    await old.writeTxn(() async {
      for (final name in oldNames) {
        await old.collection<v27.IsarPurchaseOrder>().put(
              v27.IsarPurchaseOrder.create(
                serverId: 'po-$name',
                orderNumber: 'PO-$name',
                supplierId: 'sup-1',
                supplierName: 'Proveedor',
                status: IsarPurchaseOrderStatus.values.byName(name),
                priority: IsarPurchaseOrderPriority.values.first,
                orderDate: day,
                subtotal: 1000,
                taxAmount: 0,
                discountAmount: 0,
                totalAmount: 1000,
                createdAt: day,
                updatedAt: day,
                isSynced: true,
              ),
            );
      }
    });
    await old.close();

    final isar = await Isar.open(
        [IsarPurchaseOrderSchema, IsarPurchaseOrderItemSchema],
        directory: dir.path);
    for (final name in oldNames) {
      final o = await isar.collection<IsarPurchaseOrder>().getByServerId('po-$name');
      expect(o!.status.name, name, reason: 'orden guardada como $name');
    }
    // Y una orden cerrada se guarda y se lee como cerrada.
    await isar.writeTxn(() async {
      final o = (await isar.collection<IsarPurchaseOrder>().getByServerId('po-received'))!;
      o.status = IsarPurchaseOrderStatus.closed;
      await isar.collection<IsarPurchaseOrder>().put(o);
    });
    final closed = await isar.collection<IsarPurchaseOrder>().getByServerId('po-received');
    expect(closed!.status, IsarPurchaseOrderStatus.closed);
    expect(closed.toEntity().status, PurchaseOrderStatus.closed);
  });
}
