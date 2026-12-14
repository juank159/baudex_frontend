// Sección "Productos" de la orden de compra (spec-oc-productos, criterios
// A–I): barra fija "Agregar producto", el más reciente arriba, repetido suma
// 1, "Falta el costo", teclado del celular. Pantalla real, en escritorio
// (1180×800) y celular (390×844).
import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/services/tenant_datetime_service.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/products/data/repositories/product_offline_repository.dart';
import 'package:baudex_desktop/features/products/domain/entities/product.dart';
import 'package:baudex_desktop/features/products/domain/usecases/search_products_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/create_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/get_purchase_order_by_id_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/update_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/controllers/purchase_order_form_controller.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/screens/purchase_order_form_screen.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/widgets/product_item_form_widget.dart';
import 'package:baudex_desktop/features/suppliers/domain/usecases/search_suppliers_usecase.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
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

const _desktop = Size(1180, 800);
const _mobile = Size(390, 844);

Product _p(int n) => ProductFixtures.createProductEntity(
      id: 'p-$n',
      name: 'Producto número $n',
      sku: 'SKU-$n',
      barcode: '7700000${n.toString().padLeft(6, '0')}',
    );

final _catalog = [for (var n = 1; n <= 120; n++) _p(n)];

_Repo _repo() {
  final repo = _Repo();
  when(() => repo.getProductByBarcode(any())).thenAnswer((inv) async {
    final code = inv.positionalArguments.first as String;
    final p = _catalog.where((p) => p.barcode == code).firstOrNull;
    return p == null ? const Left(CacheFailure('no')) : Right(p);
  });
  when(() => repo.getProductBySku(any())).thenAnswer((inv) async {
    final code = inv.positionalArguments.first as String;
    final p = _catalog.where((p) => p.sku == code).firstOrNull;
    return p == null ? const Left(CacheFailure('no')) : Right(p);
  });
  when(() => repo.searchProducts(any(), limit: any(named: 'limit'))).thenAnswer((inv) async {
    final q = (inv.positionalArguments.first as String).toLowerCase();
    return Right(_catalog.where((p) => p.name.toLowerCase().contains(q)).take(10).toList());
  });
  return repo;
}

Finder get _bar => find.byKey(const Key('po_add_product_bar'));
Finder get _barField => find.descendant(of: _bar, matching: find.byType(TextField));
Finder get _list => find.byType(ListView);

bool _barHasFocus(WidgetTester t) => t.widget<TextField>(_barField).focusNode!.hasFocus;

FocusNode _fieldFocus(WidgetTester t, Finder row, String key) {
  final f = find.descendant(of: row, matching: find.byKey(ValueKey(key)));
  return t.widget<EditableText>(find.descendant(of: f, matching: find.byType(EditableText))).focusNode;
}

Finder _row(PurchaseOrderFormController c, int index) =>
    find.byKey(c.rowKeyFor(c.items[index]));

/// Cuadros de 16 ms, como en un equipo real.
Future<void> _frames(WidgetTester t, int ms) async {
  for (var e = 0; e < ms; e += 16) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _drain(WidgetTester t, [int n = 25]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 200));
  }
}

Future<PurchaseOrderFormController> _open(WidgetTester t, Size size,
    {int products = 0, double inset = 0}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  if (inset > 0) t.view.viewInsets = FakeViewPadding(bottom: inset);
  addTearDown(t.view.reset);
  final c = Get.put(PurchaseOrderFormController(
    createPurchaseOrderUseCase: _Create(),
    updatePurchaseOrderUseCase: _Update(),
    getPurchaseOrderByIdUseCase: _GetById(),
    searchSuppliersUseCase: _Suppliers(),
    searchProductsUseCase: _Search(),
  ));
  c.currentStep.value = 1; // paso "Productos"
  for (var n = 1; n <= products; n++) {
    c.addProductFromBar(_p(n));
    c.updateItemPrice(0, 1000.0 * n);
    c.completeActiveItem();
  }
  c.quantityFocusHandled();
  await t.pumpWidget(GetMaterialApp(home: const PurchaseOrderFormScreen()));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  await _drain(t, 8);
  return c;
}

/// Lector USB: escribe el código en la barra y da Enter de una vez.
Future<void> _usbScan(WidgetTester t, String code) async {
  await t.enterText(_barField, code);
  await t.sendKeyEvent(LogicalKeyboardKey.enter);
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

/// Busca por nombre, espera los resultados y elige con Enter.
Future<void> _pickByName(WidgetTester t, String text) async {
  await t.enterText(_barField, text);
  await t.pump(const Duration(milliseconds: 600));
  await t.pump();
  await t.sendKeyEvent(LogicalKeyboardKey.enter);
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await initializeDateFormatting('es');
    await initializeDateFormatting('es_CO');
    registerFallbackValue(const SearchProductsParams(searchTerm: ''));
  });
  setUp(() {
    Get.testMode = true;
    Get.put<TenantDateTimeService>(TenantDateTimeService());
    Get.put<SyncService>(FakeSyncService());
    Get.put<ProductOfflineRepository>(_repo());
  });
  tearDown(Get.reset);

  for (final size in [_desktop, _mobile]) {
    final where = size == _desktop ? 'escritorio' : 'celular';

    testWidgets('A ($where): la barra no se mueve con 0, 1, 20 y 100 productos', (t) async {
      final c = await _open(t, size);
      final ys = <double>[t.getTopLeft(_bar).dy];
      var n = 0;
      for (final target in [1, 20, 100]) {
        while (n < target) {
          n++;
          c.addProductFromBar(_p(n));
          c.updateItemPrice(0, 1000.0 * n);
          c.completeActiveItem();
        }
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(c.items.length, target);
        ys.add(t.getTopLeft(_bar).dy);
      }
      expect(ys.toSet().length, 1, reason: 'Y de la barra: $ys');
      expect(t.takeException(), isNull);
      await _drain(t);
    });

    testWidgets('B ($where): producto nuevo arriba, a la vista y con el foco en la cantidad', (t) async {
      final c = await _open(t, size, products: 20);
      c.itemsScrollController.jumpTo(c.itemsScrollController.position.maxScrollExtent);
      await t.pump();
      await _pickByName(t, 'número 50');
      await _frames(t, 400);
      expect(c.items.first.productId, 'p-50');
      expect(c.activeItemIndex.value, 0);
      expect(c.itemsScrollController.offset, 0);
      final rowRect = t.getRect(_row(c, 0));
      final listRect = t.getRect(_list);
      expect(rowRect.top >= listRect.top && rowRect.bottom <= listRect.bottom, isTrue,
          reason: 'fila $rowRect dentro de la lista $listRect');
      expect(_fieldFocus(t, _row(c, 0), 'po_item_quantity').hasFocus, isTrue);
      expect(find.descendant(of: _row(c, 0), matching: find.text('#21')), findsOneWidget,
          reason: 'el número es el orden de llegada');
      await _drain(t);
    });

    testWidgets('C ($where): Enter en cantidad va al costo; costo + Enter cierra y vuelve a la barra', (t) async {
      final c = await _open(t, size);
      await _pickByName(t, 'número 7');
      await t.pump(const Duration(milliseconds: 100));
      expect(_fieldFocus(t, _row(c, 0), 'po_item_quantity').hasFocus, isTrue);
      await t.testTextInput.receiveAction(TextInputAction.next);
      await t.pump();
      expect(_fieldFocus(t, _row(c, 0), 'po_item_cost').hasFocus, isTrue);
      await t.enterText(find.descendant(of: _row(c, 0), matching: find.byKey(const ValueKey('po_item_cost'))), '1000');
      await t.pump();
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(c.items.single.unitPrice, 1000);
      expect(c.activeItemIndex.value, -1, reason: 'renglón cerrado');
      expect(_barHasFocus(t), isTrue);
      await _drain(t);
    });

    testWidgets('D ($where): leer 3 veces el mismo código = un renglón con 3, foco en la barra, sin aviso', (t) async {
      final c = await _open(t, size);
      for (var i = 0; i < 3; i++) {
        await _usbScan(t, _p(9).barcode!);
      }
      await t.pump(const Duration(milliseconds: 300));
      expect(c.items.length, 1);
      expect(c.items.single.quantity, 3);
      expect(_barHasFocus(t), isTrue);
      expect(find.byType(GetSnackBar), findsNothing);
      await _drain(t);
    });

    testWidgets('E ($where): con 60, leer el #5 lo trae a la vista y lo resalta 1,2 s', (t) async {
      final c = await _open(t, size, products: 60);
      await _usbScan(t, _p(5).barcode!);
      final index = c.items.indexWhere((i) => i.productId == 'p-5');
      expect(index, 55);
      expect(c.items[index].quantity, 2);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      final rowRect = t.getRect(_row(c, index));
      final listRect = t.getRect(_list);
      expect(rowRect.top >= listRect.top && rowRect.bottom <= listRect.bottom, isTrue,
          reason: 'fila $rowRect dentro de la lista $listRect');
      expect(t.widget<ProductItemFormWidget>(_row(c, index)).isHighlighted, isTrue);
      await t.pump(const Duration(milliseconds: 900)); // 1,3 s desde la lectura
      expect(t.widget<ProductItemFormWidget>(_row(c, index)).isHighlighted, isFalse);
      expect(c.touchedItemIndex.value, -1);
      await _drain(t);
    });

    testWidgets('F ($where): insertar arriba no recrea los otros renglones (lo escrito se conserva)', (t) async {
      final c = await _open(t, size, products: 4);
      c.editItem(2); // renglón 3 de la lista
      await t.pump(const Duration(milliseconds: 400));
      final row3 = _row(c, 2);
      final costField = find.descendant(of: row3, matching: find.byKey(const ValueKey('po_item_cost')));
      await t.enterText(costField, '12');
      await t.pump();
      final stateBefore = t.state(row3);
      final key = c.items[2].localKey;

      await _pickByName(t, 'número 90');
      await t.pump(const Duration(milliseconds: 300));
      final moved = c.items.indexWhere((i) => i.localKey == key);
      expect(moved, 3);
      expect(identical(t.state(_row(c, moved)), stateBefore), isTrue,
          reason: 'el mismo State: no se recrearon sus campos');
      expect(c.items[moved].unitPrice, 12);
      c.editItem(moved);
      await t.pump(const Duration(milliseconds: 400));
      final field = t.widget<EditableText>(find.descendant(
          of: find.descendant(of: _row(c, moved), matching: find.byKey(const ValueKey('po_item_cost'))),
          matching: find.byType(EditableText)));
      expect(field.controller.text, '12');
      await _drain(t);
    });

    testWidgets('G ($where): sin costo y leer otro: "Falta el costo", "1 sin costo", Siguiente lleva a él', (t) async {
      final c = await _open(t, size);
      await _pickByName(t, 'número 3');
      await _pickByName(t, 'número 4');
      await t.pump(const Duration(milliseconds: 300));
      expect(c.items.length, 2);
      expect(find.descendant(of: _row(c, 1), matching: find.text('Falta el costo')), findsOneWidget);
      expect(find.text('1 sin costo'), findsOneWidget);

      await t.tap(find.text('Siguiente'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(c.currentStep.value, 1, reason: 'no avanza');
      expect(c.activeItemIndex.value, 1, reason: 'abre el primero sin costo');
      expect(find.text('Hay 2 productos sin costo. Complétalos para continuar.'), findsOneWidget);
      expect(_fieldFocus(t, _row(c, 1), 'po_item_cost').hasFocus, isTrue);
      await _drain(t);
    });

    testWidgets('I ($where): no queda "Buscar productos agregados" ni la tarjeta vacía "Buscar producto"', (t) async {
      final c = await _open(t, size);
      expect(find.text('Busca o lee el código del primer producto'), findsOneWidget);
      var n = 0;
      for (final target in [0, 1, 8]) {
        while (n < target) {
          n++;
          c.addProductFromBar(_p(n));
          c.updateItemPrice(0, 1000.0 * n);
          c.completeActiveItem();
        }
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.textContaining('Buscar productos agregados'), findsNothing);
        expect(find.text('Buscar producto'), findsNothing);
      }
      await _drain(t);
    });
  }

  testWidgets('H (celular, teclado abierto): sin Anterior/Siguiente y la cantidad nueva no queda tapada', (t) async {
    final c = await _open(t, _mobile, products: 5, inset: 300);
    expect(find.text('Siguiente'), findsNothing);
    expect(find.text('Anterior'), findsNothing);
    expect(find.byKey(const Key('po_items_summary')), findsOneWidget);
    await _pickByName(t, 'número 40');
    await t.pump(const Duration(milliseconds: 300));
    final qty = find.descendant(of: _row(c, 0), matching: find.byKey(const ValueKey('po_item_quantity')));
    expect(t.getRect(qty).bottom <= _mobile.height - 300, isTrue,
        reason: 'cantidad ${t.getRect(qty)} sobre el teclado');
    expect(t.takeException(), isNull);
    await _drain(t);
  });

  testWidgets('"Ya en la orden" en los resultados; elegirlo suma 1 y deja el foco en la barra', (t) async {
    final c = await _open(t, _desktop, products: 3);
    await t.enterText(_barField, 'número 2');
    await t.pump(const Duration(milliseconds: 600));
    await t.pump();
    // Solo el número 2 está en la orden entre los resultados (2, 20-29).
    expect(find.text('Ya en la orden'), findsOneWidget);
    await t.tap(find.text('Ya en la orden'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(c.items.length, 3);
    expect(c.items.firstWhere((i) => i.productId == 'p-2').quantity, 2);
    expect(_barHasFocus(t), isTrue);
    await _drain(t);
  });

  testWidgets('Esc en el renglón lo cierra sin perder lo escrito y vuelve a la barra', (t) async {
    final c = await _open(t, _desktop);
    await _pickByName(t, 'número 11');
    await t.pump(const Duration(milliseconds: 100));
    await t.enterText(find.descendant(of: _row(c, 0), matching: find.byKey(const ValueKey('po_item_quantity'))), '6');
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(c.activeItemIndex.value, -1);
    expect(c.items.single.quantity, 6);
    expect(_barHasFocus(t), isTrue);
    await _drain(t);
  });
}
