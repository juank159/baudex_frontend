// Genera imágenes (PNG) de las pantallas de farmacia con fuentes reales,
// para revisarlas a ojo sin abrir la app. Solo corre si se indica dónde
// guardar:
//
//   BAUDEX_VISUAL_OUT=/ruta/de/salida flutter test test/visual/pharmacy_screens_visual_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baudex_desktop/features/purchase_orders/domain/services/pharmacy_receipt_rules.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/widgets/custom_receive_dialog.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/widgets/pharmacy_receive_fields.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../fixtures/purchase_order_fixtures.dart';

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
    await shot(tester, 'recepcion-4-farmacia-celular');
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
