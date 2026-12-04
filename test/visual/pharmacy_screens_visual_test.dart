// Genera imágenes (PNG) de las pantallas de farmacia con fuentes reales,
// para revisarlas a ojo sin abrir la app. Solo corre si se indica dónde
// guardar:
//
//   BAUDEX_VISUAL_OUT=/ruta/de/salida flutter test test/visual/pharmacy_screens_visual_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baudex_desktop/features/inventory/domain/rules/pharmacy_expiry_rows.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/get_inventory_batches_usecase.dart';
import 'package:baudex_desktop/features/inventory/presentation/controllers/inventory_batches_controller.dart';
import 'package:baudex_desktop/features/inventory/presentation/widgets/pharmacy_expiry_widgets.dart';
import 'package:baudex_desktop/features/products/presentation/widgets/pharmacy_product_fields.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/services/pharmacy_receipt_rules.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/widgets/custom_receive_dialog.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/widgets/pharmacy_receive_fields.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:mocktail/mocktail.dart';

import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/services/tenant_datetime_service.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/auth/domain/entities/user.dart';
import 'package:baudex_desktop/features/inventory/domain/entities/inventory_balance.dart';
import 'package:baudex_desktop/features/inventory/domain/entities/warehouse.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/create_stock_adjustment_usecase.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/get_inventory_balance_by_product_usecase.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/get_warehouses_usecase.dart';
import 'package:baudex_desktop/features/inventory/presentation/controllers/inventory_adjustments_controller.dart';
import 'package:baudex_desktop/features/inventory/presentation/screens/inventory_adjustments_screen.dart';
import 'package:baudex_desktop/features/products/domain/entities/product.dart';
import 'package:baudex_desktop/features/products/domain/usecases/search_products_usecase.dart';
import 'package:dartz/dartz.dart' show Right;
import 'package:timezone/data/latest.dart' as tzdata;

import '../fixtures/purchase_order_fixtures.dart';
import '../helpers/session_role.dart';
import '../unit/features/pharmacy/pharmacy_profile_helper.dart';

class _GetBatches extends Mock implements GetInventoryBatchesUseCase {}

final _out = Platform.environment['BAUDEX_VISUAL_OUT'];
const _fonts = '/opt/homebrew/share/flutter/bin/cache/artifacts/material_fonts';

void main() {
  if (_out == null) {
    test('imágenes de farmacia (omitida: falta BAUDEX_VISUAL_OUT)', () {},
        skip: 'Solo para revisión visual');
    return;
  }

  final boundaryKey = GlobalKey();

  setUpAll(() async {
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

    await load('Roboto', [
      'Roboto-Regular.ttf',
      'Roboto-Medium.ttf',
      'Roboto-Bold.ttf',
      'Roboto-Black.ttf',
    ]);
    await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  });

  setUp(() => Get.testMode = true);
  tearDown(Get.reset);

  Widget app(Widget home) => RepaintBoundary(
        key: boundaryKey,
        child: GetMaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'Roboto', useMaterial3: true),
          home: home,
        ),
      );

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary = boundaryKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  Future<void> size(WidgetTester tester, double w, double h) async {
    tester.view.physicalSize = Size(w, h);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  final today = DateTime(2026, 12, 3);
  final items = [
    PurchaseOrderFixtures.createPurchaseOrderItem(
      id: 'item-1',
      productId: 'prod-1',
      productName: 'Acetaminofén 500 mg x 10 tabletas',
      quantity: 24,
    ),
    PurchaseOrderFixtures.createPurchaseOrderItem(
      id: 'item-2',
      productId: 'prod-2',
      productName: 'Amoxicilina 500 mg x 15 cápsulas',
      quantity: 12,
    ),
    PurchaseOrderFixtures.createPurchaseOrderItem(
      id: 'item-3',
      productId: 'prod-3',
      productName: 'Pañitos húmedos x 50',
      quantity: 6,
    ),
  ];
  final pharmacy = PharmacyReceiveConfig(
    today: today,
    products: const {
      'prod-1': PharmacyProductInfo(
        tracksExpiry: true,
        sanitaryRegistry: 'INVIMA 2019M-0012345',
      ),
      'prod-2': PharmacyProductInfo(tracksExpiry: true),
      'prod-3': PharmacyProductInfo(),
    },
  );

  // El diálogo se abre sobre una página, como en la app (al confirmar se
  // cierra solo).
  Widget dialogHost(Widget dialog) => _DialogHost(dialog: dialog);

  testWidgets('recepción en farmacia: vacía, con errores, completa y celular',
      (tester) async {
    await size(tester, 1100, 1250);
    Map<String, CustomReceiveQuantities>? confirmed;
    PharmacyReceiveHeader? header;
    await tester.pumpWidget(app(dialogHost(CustomReceiveDialog(
      items: items,
      pharmacy: pharmacy,
      onPharmacyHeader: (h) => header = h,
      onConfirm: (q) => confirmed = q,
    ))));
    await settle(tester);
    await shot(tester, 'recepcion-1-farmacia-vacia');

    // Sin lote ni vencimiento no deja recibir y dice qué falta.
    await tester.tap(find.text('Confirmar Recepción'));
    await settle(tester);
    expect(confirmed, isNull);
    expect(find.text('Escribe el lote'), findsNWidgets(2));
    expect(find.text('Escribe la fecha de vencimiento'), findsNWidgets(2));
    await shot(tester, 'recepcion-2-farmacia-falta-lote');

    await tester.enterText(
        find.byKey(const ValueKey('pharmacy-invoice-number')), 'FE-10234');
    await tester.enterText(
        find.descendant(
            of: find.byKey(const ValueKey('pharmacy-invoice-date')),
            matching: find.byType(TextField)),
        '01122026');
    await tester.enterText(
        find.byKey(const ValueKey('pharmacy-lot-item-1')), 'L2291');
    await tester.enterText(
        find.descendant(
            of: find.byKey(const ValueKey('pharmacy-expiration-item-1')),
            matching: find.byType(TextField)),
        '15012027');
    await tester.enterText(
        find.byKey(const ValueKey('pharmacy-lot-item-2')), 'AMX-0456');
    await tester.enterText(
        find.descendant(
            of: find.byKey(const ValueKey('pharmacy-expiration-item-2')),
            matching: find.byType(TextField)),
        '30112026');
    await settle(tester);
    expect(find.text('Escribe el lote'), findsNothing);
    await shot(tester, 'recepcion-3-farmacia-completa');

    await tester.tap(find.text('Confirmar Recepción'));
    await settle(tester);
    expect(confirmed, isNotNull);
    expect(confirmed!['item-1']!.supplierLotNumber, 'L2291');
    expect(confirmed!['item-1']!.expirationDate, DateTime(2027, 1, 15));
    expect(confirmed!['item-1']!.sanitaryRegistry, 'INVIMA 2019M-0012345');
    expect(confirmed!['item-3']!.supplierLotNumber, isNull);
    expect(header!.supplierInvoiceNumber, 'FE-10234');
    expect(header!.supplierInvoiceDate, DateTime(2026, 12, 1));
    expect(header!.receivedDate, today);

    await size(tester, 400, 860);
    await tester.pumpWidget(app(KeyedSubtree(
      key: UniqueKey(),
      child: dialogHost(CustomReceiveDialog(
        items: items,
        pharmacy: pharmacy,
        onConfirm: (_) {},
      )),
    )));
    await settle(tester);
    // En celular ocupa toda la pantalla, con los dos botones en una fila.
    expect(tester.getSize(find.byType(Dialog)).width, 400);
    await shot(tester, 'recepcion-4-farmacia-celular');
    await tester.tap(find.text('Confirmar Recepción'));
    await settle(tester);
    await shot(tester, 'recepcion-4b-farmacia-celular-falta-lote');
  });

  testWidgets('recepción en farmacia: más de 3 productos sin lote',
      (tester) async {
    await size(tester, 1100, 900);
    final many = [
      for (var i = 1; i <= 6; i++)
        PurchaseOrderFixtures.createPurchaseOrderItem(
          id: 'm-$i',
          productId: 'mp-$i',
          productName: 'Medicamento de prueba $i x 10 tabletas',
          quantity: 24,
        ),
    ];
    await tester.pumpWidget(app(dialogHost(CustomReceiveDialog(
      items: many,
      pharmacy: PharmacyReceiveConfig(today: today, products: {
        'mp-1': const PharmacyProductInfo(),
        for (var i = 2; i <= 6; i++)
          'mp-$i': const PharmacyProductInfo(tracksExpiry: true),
      }),
      onConfirm: (_) {},
    ))));
    await settle(tester);
    await tester.tap(find.text('Confirmar Recepción'));
    await settle(tester);
    expect(
        find.text('Falta el lote o la fecha de vencimiento en 5 productos. '
            'Están marcados en rojo.'),
        findsOneWidget);
    await shot(tester, 'recepcion-6-farmacia-muchos-sin-lote');
  });

  // ---------- Vencimientos (cuarentena y vencidos) ----------

  PharmacyExpiryRow lot(
    String id,
    String name, {
    required int expiresIn,
    double qty = 12,
    String? supplier = 'Distribuidora Central S.A.S.',
  }) =>
      PharmacyExpiryRow(
        batchId: id,
        productId: 'p-$id',
        productName: name,
        sku: 'SKU-$id',
        supplierLotNumber: 'L-$id',
        batchNumber: 'BATCH-$id',
        sanitaryRegistry: 'INVIMA 2019M-00$id',
        expirationDate:
            DateTime(today.year, today.month, today.day + expiresIn),
        status: 'active',
        originalQuantity: 24,
        currentQuantity: qty,
        supplierName: supplier,
        entryDate: DateTime(2026, 10, 1),
      );

  InventoryBatchesController expiryController(List<PharmacyExpiryRow> rows) {
    final controller = InventoryBatchesController(
      getInventoryBatchesUseCase: _GetBatches(),
      wholeBusiness: true,
    );
    controller.pharmacyRowsReader = (_) async => rows;
    return controller;
  }

  final sampleRows = [
    lot('101', 'Amoxicilina 500 mg x 15 cápsulas', expiresIn: -12, qty: 8),
    lot('102', 'Loratadina 10 mg x 10 tabletas', expiresIn: -1, qty: 3),
    lot('201', 'Acetaminofén 500 mg x 10 tabletas', expiresIn: 0, qty: 1),
    lot('202', 'Ibuprofeno 400 mg x 30 tabletas', expiresIn: 18),
    lot('203', 'Suero oral sabor naranja 500 ml con electrolitos',
        expiresIn: 44, qty: 6.5, supplier: null),
    lot('204', 'Vitamina C 500 mg x 100', expiresIn: 88, qty: 40),
    lot('301', 'Alcohol antiséptico 350 ml', expiresIn: 400),
  ];

  testWidgets('vencimientos: por vencer, vencidos, vacío y celular',
      (tester) async {
    final service = useBusinessProfile('pharmacy', days: 90);
    // "Hoy" fijo para que las imágenes no cambien de un día a otro.
    Future<InventoryBatchesController> ready(
        List<PharmacyExpiryRow> rows) async {
      final controller = expiryController(rows);
      await controller.loadPharmacyExpiry();
      controller.pharmacyToday = today;
      final counts = pharmacyCounts(rows, today, 90);
      controller.pharmacyQuarantineCount.value = counts.quarantine;
      controller.pharmacyExpiredCount.value = counts.expired;
      controller.pharmacyRows.refresh();
      return controller;
    }

    await size(tester, 1180, 900);
    var controller = await ready(sampleRows);
    await tester.pumpWidget(
        app(Scaffold(body: PharmacyExpiryView(controller: controller))));
    await settle(tester);
    expect(find.text('Por vencer (cuarentena)'), findsOneWidget);
    expect(find.text('Vencidos'), findsOneWidget);
    expect(find.text('Vence hoy'), findsOneWidget);
    expect(find.text('Alcohol antiséptico 350 ml'), findsNothing);
    await shot(tester, 'vencimientos-1-por-vencer');

    await tester.tap(find.byKey(const ValueKey('pharmacy-filter-expired')));
    await settle(tester);
    expect(find.text('Venció ayer'), findsOneWidget);
    expect(find.text('Venció hace 12 días'), findsOneWidget);
    await shot(tester, 'vencimientos-2-vencidos');

    controller = await ready([lot('301', 'Alcohol', expiresIn: 400)]);
    await tester.pumpWidget(app(Scaffold(
        key: UniqueKey(), body: PharmacyExpiryView(controller: controller))));
    await settle(tester);
    expect(find.text('Ningún lote vence en los próximos 90 días.'),
        findsOneWidget);
    await shot(tester, 'vencimientos-3-vacio');

    await size(tester, 400, 860);
    controller = await ready(sampleRows);
    await tester.pumpWidget(app(Scaffold(
        key: UniqueKey(), body: PharmacyExpiryView(controller: controller))));
    await settle(tester);
    await shot(tester, 'vencimientos-4-celular');
    await tester.tap(find.byKey(const ValueKey('pharmacy-filter-expired')));
    await settle(tester);
    await shot(tester, 'vencimientos-4b-celular-vencidos');

    // Cargando: todavía no hay filas.
    await size(tester, 1180, 620);
    controller = expiryController(const []);
    controller.pharmacyToday = today;
    controller.pharmacyLoading.value = true;
    await tester.pumpWidget(app(Scaffold(
        key: UniqueKey(), body: PharmacyExpiryView(controller: controller))));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Leyendo los lotes de este equipo…'), findsOneWidget);
    await shot(tester, 'vencimientos-5-cargando');

    // Error al leer la base del equipo.
    controller = expiryController(const []);
    controller.pharmacyRowsReader = (_) async => throw StateError('base');
    await controller.loadPharmacyExpiry();
    controller.pharmacyToday = today;
    await tester.pumpWidget(app(Scaffold(
        key: UniqueKey(), body: PharmacyExpiryView(controller: controller))));
    await settle(tester);
    expect(find.text('No se pudieron leer los lotes de este equipo.'),
        findsOneWidget);
    expect(find.text('Intentar de nuevo'), findsOneWidget);
    await shot(tester, 'vencimientos-6-error');
    expect(service.profile, 'pharmacy');
  });

  testWidgets('aviso en inventario: con vencidos, solo por vencer, al día y '
      'negocio general', (tester) async {
    await size(tester, 900, 520);
    useBusinessProfile('pharmacy', days: 90);

    Widget cards(List<InventoryBatchesController> controllers) => Scaffold(
          backgroundColor: const Color(0xFFF8FAFC),
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                for (final c in controllers)
                  PharmacyExpiryAlertCard(controller: c, onOpen: () {}),
              ],
            ),
          ),
        );

    InventoryBatchesController counted(int expired, int quarantine) {
      final controller = expiryController(const []);
      controller.pharmacyRowsReader = (_) async => [
            for (var i = 0; i < expired; i++)
              lot('e$i', 'Vencido $i', expiresIn: -5),
            for (var i = 0; i < quarantine; i++)
              lot('q$i', 'Por vencer $i', expiresIn: 20),
          ];
      return controller;
    }

    await tester.pumpWidget(
        app(cards([counted(2, 5), counted(0, 1), counted(0, 0)])));
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)));
    await settle(tester);
    expect(find.text('2 lotes vencidos y 5 por vencer'), findsOneWidget);
    expect(find.text('1 lote por vencer'), findsOneWidget);
    expect(find.text('Sin lotes vencidos ni por vencer'), findsOneWidget);
    await shot(tester, 'inventario-aviso-vencimientos');

    // Negocio general: la tarjeta no existe.
    useBusinessProfile('general');
    await tester.pumpWidget(app(KeyedSubtree(
        key: UniqueKey(), child: cards([counted(2, 5)]))));
    await settle(tester);
    expect(find.text('Vencimientos'), findsNothing);
    expect(find.byKey(const ValueKey('pharmacy-expiry-alert')), findsNothing);
  });

  testWidgets('producto: campos de farmacia (y nada en un negocio general)',
      (tester) async {
    await size(tester, 720, 360);
    useBusinessProfile('pharmacy');
    final tracks = true.obs;
    final registry = TextEditingController(text: 'INVIMA 2019M-0012345');
    Widget host() => Scaffold(
          backgroundColor: Colors.white,
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: PharmacyProductFields(
              tracksExpiry: tracks,
              sanitaryRegistryController: registry,
            ),
          ),
        );
    await tester.pumpWidget(app(host()));
    await settle(tester);
    expect(find.text('Registro INVIMA'), findsOneWidget);
    await shot(tester, 'producto-campos-farmacia');
    await tester.tap(find.byKey(const ValueKey('product-tracks-expiry')));
    await settle(tester);
    expect(tracks.value, isFalse);

    useBusinessProfile('general');
    await tester.pumpWidget(app(KeyedSubtree(key: UniqueKey(), child: host())));
    await settle(tester);
    expect(find.text('Registro INVIMA'), findsNothing);
    expect(find.text('Farmacia'), findsNothing);
  });

  testWidgets('recepción en un negocio general: el diálogo de siempre',
      (tester) async {
    await size(tester, 1100, 700);
    Map<String, CustomReceiveQuantities>? confirmed;
    await tester.pumpWidget(app(dialogHost(CustomReceiveDialog(
      items: items,
      onConfirm: (q) => confirmed = q,
    ))));
    await settle(tester);
    expect(find.text('Lote'), findsNothing);
    expect(find.textContaining('INVIMA'), findsNothing);
    expect(find.textContaining('Factura del proveedor'), findsNothing);
    expect(find.textContaining('vencimiento'), findsNothing);
    await shot(tester, 'recepcion-5-general-sin-cambios');
    await tester.tap(find.text('Confirmar Recepción'));
    await settle(tester);
    expect(confirmed, isNotNull);
    expect(confirmed!.values.every((q) => q.sanitaryRegistry == null), isTrue);
  });

  testWidgets('ajuste abierto desde "Dar de baja": lote a la vista, con error '
      'y en celular', (tester) async {
    tzdata.initializeTimeZones();
    registerFallbackValue(_FakeSearchParams());
    useBusinessProfile('pharmacy');
    putSessionRole(UserRole.admin);
    Get.put(TenantDateTimeService());
    Get.put<SyncService>(_UiSync());
    final product = Product(
      id: 'med',
      name: 'Acetaminofén 500 mg x 10 tabletas',
      sku: 'ACE-500',
      type: ProductType.product,
      status: ProductStatus.active,
      stock: 15,
      minStock: 0,
      unit: 'und',
      categoryId: 'c',
      createdById: 'u',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    final warehouses = _Warehouses();
    when(() => warehouses()).thenAnswer((_) async => const Right([
          Warehouse(id: 'w1', name: 'Bodega Principal', code: 'B1',
              isActive: true, isMainWarehouse: true),
        ]));
    final balance = _Balance();
    when(() => balance(any(), warehouseId: any(named: 'warehouseId')))
        .thenAnswer((_) async => Right(InventoryBalance(
              productId: 'med',
              productName: product.name,
              productSku: product.sku,
              categoryName: 'Medicamentos',
              totalQuantity: 15,
              reservedQuantity: 0,
              minStock: 0,
              averageCost: 1800,
              totalValue: 27000,
              isLowStock: false,
              isOutOfStock: false,
              warehouseId: 'w1',
              lastUpdated: today,
            )));
    final search = _Search();
    when(() => search(any()))
        .thenAnswer((_) async => Right<Failure, List<Product>>([product]));
    final controller = Get.put(InventoryAdjustmentsController(
      createStockAdjustmentUseCase: _Create(),
      getInventoryBalanceByProductUseCase: balance,
      searchProductsUseCase: search,
      getWarehousesUseCase: warehouses,
    ));
    final arguments = pharmacyWriteOffArguments(PharmacyExpiryRow(
      batchId: '22222222-2222-4222-8222-222222222222',
      productId: 'med',
      productName: product.name,
      sku: product.sku,
      supplierLotNumber: 'AC2411-B',
      batchNumber: 'BATCH-2',
      expirationDate: DateTime(2026, 11, 30),
      status: 'active',
      originalQuantity: 5,
      currentQuantity: 5,
      entryDate: DateTime(2026, 2, 1),
      warehouseId: 'w1',
    ));

    await size(tester, 1280, 900);
    await tester.pumpWidget(app(const InventoryAdjustmentsScreen()));
    await tester.pump();
    await controller.applyPreselection(arguments);
    await settle(tester);
    expect(find.byKey(const ValueKey('adjust-write-off-lot')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await shot(tester, 'baja-lote-1-escritorio');

    await tester.enterText(find.byKey(const ValueKey('adjust-amount')), '8');
    await settle(tester);
    expect(tester.takeException(), isNull);
    await shot(tester, 'baja-lote-2-pasa-del-lote');

    await size(tester, 390, 844);
    await tester.enterText(find.byKey(const ValueKey('adjust-amount')), '5');
    await settle(tester);
    expect(tester.takeException(), isNull);
    await shot(tester, 'baja-lote-3-celular');
    await tester.drag(
        find.byType(SingleChildScrollView).first, const Offset(0, -600));
    await settle(tester);
    expect(tester.takeException(), isNull);
    await shot(tester, 'baja-lote-3b-celular-abajo');
  });
}

class _Create extends Mock implements CreateStockAdjustmentUseCase {}

class _Balance extends Mock implements GetInventoryBalanceByProductUseCase {}

class _Search extends Mock implements SearchProductsUseCase {}

class _Warehouses extends Mock implements GetWarehousesUseCase {}

class _FakeSearchParams extends Fake implements SearchProductsParams {}

class _UiSync extends GetxService with Mock implements SyncService {
  @override
  // ignore: must_call_super
  Future<void> onInit() async {}
  @override
  bool get isOnline => true;
  @override
  int get permanentlyFailedCount => 0;
  @override
  SyncState get syncState => SyncState.idle;
  @override
  int get pendingOperationsCount => 0;
  @override
  DateTime? get lastSyncTime => DateTime(2026, 12, 3, 9);
}

class _DialogHost extends StatefulWidget {
  final Widget dialog;
  const _DialogHost({required this.dialog});

  @override
  State<_DialogHost> createState() => _DialogHostState();
}

class _DialogHostState extends State<_DialogHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      showDialog<void>(context: context, builder: (_) => widget.dialog);
    });
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(backgroundColor: Color(0xFFE2E8F0));
}
