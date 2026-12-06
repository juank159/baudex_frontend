import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/models/paginated_result.dart';
import 'package:baudex_desktop/app/core/usecases/usecase.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/get_warehouses_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/entities/purchase_order.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/repositories/purchase_order_repository.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/approve_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/cancel_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/delete_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/get_purchase_order_by_id_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/get_purchase_order_stats_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/get_purchase_orders_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/receive_purchase_order_and_update_inventory_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/search_purchase_orders_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/send_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/update_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/controllers/purchase_order_detail_controller.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/controllers/purchase_orders_controller.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';

import '../../../fixtures/purchase_order_fixtures.dart';

class _List extends Mock implements GetPurchaseOrdersUseCase {}
class _Stats extends Mock implements GetPurchaseOrderStatsUseCase {}
class _Search extends Mock implements SearchPurchaseOrdersUseCase {}
class _GetById extends Mock implements GetPurchaseOrderByIdUseCase {}
class _Delete extends Mock implements DeletePurchaseOrderUseCase {}
class _Update extends Mock implements UpdatePurchaseOrderUseCase {}
class _Approve extends Mock implements ApprovePurchaseOrderUseCase {}
class _Send extends Mock implements SendPurchaseOrderUseCase {}
class _Receive extends Mock implements ReceivePurchaseOrderAndUpdateInventoryUseCase {}
class _Cancel extends Mock implements CancelPurchaseOrderUseCase {}
class _Warehouses extends Mock implements GetWarehousesUseCase {}

class _FakeQuery extends Fake implements PurchaseOrderQueryParams {}
class _FakeApprove extends Fake implements ApprovePurchaseOrderParams {}
class _FakeSend extends Fake implements SendPurchaseOrderParams {}

/// Cambiar el estado de una orden se ve al instante en la lista y en el
/// detalle, sin vaciar y recargar la lista ni cerrar el detalle.
void main() {
  setUpAll(() {
    registerFallbackValue(_FakeQuery());
    registerFallbackValue(_FakeApprove());
    registerFallbackValue(_FakeSend());
    registerFallbackValue(const NoParams());
  });

  late _List list;
  late _Approve approve;
  late _Send send;
  late _Delete delete;
  late PurchaseOrdersController listCtrl;
  late PurchaseOrderDetailController detail;

  final pending = PurchaseOrderFixtures.createPendingPurchaseOrder(id: 'po-1');
  final other = PurchaseOrderFixtures.createDraftPurchaseOrder(id: 'po-2');

  setUp(() async {
    Get.testMode = true;
    PurchaseOrdersController.invalidateCache();
    list = _List();
    approve = _Approve();
    send = _Send();
    delete = _Delete();
    final stats = _Stats();
    when(() => list(any())).thenAnswer((_) async =>
        Right(PaginatedResult<PurchaseOrder>(data: [other, pending])));
    when(() => stats(any())).thenAnswer((_) async => const Left(CacheFailure('sin stats')));

    listCtrl = Get.put(PurchaseOrdersController(
      getPurchaseOrdersUseCase: list,
      deletePurchaseOrderUseCase: delete,
      searchPurchaseOrdersUseCase: _Search(),
      getPurchaseOrderStatsUseCase: stats,
      approvePurchaseOrderUseCase: approve,
    ));
    await Future<void>.delayed(Duration.zero);
    expect(listCtrl.purchaseOrders.map((o) => o.id), ['po-2', 'po-1']);
    clearInteractions(list);

    detail = PurchaseOrderDetailController(
      getPurchaseOrderByIdUseCase: _GetById(),
      deletePurchaseOrderUseCase: delete,
      updatePurchaseOrderUseCase: _Update(),
      approvePurchaseOrderUseCase: approve,
      sendPurchaseOrderUseCase: send,
      receivePurchaseOrderAndUpdateInventoryUseCase: _Receive(),
      cancelPurchaseOrderUseCase: _Cancel(),
      getWarehousesUseCase: _Warehouses(),
    );
    detail.purchaseOrder.value = pending;
  });

  tearDown(Get.reset);

  test('aprobar: la lista y el detalle muestran "aprobada" al terminar, sin recargar', () async {
    final approved = PurchaseOrderFixtures.createApprovedPurchaseOrder(id: 'po-1');
    when(() => approve(any())).thenAnswer((_) async => Right(approved));

    await detail.approvePurchaseOrder();

    expect(detail.purchaseOrder.value!.status, PurchaseOrderStatus.approved);
    final inList = listCtrl.purchaseOrders.firstWhere((o) => o.id == 'po-1');
    expect(inList.status, PurchaseOrderStatus.approved,
        reason: 'antes se veía a los 0,5 s y tras recargar toda la lista');
    expect(listCtrl.purchaseOrders.map((o) => o.id), ['po-2', 'po-1'],
        reason: 'misma posición, sin vaciar la lista');
    verifyNever(() => list(any()));
  });

  test('aprobar y luego enviar: dos toques seguidos desde el mismo detalle', () async {
    final approved = PurchaseOrderFixtures.createApprovedPurchaseOrder(id: 'po-1');
    final sent = PurchaseOrderFixtures.createSentPurchaseOrder(id: 'po-1');
    when(() => approve(any())).thenAnswer((_) async => Right(approved));
    when(() => send(any())).thenAnswer((_) async => Right(sent));

    await detail.approvePurchaseOrder();
    await detail.sendPurchaseOrder();
    // Nada pendiente (antes quedaba un cierre del detalle a los 0,5 s).
    await Future<void>.delayed(const Duration(milliseconds: 600));

    expect(detail.isClosed, isFalse);
    expect(detail.purchaseOrder.value!.status, PurchaseOrderStatus.sent);
    expect(listCtrl.purchaseOrders.firstWhere((o) => o.id == 'po-1').status,
        PurchaseOrderStatus.sent);
    verifyNever(() => list(any()));
  });

  test('orden nueva o editada desde el formulario: arriba / en su lugar', () {
    final created = PurchaseOrderFixtures.createDraftPurchaseOrder(id: 'po-3');
    listCtrl.applyOrderChange(created);
    expect(listCtrl.purchaseOrders.first.id, 'po-3');
    expect(listCtrl.filteredPurchaseOrders.first.id, 'po-3');

    listCtrl.removeOrderFromList('po-3');
    expect(listCtrl.purchaseOrders.map((o) => o.id), ['po-2', 'po-1']);
  });

  test('eliminar solo borradores: una orden en curso se cancela', () {
    detail.purchaseOrder.value = pending;
    expect(detail.canDelete, isFalse);
    expect(detail.canCancel, isTrue);
    detail.purchaseOrder.value = other;
    expect(detail.canDelete, isTrue);
  });

  test('historial de compras de un proveedor: la lista se filtra por él', () async {
    listCtrl.applyRouteSupplierFilter('supplier-9');
    await Future<void>.delayed(Duration.zero);
    final q = verify(() => list(captureAny())).captured.last as PurchaseOrderQueryParams;
    expect(q.supplierId, 'supplier-9');

    // Luego, entrando desde el menú, se ven todas otra vez.
    listCtrl.applyRouteSupplierFilter(null);
    await Future<void>.delayed(Duration.zero);
    final q2 = verify(() => list(captureAny())).captured.last as PurchaseOrderQueryParams;
    expect(q2.supplierId, isNull);
  });
}
