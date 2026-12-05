// Avisos de stock bajo y vencimientos: tarjetas del tablero, botón de
// descarga de Productos, entrada "Vencimientos" del menú (solo farmacia),
// conteo de vencimientos y recálculo del tablero tras una venta sin
// internet o al volver de facturación.
import 'package:baudex_desktop/app/config/routes/app_routes.dart';
import 'package:baudex_desktop/app/core/navigation/route_stack_observer.dart';
import 'package:baudex_desktop/app/core/mixins/sync_auto_refresh_mixin.dart';
import 'package:baudex_desktop/app/core/network/network_info.dart';
import 'package:baudex_desktop/app/core/services/tenant_datetime_service.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/app/shared/controllers/app_drawer_controller.dart';
import 'package:baudex_desktop/app/shared/utils/drawer_permission_filter.dart';
import 'package:baudex_desktop/features/dashboard/data/datasources/dashboard_local_datasource.dart';
import 'package:baudex_desktop/features/dashboard/data/models/dashboard_stats_model.dart';
import 'package:baudex_desktop/features/dashboard/domain/entities/dashboard_stats.dart';
import 'package:baudex_desktop/features/dashboard/domain/entities/recent_activity_advanced.dart';
import 'package:baudex_desktop/features/dashboard/domain/entities/smart_notification.dart';
import 'package:baudex_desktop/features/dashboard/domain/repositories/dashboard_repository.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_dashboard_stats_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_notifications_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_profitability_stats_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_recent_activity_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_unread_notifications_count_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/mark_notification_as_read_usecase.dart';
import 'package:baudex_desktop/features/dashboard/presentation/controllers/dashboard_controller.dart';
import 'package:baudex_desktop/features/dashboard/presentation/widgets/stock_alerts_strip.dart';
import 'package:baudex_desktop/features/inventory/domain/rules/pharmacy_expiry_rows.dart';
import 'package:baudex_desktop/features/inventory/presentation/controllers/pharmacy_expiry_counter.dart';
import 'package:baudex_desktop/features/products/presentation/widgets/low_stock_download_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import '../../../fixtures/dashboard_fixtures.dart';
import '../../../helpers/fake_sync_service.dart';
import '../pharmacy/pharmacy_profile_helper.dart';

class _Sync extends FakeSyncService {
  final RxInt pending = 0.obs;
  @override
  RxInt get pendingOperationsCountObs => pending;
  @override
  int get pendingOperationsCount => pending.value;
}

class _Repo extends Fake implements DashboardRepository {}

class _Local extends Fake implements DashboardLocalDataSource {
  int lowStock = 0;
  int reads = 0;

  @override
  Future<DashboardStatsModel?> getCachedDashboardStats(
      {DateTime? startDate, DateTime? endDate}) async {
    reads++;
    return DashboardStatsModel(
      sales: DashboardFixtures.createSalesStatsModel(),
      invoices: DashboardFixtures.createInvoiceStatsModel(),
      products: ProductStatsModel(
        totalProducts: 10,
        activeProducts: 10,
        lowStockProducts: lowStock,
        outOfStockProducts: 0,
        totalInventoryValue: 0,
        todayGrowth: 0,
      ),
      customers: DashboardFixtures.createCustomerStatsModel(),
      expenses: DashboardFixtures.createExpenseStatsModel(
          expensesByCategory: const {}),
      profitability: DashboardFixtures.createProfitabilityStatsModel(),
      paymentMethodsBreakdown: const [],
      incomeTypeBreakdown: const IncomeTypeBreakdown(
          invoices: 0, newInvoices: 0, paymentsOnOldInvoices: 0, credits: 0, total: 0),
    );
  }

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

PharmacyExpiryRow _row(String id, DateTime? expiry, {double qty = 5}) =>
    PharmacyExpiryRow(
      batchId: id,
      productId: 'p-$id',
      productName: 'Producto $id',
      sku: id,
      batchNumber: id,
      expirationDate: expiry,
      status: 'active',
      originalQuantity: qty,
      currentQuantity: qty,
      entryDate: DateTime(2026, 1, 1),
    );

Widget _wrap(Widget child, {double width = 1000}) => GetMaterialApp(
      home: Scaffold(
        body: Center(child: SizedBox(width: width, child: child)),
      ),
    );

void main() {
  setUpAll(tzdata.initializeTimeZones);
  setUp(() => Get.testMode = true);
  tearDown(() {
    Get.reset();
    SyncAutoRefreshMixin.debugResetDeferredSlots();
  });

  group('tarjetas del tablero', () {
    testWidgets('sin nada que atender no ocupa espacio', (tester) async {
      await tester.pumpWidget(_wrap(StockAlertsStrip(
        lowStockCount: 0,
        onOpenLowStock: () {},
        onOpenExpiry: () {},
      )));
      expect(find.byType(InkWell), findsNothing);
      expect(find.textContaining('stock bajo'), findsNothing);
    });

    testWidgets('stock bajo: muestra el número y al tocar abre Productos',
        (tester) async {
      var opened = 0;
      await tester.pumpWidget(_wrap(StockAlertsStrip(
        lowStockCount: 3,
        onOpenLowStock: () => opened++,
        onOpenExpiry: () {},
      )));
      expect(find.text('3 productos con stock bajo'), findsOneWidget);
      expect(find.byKey(const ValueKey('dashboard-expiry-alert')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('dashboard-low-stock-alert')));
      expect(opened, 1);
      expect(lowStockAlertTitle(1), '1 producto con stock bajo');
    });

    testWidgets('farmacia: insignia de vencimientos con vencidos + por vencer',
        (tester) async {
      var opened = 0;
      await tester.pumpWidget(_wrap(StockAlertsStrip(
        lowStockCount: 2,
        expiry: (expired: 2, quarantine: 1),
        onOpenLowStock: () {},
        onOpenExpiry: () => opened++,
      )));
      expect(find.text('2 lotes vencidos y 1 por vencer'), findsOneWidget);
      expect(find.text('3'), findsOneWidget); // insignia = 2 + 1
      await tester.tap(find.byKey(const ValueKey('dashboard-expiry-alert')));
      expect(opened, 1);
    });

    testWidgets('en celular las tarjetas van una debajo de otra sin desbordar',
        (tester) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_wrap(
        StockAlertsStrip(
          lowStockCount: 120,
          expiry: (expired: 1, quarantine: 0),
          onOpenLowStock: () {},
          onOpenExpiry: () {},
        ),
        width: 343,
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('99+'), findsOneWidget);
      expect(find.text('1 lote vencido'), findsOneWidget);
    });
  });

  group('botón "Descargar stock bajo"', () {
    testWidgets('ofrece PDF y Excel', (tester) async {
      final picked = <bool>[];
      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: [
            LowStockDownloadButton(onSelected: picked.add),
          ]),
        ),
      ));
      await tester.tap(find.byKey(const Key('lowStockDownloadButton')));
      await tester.pumpAndSettle();
      expect(find.text('PDF'), findsOneWidget);
      expect(find.text('Excel'), findsOneWidget);
      await tester.tap(find.text('Excel'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('lowStockDownloadButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PDF'));
      await tester.pumpAndSettle();
      expect(picked, [false, true]);
    });

    testWidgets('mientras genera muestra carga y no abre el menú',
        (tester) async {
      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: [
            LowStockDownloadButton(onSelected: (_) {}, busy: true),
          ]),
        ),
      ));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byKey(const Key('lowStockDownloadButton')), findsNothing);
    });
  });

  group('menú lateral: Vencimientos', () {
    List<String> ids() {
      final items = DrawerPermissionFilter.apply((AppDrawerController()..onInit()).menuItems);
      return [
        for (final i in items) ...[i.id, ...?i.submenu?.map((s) => s.id)],
      ];
    }

    test('solo aparece en farmacia', () {
      useBusinessProfile('general');
      expect(ids(), isNot(contains('pharmacy_expiry')));
      useBusinessProfile('pharmacy');
      expect(ids(), contains('pharmacy_expiry'));
    });

    test('lleva a la lista de vencimientos', () {
      final item = (AppDrawerController()..onInit())
          .menuItems
          .firstWhere((i) => i.id == 'pharmacy_expiry');
      expect(item.route, AppRoutes.inventoryExpiry);
      expect(item.title, 'Vencimientos');
    });
  });

  group('conteo de vencimientos (menú y tablero)', () {
    final today = DateTime.now();
    final rows = [
      _row('vencido', today.subtract(const Duration(days: 3))),
      _row('pronto', today.add(const Duration(days: 5))),
      _row('lejos', today.add(const Duration(days: 400))),
      _row('sin-stock', today.subtract(const Duration(days: 3)), qty: 0),
    ];

    test('farmacia: vencidos + por vencer, igual que la tarjeta de Inventario',
        () async {
      useBusinessProfile('pharmacy');
      final counter = PharmacyExpiryCounter(reader: () async => rows);
      await counter.refreshCounts();
      final card = pharmacyCounts(
          rows, DateTime(today.year, today.month, today.day), 30);
      expect(counter.expired.value, card.expired);
      expect(counter.quarantine.value, card.quarantine);
      expect(counter.total, 2);
    });

    test('negocio general: no lee nada y queda en 0', () async {
      useBusinessProfile('general');
      var reads = 0;
      final counter = PharmacyExpiryCounter(reader: () async {
        reads++;
        return rows;
      });
      await counter.refreshCounts();
      expect(reads, 0);
      expect(counter.total, 0);
    });

    test('se recalcula cuando se guarda algo sin internet', () async {
      useBusinessProfile('pharmacy');
      final sync = _Sync();
      Get.put<SyncService>(sync);
      var current = <PharmacyExpiryRow>[rows[0]];
      final counter = Get.put(PharmacyExpiryCounter(reader: () async => current));
      await counter.refreshCounts();
      expect(counter.total, 1);
      current = rows;
      sync.pending.value = 1; // p. ej. una baja guardada sin internet
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(counter.total, 2);
    });
  });

  group('tablero: el número de stock bajo se actualiza solo', () {
    late _Local local;
    late _Sync sync;
    late DashboardController controller;

    setUp(() async {
      local = _Local()..lowStock = 2;
      sync = _Sync();
      Get.put<SyncService>(sync);
      Get.put<TenantDateTimeService>(TenantDateTimeService());
      Get.put<DashboardLocalDataSource>(local);
      Get.put<NetworkInfo>(_Offline());
      final repo = _Repo();
      controller = DashboardController(
        getDashboardStatsUseCase: GetDashboardStatsUseCase(repo),
        getRecentActivityUseCase: GetRecentActivityUseCase(repo),
        getNotificationsUseCase: GetDashboardNotificationsUseCase(repo),
        markNotificationAsReadUseCase:
            MarkDashboardNotificationAsReadUseCase(repo),
        getUnreadNotificationsCountUseCase:
            GetUnreadNotificationsCountUseCase(repo),
        getProfitabilityStatsUseCase: GetProfitabilityStatsUseCase(repo),
      );
      controller.pendingSyncOperations = () => sync.pending.value;
      controller.onInit();
      await controller.refreshAll();
      expect(controller.lowStockProducts, 2);
    });

    tearDown(() => controller.onClose());

    test('tras una venta sin internet (sube la cola) sin recargar a mano',
        () async {
      local.lowStock = 3; // la venta dejó otro producto en su mínimo
      sync.pending.value = 1;
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      expect(controller.lowStockProducts, 3);
    });

    test('al volver de facturación', () async {
      local.lowStock = 4;
      final route = MaterialPageRoute<void>(
        settings: const RouteSettings(name: AppRoutes.invoicesWithTabs),
        builder: (_) => const SizedBox(),
      );
      RouteStackObserver.instance.didPop(route, null);
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      expect(controller.lowStockProducts, 4);
    });

    test('al volver de otra pantalla no recalcula', () async {
      final before = local.reads;
      final route = MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/customers'),
        builder: (_) => const SizedBox(),
      );
      RouteStackObserver.instance.didPop(route, null);
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      expect(local.reads, before);
    });

    test('cuando la cola baja (subida) no recalcula de más', () async {
      sync.pending.value = 2;
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      final before = local.reads;
      sync.pending.value = 0;
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      expect(local.reads, before);
    });
  });
}
