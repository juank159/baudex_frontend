import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/models/paginated_result.dart' as po_page;
import 'package:baudex_desktop/app/core/models/pagination_meta.dart';
import 'package:baudex_desktop/app/core/usecases/usecase.dart';
import 'package:baudex_desktop/features/credit_notes/domain/entities/credit_note.dart';
import 'package:baudex_desktop/features/credit_notes/domain/repositories/credit_note_repository.dart';
import 'package:baudex_desktop/features/credit_notes/domain/usecases/cancel_credit_note.dart';
import 'package:baudex_desktop/features/credit_notes/domain/usecases/confirm_credit_note.dart';
import 'package:baudex_desktop/features/credit_notes/domain/usecases/delete_credit_note.dart';
import 'package:baudex_desktop/features/credit_notes/domain/usecases/download_credit_note_pdf.dart';
import 'package:baudex_desktop/features/credit_notes/domain/usecases/get_credit_notes.dart';
import 'package:baudex_desktop/features/credit_notes/presentation/controllers/credit_note_list_controller.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/entities/purchase_order.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/repositories/purchase_order_repository.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/approve_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/delete_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/get_purchase_order_stats_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/get_purchase_orders_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/search_purchase_orders_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/controllers/purchase_orders_controller.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';

import '../../../fixtures/credit_note_fixtures.dart';
import '../../../fixtures/purchase_order_fixtures.dart';

class _PoList extends Mock implements GetPurchaseOrdersUseCase {}
class _PoStats extends Mock implements GetPurchaseOrderStatsUseCase {}
class _PoSearch extends Mock implements SearchPurchaseOrdersUseCase {}
class _PoDelete extends Mock implements DeletePurchaseOrderUseCase {}
class _PoApprove extends Mock implements ApprovePurchaseOrderUseCase {}
class _FakePoQuery extends Fake implements PurchaseOrderQueryParams {}

class _CnGet extends Mock implements GetCreditNotes {}
class _CnRepo extends Mock implements CreditNoteRepository {}
class _FakeCnQuery extends Fake implements QueryCreditNotesParams {}

/// Igual que proveedores (QA 1.0.33): tras crear o eliminar al instante, la
/// página siguiente no repite ni se salta registros, y un registro que no
/// cumple el filtro activo no entra. El "servidor" pagina por posición.
void main() {
  setUpAll(() {
    registerFallbackValue(_FakePoQuery());
    registerFallbackValue(_FakeCnQuery());
    registerFallbackValue(const NoParams());
  });
  setUp(() => Get.testMode = true);
  tearDown(Get.reset);

  const limit = 2;

  group('órdenes de compra', () {
    late List<PurchaseOrder> server;
    late PurchaseOrdersController c;
    PurchaseOrder o(String id, [PurchaseOrderStatus st = PurchaseOrderStatus.draft]) =>
        PurchaseOrderFixtures.createPurchaseOrderEntity(id: id, status: st);

    setUp(() async {
      PurchaseOrdersController.invalidateCache();
      server = [o('A'), o('B'), o('C'), o('D')];
      final list = _PoList();
      final stats = _PoStats();
      when(() => list(any())).thenAnswer((inv) async {
        final p = inv.positionalArguments.first as PurchaseOrderQueryParams;
        final from = (p.page - 1) * limit;
        final pages = (server.length / limit).ceil();
        return Right(po_page.PaginatedResult<PurchaseOrder>(
          data: server.skip(from).take(limit).toList(),
          meta: PaginationMeta(
              page: p.page, limit: limit, totalItems: server.length,
              totalPages: pages, hasNextPage: p.page < pages, hasPreviousPage: p.page > 1),
        ));
      });
      when(() => stats(any())).thenAnswer((_) async => const Left(CacheFailure('x')));
      c = PurchaseOrdersController(
        getPurchaseOrdersUseCase: list,
        deletePurchaseOrderUseCase: _PoDelete(),
        searchPurchaseOrdersUseCase: _PoSearch(),
        getPurchaseOrderStatsUseCase: stats,
        approvePurchaseOrderUseCase: _PoApprove(),
      );
      c.onInit();
      await Future<void>.delayed(Duration.zero);
      expect(c.purchaseOrders.map((e) => e.id), ['A', 'B']);
    });

    test('crear y luego página 2: sin repetidos', () async {
      final z = o('Z');
      c.applyOrderChange(z);
      server.insert(0, z);
      await c.loadNextPage();
      final ids = c.purchaseOrders.map((e) => e.id).toList();
      expect(ids.toSet().length, ids.length, reason: '$ids');
      expect(ids, containsAll(['Z', 'A', 'B', 'C']));
    });

    test('eliminar y luego página 2: no se salta ninguna', () async {
      c.removeOrderFromList('A');
      server.removeAt(0);
      await c.loadNextPage();
      expect(c.purchaseOrders.map((e) => e.id), containsAll(['B', 'C', 'D']));
    });

    test('viendo "pendientes": una orden aprobada sale; un borrador nuevo no entra', () {
      c.statusFilter.value = PurchaseOrderStatus.pending;
      c.purchaseOrders.assignAll([o('P', PurchaseOrderStatus.pending)]);
      c.applyOrderChange(o('P', PurchaseOrderStatus.approved));
      c.applyOrderChange(o('N'));
      expect(c.purchaseOrders, isEmpty);
    });
  });

  group('notas crédito', () {
    late List<CreditNote> server;
    late CreditNoteListController c;
    CreditNote n(String id) => CreditNoteFixtures.createDraftCreditNote(id: id);

    setUp(() async {
      server = [n('A'), n('B'), n('C'), n('D')];
      final get = _CnGet();
      when(() => get(any())).thenAnswer((inv) async {
        final p = inv.positionalArguments.first as QueryCreditNotesParams;
        final from = (p.page - 1) * limit;
        final pages = (server.length / limit).ceil();
        return Right(PaginatedResult<CreditNote>(
          data: server.skip(from).take(limit).toList(),
          meta: PaginationMeta(
              page: p.page, limit: limit, totalItems: server.length,
              totalPages: pages, hasNextPage: p.page < pages, hasPreviousPage: p.page > 1),
        ));
      });
      c = CreditNoteListController(
        getCreditNotesUseCase: get,
        deleteCreditNoteUseCase: DeleteCreditNote(_CnRepo()),
        confirmCreditNoteUseCase: ConfirmCreditNote(_CnRepo()),
        cancelCreditNoteUseCase: CancelCreditNote(_CnRepo()),
        downloadCreditNotePdfUseCase: DownloadCreditNotePdf(_CnRepo()),
      );
      c.invalidateCache();
      await c.loadCreditNotes(forceRefresh: true);
      expect(c.creditNotes.map((e) => e.id), ['A', 'B']);
    });

    test('crear y luego página 2: sin repetidos', () async {
      final z = n('Z');
      c.applyCreditNoteChange(z);
      server.insert(0, z);
      await c.loadMoreCreditNotes();
      final ids = c.creditNotes.map((e) => e.id).toList();
      expect(ids.toSet().length, ids.length, reason: '$ids');
    });

    test('eliminar y luego página 2: no se salta ninguna', () async {
      c.removeCreditNoteFromList('A');
      server.removeAt(0);
      await c.loadMoreCreditNotes();
      expect(c.creditNotes.map((e) => e.id), containsAll(['B', 'C', 'D']));
    });

    test('con filtro "confirmadas", una nota en borrador recién creada no entra', () {
      c.setStatusFilter(CreditNoteStatus.confirmed);
      c.applyCreditNoteChange(n('NUEVA'));
      expect(c.creditNotes.map((e) => e.id), isNot(contains('NUEVA')));
    });
  });
}
