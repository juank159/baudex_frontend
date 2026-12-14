// lib/app/core/navigation/ensure_registered.dart
import 'package:get/get.dart';

import '../errors/app_error_log.dart';

/// Devuelve el `T` registrado; si falta (un paso del arranque falló), lo
/// registra con [register] antes de buscarlo. Si aun así no queda, lanza
/// como `Get.find` y la pantalla muestra el aviso de falla (no gris).
T ensureRegistered<T>(void Function() register) {
  if (!Get.isRegistered<T>()) {
    try {
      register();
    } catch (e, st) {
      AppErrorLog.instance.record('registro: $T', e, st);
    }
  }
  return Get.find<T>();
}
