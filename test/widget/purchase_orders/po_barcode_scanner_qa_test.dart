// QA del lector de códigos en la orden de compra (casos que no cubre
// po_barcode_scanner_test.dart): producto inactivo, ceros adelante en los
// dos sentidos y SKU en minúsculas, dos lecturas seguidas del mismo código,
// doble toque rápido del botón, orden en edición y lector USB en escritorio.
import 'dart:async';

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
import 'package:flutter/services.dart';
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

final _arroz = ProductFixtures.createProductEntity(
    id: 'p-arroz', name: 'Arroz Diana 500 g', sku: 'ARR-500', barcode: '7702511000017');
final _viejo = ProductFixtures.createProductEntity(
    id: 'p-viejo',
    name: 'Producto descontinuado',
    sku: 'OLD-1',
    barcode: '7709999999999',
    status: ProductStatus.inactive);
final _propio = ProductFixtures.createProductEntity(
    id: 'p-propio', name: 'Pan de la casa', sku: 'Pan-Casa', barcode: '00057');

_Repo _catalog(List<Product> products) {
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
  when(() => repo.searchProducts(any(), limit: any(named: 'limit'))).thenAnswer((inv) async {
    final q = (inv.positionalArguments.first as String).toLowerCase();
    return Right(products
        .where((p) =>
            p.name.toLowerCase().contains(q) ||
            p.sku.toLowerCase().contains(q) ||
            (p.barcode ?? '').contains(q))
        .toList());
  });
  return repo;
}

PurchaseOrderFormController _controller() => Get.put(PurchaseOrderFormController(
      createPurchaseOrderUseCase: _Create(),
      updatePurchaseOrderUseCase: _Update(),
      getPurchaseOrderByIdUseCase: _GetById(),
      searchSuppliersUseCase: _Suppliers(),
      searchProductsUseCase: _Search(),
    ));

Future<void> _drain(WidgetTester tester) async {
  for (var i = 0; i < 100; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<void> _pump(WidgetTester tester, Size size, PurchaseOrderFormController c,
    {required Future<String?> Function() scan, int index = 0}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(GetMaterialApp(
    home: Scaffold(
      body: ProductSelectorWidget(
        key: UniqueKey(),
        controller: c,
        autoActivate: true,
        activateOnTextFieldTap: true,
        scanCode: scan,
        onProductSelected: (p) {
          if (p != null) c.selectProductForItem(index, p);
        },
      ),
    ),
  ));
  await tester.pump();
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

  group('búsqueda exacta', () {
    test('producto inactivo: no entra, ni por la base local ni por la búsqueda general', () async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz, _viejo]));
      final c = _controller();
      expect(await c.findProductByScannedCode('7709999999999'), isNull);
      expect(await c.findProductByScannedCode('OLD-1'), isNull);
    });

    test('ceros adelante en los dos sentidos, SKU sin importar mayúsculas y espacios', () async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz, _propio]));
      final c = _controller();
      expect(await c.findProductByScannedCode('07702511000017'), _arroz); // leído con cero de más
      expect(await c.findProductByScannedCode('0057'), _propio); // guardado con un cero más
      expect(await c.findProductByScannedCode('  pan-casa \n'), _propio);
      expect(await c.findProductByScannedCode('7702511'), isNull); // parcial: nada
      expect(await c.findProductByScannedCode('   '), isNull);
    });
  });

  group('en pantalla (celular)', () {
    testWidgets('leer dos veces el mismo código: no se duplica, va al que ya estaba', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz]));
      final c = _controller();
      await _pump(tester, const Size(390, 844), c, scan: () async => '7702511000017');
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items.single.productId, 'p-arroz');
      c.updateItemQuantity(0, 7);
      c.completeActiveItem();
      c.addEmptyItem();
      expect(c.items.length, 2);
      c.quantityFocusHandled();
      await _pump(tester, const Size(390, 844), c, scan: () async => '7702511000017', index: 1);
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items.length, 1);
      expect(c.items.single.productId, 'p-arroz');
      expect(c.items.single.quantity, 7, reason: 'no se pierde la cantidad que ya tenía');
      expect(c.quantityFocusIndex.value, 0);
      await _drain(tester);
    });

    testWidgets('doble toque rápido del botón: un solo item', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz]));
      final c = _controller();
      final pending = <Completer<String?>>[];
      await _pump(tester, const Size(390, 844), c, scan: () {
        final done = Completer<String?>();
        pending.add(done);
        return done.future;
      });
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.tap(find.byType(BarcodeScanButton), warnIfMissed: false);
      for (final p in pending) {
        p.complete('7702511000017');
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items.where((i) => i.productId == 'p-arroz').length, 1);
      expect(c.items.length, 1);
      await _drain(tester);
    });

    testWidgets('orden en edición: el código de un producto que ya trae la orden va a ese item', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz, _propio]));
      final c = _controller();
      c.isEditMode.value = true;
      c.selectProductForItem(0, _propio);
      c.updateItemQuantity(0, 3);
      c.completeActiveItem();
      c.addEmptyItem();
      await _pump(tester, const Size(390, 844), c, scan: () async => 'PAN-CASA', index: 1);
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items.length, 1);
      expect(c.items.single.productId, 'p-propio');
      expect(c.items.single.quantity, 3);
      expect(c.quantityFocusIndex.value, 0);
      await _drain(tester);
    });

    testWidgets('código inexistente y luego elegir a mano: la mano no roba el foco', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz]));
      final c = _controller();
      await _pump(tester, const Size(390, 844), c, scan: () async => '000');
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Producto no encontrado'), findsOneWidget);
      c.selectProductForItem(0, _arroz);
      expect(c.quantityFocusIndex.value, -1);
      await _drain(tester);
    });

    testWidgets('la cámara falla al abrir: aviso y nada cambia', (tester) async {
      final c = _controller();
      await _pump(tester, const Size(390, 844), c, scan: () async => throw Exception('sin permiso'));
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Error de escáner'), findsOneWidget);
      expect(c.items.single.productId, isEmpty);
      await _drain(tester);
    });
  });

  group('escritorio', () {
    testWidgets('lector USB: escribe el código + Enter y se agrega (sin botón de cámara)', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz]));
      final c = _controller();
      await _pump(tester, const Size(1366, 768), c, scan: () async => fail('no hay cámara en escritorio'));
      expect(find.byType(BarcodeScanButton), findsNothing);
      expect(find.text('Buscar por nombre, SKU o leer código'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '7702511000017');
      await tester.pump(const Duration(milliseconds: 700));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items.single.productId, 'p-arroz');
      expect(c.quantityFocusIndex.value, -1, reason: 'el lector USB no cambia el foco como antes');
      await _drain(tester);
    });
  });

  // Tarjeta del item como en la pantalla (mismo cableado que
  // purchase_order_form_screen.dart): un solo buscador mientras no hay
  // producto; con producto, la tarjeta y el botón de cambiarlo.
  group('tarjeta del item (un solo buscador)', () {
    Future<void> pumpCard(WidgetTester tester, Size size, PurchaseOrderFormController c) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      c.activeItemIndex.value = 0;
      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Obx(() => Column(children: [
                  for (var i = 0; i < c.items.length; i++)
                    ProductItemFormWidget(
                      key: ValueKey('item-$i'),
                      item: c.items[i],
                      index: i,
                      isActive: c.activeItemIndex.value == i,
                      focusQuantity: c.quantityFocusIndex.value == i,
                      onQuantityFocusHandled: c.quantityFocusHandled,
                      onQuantityChanged: (v) => c.updateItemQuantity(i, v),
                      onPriceChanged: (v) => c.updateItemPrice(i, v),
                      onDiscountChanged: (v) => c.updateItemDiscount(i, v),
                      onRemove: c.items.length > 1 ? () => c.removeItem(i) : null,
                      onComplete: c.completeActiveItem,
                      onEdit: () => c.editItem(i),
                      onProductSelected: (p) {
                        if (p != null) {
                          c.selectProductForItem(i, p);
                        } else {
                          c.updateItemProduct(i, '', '', 0.0);
                        }
                      },
                    ),
                ])),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
    }

    Future<void> typeAndEnter(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField).first, text);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 100));
    }

    for (final edit in [false, true]) {
      testWidgets('escritorio ${edit ? 'editar' : 'crear'}: un solo campo, nombre + Enter, cambiar producto', (tester) async {
        Get.put<ProductOfflineRepository>(_catalog([_arroz, _propio]));
        final c = _controller();
        c.isEditMode.value = edit;
        await pumpCard(tester, const Size(1366, 900), c);
        expect(find.byType(TextField), findsOneWidget, reason: 'un solo campo en el item vacío');
        expect(find.text('Buscar por nombre, SKU o leer código'), findsOneWidget);
        expect(find.byType(BarcodeScanButton), findsNothing);

        await typeAndEnter(tester, 'arroz');
        await tester.pump(const Duration(milliseconds: 500));
        expect(c.items.single.productId, 'p-arroz');
        expect(find.text('Arroz Diana 500 g'), findsWidgets);
        expect(find.widgetWithText(TextFormField, 'Cantidad'), findsOneWidget);
        expect(c.quantityFocusIndex.value, -1, reason: 'elegir a mano no mueve el foco');

        // Cambiar el producto elegido (cuando ya se fue el aviso de arriba).
        await _drain(tester);
        await tester.tap(find.byIcon(Icons.swap_horiz));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(c.items.single.productId, isEmpty);
        await tester.pump(const Duration(milliseconds: 800)); // termina la animación
        expect(find.byType(TextField), findsOneWidget);
        await typeAndEnter(tester, 'PAN-CASA');
        await tester.pump(const Duration(milliseconds: 500));
        expect(c.items.length, 1);
        expect(c.items.single.productId, 'p-propio');
        expect(c.items.single.productSku, 'Pan-Casa');
        await _drain(tester);
      });
    }

    testWidgets('celular: hint corto y botón del lector en el único campo', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz]));
      final c = _controller();
      await pumpCard(tester, const Size(390, 844), c);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Nombre, SKU o leer código'), findsOneWidget);
      expect(find.byType(BarcodeScanButton), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'sin desbordes');
    });

    testWidgets('foco en la cantidad tras leer (item ya con producto, como tras la cámara)', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz]));
      final c = _controller();
      await pumpCard(tester, const Size(390, 844), c);
      c.focusQuantityOnNextSelect();
      c.selectProductForItem(0, _arroz);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final qty = find.widgetWithText(TextFormField, 'Cantidad');
      final field = tester.widget<EditableText>(
          find.descendant(of: qty, matching: find.byType(EditableText)));
      expect(field.focusNode.hasFocus, isTrue);
      expect(c.quantityFocusIndex.value, -1);
      await _drain(tester);
    });
  });
}
