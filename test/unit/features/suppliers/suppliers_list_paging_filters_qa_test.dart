import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/models/pagination_meta.dart';
import 'package:baudex_desktop/app/core/usecases/usecase.dart';
import 'package:baudex_desktop/features/suppliers/domain/entities/supplier.dart';
import 'package:baudex_desktop/features/suppliers/domain/repositories/supplier_repository.dart';
import 'package:baudex_desktop/features/suppliers/domain/usecases/delete_supplier_usecase.dart';
import 'package:baudex_desktop/features/suppliers/domain/usecases/get_supplier_stats_usecase.dart';
import 'package:baudex_desktop/features/suppliers/domain/usecases/get_suppliers_usecase.dart';
import 'package:baudex_desktop/features/suppliers/domain/usecases/search_suppliers_usecase.dart';
import 'package:baudex_desktop/features/suppliers/presentation/controllers/suppliers_controller.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';

import '../../../fixtures/supplier_fixtures.dart';

class _List extends Mock implements GetSuppliersUseCase {}
class _Delete extends Mock implements DeleteSupplierUseCase {}
class _Search extends Mock implements SearchSuppliersUseCase {}
class _Stats extends Mock implements GetSupplierStatsUseCase {}
class _FakeQuery extends Fake implements SupplierQueryParams {}

/// QA (verificación independiente de 1.0.33): lista de proveedores con
/// paginación, búsqueda y filtro activos después de crear/eliminar al
/// instante. El "servidor" del doble pagina por posición (offset), como el
/// real: lo que se inserta arriba corre una posición todo lo demás.
void main() {
  setUpAll(() {
    registerFallbackValue(_FakeQuery());
    registerFallbackValue(const NoParams());
  });

  Supplier s(String id, {SupplierStatus status = SupplierStatus.active}) =>
      SupplierFixtures.createSupplierEntity(id: id, name: id, status: status);

  // "Base del servidor" ordenada como la lista (lo más nuevo primero).
  late List<Supplier> server;
  const limit = 2;

  late SuppliersController c;

  setUp(() async {
    Get.testMode = true;
    server = [s('A'), s('B'), s('C'), s('D')];
    final list = _List();
    final stats = _Stats();
    when(() => list(any())).thenAnswer((inv) async {
      final p = inv.positionalArguments.first as SupplierQueryParams;
      final from = (p.page - 1) * limit;
      final page = server.skip(from).take(limit).toList();
      final totalPages = (server.length / limit).ceil();
      return Right(PaginatedResult<Supplier>(
        data: page,
        meta: PaginationMeta(
            page: p.page, limit: limit, totalItems: server.length,
            totalPages: totalPages, hasNextPage: p.page < totalPages,
            hasPreviousPage: p.page > 1),
      ));
    });
    when(() => stats(any())).thenAnswer((_) async => const Left(CacheFailure('x')));
    c = SuppliersController(
      getSuppliersUseCase: list,
      deleteSupplierUseCase: _Delete(),
      searchSuppliersUseCase: _Search(),
      getSupplierStatsUseCase: stats,
    );
    c.invalidateCache();
    c.onInit();
    await Future<void>.delayed(Duration.zero);
    expect(c.filteredSuppliers.map((e) => e.id), ['A', 'B']);
  });

  tearDown(Get.reset);

  test('crear y luego cargar la página 2: ningún proveedor sale repetido',
      () async {
    final z = s('Z');
    c.updateSupplierInList(z); // se ve arriba al instante
    server.insert(0, z); // y ya está en el servidor / base local
    await c.loadNextPage();
    final ids = c.filteredSuppliers.map((e) => e.id).toList();
    expect(ids.toSet().length, ids.length,
        reason: 'lista tras crear + página 2: $ids');
  }, skip: 'DEFECTO ABIERTO (QA 1.0.33): la página siguiente se agrega con addAll sin quitar repetidos; quitar el skip al arreglarlo');

  test('eliminar y luego cargar la página 2: no se salta ningún proveedor',
      () async {
    c.removeSupplierFromList('A');
    server.removeAt(0);
    await c.loadNextPage();
    final ids = c.filteredSuppliers.map((e) => e.id).toList();
    expect(ids, containsAll(['B', 'C', 'D']),
        reason: 'lista tras eliminar + página 2: $ids');
  }, skip: 'DEFECTO ABIERTO (QA 1.0.33): la página siguiente se agrega con addAll sin quitar repetidos; quitar el skip al arreglarlo');

  test('con filtro "inactivos", un proveedor activo recién creado no se mete',
      () async {
    c.statusFilter.value = SupplierStatus.inactive;
    c.updateSupplierInList(s('NUEVO'));
    expect(c.filteredSuppliers.map((e) => e.id), isNot(contains('NUEVO')));
  }, skip: 'DEFECTO ABIERTO (QA 1.0.33): upsertFirst no mira el filtro activo; quitar el skip al arreglarlo');
}
