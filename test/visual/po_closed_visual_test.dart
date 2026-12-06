// Imágenes reales de una orden de compra "Cerrada" (detalle y lista):
//   BAUDEX_VISUAL_OUT=/ruta flutter test test/visual/po_closed_visual_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/get_warehouses_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/entities/purchase_order.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/approve_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/cancel_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/delete_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/get_purchase_order_by_id_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/receive_purchase_order_and_update_inventory_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/send_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/usecases/update_purchase_order_usecase.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/controllers/purchase_order_detail_controller.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/screens/futuristic_purchase_order_detail_screen.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/widgets/purchase_order_card_widget.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mocktail/mocktail.dart';

import '../fixtures/purchase_order_fixtures.dart';
import '../helpers/fake_sync_service.dart';

final _out = Platform.environment['BAUDEX_VISUAL_OUT'];
const _sizes = {'escritorio': Size(1280, 760), 'celular': Size(390, 844)};
const _fonts = '/opt/homebrew/share/flutter/bin/cache/artifacts/material_fonts';

class _GetById extends Mock implements GetPurchaseOrderByIdUseCase {}
class _Del extends Mock implements DeletePurchaseOrderUseCase {}
class _Upd extends Mock implements UpdatePurchaseOrderUseCase {}
class _App extends Mock implements ApprovePurchaseOrderUseCase {}
class _Snd extends Mock implements SendPurchaseOrderUseCase {}
class _Rcv extends Mock implements ReceivePurchaseOrderAndUpdateInventoryUseCase {}
class _Cnl extends Mock implements CancelPurchaseOrderUseCase {}
class _Wh extends Mock implements GetWarehousesUseCase {}

void main() {
  if (_out == null) {
    test('imágenes de orden cerrada (omitida: falta BAUDEX_VISUAL_OUT)', () {}, skip: 'Solo para revisión visual');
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

    await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf']);
    await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  });
  setUp(() {
    Get.testMode = true;
    Get.put<SyncService>(FakeSyncService());
  });
  tearDown(Get.reset);

  Widget app(Widget home) => RepaintBoundary(
        key: boundaryKey,
        child: GetMaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'Roboto', useMaterial3: true),
          home: home,
        ),
      );

  Future<void> shot(WidgetTester t, String name) async {
    await t.runAsync(() async {
      final b = boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await b.toImage(pixelRatio: 1.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  const poId = '9605083f-19ff-4acc-ad1d-5a323518ab6e';
  PurchaseOrder closed() => PurchaseOrderFixtures.createPurchaseOrderEntity(
      id: poId, orderNumber: 'OC-2026-0042', status: PurchaseOrderStatus.closed,
      supplierName: 'Distribuidora Andina', orderDate: DateTime(2026, 11, 20));

  for (final size in _sizes.entries) {
    testWidgets('orden cerrada: detalle (${size.key})', (t) async {
      t.view.physicalSize = size.value;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final getById = _GetById();
      when(() => getById(any())).thenAnswer((_) async => Right(closed()));
      final c = PurchaseOrderDetailController(
        getPurchaseOrderByIdUseCase: getById,
        deletePurchaseOrderUseCase: _Del(),
        updatePurchaseOrderUseCase: _Upd(),
        approvePurchaseOrderUseCase: _App(),
        sendPurchaseOrderUseCase: _Snd(),
        receivePurchaseOrderAndUpdateInventoryUseCase: _Rcv(),
        cancelPurchaseOrderUseCase: _Cnl(),
        getWarehousesUseCase: _Wh(),
        resolveTempId: (_) async => null,
      );
      c.purchaseOrderId.value = poId;
      Get.put(c, tag: poId);
      await c.loadPurchaseOrder();
      await t.pumpWidget(app(FuturisticPurchaseOrderDetailScreen(purchaseOrderId: poId)));
      await settle(t);
      await shot(t, 'orden-cerrada-detalle-${size.key}');
    });

    testWidgets('orden cerrada: tarjeta de la lista (${size.key})', (t) async {
      t.view.physicalSize = size.value;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app(Scaffold(
        body: ListView(padding: const EdgeInsets.all(16), children: [
          PurchaseOrderCardWidget(purchaseOrder: closed(), onTap: () {}),
          const SizedBox(height: 12),
          PurchaseOrderCardWidget(
              purchaseOrder: PurchaseOrderFixtures.createPurchaseOrderEntity(
                  id: 'p2', orderNumber: 'OC-2026-0043', status: PurchaseOrderStatus.cancelled),
              onTap: () {}),
        ]),
      )));
      await settle(t);
      await shot(t, 'orden-cerrada-tarjeta-${size.key}');
    });
  }
}
