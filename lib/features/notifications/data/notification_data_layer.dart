// lib/features/notifications/data/notification_data_layer.dart
import 'package:get/get.dart';

import '../../../app/core/network/dio_client.dart';
import '../../../app/core/network/network_info.dart';
import '../../../app/data/local/isar_database.dart';
import '../domain/repositories/notification_repository.dart';
import 'datasources/notification_local_datasource.dart';
import 'datasources/notification_local_datasource_isar.dart';
import 'datasources/notification_remote_datasource.dart';
import 'repositories/notification_repository_impl.dart';

/// Registra (si falta) la capa de datos de avisos: fuente remota, base local
/// (Isar) y repositorio. Antes solo existía al abrir la pantalla
/// Notificaciones; el panel del tablero y la cola de sincronización también
/// la necesitan. Requiere las dependencias globales de InitialBinding.
void ensureNotificationDataLayer() {
  if (!Get.isRegistered<NotificationRemoteDataSource>()) {
    Get.lazyPut<NotificationRemoteDataSource>(
      () => NotificationRemoteDataSourceImpl(dioClient: Get.find<DioClient>()),
      fenix: true,
    );
  }
  if (!Get.isRegistered<NotificationLocalDataSource>()) {
    Get.lazyPut<NotificationLocalDataSource>(
      () => NotificationLocalDataSourceIsar(Get.find<IsarDatabase>()),
      fenix: true,
    );
  }
  if (!Get.isRegistered<NotificationRepository>()) {
    Get.lazyPut<NotificationRepository>(
      () => NotificationRepositoryImpl(
        remoteDataSource: Get.find<NotificationRemoteDataSource>(),
        localDataSource: Get.find<NotificationLocalDataSource>(),
        networkInfo: Get.find<NetworkInfo>(),
      ),
      fenix: true,
    );
  }
}
