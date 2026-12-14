// Imágenes reales del lector de códigos en la orden de compra (celular):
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
    when(() => repo.searchProducts(any(), limit: any(named: 'limit')))
        .thenAnswer((_) async => Right<Failure, List<Product>>([product]));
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

  Future<PurchaseOrderFormController> open(WidgetTester t, Size size) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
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

  testWidgets('celular: buscador con el lector, producto leído y código que no existe', (t) async {
    await open(t, const Size(390, 844));
    expect(find.byType(BarcodeScanButton), findsOneWidget);
    await shot(t, 'oc-lector-1-buscador-celular');
    await t.pump(const Duration(seconds: 4));

    // Código que no existe.
    final c = Get.find<PurchaseOrderFormController>();
    c.notifyScannedCodeNotFound('7709999999999');
    await settle(t, 4);
    await shot(t, 'oc-lector-3-no-existe-celular');
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }

    // Producto leído: entra a la orden con el foco en la cantidad.
    c.focusQuantityOnNextSelect();
    c.selectProductForItem(0, product);
    await settle(t, 6);
    await shot(t, 'oc-lector-2-producto-leido-celular');
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }

    // Producto ya elegido y completado; el siguiente renglón listo para leer.
    c.updateItemPrice(0, 4200);
    c.updateItemQuantity(0, 12);
    c.completeActiveItem();
    c.addEmptyItem();
    await settle(t, 6);
    await shot(t, 'oc-lector-5-producto-elegido-celular');
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
  });

  testWidgets('escritorio: sin botón de cámara (lector USB igual que antes)', (t) async {
    await open(t, const Size(1280, 760));
    expect(find.byType(BarcodeScanButton), findsNothing);
    await shot(t, 'oc-lector-4-escritorio');
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
  });
}
