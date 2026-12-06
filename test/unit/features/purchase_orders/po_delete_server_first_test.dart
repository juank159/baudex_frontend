import 'package:baudex_desktop/app/core/errors/exceptions.dart';
import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/errors/server_rejection.dart';
import 'package:baudex_desktop/app/core/network/network_info.dart';
import 'package:baudex_desktop/app/data/local/sync_failure_policy.dart';
import 'package:baudex_desktop/features/purchase_orders/data/datasources/purchase_order_local_datasource.dart';
import 'package:baudex_desktop/features/purchase_orders/data/datasources/purchase_order_remote_datasource.dart';
import 'package:baudex_desktop/features/purchase_orders/data/repositories/purchase_order_repository_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';

class _Remote extends Mock implements PurchaseOrderRemoteDataSource {}
class _Local extends Mock implements PurchaseOrderLocalDataSource {}
class _Net extends Mock implements NetworkInfo {}

/// Eliminar una orden en borrador con internet: primero el servidor; del
/// equipo solo se quita si el servidor la borró. Con el servidor de hoy
/// (sin DELETE) no se borra y se dice que use Cancelar.
void main() {
  late _Remote remote;
  late _Local local;
  late _Net net;
  late PurchaseOrderRepositoryImpl repo;
  const id = '7b1c0000-0000-4000-8000-000000000001';

  setUp(() {
    Get.testMode = true;
    remote = _Remote();
    local = _Local();
    net = _Net();
    when(() => net.isConnected).thenAnswer((_) async => true);
    when(() => local.removeCachedPurchaseOrder(any())).thenAnswer((_) async {});
    repo = PurchaseOrderRepositoryImpl(
        remoteDataSource: remote, localDataSource: local, networkInfo: net);
  });
  tearDown(Get.reset);

  test('servidor viejo (ruta DELETE inexistente): no se borra del equipo y se avisa', () async {
    when(() => remote.deletePurchaseOrder(id)).thenThrow(const ServerException(
        'Recurso no encontrado: Cannot DELETE /api/purchase-orders/$id',
        statusCode: 404));

    final r = await repo.deletePurchaseOrder(id);

    expect(r.isLeft(), isTrue);
    r.fold((f) => expect(f.message, purchaseOrderDeleteNeedsServerUpdate), (_) {});
    verifyNever(() => local.removeCachedPurchaseOrder(any()));
  });

  test('servidor nuevo: borrada allá, se quita del equipo', () async {
    when(() => remote.deletePurchaseOrder(id)).thenAnswer((_) async {});
    final r = await repo.deletePurchaseOrder(id);
    expect(r.isRight(), isTrue);
    verify(() => local.removeCachedPurchaseOrder(id)).called(1);
  });

  test('404 de orden inexistente: cuenta como eliminada', () async {
    when(() => remote.deletePurchaseOrder(id)).thenThrow(const ServerException(
        'Recurso no encontrado: Purchase order not found', statusCode: 404));
    expect((await repo.deletePurchaseOrder(id)).isRight(), isTrue);
  });

  test('409 (no es borrador), 403 (sin permiso), 422: rechazo visible, no se borra', () async {
    for (final code in [409, 403, 422]) {
      when(() => remote.deletePurchaseOrder(id)).thenThrow(ServerException(
          'Conflicto: Solo se eliminan órdenes en borrador; usa Cancelar',
          statusCode: code));
      final r = await repo.deletePurchaseOrder(id);
      expect(r.isLeft(), isTrue, reason: '$code');
      r.fold((f) {
        expect(f, isA<BusinessRuleFailure>());
        expect(f.message, isNot(startsWith('Conflicto:')));
      }, (_) {});
    }
    verifyNever(() => local.removeCachedPurchaseOrder(any()));
  });

  test('en la cola: 403 y 422 del servidor nuevo quedan como rechazo visible', () {
    for (final code in [403, 422]) {
      expect(
          classifySyncFailure(
              entityType: 'Supplier',
              error: ServerException('No tiene permiso', statusCode: code)),
          SyncFailureKind.rejected,
          reason: '$code');
    }
  });

  test('isMissingDeleteRoute distingue ruta inexistente de registro ya borrado', () {
    expect(isMissingDeleteRoute(404, 'Cannot DELETE /api/purchase-orders/x'), isTrue);
    expect(isMissingDeleteRoute(404, 'Purchase order not found'), isFalse);
    expect(isMissingDeleteRoute(409, 'Cannot DELETE'), isFalse);
  });
}
