// QA 1.0.33: eliminar una orden de compra contra el servidor de producción
// de hoy, que NO tiene `DELETE /purchase-orders/:id` (responde 404 "Cannot
// DELETE …"). La cola no debe darla por eliminada allá.
import 'package:baudex_desktop/app/core/errors/exceptions.dart';
import 'package:baudex_desktop/app/data/local/sync_failure_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const missingRoute = ServerException(
    'Recurso no encontrado: Cannot DELETE /api/purchase-orders/7b1c',
    statusCode: 404,
  );
  const gone = ServerException(
    'Recurso no encontrado: Purchase order not found',
    statusCode: 404,
  );

  test('404 por ruta inexistente: NO se confirma como eliminada', () {
    expect(isDeleteAlreadyGone(isDelete: true, error: missingRoute), isFalse);
    expect(
        isFailedDeleteAlreadyGone(
            isDelete: true, storedError: missingRoute.toString()),
        isFalse);
  });

  test('…y queda en la cola como rechazada (requiere atención), no se borra',
      () {
    expect(
        classifySyncFailure(entityType: 'PurchaseOrder', error: missingRoute),
        SyncFailureKind.rejected);
  });

  test('servidor nuevo: 422 (regla de negocio) queda como rechazada, no se '
      'descarta ni se confirma', () {
    const rule = ServerException(
        'Error: Solo se eliminan órdenes en borrador', statusCode: 422);
    expect(classifySyncFailure(entityType: 'PurchaseOrder', error: rule),
        SyncFailureKind.rejected);
    expect(isDeleteAlreadyGone(isDelete: true, error: rule), isFalse);
  });

  test('404 porque la orden ya no existe: sí se confirma', () {
    expect(isDeleteAlreadyGone(isDelete: true, error: gone), isTrue);
  });
}
