// ignore_for_file: unused_element
// QA de la sección "Productos" de la orden de compra (pantalla real):
// ráfaga del lector USB con repetidos y un código inexistente en medio,
// quitar un renglón con otro abierto, 100 productos, guardar con renglones
// sin costo, y lo que se ENVÍA al guardar al crear y al editar (ids,
// cantidades, costos, IVA, descuentos, notas y orden de las líneas).
import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/services/tenant_datetime_service.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/products/data/repositories/product_offline_repository.dart';
import 'package:baudex_desktop/features/products/domain/entities/product.dart';
import 'package:baudex_desktop/features/products/domain/usecases/search_products_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/entities/purchase_order.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/repositories/purchase_order_repository.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/create_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/get_purchase_order_by_id_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/update_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/controllers/purchase_order_form_controller.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/screens/purchase_order_form_screen.dart';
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
import '../../fixtures/purchase_order_fixtures.dart';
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
    {int products = 0, double inset = 0, PurchaseOrder? edit, bool routed = false}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  if (inset > 0) t.view.viewInsets = FakeViewPadding(bottom: inset);
  addTearDown(t.view.reset);
  final c = Get.put(PurchaseOrderFormController(
    createPurchaseOrderUseCase: _create,
    updatePurchaseOrderUseCase: _update,
    getPurchaseOrderByIdUseCase: _getById,
    searchSuppliersUseCase: _Suppliers(),
    searchProductsUseCase: _Search(),
  ));
  if (edit != null) {
    when(() => _getById(any())).thenAnswer((_) async => Right(edit));
    await c.loadPurchaseOrder(edit.id);
  }
  c.currentStep.value = 1; // paso "Productos"
  for (var n = 1; n <= products; n++) {
    c.addProductFromBar(_p(n));
    c.updateItemPrice(0, 1000.0 * n);
    c.completeActiveItem();
  }
  c.quantityFocusHandled();
  // Como en la app: la lista de órdenes debajo (al guardar se vuelve a ella).
  if (!routed) {
    await t.pumpWidget(GetMaterialApp(home: const PurchaseOrderFormScreen()));
  } else {
  await t.pumpWidget(GetMaterialApp(initialRoute: '/purchase-orders', getPages: [
    GetPage(name: '/purchase-orders', page: () => const Scaffold(body: Text('lista'))),
    GetPage(name: '/form', page: () => const PurchaseOrderFormScreen()),
  ]));
  Get.toNamed('/form');
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  }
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


late _Create _create;
late _Update _update;
late _GetById _getById;
CreatePurchaseOrderParams? _created;
UpdatePurchaseOrderParams? _updated;

TextEditingController _barText(WidgetTester t) => t.widget<TextField>(_barField).controller!;

/// Lector USB de verdad: las teclas se AÑADEN a lo que haya en la barra
/// (si quedó texto de una lectura anterior, se mezcla) y luego Enter.
Future<void> _usbAppend(WidgetTester t, String code, {int gapMs = 16}) async {
  final before = _barText(t).text;
  await t.enterText(_barField, before + code);
  await t.sendKeyEvent(LogicalKeyboardKey.enter);
  await t.pump(Duration(milliseconds: gapMs));
}

PurchaseOrderItem _line(String id, String productId, String name, int qty, double cost,
        {double tax = 0, double disc = 0, String? notes}) =>
    PurchaseOrderFixtures.createPurchaseOrderItem(
        id: id,
        productId: productId,
        productName: name,
        productCode: 'SKU-${productId.substring(2)}',
        quantity: qty,
        unitPrice: cost,
        taxPercentage: tax,
        discountPercentage: disc,
        notes: notes);

PurchaseOrder _order() => PurchaseOrderFixtures.createPurchaseOrderEntity(
      id: 'po-edit',
      orderDate: DateTime(2026, 12, 1),
      expectedDeliveryDate: DateTime(2026, 12, 20),
      items: [
        _line('it-1', 'p-1', 'Producto número 1', 10, 1500, tax: 19),
        _line('it-2', 'p-2', 'Producto número 2', 3, 2750.5, disc: 5, notes: 'caja roja'),
        _line('it-3', 'p-3', 'Producto número 3', 7, 99999, tax: 5, disc: 2.5),
        _line('it-4', 'p-4', 'Producto número 4', 1, 12, tax: 19, disc: 10, notes: 'urgente'),
      ],
    );

/// Guarda. Al guardar bien, la pantalla navega a la lista (aquí no hay
/// lista): solo se mira lo que se envió.
Future<void> _save(WidgetTester t, PurchaseOrderFormController c) async {
  await _drain(t, 30); // sin animaciones a medias al volver a la lista
  await c.savePurchaseOrder();
  await t.pump();
  await _drain(t, 30);
}

List<String> _sig(List<dynamic> items) => [
      for (final i in items)
        '${i.id ?? 'nuevo'}|${i.productId}|${i.quantity}|${i.unitPrice}|${i.taxPercentage}|${i.discountPercentage}|${i.notes}'
    ];

/// Arreglado: el código inexistente queda seleccionado y la siguiente
/// lectura lo reemplaza; las lecturas se procesan en cola.
const bool _falloRafagaInexistente = false;

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await initializeDateFormatting('es');
    await initializeDateFormatting('es_CO');
    registerFallbackValue(const SearchProductsParams(searchTerm: ''));
    registerFallbackValue(UpdatePurchaseOrderParams(id: 'x'));
    registerFallbackValue(CreatePurchaseOrderParams(
        supplierId: 's',
        priority: PurchaseOrderPriority.medium,
        orderDate: DateTime(2026),
        expectedDeliveryDate: DateTime(2026),
        currency: 'COP',
        items: const []));
  });
  setUp(() {
    Get.testMode = true;
    Get.put<TenantDateTimeService>(TenantDateTimeService());
    Get.put<SyncService>(FakeSyncService());
    Get.put<ProductOfflineRepository>(_repo());
    _create = _Create();
    _update = _Update();
    _getById = _GetById();
    _created = null;
    _updated = null;
    when(() => _create(any())).thenAnswer((inv) async {
      _created = inv.positionalArguments.first as CreatePurchaseOrderParams;
      return Right(_order());
    });
    when(() => _update(any())).thenAnswer((inv) async {
      _updated = inv.positionalArguments.first as UpdatePurchaseOrderParams;
      return Right(_order());
    });
  });
  tearDown(Get.reset);

  group('editar una orden existente: lo que se envía al guardar', () {
    testWidgets('sin tocar nada: mismas líneas, mismo orden, mismos valores', (t) async {
      final c = await _open(t, _desktop, edit: _order(), routed: true);
      expect(c.items.map((i) => i.productId), ['p-4', 'p-3', 'p-2', 'p-1'], reason: 'la última arriba');
      await _save(t, c);
      expect(_updated, isNotNull, reason: 'no se guardó: ${c.error.value}');
      expect(_sig(_updated!.items!), [
        'it-1|p-1|10|1500.0|19.0|0.0|null',
        'it-2|p-2|3|2750.5|0.0|5.0|caja roja',
        'it-3|p-3|7|99999.0|5.0|2.5|null',
        'it-4|p-4|1|12.0|19.0|10.0|urgente',
      ]);
    });

    testWidgets('quitar la línea 2, sumar 1 a la 3 con el lector, cambiar el costo de la 1 y añadir una nueva', (t) async {
      final c = await _open(t, _desktop, edit: _order(), routed: true);
      // Línea 2 (p-2) está en el índice 2 de la vista.
      c.removeItem(c.items.indexWhere((i) => i.productId == 'p-2'));
      await t.pump();
      await _usbScan(t, _p(3).barcode!); // repetido: suma 1
      await _drain(t, 8);
      c.updateItemPrice(c.items.indexWhere((i) => i.productId == 'p-1'), 1600);
      await _usbScan(t, _p(50).barcode!); // nuevo
      await _drain(t, 8);
      c.updateItemPrice(c.items.indexWhere((i) => i.productId == 'p-50'), 4321);
      c.updateItemQuantity(c.items.indexWhere((i) => i.productId == 'p-50'), 6);
      c.completeActiveItem();
      await _drain(t, 8);
      await _save(t, c);
      expect(_updated, isNotNull, reason: 'no se guardó: ${c.error.value}');
      expect(_sig(_updated!.items!), [
        'it-1|p-1|10|1600.0|19.0|0.0|null',
        'it-3|p-3|8|99999.0|5.0|2.5|null',
        'it-4|p-4|1|12.0|19.0|10.0|urgente',
        'nuevo|p-50|6|4321.0|0.0|0.0|null',
      ]);
    });
  });

  group('crear', () {
    // Al crear se mira solo lo que se envía: el caso de uso responde con
    // falla para que la pantalla no navegue (la navegación no cambió).
    setUp(() {
      when(() => _create(any())).thenAnswer((inv) async {
        _created = inv.positionalArguments.first as CreatePurchaseOrderParams;
        return const Left(CacheFailure('qa: no navegar'));
      });
    });
    testWidgets('tres productos con cantidad, costo, IVA y descuento: líneas 1..3 en orden de llegada', (t) async {
      final c = await _open(t, _desktop, routed: true);
      c.selectedSupplierId.value = 'sup-1';
      c.selectedSupplierName.value = 'Proveedor';
      c.orderDate.value = DateTime(2026, 12, 1);
      c.expectedDeliveryDate.value = DateTime(2026, 12, 20);
      for (final n in [7, 8, 9]) {
        await _usbScan(t, _p(n).barcode!);
        await _drain(t, 6);
      }
      await _usbScan(t, _p(7).barcode!); // repetido
      await _drain(t, 6);
      int at(String id) => c.items.indexWhere((i) => i.productId == id);
      c.updateItemPrice(at('p-7'), 100);
      c.updateItemPrice(at('p-8'), 200.5);
      c.updateItemQuantity(at('p-8'), 12);
      c.updateItemTax(at('p-8'), 19);
      c.updateItemPrice(at('p-9'), 300);
      c.updateItemDiscount(at('p-9'), 15);
      c.completeActiveItem();
      await _drain(t, 6);
      await _save(t, c);
      expect(_created, isNotNull, reason: 'no se guardó: ${c.error.value}');
      expect(_created!.items.map((i) => '${i.lineNumber}|${i.productId}|${i.quantity}|${i.unitPrice}|${i.taxPercentage}|${i.discountPercentage}'), [
        '1|p-7|2|100.0|0.0|0.0',
        '2|p-8|12|200.5|19.0|0.0',
        '3|p-9|1|300.0|0.0|15.0',
      ]);
    });

    testWidgets('con renglones sin costo no se guarda: avisa y lleva al primero', (t) async {
      final c = await _open(t, _desktop, routed: true);
      c.selectedSupplierId.value = 'sup-1';
      c.orderDate.value = DateTime(2026, 12, 1);
      c.expectedDeliveryDate.value = DateTime(2026, 12, 20);
      await _usbScan(t, _p(1).barcode!);
      await _usbScan(t, _p(2).barcode!);
      await _drain(t, 6);
      c.updateItemPrice(0, 500);
      await _drain(t, 30);
      await c.savePurchaseOrder();
      expect(_created, isNull);
      expect(c.activeItemIndex.value, c.items.indexWhere((i) => i.productId == 'p-1'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Faltan costos'), findsWidgets);
      await _drain(t, 30);
    });

    testWidgets('100 productos: se ven sin errores y se envían los 100 con su línea', (t) async {
      final c = await _open(t, _desktop, products: 100, routed: true);
      expect(t.takeException(), isNull);
      c.selectedSupplierId.value = 'sup-1';
      c.orderDate.value = DateTime(2026, 12, 1);
      c.expectedDeliveryDate.value = DateTime(2026, 12, 20);
      c.updateItemPrice(0, c.items[0].unitPrice); // vuelve a validar el formulario
      await t.drag(_list.first, const Offset(0, -20000));
      await _drain(t, 4);
      expect(t.takeException(), isNull);
      await _save(t, c);
      expect(_created!.items.length, 100);
      for (var n = 1; n <= 100; n++) {
        final i = _created!.items[n - 1];
        expect('${i.lineNumber}|${i.productId}|${i.unitPrice}', '$n|p-$n|${1000.0 * n}');
      }
    });
  });

  group('lector USB en ráfaga', () {
    testWidgets('10 lecturas muy seguidas (16 ms) con repetidos, sin inexistentes', (t) async {
      final c = await _open(t, _desktop);
      for (final n in [1, 2, 1, 3, 4, 4, 2, 5, 5, 6]) {
        await _usbAppend(t, _p(n).barcode!);
      }
      await _drain(t, 15);
      expect({for (final i in c.items) i.productId: i.quantity},
          {'p-1': 2, 'p-2': 2, 'p-3': 1, 'p-4': 2, 'p-5': 2, 'p-6': 1});
      expect(_barText(t).text, isEmpty);
    });

    for (final gap in [16, 120, 1500]) {
      testWidgets('10 lecturas (cada $gap ms) con un código inexistente en medio: las siguientes entran', (t) async {
        final c = await _open(t, _desktop);
        final codes = [1, 2, 1, 3, -1, 4, 2, 5, 5, 6]
            .map((n) => n < 0 ? '9999999999999' : _p(n).barcode!)
            .toList();
        var avisos = 0;
        for (final code in codes) {
          await _usbAppend(t, code, gapMs: gap);
          if (find.text('Producto no encontrado').evaluate().isNotEmpty) avisos++;
        }
        await _drain(t, 15);
        final q = {for (final i in c.items) i.productId: i.quantity};
        expect(q, {'p-1': 2, 'p-2': 2, 'p-3': 1, 'p-4': 1, 'p-5': 2, 'p-6': 1},
            reason: 'barra al final: "${_barText(t).text}"');
        expect(avisos, greaterThan(0), reason: 'aviso del código inexistente');
        expect(_barText(t).text, isEmpty);
        expect(t.widget<TextField>(_barField).focusNode!.hasFocus, isTrue,
            reason: 'el aviso no le quita el foco a la barra');
        // Que termine el aviso (Get.snackbar, ~3,3 s) antes de desmontar:
        // si no, el Overlay se desmonta con su animación activa.
        await _drain(t, 20);
      },
          skip: _falloRafagaInexistente);
    }
  });

  group('renglones', () {
    testWidgets('quitar uno cerrado con otro abierto: el abierto sigue abierto con lo escrito', (t) async {
      final c = await _open(t, _desktop, products: 4);
      final openIdx = c.items.indexWhere((i) => i.productId == 'p-2');
      c.editItem(openIdx);
      await _drain(t, 3);
      await t.enterText(find.descendant(of: _row(c, openIdx), matching: find.byKey(const ValueKey('po_item_quantity'))), '9');
      await t.pump();
      final removeIdx = c.items.indexWhere((i) => i.productId == 'p-4'); // arriba del abierto
      final closeIcon = find.descendant(of: _row(c, removeIdx), matching: find.byIcon(Icons.close));
      expect(closeIcon, findsOneWidget);
      await t.tap(closeIcon);
      await t.pump();
      await _drain(t, 3);
      expect(c.items.map((i) => i.productId), ['p-3', 'p-2', 'p-1']);
      expect(c.items[c.activeItemIndex.value].productId, 'p-2');
      expect(c.items[1].quantity, 9);
      expect(find.descendant(of: _row(c, 1), matching: find.byKey(const ValueKey('po_item_quantity'))), findsOneWidget);
      await _drain(t);
    });

    testWidgets('sin "cambiar producto": quitar y volver a agregar es el camino, y funciona', (t) async {
      final c = await _open(t, _desktop, products: 2);
      expect(find.byIcon(Icons.swap_horiz), findsNothing);
      c.editItem(0);
      await _drain(t, 3);
      expect(find.byIcon(Icons.swap_horiz), findsNothing);
      final close = find.descendant(of: _row(c, 0), matching: find.byIcon(Icons.close));
      expect(close, findsOneWidget, reason: 'el renglón abierto se puede quitar');
      await t.tap(close);
      await _drain(t, 3);
      await _usbScan(t, _p(9).barcode!);
      await _drain(t, 6);
      expect(c.items.map((i) => i.productId), ['p-9', 'p-1']);
      await _drain(t);
    });
  });
}
