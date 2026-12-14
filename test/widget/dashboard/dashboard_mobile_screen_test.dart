// Tablero completo a tamaño de celular: sin errores al construir ni
// desbordes, y sin controlador registrado lo registra en vez de quedar en
// gris (pantalla abierta tras un arranque a medias).
import 'package:baudex_desktop/app/core/network/dio_client.dart';
import 'package:baudex_desktop/app/core/network/network_info.dart';
import 'package:baudex_desktop/app/core/services/tenant_datetime_service.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/app/shared/controllers/app_drawer_controller.dart';
import 'package:baudex_desktop/features/auth/domain/entities/user.dart';
import 'package:baudex_desktop/features/auth/presentation/controllers/auth_controller.dart';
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
import 'package:baudex_desktop/features/dashboard/presentation/screens/dashboard_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import '../../fixtures/dashboard_fixtures.dart';
import '../../helpers/fake_sync_service.dart';

class _Auth extends GetxController implements AuthController {
  final _user = Rxn<User>();
  @override
  User? get currentUser => _user.value;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Dio extends Fake implements DioClient {}

class _Repo extends Fake implements DashboardRepository {}

class _Local extends Fake implements DashboardLocalDataSource {
  DashboardStatsModel? stats;
  @override
  Future<DashboardStatsModel?> getCachedDashboardStats(
          {DateTime? startDate, DateTime? endDate}) async =>
      stats;
  @override
  Future<List<RecentActivityAdvanced>> getOfflineRecentActivities(
          {int limit = 10}) async =>
      const [];
  @override
  Future<List<SmartNotification>> getOfflineSmartNotifications(
          {int limit = 10}) async =>
      const [];
}

/// Sin internet: el tablero vive de lo que hay en el equipo.
class _Offline extends Fake implements NetworkInfo {
  @override
  bool get isServerReachable => false;
  @override
  Future<bool> get isConnected async => false;
}

DashboardStatsModel _stats() => DashboardStatsModel(
      sales: DashboardFixtures.createSalesStatsModel(totalAmount: 15428000),
      invoices: DashboardFixtures.createInvoiceStatsModel(),
      products: DashboardFixtures.createProductStatsModel(),
      customers: DashboardFixtures.createCustomerStatsModel(),
      expenses: DashboardFixtures.createExpenseStatsModel(
          totalAmount: 1250000, expensesByCategory: const {'a': 50}),
      profitability: DashboardFixtures.createProfitabilityStatsModel(),
      paymentMethodsBreakdown: const [],
      incomeTypeBreakdown: const IncomeTypeBreakdown(
          invoices: 0, newInvoices: 0, paymentsOnOldInvoices: 0, credits: 0, total: 0),
      totalCollected: 12500000,
      totalBilled: 15428000,
      creditNotesTotal: 0,
      creditNotesCount: 0,
      netRevenue: 12500000,
    );

DashboardController _newController(_Local local) {
  final repo = _Repo();
  return DashboardController(
    getDashboardStatsUseCase: GetDashboardStatsUseCase(repo),
    getRecentActivityUseCase: GetRecentActivityUseCase(repo),
    getNotificationsUseCase: GetDashboardNotificationsUseCase(repo),
    markNotificationAsReadUseCase: MarkDashboardNotificationAsReadUseCase(repo),
    getUnreadNotificationsCountUseCase: GetUnreadNotificationsCountUseCase(repo),
    getProfitabilityStatsUseCase: GetProfitabilityStatsUseCase(repo),
  )..pendingSyncOperations = () => 0;
}

/// Cadena de widgets por encima del que falló (para saber cuál es).
String _owner(FlutterErrorDetails d) {
  for (final info in d.informationCollector?.call() ?? const <DiagnosticsNode>[]) {
    final value = info.value;
    if (value is DebugCreator) {
      final chain = <String>[];
      value.element.visitAncestorElements((e) {
        final name = e.widget.runtimeType.toString();
        if (!name.startsWith('_')) chain.add(name);
        return chain.length < 40;
      });
      return chain.join(' < ');
    }
  }
  return '?';
}

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    await initializeDateFormatting('es_CO', null);
  });
  setUp(() => Get.testMode = true);
  tearDown(Get.reset);

  void registerCommon(_Local local) {
    Get.put<TenantDateTimeService>(TenantDateTimeService());
    Get.put<DashboardLocalDataSource>(local);
    Get.put<NetworkInfo>(_Offline());
    Get.put<DioClient>(_Dio());
    Get.put<AuthController>(_Auth());
    Get.put<SyncService>(FakeSyncService());
    Get.put<AppDrawerController>(AppDrawerController());
  }

  Future<List<FlutterErrorDetails>> pumpDashboard(
      WidgetTester tester, double w, double h) async {
    tester.view.physicalSize = Size(w * 3, h * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final errors = <FlutterErrorDetails>[];
    final old = FlutterError.onError;
    FlutterError.onError = errors.add;
    try {
      await tester.pumpWidget(GetMaterialApp(
        debugShowCheckedModeBanner: false,
        home: const DashboardScreen(),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    } finally {
      FlutterError.onError = old;
    }
    return errors;
  }

  for (final withStats in [false, true]) {
    for (final (w, h) in [(360.0, 780.0), (412.0, 915.0)]) {
      testWidgets(
          'tablero ${w.toInt()}x${h.toInt()} ${withStats ? 'con' : 'sin'} cifras: '
          'sin errores ni desbordes', (tester) async {
        final local = _Local()..stats = withStats ? _stats() : null;
        registerCommon(local);
        final controller = Get.put(_newController(local));
        await tester.runAsync(controller.refreshAll);

        final errors = await pumpDashboard(tester, w, h);
        expect(
          errors.map((e) => '${_owner(e)}: ${e.exceptionAsString().split('\n').first}').toList(),
          isEmpty,
        );
        expect(find.byType(ErrorWidget), findsNothing);
        expect(find.text('Dashboard'), findsOneWidget);
      });
    }
  }

  testWidgets('sin controlador registrado: lo registra y muestra el tablero',
      (tester) async {
    final local = _Local()..stats = _stats();
    registerCommon(local);
    var registered = 0;
    final previous = DashboardScreen.registerController;
    DashboardScreen.registerController = () {
      registered++;
      Get.put(_newController(local));
    };
    addTearDown(() => DashboardScreen.registerController = previous);
    expect(Get.isRegistered<DashboardController>(), isFalse);

    final errors = await pumpDashboard(tester, 412, 915);

    expect(registered, 1);
    expect(Get.isRegistered<DashboardController>(), isTrue);
    expect(errors.where((e) => e.exception is! FlutterError || !e.exceptionAsString().contains('overflowed')),
        isEmpty);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.text('Dashboard'), findsOneWidget);
  });
}
