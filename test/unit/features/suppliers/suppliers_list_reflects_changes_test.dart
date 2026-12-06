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

/// Al volver del formulario, el proveedor creado/editado/eliminado se ve
/// al instante (con o sin internet: el formulario entrega lo guardado).
void main() {
  setUpAll(() {
    registerFallbackValue(_FakeQuery());
    registerFallbackValue(const NoParams());
  });

  late _List list;
  late SuppliersController c;
  final a = SupplierFixtures.createSupplierEntity(id: 's-a', name: 'Alfa');
  final b = SupplierFixtures.createSupplierEntity(id: 's-b', name: 'Beta');

  setUp(() async {
    Get.testMode = true;
    list = _List();
    final stats = _Stats();
    when(() => list(any())).thenAnswer((_) async => Right(PaginatedResult<Supplier>(
          data: [a, b],
          meta: const PaginationMeta(
              page: 1, limit: 20, totalItems: 2, totalPages: 1,
              hasNextPage: false, hasPreviousPage: false),
        )));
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
    expect(c.filteredSuppliers.map((s) => s.id), ['s-a', 's-b']);
  });

  tearDown(Get.reset);

  test('creado (también sin internet, con id temporal): aparece primero', () {
    final created = SupplierFixtures.createSupplierEntity(
        id: 'supplier_offline_1', name: 'Zeta');
    c.updateSupplierInList(created);
    expect(c.filteredSuppliers.first.id, 'supplier_offline_1');
    expect(c.totalItems.value, 3);
  });

  test('editado: se actualiza en su lugar', () {
    c.updateSupplierInList(
        SupplierFixtures.createSupplierEntity(id: 's-b', name: 'Beta 2'));
    expect(c.filteredSuppliers.map((s) => s.name), ['Alfa', 'Beta 2']);
  });

  test('eliminado: sale de la lista al instante', () {
    c.removeSupplierFromList('s-a');
    expect(c.filteredSuppliers.map((s) => s.id), ['s-b']);
    expect(c.totalItems.value, 1);
  });

  test('al volver a la pantalla no reaparece la versión vieja de la caché', () async {
    final created = SupplierFixtures.createSupplierEntity(id: 's-c', name: 'Gama');
    c.updateSupplierInList(created);
    // Lectura desde la caché (parte síncrona de loadSuppliers).
    final pending = c.loadSuppliers();
    expect(c.filteredSuppliers.first.id, 's-c');
    await pending;
  });
}
