// Imágenes reales de la sección "Productos" de la orden de compra (barra
// fija, lector, renglones), en escritorio y celular:
//   BAUDEX_VISUAL_OUT=/ruta flutter test test/visual/po_barcode_scanner_visual_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baudex_desktop/app/config/themes/app_theme.dart';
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
import 'package:baudex_desktop/features/purchase_orders/presentation/screens/purchase_order_form_screen.dart';
import 'package:baudex_desktop/features/suppliers/domain/usecases/search_suppliers_usecase.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mocktail/mocktail.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import '../fixtures/product_fixtures.dart';
import '../helpers/fake_sync_service.dart';

final _out = Platform.environment['BAUDEX_VISUAL_OUT'];
const _fonts = '/opt/homebrew/share/flutter/bin/cache/artifacts/material_fonts';

class _Create extends Mock implements CreatePurchaseOrderUseCase {}
class _Update extends Mock implements UpdatePurchaseOrderUseCase {}
class _GetById extends Mock implements GetPurchaseOrderByIdUseCase {}
class _Suppliers extends Mock implements SearchSuppliersUseCase {}
class _Search extends Mock implements SearchProductsUseCase {}
class _Repo extends Mock implements ProductOfflineRepository {}

/// El tema real de la app. Solo se fija la fuente cargada en la prueba en
/// la barra y los botones (sin familia, en la prueba saldrían cuadros).
ThemeData _appTheme() {
  final t = AppTheme.lightTheme;
  ButtonStyle? roboto(ButtonStyle? s) => s?.copyWith(
        textStyle: WidgetStatePropertyAll(
            (s.textStyle?.resolve({}) ?? const TextStyle()).copyWith(fontFamily: 'Roboto')),
      );
  return t.copyWith(
    appBarTheme: t.appBarTheme.copyWith(
      titleTextStyle: (t.appBarTheme.titleTextStyle ?? const TextStyle())
          .copyWith(fontFamily: 'Roboto'),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(style: roboto(t.elevatedButtonTheme.style)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: roboto(t.outlinedButtonTheme.style)),
    textButtonTheme: TextButtonThemeData(style: roboto(t.textButtonTheme.style)),
  );
}

void main() {
  if (_out == null) {
    test('imágenes del lector en la orden (omitida: falta BAUDEX_VISUAL_OUT)', () {},
        skip: 'Solo para revisión visual');
    return;
  }
  final boundaryKey = GlobalKey();
  final product = ProductFixtures.createProductEntity(
    id: 'p-acet',
    name: 'Acetaminofén 500 mg x 10 tabletas',
    sku: 'ACET-500',
    barcode: '7702057012345',
  );

  setUpAll(() async {
    tzdata.initializeTimeZones();
    await initializeDateFormatting('es');
    await initializeDateFormatting('es_CO');
    Future<void> load(String family, List<String> files) async {
      final loader = FontLoader(family);
      for (final file in files) {
        final bytes = File('$_fonts/$file').readAsBytesSync();
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
      }
      await loader.load();
    }

    await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf']);
    await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  });

  setUp(() {
    Get.testMode = true;
    Get.put<TenantDateTimeService>(TenantDateTimeService());
    Get.put<SyncService>(FakeSyncService());
    final repo = _Repo();
    when(() => repo.getProductByBarcode(any())).thenAnswer((inv) async =>
        inv.positionalArguments.first == product.barcode
            ? Right<Failure, Product>(product)
            : const Left<Failure, Product>(CacheFailure('no')));
    when(() => repo.getProductBySku(any()))
        .thenAnswer((_) async => const Left<Failure, Product>(CacheFailure('no')));
    when(() => repo.searchProducts(any(), limit: any(named: 'limit'))).thenAnswer((inv) async {
      final q = (inv.positionalArguments.first as String).toLowerCase();
      final all = [
        product,
        for (var n = 1; n <= 8; n++)
          ProductFixtures.createProductEntity(
              id: 'p-$n',
              name: const [
                'Arroz Diana 500 g', 'Aceite Premier 1 L', 'Azúcar Manuelita 1 kg',
                'Café Sello Rojo 250 g', 'Leche Alquería 1 L', 'Panela Doña Pepa x 2',
                'Sal Refisal 500 g', 'Atún Van Camps 160 g',
              ][n - 1],
              sku: 'SKU-$n',
              barcode: '7700000${n.toString().padLeft(6, '0')}'),
      ];
      return Right<Failure, List<Product>>(
          all.where((p) => p.name.toLowerCase().contains(q)).toList());
    });
    Get.put<ProductOfflineRepository>(repo);
  });
  tearDown(Get.reset);

  Future<void> shot(WidgetTester t, String name) async {
    await t.runAsync(() async {
      final b = boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await b.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  Future<void> settle(WidgetTester t, [int n = 6]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  Future<PurchaseOrderFormController> open(WidgetTester t, Size size, {double inset = 0}) async {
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
    await t.pumpWidget(RepaintBoundary(
      key: boundaryKey,
      child: GetMaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _appTheme(), // el tema real de la app
        home: const PurchaseOrderFormScreen(),
      ),
    ));
    await settle(t);
    return c;
  }

  Future<void> drain(WidgetTester t) async {
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  const names = [
    'Arroz Diana 500 g', 'Aceite Premier 1 L', 'Azúcar Manuelita 1 kg',
    'Café Sello Rojo 250 g', 'Leche Alquería 1 L', 'Panela Doña Pepa x 2',
    'Sal Refisal 500 g', 'Atún Van Camps 160 g',
  ];
  Product prod(int n) => ProductFixtures.createProductEntity(
        id: 'p-$n',
        name: n <= names.length ? names[n - 1] : 'Producto de prueba $n',
        sku: 'SKU-$n',
        barcode: '7700000${n.toString().padLeft(6, '0')}',
      );
  void fill(PurchaseOrderFormController c, int count) {
    for (var n = 1; n <= count; n++) {
      c.addProductFromBar(prod(n));
      c.updateItemQuantity(0, 2 + n % 7);
      c.updateItemPrice(0, 1500.0 * n + 300);
      c.completeActiveItem();
    }
    c.quantityFocusHandled();
  }

  for (final desk in [true, false]) {
    final size = desk ? const Size(1180, 800) : const Size(390, 844);
    final tag = desk ? 'escritorio' : 'celular';

    testWidgets('K $tag: vacío, 1 abierto, 8, 60 con resaltado, sin costo, nombre largo', (t) async {
      final c = await open(t, size);
      await shot(t, 'oc-productos-1-vacio-$tag');

      c.addProductFromBar(product);
      await settle(t, 3);
      await shot(t, 'oc-productos-2-un-producto-abierto-$tag');
      await drain(t);
      c.items.clear();
      c.activeItemIndex.value = -1;

      fill(c, 8);
      await settle(t, 4);
      await drain(t);
      await shot(t, 'oc-productos-3-ocho-productos-$tag');

      c.items.clear();
      fill(c, 60);
      await drain(t);
      c.addProductFromBar(prod(5)); // ya estaba: suma 1 y se resalta
      for (var i = 0; i < 28; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      await shot(t, 'oc-productos-4-sesenta-resaltado-$tag');
      await drain(t);

      c.items.clear();
      fill(c, 3);
      c.addProductFromBar(prod(20)); // sin costo
      c.addProductFromBar(prod(21)); // leer otro: el anterior queda sin costo
      await settle(t, 3);
      await drain(t);
      await shot(t, 'oc-productos-5-sin-costo-$tag');
      await t.tap(find.text('Siguiente'));
      await settle(t, 4);
      await shot(t, 'oc-productos-5b-siguiente-sin-costo-$tag');
      await drain(t);

      c.items.clear();
      c.activeItemIndex.value = -1;
      fill(c, 2);
      final largo = ProductFixtures.createProductEntity(
          id: 'p-largo',
          name: 'Medicamento genérico de prueba con nombre muy largo x 100 tab',
          sku: 'LARGO-1',
          barcode: '7700099999999');
      c.addProductFromBar(largo);
      c.updateItemQuantity(0, 1200);
      c.updateItemPrice(0, 987654321);
      await settle(t, 4);
      await shot(t, 'oc-productos-6-nombre-largo-costo-9-cifras-abierto-$tag');
      c.completeActiveItem();
      await settle(t, 4);
      await shot(t, 'oc-productos-7-nombre-largo-costo-9-cifras-cerrado-$tag');
      expect(t.takeException(), isNull, reason: 'sin desbordes');
      await drain(t);
    });

    testWidgets('K $tag: buscar en la barra con "Ya en la orden"', (t) async {
      final c = await open(t, size);
      fill(c, 3);
      await settle(t, 2);
      await t.enterText(find.descendant(
          of: find.byKey(const Key('po_add_product_bar')), matching: find.byType(TextField)), 'ace');
      await settle(t, 6);
      await shot(t, 'oc-productos-8-resultados-ya-en-la-orden-$tag');
      await drain(t);
    });
  }

  testWidgets('K celular: teclado abierto (sin Anterior/Siguiente)', (t) async {
    final c = await open(t, const Size(390, 844), inset: 300);
    fill(c, 5);
    c.addProductFromBar(product);
    await settle(t, 4);
    await shot(t, 'oc-productos-9-teclado-celular');
    await drain(t);
  });

  testWidgets('celular: código que no existe', (t) async {
    final c = await open(t, const Size(390, 844));
    expect(find.byType(BarcodeScanButton), findsOneWidget);
    c.notifyScannedCodeNotFound('7709999999999');
    await settle(t, 4);
    await shot(t, 'oc-lector-3-no-existe-celular');
    await drain(t);
  });
}
