// Campana: marcar un aviso como leído funciona igual con y sin internet.
// Sin internet (o si el servidor no contesta) se marca en el equipo y se
// sube después por la cola; un rechazo del servidor no queda pendiente.
import 'package:baudex_desktop/app/core/errors/exceptions.dart';
import 'package:baudex_desktop/app/core/network/network_info.dart';
import 'package:baudex_desktop/app/data/local/isar_database.dart';
import 'package:baudex_desktop/app/data/local/sync_queue.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/dashboard/domain/entities/notification.dart';
import 'package:baudex_desktop/features/notifications/data/datasources/notification_local_datasource_isar.dart';
import 'package:baudex_desktop/app/core/network/dio_client.dart';
import 'package:baudex_desktop/features/notifications/data/datasources/notification_local_datasource.dart';
import 'package:baudex_desktop/features/notifications/data/datasources/notification_remote_datasource.dart';
import 'package:baudex_desktop/features/notifications/data/notification_data_layer.dart';
import 'package:baudex_desktop/features/notifications/domain/repositories/notification_repository.dart';
import 'package:baudex_desktop/features/notifications/data/models/isar/isar_notification.dart';
import 'package:baudex_desktop/features/notifications/data/models/notification_model.dart';
import 'package:baudex_desktop/features/notifications/data/repositories/notification_repository_impl.dart';
import 'package:baudex_desktop/features/notifications/domain/services/notification_read_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';

import '../../../helpers/test_isar.dart';

const _id = '42d4ef78-4d04-4ae1-b369-b4674129410d';

class _Net extends Fake implements NetworkInfo {
  _Net(this.connected);
  bool connected;
  @override
  Future<bool> get isConnected async => connected;
}

class _Remote extends Fake implements NotificationRemoteDataSource {
  _Remote(this.answer);
  final Future<NotificationModel> Function() answer;
  int calls = 0;
  @override
  Future<NotificationModel> markAsRead(String id) {
    calls++;
    return answer();
  }
}

/// Cola falsa: solo anota lo que se encola.
class _Queue extends SyncService {
  _Queue() : super(IsarDatabase.instance);
  @override
  // ignore: must_call_super
  Future<void> onInit() async {}

  final ops = <Map<String, Object?>>[];
  @override
  Future<void> addOperationForCurrentUser({
    required String entityType,
    required String entityId,
    required SyncOperationType operationType,
    required Map<String, dynamic> data,
    int priority = 0,
  }) async {
    ops.add({
      'entityType': entityType,
      'entityId': entityId,
      'operationType': operationType,
      'data': data,
    });
  }
}

NotificationModel _model({bool isRead = false}) => NotificationModel(
      id: _id,
      type: NotificationType.system,
      title: 'Stock bajo: MUESTRA',
      message: 'Quedan 4',
      timestamp: DateTime(2026, 12, 5),
      isRead: isRead,
      priority: NotificationPriority.medium,
    );

class _Dio extends Fake implements DioClient {}

void main() {
  test('la capa de avisos se registra sin abrir la pantalla Notificaciones '
      '(la usan el panel del tablero y la cola)', () async {
    Get.testMode = true;
    final isar = await openTestIsar();
    addTearDown(() async {
      Get.reset();
      await closeTestIsar(isar);
    });
    Get.put<DioClient>(_Dio());
    Get.put<NetworkInfo>(_Net(false));
    Get.put<IsarDatabase>(IsarDatabase.instance);
    expect(Get.isRegistered<NotificationRepository>(), isFalse);
    ensureNotificationDataLayer();
    ensureNotificationDataLayer(); // idempotente
    expect(Get.find<NotificationRemoteDataSource>(), isNotNull);
    expect(Get.find<NotificationLocalDataSource>(), isNotNull);
    expect(Get.find<NotificationRepository>(), isA<NotificationRepositoryImpl>());
  });

  group('reglas puras', () {
    test('sin red / tiempo agotado / servidor caído → en el equipo y a la cola', () {
      expect(markReadFallbackFor(isConnectionError: true), MarkReadFallback.localAndQueue);
      expect(markReadFallbackFor(isConnectionError: false), MarkReadFallback.localAndQueue);
      for (final code in [401, 408, 429, 500, 502, 503]) {
        expect(markReadFallbackFor(isConnectionError: false, statusCode: code),
            MarkReadFallback.localAndQueue,
            reason: '$code');
      }
    });

    test('404: el aviso ya no existe; otro 4xx: rechazo, no queda pendiente', () {
      expect(markReadFallbackFor(isConnectionError: false, statusCode: 404),
          MarkReadFallback.notFound);
      for (final code in [400, 403, 422]) {
        expect(markReadFallbackFor(isConnectionError: false, statusCode: code),
            MarkReadFallback.rejected,
            reason: '$code');
      }
    });

    test('contador: baja uno solo si estaba sin leer, nunca negativo', () {
      expect(unreadCountAfterMarkingRead(current: 3, wasUnread: true), 2);
      expect(unreadCountAfterMarkingRead(current: 3, wasUnread: false), 3);
      expect(unreadCountAfterMarkingRead(current: 0, wasUnread: true), 0);
    });
  });

  group('NotificationRepositoryImpl.markAsRead', () {
    late Isar isar;
    late _Queue queue;

    setUp(() async {
      Get.testMode = true;
      isar = await openTestIsar();
      queue = _Queue();
      Get.put<SyncService>(queue);
      // El aviso ya está en el equipo, sin leer.
      await NotificationLocalDataSourceIsar(IsarDatabase.instance)
          .cacheNotification(_model());
    });

    tearDown(() async {
      Get.reset();
      await closeTestIsar(isar);
    });

    NotificationRepositoryImpl repo(_Remote remote, {required bool online}) =>
        NotificationRepositoryImpl(
          remoteDataSource: remote,
          localDataSource: NotificationLocalDataSourceIsar(IsarDatabase.instance),
          networkInfo: _Net(online),
        );

    Future<IsarNotification> stored() async =>
        (await isar.isarNotifications.filter().serverIdEqualTo(_id).findFirst())!;

    void expectMarkedAndQueued(dynamic res) {
      expect(res.isRight(), isTrue, reason: 'no debe mostrar "Error… Sin conexión"');
      expect(res.fold((_) => null, (n) => n.isRead), isTrue);
      expect(queue.ops, hasLength(1));
      expect(queue.ops.single['entityType'], 'notification');
      expect(queue.ops.single['entityId'], _id);
      expect(queue.ops.single['data'], {'isRead': true});
    }

    test('sin internet: se marca en el equipo y se encola una vez', () async {
      final remote = _Remote(() async => _model(isRead: true));
      final res = await repo(remote, online: false).markAsRead(_id);
      expectMarkedAndQueued(res);
      expect(remote.calls, 0);
      final s = await stored();
      expect(s.isRead, isTrue);
      expect(s.isSynced, isFalse, reason: 'queda pendiente de subir');
    });

    test('se cae la red a mitad (ConnectionException): igual que sin internet', () async {
      final res = await repo(_Remote(() => throw const ConnectionException('sin red')),
              online: true)
          .markAsRead(_id);
      expectMarkedAndQueued(res);
      expect((await stored()).isRead, isTrue);
    });

    test('servidor caído (500): igual que sin internet', () async {
      final res = await repo(
              _Remote(() => throw ServerException('caído', statusCode: 500)),
              online: true)
          .markAsRead(_id);
      expectMarkedAndQueued(res);
    });

    test('con internet: lo confirma el servidor y no se encola nada', () async {
      final res = await repo(_Remote(() async => _model(isRead: true)), online: true)
          .markAsRead(_id);
      expect(res.isRight(), isTrue);
      expect(queue.ops, isEmpty);
      final s = await stored();
      expect(s.isRead, isTrue);
      expect(s.isSynced, isTrue);
    });

    test('rechazo del servidor (403): error y NADA pendiente', () async {
      final res = await repo(
              _Remote(() => throw ServerException('Sin permiso', statusCode: 403)),
              online: true)
          .markAsRead(_id);
      expect(res.isLeft(), isTrue);
      expect(queue.ops, isEmpty);
      expect((await stored()).isRead, isFalse);
    });

    test('404: el aviso ya no existe, no se encola', () async {
      final res = await repo(
              _Remote(() => throw ServerException('no', statusCode: 404)),
              online: true)
          .markAsRead(_id);
      expect(res.isLeft(), isTrue);
      expect(queue.ops, isEmpty);
    });

    test('aviso que no está en el equipo: se devuelve leído y se encola', () async {
      final res = await repo(_Remote(() async => _model(isRead: true)), online: false)
          .markAsRead('9d000000-0000-4000-8000-000000000001');
      expect(res.isRight(), isTrue);
      expect(res.fold((_) => null, (n) => n.isRead), isTrue);
      expect(queue.ops, hasLength(1));
    });
  });
}
