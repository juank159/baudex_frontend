// lib/features/notifications/domain/services/notification_read_rules.dart
//
// Reglas puras (sin Flutter, GetX ni Dio) de "marcar aviso como leído".

/// Cómo terminar un "marcar como leído" que no pudo confirmar el servidor.
enum MarkReadFallback {
  /// Sin red, tiempo agotado o servidor caído: se marca en el equipo y se
  /// sube después por la cola (como el resto de la app).
  localAndQueue,

  /// El aviso ya no existe en el servidor (404): no hay nada que subir.
  notFound,

  /// El servidor dijo que no (otro 4xx): no se guarda como pendiente.
  rejected,
}

/// Decide qué hacer con un fallo al marcar leído.
///
/// [isConnectionError] es true para errores de red/tiempo agotado (los
/// `ConnectionException` de la app); [statusCode] es el código HTTP del
/// rechazo si lo hubo.
MarkReadFallback markReadFallbackFor({
  required bool isConnectionError,
  int? statusCode,
}) {
  if (isConnectionError) return MarkReadFallback.localAndQueue;
  final code = statusCode;
  if (code == null) return MarkReadFallback.localAndQueue;
  if (code == 404) return MarkReadFallback.notFound;
  if (code == 401 || code == 408 || code == 425 || code == 429 || code >= 500) {
    return MarkReadFallback.localAndQueue;
  }
  if (code >= 400 && code < 500) return MarkReadFallback.rejected;
  return MarkReadFallback.localAndQueue;
}

/// Contador de avisos sin leer tras marcar uno: solo baja si ese aviso
/// estaba sin leer, y nunca queda negativo.
int unreadCountAfterMarkingRead({
  required int current,
  required bool wasUnread,
}) {
  if (!wasUnread) return current < 0 ? 0 : current;
  final next = current - 1;
  return next < 0 ? 0 : next;
}
