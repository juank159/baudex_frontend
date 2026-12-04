// Lista de cuarentena y reporte de auditoría de farmacia, leídos de la base
// del equipo (Isar real, sin internet).
import 'dart:ffi';
import 'dart:io';

import 'package:baudex_desktop/app/data/local/enums/isar_enums.dart';
import 'package:baudex_desktop/app/data/local/isar_database.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:baudex_desktop/features/inventory/data/pharmacy_expiry_reader.dart';
import 'package:baudex_desktop/features/inventory/domain/rules/pharmacy_expiry_rows.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/get_inventory_batches_usecase.dart';
import 'package:baudex_desktop/features/inventory/presentation/controllers/inventory_batches_controller.dart';
import 'package:baudex_desktop/features/inventory/presentation/services/pharmacy_audit_export_service.dart';
import 'package:baudex_desktop/features/products/data/models/isar/isar_product.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/isar/isar_purchase_order.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/isar/isar_purchase_order_item.dart';
import 'package:baudex_desktop/features/suppliers/data/models/isar/isar_supplier.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';

import '../pharmacy/pharmacy_profile_helper.dart';

class _GetBatches extends Mock implements GetInventoryBatchesUseCase {}

void main() {
  late Directory dir;
  late Isar isar;
  final today = DateTime(2026, 12, 3);
  final entry = DateTime(2026, 11, 20);

  setUpAll(() async {
    final lib = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/'
        'isar_flutter_libs-3.1.0+1/macos/libisar.dylib';
    await Isar.initializeIsarCore(libraries: {Abi.current(): lib});
  });

  IsarInventoryBatch batch(
    String id, {
    required String productId,
    DateTime? expires,
    int qty = 10,
    int original = 10,
    IsarInventoryBatchStatus status = IsarInventoryBatchStatus.active,
    String? lot,
    String? invima,
    String? orderId = 'po-1',
  }) =>
      IsarInventoryBatch.create(
        serverId: id,
        productId: productId,
        productName: 'nombre viejo del lote',
        productSku: 'sku-viejo',
        batchNumber: 'BATCH-$id',
        originalQuantity: original,
        currentQuantity: qty,
        consumedQuantity: original - qty,
        unitCost: 100,
        totalCost: 100.0 * qty,
        entryDate: entry,
        expiryDate: expires,
        status: status,
        purchaseOrderId: orderId,
        supplierName: 'Proveedor Principal',
        createdAt: entry,
        updatedAt: entry,
        isSynced: true,
        supplierLotNumber: lot,
        sanitaryRegistry: invima,
      );

  IsarProduct product(String id, String name, {String? invima}) =>
      IsarProduct.create(
        serverId: id,
        name: name,
        sku: 'SKU-$id',
        type: IsarProductType.product,
        status: IsarProductStatus.active,
        stock: 10,
        minStock: 0,
        categoryId: 'c',
        createdAt: entry,
        updatedAt: entry,
        isSynced: true,
        taxCategory: IsarTaxCategory.noGravado,
        taxRate: 0,
        isTaxable: false,
        hasRetention: false,
        hasExpirationTracking: true,
        sanitaryRegistry: invima,
      );

  setUp(() async {
    Get.testMode = true;
    dir = await Directory.systemTemp.createTemp('isar_farmacia_auditoria');
    isar = await Isar.open([
      IsarInventoryBatchSchema,
      IsarProductSchema,
      IsarPurchaseOrderSchema,
      IsarPurchaseOrderItemSchema,
      IsarSupplierSchema,
    ], directory: dir.path);
    IsarDatabase.debugSetDatabase(isar);

    await isar.writeTxn(() async {
      await isar.isarProducts.putAll([
        product('p-ace', 'Acetaminofén 500 mg', invima: 'INVIMA 2019M-0012345'),
        product('p-amo', 'Amoxicilina 500 mg'),
        product('p-ibu', 'Ibuprofeno 400 mg'),
      ]);
      await isar.isarSuppliers.put(IsarSupplier.create(
        serverId: 'sup-1',
        name: 'Distribuidora Central S.A.S.',
        documentType: IsarDocumentType.nit,
        documentNumber: '900123456-7',
        status: IsarSupplierStatus.active,
        currency: 'COP',
        paymentTermsDays: 30,
        creditLimit: 0,
        discountPercentage: 0,
        organizationId: 'org-1',
        createdAt: entry,
        updatedAt: entry,
        isSynced: true,
      ));
      await isar.isarPurchaseOrders.put(IsarPurchaseOrder.create(
        serverId: 'po-1',
        orderNumber: 'PO-000001',
        supplierId: 'sup-1',
        supplierName: 'Distribuidora Central S.A.S.',
        status: IsarPurchaseOrderStatus.received,
        priority: IsarPurchaseOrderPriority.values.first,
        subtotal: 0,
        taxAmount: 0,
        discountAmount: 0,
        totalAmount: 0,
        createdAt: entry,
        updatedAt: entry,
        isSynced: true,
        supplierInvoiceNumber: 'FE-10234',
        supplierInvoiceDate: DateTime(2026, 11, 19),
      ));
      await isar.isarInventoryBatchs.putAll([
        // Vencido con existencias.
        batch('venc', productId: 'p-ace', expires: DateTime(2026, 12, 2),
            qty: 6, lot: 'L-VENC', invima: 'INVIMA LOTE-1'),
        // Vence hoy: cuarentena, todavía se vende.
        batch('hoy', productId: 'p-ace', expires: DateTime(2026, 12, 3),
            lot: 'L-HOY'),
        // Vence en 30 días.
        batch('d30', productId: 'p-amo', expires: DateTime(2027, 1, 2),
            lot: 'L-30'),
        // Vence en 90 días (borde) y en 91.
        batch('d90', productId: 'p-amo', expires: DateTime(2027, 3, 3),
            lot: 'L-90'),
        batch('d91', productId: 'p-ibu', expires: DateTime(2027, 3, 4),
            lot: 'L-91'),
        // Vencido pero ya agotado: no es pendiente.
        batch('agot', productId: 'p-ibu', expires: DateTime(2026, 10, 1),
            qty: 0, status: IsarInventoryBatchStatus.depleted, lot: 'L-AGOT'),
        // Sin fecha y sin orden de compra (ajuste).
        batch('sinf', productId: 'p-ibu', orderId: null),
      ]);
    });
  });

  tearDown(() async {
    Get.reset();
    IsarDatabase.debugSetDatabase(null);
    await isar.close();
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  group('cuarentena', () {
    test('filtros y conteo con N = 90', () async {
      final rows = await readPharmacyExpiryRows(isar);
      expect(rows, hasLength(7));

      final quarantine = filterPharmacyRows(
          rows, PharmacyExpiryFilter.quarantine, today, 90);
      expect(quarantine.map((r) => r.batchId), ['hoy', 'd30', 'd90'],
          reason: 'primero lo que vence antes');
      final expired =
          filterPharmacyRows(rows, PharmacyExpiryFilter.expired, today, 90);
      expect(expired.map((r) => r.batchId), ['venc']);

      final counts = pharmacyCounts(rows, today, 90);
      expect(counts.quarantine, 3);
      expect(counts.expired, 1);
    });

    test('N configurable: con 30 días entran menos, con 120 más', () async {
      final rows = await readPharmacyExpiryRows(isar);
      expect(pharmacyCounts(rows, today, 30).quarantine, 2);
      expect(pharmacyCounts(rows, today, 29).quarantine, 1);
      expect(pharmacyCounts(rows, today, 120).quarantine, 4);
      expect(pharmacyCounts(rows, today, 120).expired, 1);
    });

    test('textos de días', () {
      expect(expiryDaysLabel(DateTime(2026, 12, 3), today), 'Vence hoy');
      expect(expiryDaysLabel(DateTime(2026, 12, 4), today), 'Vence mañana');
      expect(expiryDaysLabel(DateTime(2027, 1, 2), today), 'Vence en 30 días');
      expect(expiryDaysLabel(DateTime(2026, 12, 2), today), 'Venció ayer');
      expect(expiryDaysLabel(DateTime(2026, 11, 30), today),
          'Venció hace 3 días');
    });

    test('el controlador usa el plazo del perfil (no un número fijo) y no '
        'hace nada en un negocio general', () async {
      final controller = InventoryBatchesController(
        getInventoryBatchesUseCase: _GetBatches(),
        wholeBusiness: true,
      );
      var reads = 0;
      final real = controller.pharmacyRowsReader;
      controller.pharmacyRowsReader = (id) {
        reads++;
        return real(id);
      };

      useBusinessProfile('general');
      await controller.loadPharmacyExpiry();
      expect(reads, 0);
      expect(controller.pharmacyRows, isEmpty);

      useBusinessProfile('pharmacy', days: 30);
      await controller.loadPharmacyExpiry();
      expect(reads, 1);
      expect(controller.pharmacyQuarantineDays, 30);
      // "Hoy" es el día real: se recalcula con la misma regla.
      final t = controller.pharmacyToday;
      final expected = pharmacyCounts(controller.pharmacyRows, t, 30);
      expect(controller.pharmacyQuarantineCount.value, expected.quarantine);
      expect(controller.pharmacyExpiredCount.value, expected.expired);
      controller.setPharmacyFilter(PharmacyExpiryFilter.expired);
      expect(controller.pharmacyVisibleRows.length, expected.expired);

      useBusinessProfile('pharmacy', days: 365);
      await controller.loadPharmacyExpiry();
      expect(controller.pharmacyQuarantineDays, 365);
    });

    test('solo los lotes de un producto, por su índice', () async {
      final rows = await readPharmacyExpiryRows(isar, productId: 'p-amo');
      expect(rows.map((r) => r.batchId).toSet(), {'d30', 'd90'});
    });
  });

  group('reporte de auditoría', () {
    test('columnas, en este orden', () {
      expect(pharmacyAuditColumns, [
        'Producto',
        'SKU',
        'Registro INVIMA',
        'Lote fabricante',
        'Vencimiento',
        'Estado calculado',
        'Cantidad ingresada',
        'Cantidad actual',
        'Proveedor',
        'NIT',
        'N.º factura proveedor',
        'Fecha factura',
        'Fecha de ingreso',
      ]);
    });

    test('filas desde Isar: lote → producto, orden → proveedor', () async {
      final rows = sortForAudit(await readPharmacyExpiryRows(isar));
      final cells = {
        for (final row in rows) row.batchId: pharmacyAuditCells(row, today, 90),
      };

      expect(cells['venc'], [
        'Acetaminofén 500 mg',
        'SKU-p-ace',
        'INVIMA LOTE-1', // el del lote
        'L-VENC',
        '02/12/2026',
        'Vencido',
        '10',
        '6',
        'Distribuidora Central S.A.S.',
        '900123456-7',
        'FE-10234',
        '19/11/2026',
        '20/11/2026',
      ]);
      // Sin INVIMA en el lote: el del producto, marcado.
      expect(cells['hoy']![2], 'INVIMA 2019M-0012345 (del producto)');
      expect(cells['hoy']![5], 'Por vencer (cuarentena)');
      expect(cells['d90']![5], 'Por vencer (cuarentena)');
      expect(cells['d91']![5], 'Vigente');
      expect(cells['agot']![5], 'Vencido · agotado');
      expect(cells['agot']![7], '0');
      // Sin INVIMA en ningún lado, sin fecha y sin orden: celdas vacías.
      expect(cells['sinf'], [
        'Ibuprofeno 400 mg',
        'SKU-p-ibu',
        '',
        '',
        '',
        'Sin fecha de vencimiento',
        '10',
        '10',
        '',
        '',
        '',
        '',
        '20/11/2026',
      ]);
      // Orden: por producto y, dentro, por vencimiento.
      expect(rows.map((r) => r.batchId),
          ['venc', 'hoy', 'd30', 'd90', 'agot', 'd91', 'sinf']);
    });

    test('dos recepciones de la misma orden (FV-A y FV-B): cada lote sale con '
        'su factura; el lote sin factura usa la de la orden', () async {
      await isar.writeTxn(() => isar.isarInventoryBatchs.putAll([
            batch('rec-a', productId: 'p-amo', lot: 'L-A')
              ..supplierInvoiceNumber = 'FV-A'
              ..supplierInvoiceDate = DateTime(2026, 11, 10),
            batch('rec-b', productId: 'p-amo', lot: 'L-B')
              ..supplierInvoiceNumber = 'FV-B'
              ..supplierInvoiceDate = DateTime(2026, 11, 25),
            // Solo número en el lote: la fecha no se mezcla con otra cosa
            // que la de la orden.
            batch('rec-c', productId: 'p-amo', lot: 'L-C')
              ..supplierInvoiceNumber = '  ',
          ]));
      final rows = {
        for (final row in await readPharmacyExpiryRows(isar))
          row.batchId: pharmacyAuditCells(row, today, 90),
      };
      expect([rows['rec-a']![10], rows['rec-a']![11]], ['FV-A', '10/11/2026']);
      expect([rows['rec-b']![10], rows['rec-b']![11]], ['FV-B', '25/11/2026']);
      // Lote sin factura propia (servidor anterior): la de la orden.
      expect([rows['rec-c']![10], rows['rec-c']![11]], ['FE-10234', '19/11/2026']);
      expect([rows['venc']![10], rows['venc']![11]], ['FE-10234', '19/11/2026']);
    });

    test('Excel: encabezados y una fila por lote, todo como texto', () async {
      final rows = await readPharmacyExpiryRows(isar);
      final excel = PharmacyAuditExportService.buildExcel(
        rows: rows,
        today: today,
        quarantineDays: 90,
        businessName: 'Droguería La Salud',
      );
      final decoded = Excel.decodeBytes(excel.encode()!);
      final sheet = decoded[PharmacyAuditExportService.sheetName];
      final table = [
        for (final row in sheet.rows)
          [for (final cell in row) cell?.value?.toString() ?? ''],
      ];
      final header = table.indexWhere((r) => r.first == 'Producto');
      expect(header, greaterThan(0));
      expect(table[header].take(13).toList(), pharmacyAuditColumns);
      expect(table.length - header - 1, 7, reason: 'una fila por lote');
      expect(table[header + 1].take(4).toList(),
          ['Acetaminofén 500 mg', 'SKU-p-ace', 'INVIMA LOTE-1', 'L-VENC']);
      for (final row in sheet.rows.skip(header)) {
        for (final cell in row) {
          if (cell?.value == null) continue;
          expect(cell!.value, isA<TextCellValue>());
        }
      }
      expect(table.first.first, 'Reporte de auditoría de lotes');
      expect(table[1].first, 'Droguería La Salud');
    });

    test('texto que Excel ejecutaría como fórmula queda como texto', () async {
      expect(excelSafeText('=1+1'), "'=1+1");
      expect(excelSafeText('@SUM(A1)'), "'@SUM(A1)");
      expect(excelSafeText('+573001234567'), "'+573001234567");
      expect(excelSafeText('-10'), "'-10");
      expect(excelSafeText('  =HYPERLINK("http://x")'),
          "'  =HYPERLINK(\"http://x\")");
      expect(excelSafeText('\t=1+1'), "'\t=1+1");
      expect(excelSafeText('INVIMA 2019M-0012345'), 'INVIMA 2019M-0012345');
      expect(excelSafeText('L-2291'), 'L-2291');
      expect(excelSafeText(null), '');

      await isar.writeTxn(() async {
        await isar.isarProducts
            .put(product('p-malo', '=1+1', invima: '@SUM(A1)'));
        final order = await isar.isarPurchaseOrders.getByServerId('po-1');
        order!.supplierInvoiceNumber = '=cmd|calc';
        await isar.isarPurchaseOrders.put(order);
        final supplier = await isar.isarSuppliers.getByServerId('sup-1');
        supplier!.name = '+Proveedor';
        await isar.isarSuppliers.put(supplier);
        await isar.isarInventoryBatchs.put(batch('malo',
            productId: 'p-malo',
            expires: DateTime(2027, 6, 1),
            lot: '=1+1',
            invima: '@SUM(A1)'));
      });
      final rows = await readPharmacyExpiryRows(isar);
      final excel = PharmacyAuditExportService.buildExcel(
          rows: rows, today: today, quarantineDays: 90, businessName: '=2+2');
      final sheet = Excel.decodeBytes(excel.encode()!)[
          PharmacyAuditExportService.sheetName];
      final texts = <String>[];
      for (final row in sheet.rows) {
        for (final cell in row) {
          final value = cell?.value;
          if (value == null) continue;
          expect(value, isA<TextCellValue>(), reason: 'ninguna fórmula');
          texts.add(value.toString());
        }
      }
      for (final text in texts) {
        expect(RegExp(r'^\s*[=+\-@]').hasMatch(text), isFalse,
            reason: 'celda sin proteger: $text');
      }
      expect(texts, contains("'=1+1"));
      expect(texts, contains("'@SUM(A1)"));
      expect(texts, contains("'=cmd|calc"));
      expect(texts, contains("'+Proveedor"));
      expect(texts, contains("'=2+2"));
    });
  });
}
