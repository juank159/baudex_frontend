// Cantidades con decimales en los lotes del equipo: lectura
// exacto si su truncado coincide con el entero, escritura doble (exacto +
// entero TRUNCADO, como lo guardaba la 1.0.27).
import 'package:baudex_desktop/features/inventory/data/models/inventory_batch_model.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> serverBatch({
  Object original = '10.000',
  Object current = '10.000',
  Object? expirationDate,
  Map<String, dynamic> extra = const {},
}) =>
    {
      'id': 'batch-1',
      'productId': 'prod-1',
      'batchNumber': 'BATCH-202612-000001',
      'originalQuantity': original,
      'currentQuantity': current,
      'unitCost': '1500.00',
      'purchaseDate': '2026-11-01T15:00:00.000Z',
      'expirationDate': expirationDate,
      'warehouseId': 'wh-1',
      'purchaseOrderId': 'po-1',
      'status': 'active',
      'createdAt': '2026-11-01T15:00:00.000Z',
      'updatedAt': '2026-11-01T15:00:00.000Z',
      ...extra,
    };

IsarInventoryBatch fromServer(Map<String, dynamic> json) =>
    IsarInventoryBatch.fromEntity(InventoryBatchModel.fromJson(json).toEntity());

void main() {
  test('lote entero: todo igual que antes, y además queda el exacto', () {
    final batch = fromServer(serverBatch(original: '10.000', current: '4.000'));
    expect(batch.originalQuantity, 10);
    expect(batch.currentQuantity, 4);
    expect(batch.consumedQuantity, 6);
    expect(batch.originalQtyExact, 10.0);
    expect(batch.currentQtyExact, 4.0);
    expect(batch.consumedQtyExact, 6.0);
    expect(batch.currentQty, 4.0);
    expect(batch.totalCost, 6000);
  });

  test('lote con decimales: el servidor manda 2.5 y el equipo guarda 2.5 '
      '(antes lo truncaba a 2)', () {
    final batch = fromServer(serverBatch(original: '12.750', current: 2.5));
    expect(batch.currentQtyExact, 2.5);
    expect(batch.originalQtyExact, 12.75);
    expect(batch.consumedQtyExact, 10.25);
    expect(batch.currentQty, 2.5);
    expect(batch.originalQty, 12.75);
    // El entero queda truncado, igual que en la 1.0.27.
    expect(batch.currentQuantity, 2);
    expect(batch.originalQuantity, 12);
    expect(batch.consumedQuantity, 10);
    expect(batch.totalCost, 3000);
    expect(batch.toEntity().currentQty, 2.5);
    expect(batch.toEntity().currentQuantity, 2);
  });

  test('lectura exacto ?? entero: un lote guardado por la 1.0.27 no tiene '
      'exacto y se lee el entero', () {
    final batch = fromServer(serverBatch(current: '7.000'))
      ..originalQtyExact = null
      ..currentQtyExact = null
      ..consumedQtyExact = null;
    expect(batch.currentQty, 7.0);
    expect(batch.originalQty, 10.0);
    expect(batch.consumedQty, 3.0);
  });

  test('consumir con decimales escribe los dos', () {
    final batch = fromServer(serverBatch(original: '10.000', current: '10.000'));
    batch.consume(0.25);
    expect(batch.currentQtyExact, 9.75);
    expect(batch.consumedQtyExact, 0.25);
    expect(batch.currentQuantity, 9);
    expect(batch.consumedQuantity, 1);
    expect(batch.status, IsarInventoryBatchStatus.active);
    batch.consume(9.75);
    expect(batch.currentQtyExact, 0);
    expect(batch.currentQuantity, 0);
    expect(batch.status, IsarInventoryBatchStatus.depleted);
  });

  test('consumir enteros (todo el código de siempre): mismos enteros que antes',
      () {
    final batch = fromServer(serverBatch(original: '10.000', current: '10.000'));
    const int take = 4;
    batch.consume(take);
    expect(batch.currentQuantity, 6);
    expect(batch.consumedQuantity, 4);
    expect(batch.currentQtyExact, 6.0);
    expect(() => batch.consume(7), throwsException);
    batch.consume(6);
    expect(batch.status, IsarInventoryBatchStatus.depleted);
  });

  test('devolver al lote y fijar cantidad escriben los dos', () {
    final batch = fromServer(serverBatch(original: '10.000', current: '0.000'))
      ..status = IsarInventoryBatchStatus.depleted;
    batch.addQuantity(1.5);
    expect(batch.currentQtyExact, 1.5);
    expect(batch.consumedQtyExact, 8.5);
    expect(batch.currentQuantity, 1);
    expect(batch.consumedQuantity, 9);
    expect(batch.status, IsarInventoryBatchStatus.active);
    batch.updateQuantity(3);
    expect(batch.currentQtyExact, 3.0);
    expect(batch.currentQuantity, 3);
    expect(batch.consumedQuantity, 7);
  });

  test('no se puede pedir más de lo que hay (3 de 2,6)', () {
    final batch = fromServer(serverBatch(original: '10.000', current: '2.600'));
    expect(batch.currentQuantity, 2);
    expect(() => batch.consume(3), throwsException);
    batch.consume(2);
    expect(batch.currentQuantity, 0);
    expect(batch.currentQtyExact, closeTo(0.6, 1e-9));
  });

  test('lectura: el exacto solo vale si su truncado coincide con el entero',
      () {
    final batch = fromServer(serverBatch(original: '10.000', current: '2.999'));
    expect(batch.currentQuantity, 2);
    expect(batch.currentQty, 2.999);
    batch.currentQuantity = 3; // no coincide con trunc(2,999)
    expect(batch.currentQty, 3.0);
  });

  test('si alguien cambió solo el entero, manda el entero', () {
    final batch = fromServer(serverBatch(original: '10.000', current: '8.500'));
    batch.currentQuantity = 5; // código anterior, o la 1.0.27
    expect(batch.currentQty, 5.0);
  });

  test('factura del proveedor del lote: llega de la descarga', () {
    final batch = fromServer(serverBatch(extra: {
      'supplierInvoiceNumber': 'FV-A',
      'supplierInvoiceDate': '2026-11-28',
    }));
    expect(batch.supplierInvoiceNumber, 'FV-A');
    expect(batch.supplierInvoiceDate, DateTime(2026, 11, 28));
    expect(batch.toEntity().supplierInvoiceNumber, 'FV-A');
    expect(batch.toEntity().supplierInvoiceDate, DateTime(2026, 11, 28));
    final old = fromServer(serverBatch());
    expect(old.supplierInvoiceNumber, isNull);
    expect(old.supplierInvoiceDate, isNull);
  });

  test('vencimiento, lote del fabricante e INVIMA llegan de la descarga', () {
    final batch = fromServer(serverBatch(
      expirationDate: '2027-01-15',
      extra: {
        'supplierLotNumber': 'L2291',
        'sanitaryRegistry': 'INVIMA 2019M-0012345',
      },
    ));
    expect(batch.expiryDate, DateTime(2027, 1, 15));
    expect(batch.supplierLotNumber, 'L2291');
    expect(batch.sanitaryRegistry, 'INVIMA 2019M-0012345');
    expect(batch.toEntity().sanitaryRegistry, 'INVIMA 2019M-0012345');
    // Un servidor anterior no los manda: quedan vacíos.
    final old = fromServer(serverBatch());
    expect(old.supplierLotNumber, isNull);
    expect(old.sanitaryRegistry, isNull);
    expect(old.expiryDate, isNull);
  });

  test('la fecha de vencimiento es un día de calendario, venga como venga', () {
    expect(fromServer(serverBatch(expirationDate: '2026-12-03')).expiryDate,
        DateTime(2026, 12, 3));
    expect(
        fromServer(serverBatch(expirationDate: '2026-12-03T00:00:00.000Z'))
            .expiryDate,
        DateTime(2026, 12, 3));
  });
}
