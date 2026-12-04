// lib/features/inventory/data/inventory_adjustment_payload.dart

/// Campos que acepta `POST /inventory/adjustments/relative`
/// (`RelativeInventoryAdjustmentDto`). El servidor rechaza con 400 cualquier
/// otro campo, así que todo ajuste que se encola o se envía pasa por aquí.
const relativeAdjustmentFields = <String>{
  'productId',
  'adjustmentQuantity',
  'warehouseId',
  'notes',
  'movementDate',
  'unitCost',
  'idempotencyKey',
};

/// Lote del que se descuenta. Solo lo lleva la baja de un lote vencido en
/// farmacia ("Dar de baja" en Vencimientos); el servidor exige que el ajuste
/// sea negativo.
const relativeAdjustmentBatchField = 'batchId';

/// Lote del que descuenta el ajuste, o `null` si es un ajuste normal (por
/// orden de entrada). Solo cuenta en un ajuste negativo.
String? adjustmentBatchId(Map<String, dynamic> request) {
  final batchId = request[relativeAdjustmentBatchField];
  final quantity = request['adjustmentQuantity'];
  if (batchId is! String || batchId.trim().isEmpty) return null;
  if (quantity is! num || quantity >= 0) return null;
  return batchId;
}

/// Deja solo los campos que el servidor acepta y quita los vacíos. `batchId`
/// pasa únicamente en la baja de un lote (ver [adjustmentBatchId]).
Map<String, dynamic> relativeAdjustmentPayload(Map<String, dynamic> request) {
  final batchId = adjustmentBatchId(request);
  return {
    for (final entry in request.entries)
      if (relativeAdjustmentFields.contains(entry.key) && entry.value != null)
        entry.key: entry.value,
    if (batchId != null) relativeAdjustmentBatchField: batchId,
  };
}
