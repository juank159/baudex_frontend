// QA del lector de códigos en la orden de compra (casos que no cubre
// po_barcode_scanner_test.dart): producto inactivo, ceros adelante en los
// dos sentidos y SKU en minúsculas, dos lecturas seguidas del mismo código
// (suma 1), doble toque rápido del botón, orden en edición y lector USB en
// escritorio (también la ráfaga rápida). Adaptado a la barra fija.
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

/// Base local lenta: cada búsqueda exacta tarda [ms] (equipo cargado).
_Repo _slowCatalog(List<Product> products, int ms) {
  final repo = _catalog(products);
  when(() => repo.getProductByBarcode(any())).thenAnswer((inv) async {
    await Future<void>.delayed(Duration(milliseconds: ms));
    final code = inv.positionalArguments.first as String;
    final p = products.where((p) => p.barcode == code).firstOrNull;
    return p == null ? const Left(CacheFailure('no')) : Right(p);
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

/// La barra fija "Agregar producto", cableada como en la pantalla.
Future<void> _pump(WidgetTester tester, Size size, PurchaseOrderFormController c,
    {required Future<String?> Function() scan}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(GetMaterialApp(
    home: Scaffold(
      body: ProductSelectorWidget(
        key: UniqueKey(),
        controller: c,
        asBar: true,
        scanCode: scan,
        onProductSelected: (_) {},
        isInOrder: c.isProductInOrder,
        onAddProduct: (p, fromScan) => c.addProductFromBar(p, fromScan: fromScan),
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
    testWidgets('leer dos veces el mismo código: no se duplica, suma 1 al que ya estaba', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz]));
      final c = _controller();
      await _pump(tester, const Size(390, 844), c, scan: () async => '7702511000017');
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items.single.productId, 'p-arroz');
      c.updateItemQuantity(0, 7);
      c.collapseActiveItem();
      c.quantityFocusHandled();
      await _pump(tester, const Size(390, 844), c, scan: () async => '7702511000017');
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items.length, 1);
      expect(c.items.single.productId, 'p-arroz');
      expect(c.items.single.quantity, 8, reason: 'suma 1 a la cantidad que ya tenía');
      expect(c.touchedItemIndex.value, 0, reason: 'se resalta');
      expect(c.activeItemIndex.value, -1, reason: 'no se abre');
      await _drain(tester);
    });

    testWidgets('doble toque rápido del botón: una sola lectura, un solo item', (tester) async {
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
      expect(pending.length, 1, reason: 'la cámara no se abre dos veces');
      for (final p in pending) {
        p.complete('7702511000017');
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items.where((i) => i.productId == 'p-arroz').length, 1);
      expect(c.items.length, 1);
      expect(c.items.single.quantity, 1);
      await _drain(tester);
    });

    testWidgets('orden en edición: el código de un producto que ya trae la orden suma en ese item', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz, _propio]));
      final c = _controller();
      c.isEditMode.value = true;
      await _pump(tester, const Size(390, 844), c, scan: () async => 'PAN-CASA');
      c.addProductFromBar(_propio);
      c.updateItemQuantity(0, 3);
      c.updateItemPrice(0, 1500);
      c.completeActiveItem();
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items.length, 1);
      expect(c.items.single.productId, 'p-propio');
      expect(c.items.single.quantity, 4);
      expect(c.items.single.unitPrice, 1500, reason: 'no se pierde el costo');
      await _drain(tester);
    });

    testWidgets('código inexistente y luego elegir a mano: entra normal, sin restos de la lectura', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz]));
      final c = _controller();
      await _pump(tester, const Size(390, 844), c, scan: () async => '000');
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Producto no encontrado'), findsOneWidget);
      expect(c.items, isEmpty);
      c.addProductFromBar(_arroz);
      await tester.pump();
      expect(c.items.single.productId, 'p-arroz');
      expect(c.items.single.quantity, 1);
      expect(c.activeItemIndex.value, 0);
      await _drain(tester);
    });

    testWidgets('la cámara falla al abrir: aviso y nada cambia', (tester) async {
      final c = _controller();
      await _pump(tester, const Size(390, 844), c, scan: () async => throw Exception('sin permiso'));
      await tester.tap(find.byType(BarcodeScanButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Error de escáner'), findsOneWidget);
      expect(c.items, isEmpty);
      await _drain(tester);
    });
  });

  group('escritorio', () {
    testWidgets('lector USB: escribe el código + Enter y se agrega (sin botón de cámara)', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz]));
      final c = _controller();
      await _pump(tester, const Size(1366, 768), c, scan: () async => fail('no hay cámara en escritorio'));
      expect(find.byType(BarcodeScanButton), findsNothing);
      expect(find.text('Agregar producto: nombre, SKU o leer código'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '7702511000017');
      await tester.pump(const Duration(milliseconds: 700));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items.single.productId, 'p-arroz');
      expect(c.quantityFocusIndex.value, -1, reason: 'el lector USB deja el foco en la barra');
      final bar = tester.widget<TextField>(find.byType(TextField).first);
      expect(bar.focusNode!.hasFocus, isTrue);
      expect(bar.controller!.text, isEmpty, reason: 'lista para la siguiente lectura');
      await _drain(tester);
    });

    testWidgets('lector USB rápido: código + Enter antes de que termine la búsqueda, tres veces', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz, _propio]));
      final c = _controller();
      await _pump(tester, const Size(1366, 768), c, scan: () async => fail('no hay cámara en escritorio'));
      for (final code in ['7702511000017', '7702511000017', '00057']) {
        await tester.enterText(find.byType(TextField).first, code);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 700));
      expect(c.items.map((i) => '${i.productId}x${i.quantity}'), ['p-propiox1', 'p-arrozx2']);
      expect(tester.widget<TextField>(find.byType(TextField).first).focusNode!.hasFocus, isTrue);
      await _drain(tester);
    });

    testWidgets('búsqueda lenta: lecturas que llegan mientras tanto entran todas, en orden, sin borrar la barra a medias', (tester) async {
      Get.put<ProductOfflineRepository>(_slowCatalog([_arroz, _propio], 300));
      final c = _controller();
      await _pump(tester, const Size(1366, 768), c, scan: () async => fail('no hay cámara'));
      final bar = find.byType(TextField).first;
      final reads = ['7702511000017', '9999999999999', '00057', '7702511000017'];
      for (final code in reads) {
        // Tecla a tecla, como el lector: si la barra se limpiara a mitad de
        // una lectura, quedaría un código cortado.
        for (var i = 1; i <= code.length; i++) {
          await tester.enterText(bar, code.substring(0, i));
          await tester.pump(const Duration(milliseconds: 2));
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(milliseconds: 16));
      }
      // Cada lectura tarda ~0,6-0,9 s (variantes del código en la base lenta).
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(c.items.map((i) => '${i.productId}x${i.quantity}'), ['p-propiox1', 'p-arrozx2']);
      expect(tester.widget<TextField>(bar).controller!.text, isEmpty,
          reason: 'el inexistente no se devuelve a la barra si ya venía otra lectura');
      await _drain(tester);
    });

    testWidgets('código inexistente solo: aviso, queda seleccionado y la siguiente lectura lo reemplaza', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz]));
      final c = _controller();
      await _pump(tester, const Size(1366, 768), c, scan: () async => fail('no hay cámara'));
      final bar = find.byType(TextField).first;
      await tester.enterText(bar, '9999999999999');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Producto no encontrado'), findsOneWidget);
      final field = tester.widget<TextField>(bar);
      expect(field.controller!.text, '9999999999999');
      expect(field.controller!.selection, const TextSelection(baseOffset: 0, extentOffset: 13));
      expect(field.focusNode!.hasFocus, isTrue);
      // Tecla a tecla: la primera reemplaza la selección.
      const code = '7702511000017';
      await tester.enterText(bar, code.substring(0, 1));
      for (var i = 2; i <= code.length; i++) {
        await tester.enterText(bar, code.substring(0, i));
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items.single.productId, 'p-arroz');
      await _drain(tester);
    });

    testWidgets('texto que no es código + Enter: no se agrega nada y se ven los resultados', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz, _propio]));
      final c = _controller();
      await _pump(tester, const Size(1366, 768), c, scan: () async => fail('no hay cámara'));
      await tester.enterText(find.byType(TextField).first, 'diana');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(c.items, isEmpty);
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, 'diana');
      expect(find.text('Arroz Diana 500 g'), findsOneWidget);
      await _drain(tester);
    });
  });

  // Barra + tarjetas como en la pantalla (mismo cableado que
  // purchase_order_form_screen.dart): un solo buscador fijo arriba; el
  // producto entra como tarjeta abierta debajo.
  group('barra y tarjeta del item', () {
    Future<void> pumpOrder(WidgetTester tester, Size size, PurchaseOrderFormController c) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          body: Column(children: [
            ProductSelectorWidget(
              key: c.addBarKey,
              controller: c,
              asBar: true,
              onProductSelected: (_) {},
              isInOrder: c.isProductInOrder,
              onAddProduct: (p, fromScan) => c.addProductFromBar(p, fromScan: fromScan),
            ),
            Expanded(
              child: SingleChildScrollView(
                child: Obx(() => Column(children: [
                      for (var i = 0; i < c.items.length; i++)
                        ProductItemFormWidget(
                          key: c.rowKeyFor(c.items[i]),
                          item: c.items[i],
                          index: i,
                          displayNumber: c.items.length - i,
                          isActive: c.activeItemIndex.value == i,
                          focusQuantity: c.quantityFocusIndex.value == i,
                          onQuantityFocusHandled: c.quantityFocusHandled,
                          onQuantityChanged: (v) => c.updateItemQuantity(i, v),
                          onPriceChanged: (v) => c.updateItemPrice(i, v),
                          onDiscountChanged: (v) => c.updateItemDiscount(i, v),
                          onRemove: () => c.removeItem(i),
                          onComplete: c.completeActiveItem,
                          onCollapse: c.collapseActiveItem,
                          onRequestSearchFocus: c.focusAddBar,
                          onEdit: () => c.editItem(i),
                        ),
                    ])),
              ),
            ),
          ]),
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
        await pumpOrder(tester, const Size(1366, 900), c);
        expect(find.byType(TextField), findsOneWidget, reason: 'un solo campo: la barra');
        expect(find.text('Agregar producto: nombre, SKU o leer código'), findsOneWidget);
        expect(find.byType(BarcodeScanButton), findsNothing);

        await typeAndEnter(tester, 'arroz');
        await tester.pump(const Duration(milliseconds: 500));
        expect(c.items.single.productId, 'p-arroz');
        expect(find.text('Arroz Diana 500 g'), findsWidgets);
        expect(find.widgetWithText(TextFormField, 'Cantidad'), findsOneWidget);
        final qty = tester.widget<EditableText>(find.descendant(
            of: find.widgetWithText(TextFormField, 'Cantidad'), matching: find.byType(EditableText)));
        expect(qty.focusNode.hasFocus, isTrue, reason: 'elegir de la lista lleva a la cantidad');

        // Cambiar el producto: se quita el renglón y se agrega otro desde
        // la barra (ya no hay buscador dentro de la tarjeta).
        await _drain(tester);
        await tester.tap(find.byTooltip('Eliminar producto'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(c.items, isEmpty);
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
      await pumpOrder(tester, const Size(390, 844), c);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Agregar: nombre, SKU o código'), findsOneWidget);
      expect(find.byType(BarcodeScanButton), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'sin desbordes');
    });

    testWidgets('foco en la cantidad tras leer con la cámara (renglón nuevo)', (tester) async {
      Get.put<ProductOfflineRepository>(_catalog([_arroz]));
      final c = _controller();
      await pumpOrder(tester, const Size(390, 844), c);
      c.addProductFromBar(_arroz);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final qty = find.byKey(const ValueKey('po_item_quantity'));
      final field = tester.widget<EditableText>(
          find.descendant(of: qty, matching: find.byType(EditableText)));
      expect(field.focusNode.hasFocus, isTrue);
      expect(c.quantityFocusIndex.value, -1);
      expect(find.widgetWithText(TextFormField, 'Cant.'), findsOneWidget,
          reason: 'etiqueta corta en celular');
      await _drain(tester);
    });
  });
}
