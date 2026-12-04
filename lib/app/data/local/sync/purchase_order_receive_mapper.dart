// lib/app/data/local/sync/purchase_order_receive_mapper.dart
//
// Arma la recepción de una orden de compra a partir de lo que quedó en la
// cola de sincronización. Funciones puras (sin Isar, sin GetX) para poder
// probarlas solas.
//
// Antes, al reenviar una recepción hecha sin internet, `sync_service.dart`
// solo leía cantidad y notas: el lote del fabricante y la fecha de
// vencimiento que el usuario había escrito se perdían en el camino.
//
// En un negocio general nada de esto cambia el cuerpo que sale: la cola no
// trae lote ni vencimiento (no hay dónde escribirlos) y los campos de
// farmacia los quita `ReceivePurchaseOrderRequestModel.toJson`.

import '../../../../features/purchase_orders/domain/repositories/purchase_order_repository.dart';

Map<String, dynamic> _asMap(Object? raw) =>
    raw is Map<String, dynamic> ? raw : Map<String, dynamic>.from(raw as Map);

String? _text(Object? raw) {
  if (raw == null) return null;
  final text = raw.toString();
  return text.isEmpty ? null : text;
}

/// Recepción encolada (`'action': 'receive'`) lista para reenviar.
///
/// [entityId] es el id de la orden; [data] el contenido de la operación tal
/// como salió de la cola (ya pasado por JSON).
ReceivePurchaseOrderParams receiveParamsFromQueue(
  String entityId,
  Map<String, dynamic> data,
) {
  final items = (data['items'] as List?)?.map((raw) {
        final item = _asMap(raw);
        return ReceivePurchaseOrderItemParams(
          itemId: (item['itemId'] ?? item['purchaseOrderItemId']) as String,
          receivedQuantity: (item['receivedQuantity'] as num).toInt(),
          notes: item['notes'] as String?,
          supplierLotNumber: _text(item['supplierLotNumber']),
          expirationDate: _text(item['expirationDate']),
          sanitaryRegistry: _text(item['sanitaryRegistry']),
        );
      }).toList() ??
      [];
  return ReceivePurchaseOrderParams(
    id: entityId,
    items: items,
    receivedDate: data['receivedDate'] != null
        ? DateTime.parse(data['receivedDate'] as String)
        : null,
    notes: data['notes'] as String?,
    warehouseId: data['warehouseId'] as String?,
    supplierInvoiceNumber: _text(data['supplierInvoiceNumber']),
    supplierInvoiceDate: _text(data['supplierInvoiceDate']),
  );
}

/// Lote, vencimiento e INVIMA que el usuario escribió para una línea.
class QueuedLotData {
  final String? supplierLotNumber;
  final String? expirationDate;
  final String? sanitaryRegistry;

  const QueuedLotData({
    this.supplierLotNumber,
    this.expirationDate,
    this.sanitaryRegistry,
  });

  static const QueuedLotData empty = QueuedLotData();

  bool get isEmpty =>
      supplierLotNumber == null &&
      expirationDate == null &&
      sanitaryRegistry == null;
}

/// Una línea de la orden tal como está en el equipo (id local y producto).
class LocalOrderLine {
  final String id;
  final String productId;
  const LocalOrderLine({required this.id, required this.productId});
}

/// Orden creada Y recibida sin internet: al subir, el servidor le da ids
/// nuevos a las líneas, así que los datos del lote se buscan por producto.
///
/// [serverProductIds] son los productos de las líneas del servidor, en su
/// orden; [localLines] las líneas del equipo, en su orden; [queuedItems] los
/// `items` de la operación `receive` encolada (`_receiveItems`).
///
/// Devuelve, para cada línea del servidor, los datos de lote que le tocan.
/// Si el mismo producto está dos veces en la orden, se reparten en orden:
/// la primera línea del servidor con ese producto recibe los de la primera
/// línea local con ese producto, la segunda los de la segunda, etc.
List<QueuedLotData> lotDataForServerLines({
  required List<String> serverProductIds,
  required List<LocalOrderLine> localLines,
  required List<dynamic>? queuedItems,
}) {
  if (queuedItems == null || queuedItems.isEmpty) {
    return List.filled(serverProductIds.length, QueuedLotData.empty);
  }

  // Lo encolado, por id de línea (o por producto, que también se acepta
  // como identificador de la línea al recibir sin internet).
  final queuedByLine = <String, List<Map<String, dynamic>>>{};
  for (final raw in queuedItems) {
    final item = _asMap(raw);
    final key = _text(item['itemId'] ?? item['purchaseOrderItemId']);
    if (key == null) continue;
    queuedByLine.putIfAbsent(key, () => []).add(item);
  }

  QueuedLotData read(Map<String, dynamic>? item) => item == null
      ? QueuedLotData.empty
      : QueuedLotData(
          supplierLotNumber: _text(item['supplierLotNumber']),
          expirationDate: _text(item['expirationDate']),
          sanitaryRegistry: _text(item['sanitaryRegistry']),
        );

  Map<String, dynamic>? take(String key) {
    final list = queuedByLine[key];
    if (list == null || list.isEmpty) return null;
    return list.removeAt(0);
  }

  // Para cada producto, los datos de sus líneas locales en orden.
  final byProduct = <String, List<QueuedLotData>>{};
  for (final line in localLines) {
    final queued = take(line.id) ?? take(line.productId);
    byProduct.putIfAbsent(line.productId, () => []).add(read(queued));
  }

  final seen = <String, int>{};
  return [
    for (final productId in serverProductIds)
      () {
        final index = seen.update(productId, (v) => v + 1, ifAbsent: () => 0);
        final local = byProduct[productId];
        if (local != null && index < local.length) return local[index];
        // Sin línea local que corresponda: lo encolado directamente por
        // producto, si lo hay.
        return index == 0 ? read(take(productId)) : QueuedLotData.empty;
      }(),
  ];
}

/// Factura del proveedor de la recepción encolada de una orden creada sin
/// internet (`_receiveHeader` en el CREATE). `null` si no hay.
({String? number, String? date}) queuedSupplierInvoice(Object? header) {
  if (header is! Map) return (number: null, date: null);
  return (
    number: _text(header['supplierInvoiceNumber']),
    date: _text(header['supplierInvoiceDate']),
  );
}
