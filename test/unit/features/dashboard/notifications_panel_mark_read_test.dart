// Campana del tablero: tocar un aviso en el panel lo marca leído y baja el
// contador (antes solo bajaba desde la pantalla Notificaciones).
import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/network/network_info.dart';
import 'package:baudex_desktop/features/dashboard/data/datasources/dashboard_local_datasource.dart';
import 'package:baudex_desktop/features/dashboard/domain/entities/notification.dart'
    as dashboard;
import 'package:baudex_desktop/features/dashboard/domain/entities/smart_notification.dart';
import 'package:baudex_desktop/features/dashboard/data/datasources/dashboard_remote_datasource.dart';
import 'package:baudex_desktop/features/dashboard/data/repositories/dashboard_repository_impl.dart';
import 'package:baudex_desktop/features/dashboard/domain/repositories/dashboard_repository.dart';
import 'package:baudex_desktop/features/notifications/domain/repositories/notification_repository.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_dashboard_stats_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_notifications_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_profitability_stats_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_recent_activity_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/get_unread_notifications_count_usecase.dart';
import 'package:baudex_desktop/features/dashboard/domain/usecases/mark_notification_as_read_usecase.dart';
import 'package:baudex_desktop/features/dashboard/presentation/controllers/dashboard_controller.dart';
import 'package:baudex_desktop/features/dashboard/presentation/widgets/notifications_panel.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

SmartNotification _smart(String id, {bool read = false}) => SmartNotification(
      id: id,
      type: NotificationType.paymentReceived,
      priority: NotificationPriority.medium,
      status: read ? NotificationStatus.read : NotificationStatus.pending,
      channels: const [NotificationChannel.inApp],
      title: 'Aviso $id',
      message: 'Mensaje $id',
      icon: 'info',
      color: Colors.blue,
      userId: '',
      organizationId: '',
      createdAt: DateTime(2026, 12, 5),
      updatedAt: DateTime(2026, 12, 5),
    );

/// Repositorio del tablero: "marcar leído" contesta lo que se le diga (el de
/// verdad delega en el repositorio de avisos, que funciona sin internet).
class _Repo extends Fake implements DashboardRepository {
  final marked = <String>[];
  Failure? fail;

  @override
  Future<Either<Failure, dashboard.Notification>> markNotificationAsRead(
      String notificationId) async {
    marked.add(notificationId);
    if (fail != null) return Left(fail!);
    return Right(dashboard.Notification(
      id: notificationId,
      type: dashboard.NotificationType.system,
      title: '',
      message: '',
      timestamp: DateTime(2026),
      isRead: true,
      priority: dashboard.NotificationPriority.medium,
    ));
  }
}

class _Local extends Fake implements DashboardLocalDataSource {
  @override
  Future<List<SmartNotification>> getOfflineSmartNotifications(
          {int limit = 10}) async =>
      [_smart('a'), _smart('b'), _smart('c', read: true)];
}

class _Offline extends Fake implements NetworkInfo {
  @override
  bool get isServerReachable => false;
  @override
  Future<bool> get isConnected async => false;
}

/// Sin la carga inicial del tablero (fechas, estadísticas, sincronización):
/// la prueba solo mira el panel de avisos.
class _PanelOnlyController extends DashboardController {
  _PanelOnlyController(_Repo repo)
      : super(
          getDashboardStatsUseCase: GetDashboardStatsUseCase(repo),
          getRecentActivityUseCase: GetRecentActivityUseCase(repo),
          getNotificationsUseCase: GetDashboardNotificationsUseCase(repo),
          markNotificationAsReadUseCase: MarkDashboardNotificationAsReadUseCase(repo),
          getUnreadNotificationsCountUseCase: GetUnreadNotificationsCountUseCase(repo),
          getProfitabilityStatsUseCase: GetProfitabilityStatsUseCase(repo),
        );

  @override
  // ignore: must_call_super
  void onInit() {}
}

class _Remote extends Fake implements DashboardRemoteDataSource {}

class _Notifications extends Fake implements NotificationRepository {
  final marked = <String>[];
  @override
  Future<Either<Failure, dashboard.Notification>> markAsRead(String id) async {
    marked.add(id);
    return Right(dashboard.Notification(
      id: id,
      type: dashboard.NotificationType.system,
      title: '',
      message: '',
      timestamp: DateTime(2026),
      isRead: true,
      priority: dashboard.NotificationPriority.medium,
    ));
  }
}

void main() {
  test('el repositorio del tablero marca leído por el repositorio de avisos '
      '(el que funciona sin internet), no por la ruta que no existe', () async {
    final notifications = _Notifications();
    final repo = DashboardRepositoryImpl(
      remoteDataSource: _Remote(),
      localDataSource: _Local(),
      networkInfo: _Offline(),
      notificationRepository: () => notifications,
    );
    final res = await repo.markNotificationAsRead('x');
    expect(res.isRight(), isTrue, reason: 'sin internet ya no es "Sin conexión"');
    expect(notifications.marked, ['x']);
  });

  late _Repo repo;
  late DashboardController controller;

  setUp(() async {
    Get.testMode = true;
    repo = _Repo();
    Get.put<DashboardLocalDataSource>(_Local());
    Get.put<NetworkInfo>(_Offline());
    controller = _PanelOnlyController(repo);
    await controller.loadAdvancedNotifications();
    expect(controller.unreadNotificationsCount, 2);
  });

  tearDown(Get.reset);

  test('marcar uno baja el contador y lo deja leído en el panel', () async {
    await controller.markNotificationAsRead('a');
    expect(repo.marked, ['a']);
    expect(controller.unreadNotificationsCount, 1);
    expect(controller.smartNotifications.firstWhere((n) => n.id == 'a').isRead, isTrue);
  });

  test('el mismo aviso dos veces no descuenta dos veces', () async {
    await controller.markNotificationAsRead('a');
    await controller.markNotificationAsRead('a');
    expect(controller.unreadNotificationsCount, 1);
  });

  test('uno ya leído no baja el contador', () async {
    await controller.markNotificationAsRead('c');
    expect(controller.unreadNotificationsCount, 2);
  });

  testWidgets('tocar un aviso sin leer en el panel lo marca leído', (tester) async {
    Get.put<DashboardController>(controller);
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SizedBox(width: 800, height: 800, child: NotificationsPanel()),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 600));

    await tester.tap(find.text('Aviso a'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(repo.marked, ['a']);
    expect(controller.unreadNotificationsCount, 1);

    // Tocar uno ya leído no vuelve a llamar.
    await tester.tap(find.text('Aviso c'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(repo.marked, ['a']);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
