// Reglas de la lista de productos de la orden de compra (spec-oc-productos):
// el más reciente arriba, repetido suma 1, repetidos calculados una vez por
// cambio (criterio J), "sin costo" y el orden guardado al editar.
import 'package:baudex_desktop/app/core/services/tenant_datetime_service.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/products/domain/usecases/search_products_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/create_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/get_purchase_order_by_id_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/update_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/controllers/purchase_order_form_controller.dart';
import 'package:baudex_desktop/features/suppliers/domain/usecases/search_suppliers_usecase.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import '../../../fixtures/product_fixtures.dart';
import '../../../fixtures/purchase_order_fixtures.dart';
import '../../../helpers/fake_sync_service.dart';

class _Create extends Mock implements CreatePurchaseOrderUseCase {}
class _Update extends Mock implements UpdatePurchaseOrderUseCase {}
class _GetById extends Mock implements GetPurchaseOrderByIdUseCase {}
class _Suppliers extends Mock implements SearchSuppliersUseCase {}
class _Search extends Mock implements SearchProductsUseCase {}

final _getById = _GetById();

PurchaseOrderFormController _controller() => Get.put(PurchaseOrderFormController(
      createPurchaseOrderUseCase: _Create(),
      updatePurchaseOrderUseCase: _Update(),
      getPurchaseOrderByIdUseCase: _getById,
      searchSuppliersUseCase: _Suppliers(),
      searchProductsUseCase: _Search(),
    ));

final _products = [
  for (var n = 1; n <= 100; n++)
    ProductFixtures.createProductEntity(
        id: 'p-$n', name: 'Producto $n', sku: 'SKU-$n', barcode: '77$n')
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);
  setUp(() {
    Get.testMode = true;
    Get.put<TenantDateTimeService>(TenantDateTimeService());
    Get.put<SyncService>(FakeSyncService());
  });
  tearDown(Get.reset);

  test('J: con 100 productos, 5 teclas en un costo calculan los repetidos 5 veces o menos', () {
    final c = _controller();
    for (final p in _products) {
      c.addProductFromBar(p);
    }
    expect(c.items.length, 100);
    c.editItem(50);
    final before = c.duplicateComputations;
    for (final v in [1.0, 12.0, 123.0, 1234.0, 12345.0]) {
      c.updateItemPrice(50, v);
    }
    expect(c.duplicateComputations - before, lessThanOrEqualTo(5));
    expect(c.duplicateIndices, isEmpty);
  });

  test('agregar 100 productos no calcula los repetidos por cada elemento corrido', () {
    final c = _controller();
    final before = c.duplicateComputations;
    for (final p in _products) {
      c.addProductFromBar(p);
    }
    expect(c.duplicateComputations - before, lessThanOrEqualTo(100));
  });

  test('nuevo arriba, abierto; repetido suma 1 sin moverse ni abrirse', () {
    final c = _controller();
    expect(c.addProductFromBar(_products[0]), isTrue);
    expect(c.addProductFromBar(_products[1]), isTrue);
    expect(c.items.map((i) => i.productId), ['p-2', 'p-1']);
    expect(c.activeItemIndex.value, 0);
    expect(c.addProductFromBar(_products[0]), isFalse);
    expect(c.items.map((i) => i.productId), ['p-2', 'p-1']);
    expect(c.items[1].quantity, 2);
    expect(c.touchedItemIndex.value, 1);
    expect(c.activeItemIndex.value, 0, reason: 'no cambia el renglón abierto');
    // Mismo código de barras con otro id: también es el mismo.
    final otro = ProductFixtures.createProductEntity(id: 'p-x', name: 'Otro', sku: 'X', barcode: '771');
    expect(c.addProductFromBar(otro), isFalse);
    expect(c.items[1].quantity, 3);
    expect(c.isProductInOrder(_products[1]), isTrue);
    expect(c.isProductInOrder(_products[2]), isFalse);
  });

  test('sin costo: el resumen no cuenta el abierto; seguir lo cuenta y lleva al cerrado primero', () {
    final c = _controller();
    c.currentStep.value = 1;
    c.addProductFromBar(_products[0]);
    c.addProductFromBar(_products[1]);
    expect(c.pendingCostCount, 1);
    expect(c.pendingCostCountAll, 2);
    expect(c.firstPendingIndex, 1);
    expect(c.isStepValid.value, isTrue, reason: '"Siguiente" se puede tocar');
    // (El aviso y "Siguiente" en pantalla: po_items_bar_test.dart, G.)
    c.revealFirstPending();
    expect(c.activeItemIndex.value, 1);
    expect(c.costFocusIndex.value, 1);
    c.updateItemPrice(1, 500);
    c.updateItemPrice(0, 700);
    expect(c.pendingCostCountAll, 0);
    expect(c.validateCurrentStep(), isTrue);
    c.nextStep();
    expect(c.currentStep.value, 2);
  });

  testWidgets('quitar: índices abierto y resaltado se corren; se puede quitar el último', (t) async {
    await t.pumpWidget(const GetMaterialApp(home: SizedBox())); // para el aviso
    final c = _controller();
    for (final p in _products.take(3)) {
      c.addProductFromBar(p);
    }
    c.editItem(2);
    c.removeItem(0);
    expect(c.activeItemIndex.value, 1);
    c.removeItem(0);
    c.removeItem(0);
    expect(c.items, isEmpty);
    expect(c.activeItemIndex.value, -1);
    for (var i = 0; i < 100; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
  });

  test('editar una orden: se ve la última línea arriba y se guarda en su orden original', () async {
    final order = PurchaseOrderFixtures.createPurchaseOrderEntity(
        items: PurchaseOrderFixtures.createPurchaseOrderItemList(3));
    when(() => _getById(any())).thenAnswer((_) async => Right(order));
    registerFallbackValue('');
    final c = _controller();
    await c.loadPurchaseOrder('po-001');
    expect(c.items.map((i) => i.productId), ['prod-003', 'prod-002', 'prod-001']);
    expect(c.activeItemIndex.value, -1);
    expect(c.itemsInLineOrder.map((i) => i.id), ['item-001', 'item-002', 'item-003']);
    final p = c.items.first;
    expect(p.quantity, 10);
    expect(p.unitPrice, 100000);
    expect(p.taxPercentage, 19);

    // Agregar uno nuevo y sumar a uno cargado: el nuevo va al final al guardar.
    c.addProductFromBar(_products[0]);
    c.updateItemPrice(0, 2500);
    final cargado = ProductFixtures.createProductEntity(
        id: 'prod-002', name: 'Product 2', sku: 'SKU-002', barcode: null);
    expect(c.addProductFromBar(cargado), isFalse);
    final params = c.itemsInLineOrder.map((i) => i.toUpdateParams()).toList();
    expect(params.map((i) => i.id), ['item-001', 'item-002', 'item-003', null]);
    expect(params[1].quantity, 11);
    expect(c.duplicateIndices, isEmpty);
  });
}
