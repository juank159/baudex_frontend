// Una base creada con la 1.0.27 debe abrir con el esquema nuevo sin perder
// nada, y una base ya usada con el esquema nuevo debe poder abrirse otra vez
// con la 1.0.27 (vuelta atrás). Los modelos de `schema_1_0_27/` son copia
// literal del commit 74078e5. Siempre en una carpeta temporal.
import 'dart:ffi';
import 'dart:io';

import 'package:baudex_desktop/app/data/local/enums/isar_enums.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:baudex_desktop/features/products/data/models/isar/isar_product.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/isar/isar_purchase_order.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/isar/isar_purchase_order_item.dart';
import 'package:baudex_desktop/features/settings/data/models/isar/isar_organization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';

import 'schema_1_0_27/isar_inventory_batch.dart' as v27;
import 'schema_1_0_27/isar_organization.dart' as v27;
import 'schema_1_0_27/isar_product.dart' as v27;
import 'schema_1_0_27/isar_purchase_order.dart' as v27;
import 'schema_1_0_27/isar_purchase_order_item.dart' as v27;

void main() {
  late Directory dir;

  setUpAll(() async {
    final lib = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/'
        'isar_flutter_libs-3.1.0+1/macos/libisar.dylib';
    await Isar.initializeIsarCore(libraries: {Abi.current(): lib});
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('isar_farmacia_esquema');
  });

  tearDown(() async {
    await Isar.getInstance()?.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  Future<Isar> openOld() => Isar.open([
        v27.IsarInventoryBatchSchema,
        v27.IsarOrganizationSchema,
        v27.IsarProductSchema,
        v27.IsarPurchaseOrderSchema,
        v27.IsarPurchaseOrderItemSchema,
      ], directory: dir.path);

  Future<Isar> openNew() => Isar.open([
        IsarInventoryBatchSchema,
        IsarOrganizationSchema,
        IsarProductSchema,
        IsarPurchaseOrderSchema,
        IsarPurchaseOrderItemSchema,
      ], directory: dir.path);

  final day = DateTime(2026, 11, 1);

  Future<void> seedOld(Isar old) => old.writeTxn(() async {
        await old.collection<v27.IsarInventoryBatch>().putAll([
          for (var i = 0; i < 50; i++)
            v27.IsarInventoryBatch.create(
              serverId: 'batch-$i',
              productId: 'prod-${i % 5}',
              productName: 'Producto ${i % 5}',
              productSku: 'SKU-${i % 5}',
              batchNumber: 'BATCH-$i',
              originalQuantity: 10 + i,
              currentQuantity: 4 + i,
              consumedQuantity: 6,
              unitCost: 1500,
              totalCost: 1500.0 * (4 + i),
              entryDate: day,
              expiryDate: i.isEven ? DateTime(2027, 1, 15) : null,
              status: v27.IsarInventoryBatchStatus.active,
              purchaseOrderId: 'po-1',
              warehouseId: 'wh-1',
              createdAt: day,
              updatedAt: day,
              isSynced: true,
            ),
        ]);
        await old.collection<v27.IsarOrganization>().put(
              v27.IsarOrganization.create(
                serverId: 'org-1',
                name: 'Tienda La Esquina',
                slug: 'tienda-la-esquina',
                settingsJson: '{"cashRegisterEnabled":true}',
                subscriptionPlan: IsarSubscriptionPlan.values.first,
                subscriptionStatus: IsarSubscriptionStatus.values.first,
                isActive: true,
                currency: 'COP',
                locale: 'es',
                timezone: 'America/Bogota',
                createdAt: day,
                updatedAt: day,
                isSynced: true,
              ),
            );
        await old.collection<v27.IsarProduct>().putAll([
          for (var i = 0; i < 5; i++)
            v27.IsarProduct.create(
              serverId: 'prod-$i',
              name: 'Producto $i',
              sku: 'SKU-$i',
              barcode: '77000000000$i',
              type: IsarProductType.product,
              status: IsarProductStatus.active,
              stock: 20.5 + i,
              minStock: 2,
              categoryId: 'cat-1',
              createdAt: day,
              updatedAt: day,
              isSynced: true,
              taxCategory: IsarTaxCategory.iva,
              taxRate: 19,
              isTaxable: true,
              hasRetention: false,
            ),
        ]);
        await old.collection<v27.IsarPurchaseOrder>().put(
              v27.IsarPurchaseOrder.create(
                serverId: 'po-1',
                orderNumber: 'PO-000001',
                supplierId: 'sup-1',
                supplierName: 'Distribuidora Central',
                status: IsarPurchaseOrderStatus.received,
                priority: IsarPurchaseOrderPriority.values.first,
                orderDate: day,
                deliveredDate: day,
                subtotal: 50000,
                taxAmount: 0,
                discountAmount: 0,
                totalAmount: 50000,
                createdAt: day,
                updatedAt: day,
                isSynced: true,
              ),
            );
      });

  test('base 1.0.27 → esquema nuevo: abre, no pierde nada y lo nuevo llega vacío',
      () async {
    final old = await openOld();
    await seedOld(old);
    await old.close();

    final isar = await openNew();
    expect(await isar.collection<IsarInventoryBatch>().count(), 50);
    expect(await isar.collection<IsarProduct>().count(), 5);
    expect(await isar.collection<IsarOrganization>().count(), 1);
    expect(await isar.collection<IsarPurchaseOrder>().count(), 1);

    final batch =
        await isar.collection<IsarInventoryBatch>().getByServerId('batch-7');
    expect(batch!.originalQuantity, 17);
    expect(batch.currentQuantity, 11);
    expect(batch.consumedQuantity, 6);
    expect(batch.currentQtyExact, isNull);
    expect(batch.supplierLotNumber, isNull);
    expect(batch.sanitaryRegistry, isNull);
    // Lectura: exacto ?? entero.
    expect(batch.currentQty, 11.0);
    expect(batch.originalQty, 17.0);
    expect(batch.expiryDate, isNull);
    expect((await isar.collection<IsarInventoryBatch>().getByServerId('batch-8'))!.expiryDate,
        DateTime(2027, 1, 15));
    // El índice por producto sigue respondiendo.
    expect(
        await isar.collection<IsarInventoryBatch>().where().productIdEqualTo('prod-2').count(),
        10);

    final organization = await isar.collection<IsarOrganization>().where().findFirst();
    expect(organization!.name, 'Tienda La Esquina');
    expect(organization.businessProfile, isNull, reason: 'negocio general');
    expect(organization.expiryQuarantineDays, isNull);
    expect(organization.settingsJson, '{"cashRegisterEnabled":true}');

    final product = await isar.collection<IsarProduct>().getByServerId('prod-3');
    expect(product!.stock, 23.5);
    expect(product.barcode, '770000000003');
    expect(product.taxRate, 19);
    expect(product.hasExpirationTracking, isNull);
    expect(product.sanitaryRegistry, isNull);

    final order = await isar.collection<IsarPurchaseOrder>().getByServerId('po-1');
    expect(order!.totalAmount, 50000);
    expect(order.supplierInvoiceNumber, isNull);
    expect(order.supplierInvoiceDate, isNull);
  });

  test('vuelta atrás: la 1.0.27 abre una base usada con el esquema nuevo y '
      'conserva los enteros; al regresar, manda el entero', () async {
    var old = await openOld();
    await seedOld(old);
    await old.close();

    // Uso con la versión nueva: consumo con decimales y datos de farmacia.
    var isar = await openNew();
    await isar.writeTxn(() async {
      final batch = await isar.collection<IsarInventoryBatch>().getByServerId('batch-7');
      batch!
        ..consume(2.5)
        ..supplierLotNumber = 'L2291'
        ..sanitaryRegistry = 'INVIMA 2019M-0012345';
      await isar.collection<IsarInventoryBatch>().put(batch);
      final organization = await isar.collection<IsarOrganization>().where().findFirst();
      organization!
        ..businessProfile = 'pharmacy'
        ..expiryQuarantineDays = 60;
      await isar.collection<IsarOrganization>().put(organization);
    });
    var batch = await isar.collection<IsarInventoryBatch>().getByServerId('batch-7');
    expect(batch!.currentQty, 8.5);
    expect(batch.currentQuantity, 9, reason: 'entero redondeado');
    await isar.close();

    // La 1.0.27 la abre y trabaja con los enteros.
    old = await openOld();
    final oldBatches = old.collection<v27.IsarInventoryBatch>();
    expect(await oldBatches.count(), 50);
    final oldBatch = await oldBatches.getByServerId('batch-7');
    expect(oldBatch!.currentQuantity, 9);
    expect(oldBatch.originalQuantity, 17);
    await old.writeTxn(() async {
      oldBatch.consume(4);
      await oldBatches.put(oldBatch);
    });
    expect((await old.collection<v27.IsarOrganization>().where().findFirst())!
        .name, 'Tienda La Esquina');
    await old.close();

    // De regreso a la versión nueva: vale lo que dejó la 1.0.27.
    isar = await openNew();
    batch = await isar.collection<IsarInventoryBatch>().getByServerId('batch-7');
    expect(batch!.currentQuantity, 5);
    expect(batch.currentQty, 5.0,
        reason: 'el exacto viejo no puede ganarle al entero que cambió');
    // Isar 3, al abrir con el esquema anterior, BORRA las propiedades que
    // ese esquema no conoce: lote, INVIMA, exactos y perfil vuelven vacíos y
    // se recuperan con la siguiente descarga del servidor.
    expect(batch.currentQtyExact, isNull);
    expect(batch.supplierLotNumber, isNull);
    expect(batch.sanitaryRegistry, isNull);
    expect(
        (await isar.collection<IsarOrganization>().where().findFirst())!
            .businessProfile,
        isNull);
    expect(await isar.collection<IsarInventoryBatch>().count(), 50);
  });
}
