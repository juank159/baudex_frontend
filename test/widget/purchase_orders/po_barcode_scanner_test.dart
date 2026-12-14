// Lector de códigos con la cámara en la orden de compra: el mismo botón y
// la misma pantalla de la factura, solo en celular/tableta; lo leído se
// busca EXACTO en el equipo (sirve sin internet) y entra a la orden por la
// barra fija (nuevo arriba con foco en la cantidad; repetido suma 1); si no
// existe, aviso.
import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/services/tenant_datetime_service.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/app/shared/widgets/barcode_scan_button.dart';
import 'package:baudex_desktop/features/products/data/repositories/product_offline_repository.dart';
import 'package:baudex_desktop/features/products/domain/entities/product.dart';
import 'package:baudex_desktop/features/products/domain/usecases/search_products_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/create_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/get_purchase_order_by_id_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/update_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/controllers/purchase_order_form_controller.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/widgets/product_item_form_widget.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/widgets/product_selector_widget.dart';
import 'package:baudex_desktop/features/suppliers/domain/usecases/search_suppliers_usecase.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import '../../fixtures/product_fixtures.dart';
import '../../helpers/fake_sync_service.dart';

class _Create extends Mock implements CreatePurchaseOrderUseCase {}
class _Update extends Mock implements UpdatePurchaseOrderUseCase {}
class _GetById extends Mock implements GetPurchaseOrderByIdUseCase {}
class _Suppliers extends Mock implements SearchSuppliersUseCase {}
class _Search extends Mock implements SearchProductsUseCase {}
class _Repo extends Mock implements ProductOfflineRepository {}

final _acetaminofen = ProductFixtures.createProductEntity(
  id: 'p-acet',
  name: 'Acetaminofén 500 mg x 10',
  sku: 'ACET-500',
  barcode: '7702057012345',
);
final _jabon = ProductFixtures.createProductEntity(
  id: 'p-jabon',
  name: 'Jabón Rey barra 300 g',
  sku: 'JAB-300',
  barcode: '012345',
);

/// Base local de mentira: solo búsquedas exactas por código/SKU.
_Repo _localCatalog(List<Product> products) {
  final repo = _Repo();
  when(() => repo.getProductByBarcode(any())).thenAnswer((inv) async {
    final code = inv.positionalArguments.first as String;
    final p = products.where((p) => p.barcode == code).firstOrNull;
    return p == null ? const Left(CacheFailure('no')) : Right(p);
  });
  when(() => repo.getProductBySku(any())).thenAnswer((inv) async {
    final code = inv.positionalArguments.first as String;
    final p = products.where((p) => p.sku == code).firstOrNull;
    return p == null ? const Left(CacheFailure('no')) : Right(p);
  });
  when(() => repo.searchProducts(any(), limit: any(named: 'limit')))
      .thenAnswer((_) async => Right(products));
  return repo;
}

PurchaseOrderFormController _controller({_Search? search}) =>
    Get.put(PurchaseOrderFormController(
      createPurchaseOrderUseCase: _Create(),
      updatePurchaseOrderUseCase: _Update(),
      getPurchaseOrderByIdUseCase: _GetById(),
      searchSuppliersUseCase: _Suppliers(),
      searchProductsUseCase: search ?? _Search(),
    ));

/// Deja terminar los avisos (Get.snackbar) antes de cerrar la prueba.
Future<void> _finishSnacks(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUpAll(() {
    tzdata.initializeTimeZones();
    registerFallbackValue(const SearchProductsParams(searchTerm: ''));
  });

  setUp(() {
    Get.testMode = true;
    Get.put<TenantDateTimeService>(TenantDateTimeService());
    Get.put<SyncService>(FakeSyncService());
  });
  tearDown(Get.reset);

  group('búsqueda del código leído', () {
    test('en el equipo (sin internet): código con el cero adelante y SKU', () async {
      Get.put<ProductOfflineRepository>(_localCatalog([_acetaminofen, _jabon]));
      final c = _controller();
      expect(await c.findProductByScannedCode('7702057012345'), _acetaminofen);
      // Guardado con el cero adelante, leído sin él.
      expect(await c.findProductByScannedCode('12345'), _jabon);
      expect(await c.findProductByScannedCode('JAB-300'), _jabon);
      expect(await c.findProductByScannedCode('999'), isNull);
    });

    test('sin base local: búsqueda general, pero solo coincidencia exacta', () async {
      final search = _Search();
      when(() => search(any())).thenAnswer((_) async => Right([_acetaminofen, _jabon]));
      final c = _controller(search: search);
      expect(await c.findProductByScannedCode('7702057012345'), _acetaminofen);
      // "770" aparece en la búsqueda general, pero no es el código: nada.
      expect(await c.findProductByScannedCode('770'), isNull);
    });
  });

  group('agregar a la orden', () {
    testWidgets('producto nuevo: entra arriba, abierto, y pide foco en su cantidad', (tester) async {
      await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
      final c = _controller();
      expect(c.items, isEmpty, reason: 'sin renglón vacío al abrir');
      expect(c.addProductFromBar(_acetaminofen), isTrue);
      await tester.pump();
      expect(c.items.single.productId, 'p-acet');
      expect(c.activeItemIndex.value, 0);
      expect(c.quantityFocusIndex.value, 0);
      c.quantityFocusHandled();
      expect(c.quantityFocusIndex.value, -1);
      await _finishSnacks(tester);
    });

    testWidgets('ya estaba en la orden: no se repite, suma 1 en su sitio y sin aviso', (tester) async {
      await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
      final c = _controller();
      c.addProductFromBar(_acetaminofen);
      c.updateItemPrice(0, 900);
      c.completeActiveItem();
      c.addProductFromBar(_jabon);
      expect(c.items.length, 2);
      expect(c.addProductFromBar(_acetaminofen), isFalse);
      expect(c.items.length, 2);
      expect(c.items[1].productId, 'p-acet');
      expect(c.items[1].quantity, 2);
      expect(c.touchedItemIndex.value, 1);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Producto duplicado'), findsNothing);
      await _finishSnacks(tester);
    });

    testWidgets('con el lector USB el foco se queda en la barra (la ráfaga sigue)', (tester) async {
      await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
      final c = _controller();
      c.addProductFromBar(_jabon, fromScan: true);
      await tester.pump();
      expect(c.activeItemIndex.value, 0);
      expect(c.quantityFocusIndex.value, -1);
      await _finishSnacks(tester);
    });
  });

  group('buscador de la orden', () {
    test('ya no hay "Buscar productos agregados": la misma barra dice "Ya en la orden"', () {
      final c = _controller();
      for (var i = 0; i < 6; i++) {
        c.addProductFromBar(ProductFixtures.createProductEntity(
            id: 'p$i', name: 'Producto $i', sku: 'S$i', barcode: '77000$i'));
      }
      expect(c.items.length, 6);
      expect(c.isProductInOrder(ProductFixtures.createProductEntity(
          id: 'otro', name: 'Producto 3', sku: 'Z', barcode: '1')), isTrue);
      expect(c.isProductInOrder(_jabon), isFalse);
    });
  });

  group('pantalla', () {
    Future<void> pumpSelector(
      WidgetTester tester,
      Size size, {
      required Future<String?> Function() scan,
      required void Function(Product) onSelected,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = Get.find<PurchaseOrderFormController>();
      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          body: ProductSelectorWidget(
            controller: c,
            asBar: true,
            scanCode: scan,
            onProductSelected: (_) {},
            onAddProduct: (p, fromScan) {
              onSelected(p);
              return c.addProductFromBar(p, fromScan: fromScan);
            },
          ),
        ),
      ));
      await tester.pump();
    }

    testWidgets('en celular está el botón del lector; en escritorio no', (tester) async {
      _controller();
      await pumpSelector(tester, const Size(390, 844),
          scan: () async => null, onSelected: (_) {});
      expect(find.byType(BarcodeScanButton), findsOneWidget);
      // Un solo campo: no está el renglón vacío "Seleccionar producto".
      expect(find.text('Seleccionar producto'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Agregar: nombre, SKU o código'), findsOneWidget);

      await pumpSelector(tester, const Size(1280, 800),
          scan: () async => null, onSelected: (_) {});
      expect(find.byType(BarcodeScanButton), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Agregar producto: nombre, SKU o leer código'), findsOneWidget);
    });

    testWidgets('escritorio: buscar por nombre y Enter elige el primero; Escape no esconde el campo', (tester) async {
      Get.put<ProductOfflineRepository>(_localCatalog([_acetaminofen, _jabon]));
      _controller();
      Product? selected;
      await pumpSelector(tester, const Size(1280, 800),
          scan: () async => null, onSelected: (p) => selected = p);
      await tester.enterText(find.byType(TextField), 'aceta');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      expect(find.text('Acetaminofén 500 mg x 10'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(selected, _acetaminofen);
      // Tras elegir, el campo sigue ahí (listo para el siguiente).
      expect(find.byType(TextField), findsOneWidget);
      await _finishSnacks(tester);
    });

    testWidgets('leer un código que existe: se agrega a la orden', (tester) async {
      Get.put<ProductOfflineRepository>(_localCatalog([_acetaminofen]));
      final c = _controller();
      Product? selected;
      await pumpSelector(tester, const Size(390, 844),
          scan: () async => '7702057012345',
          onSelected: (p) => selected = p);
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(selected, _acetaminofen);
      expect(c.items.single.productId, 'p-acet');
      expect(c.quantityFocusIndex.value, 0);
      await _finishSnacks(tester);
    });

    testWidgets('leer un código que no existe: aviso claro y nada se agrega', (tester) async {
      Get.put<ProductOfflineRepository>(_localCatalog([_acetaminofen]));
      final c = _controller();
      Product? selected;
      await pumpSelector(tester, const Size(390, 844),
          scan: () async => '1111111111111', onSelected: (p) => selected = p);
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(selected, isNull);
      expect(c.items, isEmpty);
      expect(find.text('Producto no encontrado'), findsOneWidget);
      expect(find.textContaining('1111111111111'), findsWidgets);
      await _finishSnacks(tester);
    });

    testWidgets('cerrar la cámara sin leer: no pasa nada', (tester) async {
      final c = _controller();
      await pumpSelector(tester, const Size(390, 844),
          scan: () async => null, onSelected: (_) => fail('no debía agregar'));
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items, isEmpty);
    });

    testWidgets('el item pide foco: la cantidad queda lista para escribir', (tester) async {
      await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));
      final c = _controller();
      c.addProductFromBar(_acetaminofen);
      await tester.pump();
      final item = c.items.first;
      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ProductItemFormWidget(
              item: item,
              index: 0,
              isActive: true,
              focusQuantity: true,
              onQuantityFocusHandled: c.quantityFocusHandled,
              onQuantityChanged: (_) {},
              onPriceChanged: (_) {},
              onDiscountChanged: (_) {},
            ),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      final qty = find.widgetWithText(TextFormField, 'Cantidad');
      expect(qty, findsOneWidget);
      final field = tester.widget<EditableText>(
          find.descendant(of: qty, matching: find.byType(EditableText)));
      expect(field.focusNode.hasFocus, isTrue);
      expect(c.quantityFocusIndex.value, -1);
      await _finishSnacks(tester);
    });
  });
}
