// Pantalla Vencimientos (farmacia): fecha que se usa como "hoy", consejo en
// "Por vencer", "Dar de baja" en "Vencidos" (abre el Ajuste de Stock que ya
// existe con producto y bodega elegidos; solo el administrador ajusta).
import 'package:baudex_desktop/features/auth/domain/entities/user.dart';
import 'package:baudex_desktop/features/inventory/domain/entities/warehouse.dart';
import 'package:baudex_desktop/features/inventory/domain/rules/pharmacy_expiry_rows.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/create_stock_adjustment_usecase.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/get_inventory_balance_by_product_usecase.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/get_inventory_batches_usecase.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/get_warehouses_usecase.dart';
import 'package:baudex_desktop/features/inventory/presentation/controllers/inventory_adjustments_controller.dart';
import 'package:baudex_desktop/features/inventory/presentation/controllers/inventory_batches_controller.dart';
import 'package:baudex_desktop/features/inventory/presentation/widgets/pharmacy_expiry_widgets.dart';
import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/services/tenant_datetime_service.dart';
import 'package:baudex_desktop/features/products/domain/entities/product.dart';
import 'package:baudex_desktop/features/products/domain/usecases/search_products_usecase.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import '../../../helpers/session_role.dart';
import '../pharmacy/pharmacy_profile_helper.dart';

class _GetBatches extends Mock implements GetInventoryBatchesUseCase {}

class _Create extends Mock implements CreateStockAdjustmentUseCase {}

class _Balance extends Mock implements GetInventoryBalanceByProductUseCase {}

class _Search extends Mock implements SearchProductsUseCase {}

class _Warehouses extends Mock implements GetWarehousesUseCase {}

class _FakeSearchParams extends Fake implements SearchProductsParams {}

void main() {
  final today = DateTime(2026, 12, 4);

  setUpAll(() {
    tzdata.initializeTimeZones();
    registerFallbackValue(_FakeSearchParams());
  });
  setUp(() => Get.testMode = true);
  tearDown(Get.reset);

  PharmacyExpiryRow row(String id, int expiresIn, {String? warehouseId}) =>
      PharmacyExpiryRow(
        batchId: id,
        productId: 'p-$id',
        productName: 'Medicamento $id',
        sku: 'SKU-$id',
        supplierLotNumber: 'L-$id',
        batchNumber: 'BATCH-$id',
        expirationDate: DateTime(today.year, today.month, today.day + expiresIn),
        status: 'active',
        originalQuantity: 10,
        currentQuantity: 4,
        entryDate: DateTime(2026, 10, 1),
        warehouseId: warehouseId,
      );

  Future<InventoryBatchesController> controllerWith(
      List<PharmacyExpiryRow> rows) async {
    final controller = InventoryBatchesController(
      getInventoryBatchesUseCase: _GetBatches(),
      wholeBusiness: true,
    );
    controller.pharmacyRowsReader = (_) async => rows;
    await controller.loadPharmacyExpiry();
    controller.pharmacyToday = today;
    final counts = pharmacyCounts(rows, today, 90);
    controller.pharmacyQuarantineCount.value = counts.quarantine;
    controller.pharmacyExpiredCount.value = counts.expired;
    controller.pharmacyRows.refresh();
    return controller;
  }

  Future<void> show(WidgetTester tester, Widget view) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(GetMaterialApp(home: Scaffold(body: view)));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('muestra la fecha del equipo con que se calcula y el consejo '
      'de "Por vencer"', (tester) async {
    useBusinessProfile('pharmacy', days: 90);
    final controller =
        await controllerWith([row('A', 10), row('B', -3, warehouseId: 'w1')]);
    await show(tester, PharmacyExpiryView(controller: controller));

    expect(find.text('Calculado con la fecha de este equipo: 04/12/2026'),
        findsOneWidget);
    expect(find.textContaining('Datos de este equipo; funciona sin internet.'),
        findsOneWidget);
    expect(
      find.text('Véndelos primero; la caja los ofrece de primeros. Si no '
          'alcanzas, pregúntale al proveedor si te los recibe de vuelta.'),
      findsOneWidget,
    );
    // En "Por vencer" no hay nada que dar de baja.
    expect(find.text('Dar de baja'), findsNothing);
  });

  testWidgets('"Vencidos": un botón Dar de baja por lote, que entrega ese lote',
      (tester) async {
    useBusinessProfile('pharmacy', days: 90);
    final controller = await controllerWith([
      row('A', 10),
      row('B', -3, warehouseId: 'w1'),
      row('C', -9),
    ]);
    final opened = <PharmacyExpiryRow>[];
    await show(tester,
        PharmacyExpiryView(controller: controller, onWriteOff: opened.add));
    await tester.tap(find.byKey(const ValueKey('pharmacy-filter-expired')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Dar de baja'), findsNWidgets(2));
    expect(find.textContaining('Véndelos primero'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('pharmacy-write-off-B')));
    expect(opened.single.batchId, 'B');
    expect(pharmacyWriteOffArguments(opened.single), {
      kAdjustPreselectProductId: 'p-B',
      kAdjustPreselectProductSearch: 'SKU-B',
      kAdjustPreselectProductName: 'Medicamento B',
      kAdjustPreselectWarehouseId: 'w1',
      // El lote que se da de baja: el ajuste descuenta de ESE lote.
      kAdjustWriteOffBatchId: 'B',
      kAdjustWriteOffLot: 'L-B',
      kAdjustWriteOffExpiration: '2026-12-01',
      kAdjustWriteOffUnits: '4',
    });
    // Sin bodega en el lote: no se inventa.
    expect(pharmacyWriteOffArguments(row('C', -9)).keys,
        isNot(contains(kAdjustPreselectWarehouseId)));
  });

  group('el Ajuste de Stock abre con el producto y la bodega del lote', () {
    const w1 = Warehouse(id: 'w1', name: 'Principal', code: 'B1',
        isActive: true, isMainWarehouse: true);
    const w2 = Warehouse(id: 'w2', name: 'Sede Norte', code: 'B2',
        isActive: true, isMainWarehouse: false);
    Product product(String id) => Product(
          id: id,
          name: 'Medicamento $id',
          sku: 'SKU-$id',
          type: ProductType.product,
          status: ProductStatus.active,
          stock: 4,
          minStock: 0,
          categoryId: 'c',
          createdById: 'u',
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        );

    late _Search search;
    late _Create create;

    InventoryAdjustmentsController build() {
      final warehouses = _Warehouses();
      when(() => warehouses()).thenAnswer((_) async => const Right([w1, w2]));
      final balance = _Balance();
      when(() => balance(any(), warehouseId: any(named: 'warehouseId')))
          .thenAnswer((_) async => const Left(CacheFailure('sin datos')));
      search = _Search();
      when(() => search(any())).thenAnswer((_) async =>
          Right<Failure, List<Product>>([product('p-X'), product('p-B')]));
      create = _Create();
      return Get.put(InventoryAdjustmentsController(
        createStockAdjustmentUseCase: create,
        getInventoryBalanceByProductUseCase: balance,
        searchProductsUseCase: search,
        getWarehousesUseCase: warehouses,
      ));
    }

    final args = pharmacyWriteOffArguments(PharmacyExpiryRow(
      batchId: 'B',
      productId: 'p-B',
      productName: 'Medicamento p-B',
      sku: 'SKU-p-B',
      batchNumber: 'BATCH-B',
      status: 'active',
      originalQuantity: 10,
      currentQuantity: 4,
      entryDate: DateTime(2026, 10, 1),
      warehouseId: 'w2',
    ));

    testWidgets('administrador: producto y bodega quedan elegidos; no se '
        'envía nada solo', (tester) async {
      Get.put<TenantDateTimeService>(TenantDateTimeService());
      putSessionRole(UserRole.admin);
      await tester.pumpWidget(const GetMaterialApp(home: SizedBox()));
      final c = build();
      await tester.pump();
      await c.applyPreselection(args);
      await tester.pump(const Duration(seconds: 1));

      expect(c.selectedWarehouseId.value, 'w2');
      expect(c.selectedProductId.value, 'p-B');
      expect(c.selectedProductName.value, 'Medicamento p-B');
      verifyNever(() => create(any()));
    });

    testWidgets('quien no es administrador: no se elige nada (la pantalla le '
        'muestra el aviso de solo el administrador)', (tester) async {
      putSessionRole(UserRole.user);
      await tester.pumpWidget(const GetMaterialApp(home: SizedBox()));
      final c = build();
      await tester.pump();
      await c.applyPreselection(args);
      await tester.pump(const Duration(seconds: 1));

      expect(c.isAllowedToAdjust, isFalse);
      expect(c.selectedProductId.value, isEmpty);
      verifyNever(() => search(any()));
      verifyNever(() => create(any()));
    });

    testWidgets('sin argumentos (todos los demás accesos): como siempre, '
        'nada elegido', (tester) async {
      putSessionRole(UserRole.admin);
      await tester.pumpWidget(const GetMaterialApp(home: SizedBox()));
      final c = build();
      await tester.pump(const Duration(seconds: 1));
      expect(c.selectedProductId.value, isEmpty);
      expect(c.selectedWarehouseId.value, isEmpty,
          reason: 'con dos bodegas no se elige ninguna sola');
      verifyNever(() => search(any()));
    });
  });
}
