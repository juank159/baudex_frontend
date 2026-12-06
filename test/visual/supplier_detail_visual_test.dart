// Imágenes reales del detalle de proveedor (resumen de compras, sin botones
// de "próximamente", pestaña Acciones):
//   BAUDEX_VISUAL_OUT=/ruta flutter test test/visual/supplier_detail_visual_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/suppliers/domain/rules/supplier_purchase_summary.dart';
import 'package:baudex_desktop/features/suppliers/domain/usecases/delete_supplier_usecase.dart';
import 'package:baudex_desktop/features/suppliers/domain/usecases/get_supplier_by_id_usecase.dart';
import 'package:baudex_desktop/features/suppliers/domain/usecases/update_supplier_usecase.dart';
import 'package:baudex_desktop/features/suppliers/presentation/controllers/supplier_detail_controller.dart';
import 'package:baudex_desktop/features/suppliers/presentation/screens/supplier_detail_screen.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mocktail/mocktail.dart';

import '../fixtures/supplier_fixtures.dart';
import '../helpers/fake_sync_service.dart';

final _out = Platform.environment['BAUDEX_VISUAL_OUT'];
const _sizes = {'escritorio': Size(1280, 760), 'celular': Size(390, 844)};
const _fonts = '/opt/homebrew/share/flutter/bin/cache/artifacts/material_fonts';

class _GetById extends Mock implements GetSupplierByIdUseCase {}
class _Del extends Mock implements DeleteSupplierUseCase {}
class _Upd extends Mock implements UpdateSupplierUseCase {}

void main() {
  if (_out == null) {
    test('imágenes del proveedor (omitida: falta BAUDEX_VISUAL_OUT)', () {}, skip: 'Solo para revisión visual');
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

  for (final size in _sizes.entries) {
    for (final tab in [0, 1, 2]) {
      testWidgets('proveedor: pestaña $tab (${size.key})', (t) async {
        t.view.physicalSize = size.value;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final supplier = SupplierFixtures.createSupplierEntity(id: 's-1', name: 'Distribuidora Andina');
        final getById = _GetById();
        when(() => getById(any())).thenAnswer((_) async => Right(supplier));
        final c = SupplierDetailController(
          getSupplierByIdUseCase: getById,
          deleteSupplierUseCase: _Del(),
          updateSupplierUseCase: _Upd(),
          loadOrderFacts: (_) async => [
            SupplierOrderFact(status: 'received', totalAmount: 1250000, orderDate: DateTime(2026, 10, 3), createdAt: DateTime(2026, 10, 3)),
            SupplierOrderFact(status: 'sent', totalAmount: 480000, orderDate: DateTime(2026, 11, 28), createdAt: DateTime(2026, 11, 28)),
            SupplierOrderFact(status: 'draft', totalAmount: 99000, orderDate: DateTime(2026, 12, 1), createdAt: DateTime(2026, 12, 1)),
          ],
        );
        c.supplierId.value = 's-1';
        Get.put(c);
        await t.runAsync(() async {
          await c.loadSupplier();
          await c.loadPurchaseSummary();
        });
        c.switchTab(tab);
        await t.pumpWidget(app(const SupplierDetailScreen()));
        await settle(t);
        await shot(t, 'proveedor-detalle-pestana$tab-${size.key}');
      });
    }
  }
}
