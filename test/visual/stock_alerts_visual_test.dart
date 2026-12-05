// Imágenes (PNG) de los avisos de stock bajo y vencimientos, con fuentes
// reales, para revisarlas sin abrir la app. Solo corre si se indica dónde
// guardar:
//
//   BAUDEX_VISUAL_OUT=/ruta/de/salida flutter test test/visual/stock_alerts_visual_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baudex_desktop/app/core/network/network_info.dart';
import 'package:baudex_desktop/app/core/services/tenant_datetime_service.dart';
import 'package:baudex_desktop/app/core/theme/elegant_light_theme.dart';
import 'package:baudex_desktop/app/shared/controllers/app_drawer_controller.dart';
import 'package:baudex_desktop/app/shared/widgets/app_drawer.dart';
import 'package:baudex_desktop/features/auth/domain/entities/user.dart';
import 'package:baudex_desktop/features/auth/presentation/controllers/auth_controller.dart';
import 'package:baudex_desktop/features/dashboard/data/datasources/dashboard_local_datasource.dart';
import 'package:baudex_desktop/features/dashboard/domain/entities/recent_activity_advanced.dart';
import 'package:baudex_desktop/features/dashboard/domain/entities/smart_notification.dart';
import 'package:baudex_desktop/features/dashboard/data/models/dashboard_stats_model.dart';
import 'package:baudex_desktop/features/dashboard/domain/repositories/dashboard_repository.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_dashboard_stats_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_notifications_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_profitability_stats_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_recent_activity_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_unread_notifications_count_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/mark_notification_as_read_usecase.dart';
import 'package:baudex_desktop/features/dashboard/presentation/controllers/dashboard_controller.dart';
import 'package:baudex_desktop/features/dashboard/presentation/widgets/notifications_panel.dart';
import 'package:baudex_desktop/features/dashboard/presentation/widgets/stock_alerts_strip.dart';
import 'package:baudex_desktop/features/inventory/domain/rules/pharmacy_expiry_rows.dart';
import 'package:baudex_desktop/features/inventory/presentation/controllers/pharmacy_expiry_counter.dart';
import 'package:baudex_desktop/features/inventory/presentation/services/inventory_export_service.dart';
import 'package:baudex_desktop/features/products/domain/services/low_stock_rule.dart';
import 'package:baudex_desktop/features/products/presentation/widgets/low_stock_download_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import '../helpers/fake_sync_service.dart';
import '../unit/features/pharmacy/pharmacy_profile_helper.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';

final _out = Platform.environment['BAUDEX_VISUAL_OUT'];
const _fonts = '/opt/homebrew/share/flutter/bin/cache/artifacts/material_fonts';

class _Auth extends GetxController implements AuthController {
  final _user = Rxn<User>();
  @override
  User? get currentUser => _user.value;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repo extends Fake implements DashboardRepository {}

class _Local extends Fake implements DashboardLocalDataSource {
  @override
  Future<DashboardStatsModel?> getCachedDashboardStats(
          {DateTime? startDate, DateTime? endDate}) async =>
      null;
  @override
  Future<List<RecentActivityAdvanced>> getOfflineRecentActivities(
          {int limit = 10}) async =>
      const [];
  @override
  Future<List<SmartNotification>> getOfflineSmartNotifications(
          {int limit = 10}) async =>
      const [];
}

class _Offline extends Fake implements NetworkInfo {
  @override
  bool get isServerReachable => false;
  @override
  Future<bool> get isConnected async => false;
}

PharmacyExpiryRow _row(String id, int days) => PharmacyExpiryRow(
      batchId: id,
      productId: id,
      productName: id,
      sku: id,
      batchNumber: id,
      expirationDate: DateTime.now().add(Duration(days: days)),
      status: 'active',
      originalQuantity: 5,
      currentQuantity: 5,
      entryDate: DateTime(2026, 1, 1),
    );

void main() {
  if (_out == null) {
    test('imágenes de avisos (omitida: falta BAUDEX_VISUAL_OUT)', () {},
        skip: 'Solo para revisión visual');
    return;
  }

  final boundaryKey = GlobalKey();

  setUpAll(() async {
    tzdata.initializeTimeZones();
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

  // Nota: en pruebas Flutter pinta las sombras de los menús como un borde
  // negro; en la app no se ve así.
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

  // Barra de Productos como en la app (degradado + ícono de advertencia con
  // número + el botón nuevo de descarga).
  PreferredSizeWidget productsBar(int lowStock) => AppBar(
        title: const Text('Gestión de Productos',
            style: TextStyle(
                color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
        backgroundColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: ElegantLightTheme.primaryGradient,
            boxShadow: ElegantLightTheme.elevatedShadow,
          ),
        ),
        actions: [
          const IconButton(
              onPressed: null, icon: Icon(Icons.refresh, color: Colors.white)),
          const IconButton(
              onPressed: null,
              icon: Icon(Icons.filter_list, color: Colors.white)),
          IconButton(
            onPressed: () {},
            icon: Stack(clipBehavior: Clip.none, children: [
              const Icon(Icons.warning_outlined, color: Colors.orange),
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                      color: Colors.red, borderRadius: BorderRadius.circular(8)),
                  constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                  child: Text('$lowStock',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold)),
                ),
              ),
            ]),
          ),
          LowStockDownloadButton(onSelected: (_) {}),
          const SizedBox(width: 8),
        ],
      );

  for (final (label, w, h) in [
    ('escritorio', 1280.0, 720.0),
    ('celular', 375.0, 812.0),
  ]) {
    testWidgets('productos: botón y menú de descarga ($label)', (tester) async {
      await size(tester, w, h);
      await tester.pumpWidget(app(Scaffold(
        appBar: productsBar(7),
        backgroundColor: ElegantLightTheme.backgroundColor,
        body: const SizedBox.expand(),
      )));
      await settle(tester);
      await shot(tester, 'productos-1-barra-$label');
      await tester.tap(find.byKey(const Key('lowStockDownloadButton')));
      await settle(tester);
      await shot(tester, 'productos-2-menu-descarga-$label');
    });

    testWidgets('tablero: avisos ($label)', (tester) async {
      await size(tester, w, h);
      Widget page(Widget strip) => Scaffold(
            backgroundColor: ElegantLightTheme.backgroundColor,
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Dashboard',
                      style:
                          TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 16),
                  strip,
                  Container(
                    height: 220,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: ElegantLightTheme.elevatedShadow,
                    ),
                    alignment: Alignment.center,
                    child: const Text('(resto del tablero)',
                        style:
                            TextStyle(color: ElegantLightTheme.textTertiary)),
                  ),
                ],
              ),
            ),
          );
      await tester.pumpWidget(app(page(StockAlertsStrip(
        lowStockCount: 7,
        onOpenLowStock: () {},
        onOpenExpiry: () {},
      ))));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await shot(tester, 'tablero-1-general-$label');

      await tester.pumpWidget(app(KeyedSubtree(
        key: UniqueKey(),
        child: page(StockAlertsStrip(
          lowStockCount: 7,
          expiry: (expired: 2, quarantine: 5),
          onOpenLowStock: () {},
          onOpenExpiry: () {},
        )),
      )));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await shot(tester, 'tablero-2-farmacia-$label');
    });

    testWidgets('campana vacía ($label)', (tester) async {
      await size(tester, w, h);
      Get.put<TenantDateTimeService>(TenantDateTimeService());
      Get.put<DashboardLocalDataSource>(_Local());
      Get.put<NetworkInfo>(_Offline());
      final repo = _Repo();
      final controller = Get.put(DashboardController(
        getDashboardStatsUseCase: GetDashboardStatsUseCase(repo),
        getRecentActivityUseCase: GetRecentActivityUseCase(repo),
        getNotificationsUseCase: GetDashboardNotificationsUseCase(repo),
        markNotificationAsReadUseCase:
            MarkDashboardNotificationAsReadUseCase(repo),
        getUnreadNotificationsCountUseCase:
            GetUnreadNotificationsCountUseCase(repo),
        getProfitabilityStatsUseCase: GetProfitabilityStatsUseCase(repo),
      ));
      await tester.runAsync(() => controller.loadNotifications());
      await tester.pumpWidget(app(Scaffold(
        backgroundColor: ElegantLightTheme.backgroundColor,
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
              height: h - 32, child: const NotificationsPanel()),
        ),
      )));
      await settle(tester);
      expect(find.text('Sin notificaciones'), findsOneWidget);
      await shot(tester, 'campana-vacia-$label');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('menú lateral farmacia: Vencimientos ($label)', (tester) async {
      await size(tester, w, h);
      useBusinessProfile('pharmacy');
      Get.put<AuthController>(_Auth());
      Get.put<SyncService>(FakeSyncService());
      Get.put<AppDrawerController>(AppDrawerController());
      final counter = Get.put(PharmacyExpiryCounter(
        reader: () async => [_row('a', -2), _row('b', 5), _row('c', 10)],
      ));
      await tester.runAsync(counter.refreshCounts);
      await tester.pumpWidget(app(Scaffold(
        backgroundColor: ElegantLightTheme.backgroundColor,
        drawer: const AppDrawer(),
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => Scaffold.of(context).openDrawer(),
              child: const Text('abrir'),
            ),
          ),
        ),
      )));
      await tester.tap(find.text('abrir'));
      await settle(tester);
      expect(find.text('Vencimientos'), findsOneWidget);
      expect(find.text('3'), findsWidgets);
      await shot(tester, 'menu-farmacia-vencimientos-$label');
    });
  }

  test('PDF y Excel de stock bajo', () async {
    final rows = [
      const LowStockRow(name: 'Acetaminofén 500 mg x 10 tabletas', sku: 'ACE-500', stock: 0, minStock: 20),
      const LowStockRow(name: 'Ibuprofeno 400 mg x 10', sku: 'IBU-400', stock: 3, minStock: 15),
      const LowStockRow(name: 'Suero oral 500 ml', sku: 'SUE-500', stock: 4, minStock: 6),
      const LowStockRow(name: 'Pañitos húmedos x 50', sku: 'PAN-50', stock: 9, minStock: 10),
      const LowStockRow(name: 'Alcohol antiséptico 350 ml', sku: 'ALC-350', stock: 2.5, minStock: 5),
    ];
    final pdf = InventoryExportService.buildLowStockPdf(
      rows: rows,
      generatedAt: DateTime(2026, 12, 5, 10, 30),
      businessName: 'Droguería Central',
    );
    File('$_out/stock_bajo.pdf').writeAsBytesSync(await pdf.save());
    final excel = InventoryExportService.buildLowStockExcel(
      rows: rows,
      generatedAt: DateTime(2026, 12, 5, 10, 30),
      businessName: 'Droguería Central',
    );
    File('$_out/stock_bajo.xlsx').writeAsBytesSync(excel.encode()!);
  });
}
