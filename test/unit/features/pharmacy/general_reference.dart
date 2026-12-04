// Datos fijos y comparación contra los archivos de referencia de la 1.0.27.
import 'dart:convert';
import 'dart:io';

import 'package:baudex_desktop/app/data/local/sync/purchase_order_receive_mapper.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/repositories/purchase_order_repository.dart';
import 'package:flutter_test/flutter_test.dart';

const referenceDir = 'test/fixtures/reference_1_0_27';

/// Compara `jsonEncode(value)` (lo que viaja por la red o queda en la cola)
/// con el archivo de referencia, byte a byte. Con `BAUDEX_WRITE_REFERENCE=1`
/// lo escribe (solo se hizo una vez, sobre el commit 74078e5).
void expectSameAsReference(String name, Object value) {
  final file = File('$referenceDir/$name.json');
  final bytes = utf8.encode(jsonEncode(value));
  if (Platform.environment['BAUDEX_WRITE_REFERENCE'] == '1') {
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes);
    return;
  }
  expect(file.existsSync(), isTrue, reason: 'falta la referencia $name');
  expect(
    utf8.decode(bytes),
    utf8.decode(file.readAsBytesSync()),
    reason: 'un negocio general ya no envía lo mismo que la 1.0.27 ($name)',
  );
  expect(bytes, file.readAsBytesSync());
}

/// Orden de compra enviada, con dos líneas pendientes.
Map<String, dynamic> referenceOrderJson() => {
      'id': 'po-1',
      'orderNumber': 'PO-000001',
      'supplierId': 'sup-1',
      'supplierName': 'Distribuidora Central',
      'status': 'sent',
      'priority': 'medium',
      'orderDate': '2026-11-28T10:00:00.000Z',
      'expectedDeliveryDate': '2026-12-02T10:00:00.000Z',
      'currency': 'COP',
      'subtotal': 50000,
      'taxAmount': 0,
      'discountAmount': 0,
      'total': 50000,
      'items': [
        {
          'id': 'item-1',
          'productId': 'prod-1',
          'productName': 'Acetaminofén 500 mg x 10',
          'quantity': '10',
          'receivedQuantity': '0',
          'unitPrice': '3000',
          'totalAmount': '30000',
          'createdAt': '2026-11-28T10:00:00.000Z',
          'updatedAt': '2026-11-28T10:00:00.000Z',
        },
        {
          'id': 'item-2',
          'productId': 'prod-2',
          'productName': 'Gaseosa 400 ml',
          'quantity': '8',
          'receivedQuantity': '0',
          'unitPrice': '2500',
          'totalAmount': '20000',
          'createdAt': '2026-11-28T10:00:00.000Z',
          'updatedAt': '2026-11-28T10:00:00.000Z',
        },
      ],
      'createdAt': '2026-11-28T10:00:00.000Z',
      'updatedAt': '2026-11-28T10:00:00.000Z',
    };

/// Las recepciones que hace hoy un negocio general:
/// 1. recepción rápida (todo al 100 %, como la arma el controlador);
/// 2. recepción personalizada con dañados, faltantes y notas;
/// 3. recepción parcial de una sola línea, sin fecha ni almacén.
List<ReceivePurchaseOrderParams> referenceReceiveParams() => [
      ReceivePurchaseOrderParams(
        id: 'po-1',
        items: const [
          ReceivePurchaseOrderItemParams(
            itemId: 'item-1',
            receivedQuantity: 10,
            damagedQuantity: 0,
            missingQuantity: 0,
            actualUnitCost: null,
            supplierLotNumber: null,
            expirationDate: null,
            notes: null,
          ),
          ReceivePurchaseOrderItemParams(
            itemId: 'item-2',
            receivedQuantity: 8,
            damagedQuantity: 0,
            missingQuantity: 0,
            actualUnitCost: null,
            supplierLotNumber: null,
            expirationDate: null,
            notes: null,
          ),
        ],
        receivedDate: DateTime.utc(2026, 12, 3, 15, 30),
        notes: null,
        warehouseId: 'wh-1',
      ),
      ReceivePurchaseOrderParams(
        id: 'po-1',
        items: const [
          ReceivePurchaseOrderItemParams(
            itemId: 'item-1',
            receivedQuantity: 7,
            damagedQuantity: 2,
            missingQuantity: 1,
            actualUnitCost: 3100.5,
            notes: 'Caja golpeada | Dañados: 2 | Faltantes: 1',
          ),
          ReceivePurchaseOrderItemParams(
            itemId: 'item-2',
            receivedQuantity: 8,
            damagedQuantity: 0,
            missingQuantity: 0,
          ),
        ],
        receivedDate: DateTime.utc(2026, 12, 3, 15, 30),
        notes: 'Recibió Marta',
        warehouseId: 'wh-1',
      ),
      const ReceivePurchaseOrderParams(
        id: 'po-1',
        items: [
          ReceivePurchaseOrderItemParams(itemId: 'item-2', receivedQuantity: 3),
        ],
      ),
    ];

/// Lo que `_receiveOffline` de la 1.0.27 deja en la cola para [params].
Map<String, dynamic> queuedReceiveData(ReceivePurchaseOrderParams params) => {
      'action': 'receive',
      'items': params.items.map((item) => item.toMap()).toList(),
      if (params.receivedDate != null)
        'receivedDate': params.receivedDate!.toIso8601String(),
      if (params.notes != null) 'notes': params.notes,
      if (params.warehouseId != null) 'warehouseId': params.warehouseId,
    };

/// Cómo arma la 1.0.27 la recepción al reenviarla desde la cola
/// (`sync_service.dart`, `case 'receive'`). Copia literal: solo sirve para
/// generar la referencia; el código nuevo se compara contra ella.
ReceivePurchaseOrderParams legacyResendParams(
  String entityId,
  Map<String, dynamic> data,
) {
  final receiveItems = (data['items'] as List?)?.map((item) {
        return ReceivePurchaseOrderItemParams(
          itemId: (item['itemId'] ?? item['purchaseOrderItemId']) as String,
          receivedQuantity: (item['receivedQuantity'] as num).toInt(),
          notes: item['notes'] as String?,
        );
      }).toList() ??
      [];
  return ReceivePurchaseOrderParams(
    id: entityId,
    items: receiveItems,
    receivedDate: data['receivedDate'] != null
        ? DateTime.parse(data['receivedDate'])
        : null,
    notes: data['notes'] as String?,
    warehouseId: data['warehouseId'] as String?,
  );
}

/// Punto único que usa la prueba de reenvío: el mapper nuevo de la cola.
/// La referencia se generó con [legacyResendParams] (copia de la 1.0.27).
ReceivePurchaseOrderParams resendParams(
  String entityId,
  Map<String, dynamic> data,
) =>
    receiveParamsFromQueue(entityId, data);
