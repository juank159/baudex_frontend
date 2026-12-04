// lib/app/data/local/sync_failure_policy.dart
import '../../core/errors/exceptions.dart';
import '../../core/errors/server_rejection.dart';

/// Por qué falló una operación de la cola de sincronización. Define qué se
/// hace con ella.
///
/// REGLA DE ORO: una operación solo sale de la cola cuando el servidor
/// confirmó que la tiene. Un error nunca la borra ni la da por hecha.
enum SyncFailureKind {
  /// Red, timeout, servidor caído, sesión vencida, dependencia que aún no
  /// sube: se reintenta sola, siempre, sin límite.
  transient,

  /// El servidor la rechazó por una regla de negocio o validación: se
  /// conserva como "requiere atención", se avisa al usuario y se reintenta
  /// cada cierto tiempo por si la causa ya se resolvió.
  rejected,

  /// El servidor ya la tenía (reenvío de algo que sí llegó): es la única
  /// falla que cuenta como confirmación.
  alreadyOnServer,

  /// Suscripción vencida: se pausa el sync y la operación se conserva.
  subscription,
}

/// Clasifica el error de una operación de la cola.
///
/// [isPermanentValidation]: el handler de la entidad ya determinó que el
/// servidor rechazó los datos.
SyncFailureKind classifySyncFailure({
  required String entityType,
  required Object error,
  bool isPermanentValidation = false,
}) {
  final msg = error.toString().toLowerCase();

  bool hasAny(List<String> needles) => needles.any(msg.contains);

  final isSubscriptionText = hasAny(const [
    'suscripción ha expirado',
    'suscripcion ha expirado',
    'subscription has expired',
    'subscription expired',
    'actualice su plan',
  ]);
  final isDuplicateText = hasAny(const [
    'ya existe',
    'already exists',
    'duplicate key',
    'unique constraint',
    'violates unique',
  ]);
  // movementNumber/batchNumber duplicado por carrera: el backend genera un
  // número nuevo en el reintento → transitorio.
  final isInventorySequenceError =
      (entityType == 'InventoryMovement' || entityType == 'inventory_movement') &&
          isDuplicateText;

  if (isPermanentValidation) return SyncFailureKind.rejected;
  if (isSubscriptionText) return SyncFailureKind.subscription;
  if (isInventorySequenceError) return SyncFailureKind.transient;
  if (error is ConnectionException) return SyncFailureKind.transient;

  if (error is ServerException && error.statusCode != null) {
    final code = error.statusCode!;
    // Sesión vencida, timeouts, límite de peticiones, servidor caído.
    if (code == 401 || code == 408 || code == 425 || code == 429 || code >= 500) {
      return SyncFailureKind.transient;
    }
    if (isDuplicateText) return SyncFailureKind.alreadyOnServer;
    if (code >= 400 && code < 500) return SyncFailureKind.rejected;
    return SyncFailureKind.transient;
  }

  // Excepciones sin código HTTP: decidir por el texto.
  if (isDuplicateText) return SyncFailureKind.alreadyOnServer;

  final isValidationText = hasAny(const [
    'solicitud incorrecta',
    'bad request',
    'must be a valid',
    'debe ser un',
    'violates not-null',
    'violates foreign key',
    'violates check constraint',
    'invalid input syntax',
    'cannot be modified',
  ]);
  if (isValidationText) return SyncFailureKind.rejected;

  // Todo lo demás (red, timeout, dependencia que aún no sincroniza, error
  // inesperado) es transitorio: se reintenta, nunca se pierde.
  return SyncFailureKind.transient;
}

/// Un DELETE que el servidor responde con 404 ya cumplió su objetivo: el
/// registro no existe allá. Cuenta como confirmación, no como rechazo.
///
/// No aplica si el 404 es porque la ruta no existe ("Cannot DELETE /api/…"):
/// eso es un problema de versión, no un registro ya borrado.
bool isDeleteAlreadyGone({required bool isDelete, required Object error}) {
  if (!isDelete) return false;
  if (error is! ServerException || error.statusCode != 404) return false;
  return !_isMissingRoute(error.message);
}

/// Igual que [isDeleteAlreadyGone] para una operación que ya quedó en la cola
/// como fallida y solo conserva el texto del error.
bool isFailedDeleteAlreadyGone({
  required bool isDelete,
  required String? storedError,
}) {
  if (!isDelete || storedError == null) return false;
  final msg = storedError.toLowerCase();
  if (_isMissingRoute(msg)) return false;
  return msg.contains('recurso no encontrado') ||
      msg.contains('(http 404)') ||
      msg.contains('statuscode: 404');
}

bool _isMissingRoute(String message) =>
    message.toLowerCase().contains('cannot delete');

/// Qué hacer cuando el servidor no aceptó un ajuste o traslado de inventario
/// hecho sin conexión.
enum InventoryStockFailure {
  /// Red, servidor caído, sesión vencida, suscripción vencida…: se deja en
  /// la cola y se reintenta (lo decide [classifySyncFailure]).
  retry,

  /// El servidor lo rechazó (p. ej. stock insuficiente): se revierte en el
  /// equipo, se avisa y no se reintenta.
  rejected,

  /// Ajuste o movimiento manual rechazado con 403 porque quien lo hizo no es
  /// administrador: se revierte, se avisa con
  /// `kAdjustRejectedAdminOnlyMessage` y no se reintenta.
  adminOnly,
}

/// Clasifica el error de un ajuste/traslado encolado. Un 403 por suscripción
/// vencida NO es rechazo: se conserva (antes se revertía y se perdía).
InventoryStockFailure classifyInventoryStockFailure(
  Object error, {
  required bool isTransfer,
}) {
  final text = error.toString();
  final code = int.tryParse(
        RegExp(r'Error (\d{3})').firstMatch(text)?.group(1) ?? '',
      ) ??
      (error is ServerException ? error.statusCode ?? 0 : 0);
  final rejected =
      code >= 400 && code < 500 && code != 401 && code != 408 && code != 429;
  if (!rejected) return InventoryStockFailure.retry;
  if (classifySyncFailure(entityType: 'InventoryAdjustment', error: error) ==
      SyncFailureKind.subscription) {
    return InventoryStockFailure.retry;
  }
  if (code == 403 && !isTransfer) return InventoryStockFailure.adminOnly;
  return InventoryStockFailure.rejected;
}

/// Motivo que se le muestra al usuario cuando el servidor rechazó una
/// operación de la cola. En farmacia el rechazo por lote vencido
/// (`PHARMACY_EXPIRED_STOCK`: "No se puede vender …: el lote … venció el …")
/// se muestra sin el prefijo técnico del cliente HTTP ("Solicitud
/// incorrecta: "). En un negocio general el texto queda como siempre.
String rejectionReasonForNotice(String reason, {required bool isPharmacy}) {
  if (!isPharmacy) return reason;
  final clean = reasonForUser(reason);
  return clean.startsWith('No se puede vender') ? clean : reason;
}

/// Motivo del rechazo de la baja de un lote vencido (farmacia), sin el
/// envoltorio técnico ("ServerException: … (HTTP 400)"): queda lo que dijo
/// el servidor, p. ej. "El lote L-1 solo tiene 3 unidades". Un 404 es que el
/// servidor ya no tiene ese lote.
String writeOffRejectionReason(String reason) {
  var text = reason
      .replaceFirst(RegExp(r'^(Exception|ServerException|AppException):\s*'), '')
      .replaceFirst(RegExp(r'\s*\((HTTP|Error) \d{3}\)\s*$'), '')
      .replaceFirst(RegExp(r'^Error \d{3}:\s*'), '')
      .trim();
  text = reasonForUser(text);
  final lower = text.toLowerCase();
  final whole = reason.toLowerCase();
  if (RegExp(r'(error|http) 404').hasMatch(whole) ||
      whole.contains('no encontrado') ||
      lower.contains('not found')) {
    return 'El servidor ya no tiene ese lote (pudo agotarse o eliminarse '
        'desde otro equipo).';
  }
  return text;
}
