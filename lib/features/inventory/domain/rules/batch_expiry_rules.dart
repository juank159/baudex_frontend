// lib/features/inventory/domain/rules/batch_expiry_rules.dart
//
// Reglas de vencimiento de lotes (farmacia). Funciones puras: sin Flutter,
// sin GetX, sin Isar. El servidor tiene las mismas en
// `src/inventory/batch-expiry.rules.ts`, con la misma tabla de casos.
//
// Las fechas se tratan como DÍA de calendario (año, mes, día del valor tal
// como viene, sin `toLocal()`): un lote que vence el 3 vence el 3 en
// cualquier zona horaria.
//
// "Vence hoy" todavía se vende. Si algún día se decide bloquear desde el día
// del vencimiento, es cambiar `<` por `<=` en [isExpiredOn] (y en el servidor).

/// Estado de un lote frente a su fecha de vencimiento.
enum ExpiryState {
  /// No tiene fecha de vencimiento.
  none,

  /// Venció antes de hoy.
  expired,

  /// Vence hoy o dentro del plazo de cuarentena.
  quarantine,

  /// Vence después del plazo de cuarentena.
  ok,
}

/// Lo mínimo que la regla necesita saber de un lote. [source] lleva el objeto
/// original (lote de Isar, entidad…) para devolverlo ordenado.
class ExpiryLot<T> {
  final String id;
  final String? lotNumber;
  final DateTime? expirationDate;

  /// Fecha de compra / ingreso.
  final DateTime? entryDate;

  /// `ACTIVE`, `active`, `DEPLETED`, `EXPIRED`, `BLOCKED`…
  final String status;
  final double currentQuantity;
  final T? source;

  const ExpiryLot({
    required this.id,
    this.lotNumber,
    this.expirationDate,
    this.entryDate,
    required this.status,
    required this.currentQuantity,
    this.source,
  });
}

/// Resultado de revisar una venta en farmacia.
class PharmacySaleCheck<T> {
  /// `null` si se puede vender; `ALL_EXPIRED` o `NOT_ENOUGH_UNEXPIRED`.
  final String? code;

  /// Unidades que sí se pueden vender (existencias menos lo vencido).
  final double sellable;

  /// Unidades en lotes vencidos, marcados EXPIRED o bloqueados.
  final double expiredQty;

  /// El lote vencido más antiguo, para decirle al cajero cuál es.
  final ExpiryLot<T>? firstExpiredLot;

  const PharmacySaleCheck({
    this.code,
    required this.sellable,
    required this.expiredQty,
    this.firstExpiredLot,
  });

  bool get blocked => code != null;
}

const String kAllExpired = 'ALL_EXPIRED';
const String kNotEnoughUnexpired = 'NOT_ENOUGH_UNEXPIRED';

/// Número de día de calendario (año, mes y día del valor, sin convertir zona).
int calendarDay(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

/// Lee `YYYY-MM-DD` (o un ISO que empiece así) como día de calendario, sin
/// mover la fecha por zona horaria. `null` si no se puede leer.
DateTime? parseCalendarDay(Object? raw) {
  if (raw == null) return null;
  if (raw is DateTime) return DateTime(raw.year, raw.month, raw.day);
  final text = raw.toString().trim();
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(text);
  if (match == null) return DateTime.tryParse(text);
  return DateTime(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
  );
}

/// `YYYY-MM-DD` del día de calendario de [date].
String calendarDayText(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// Días que faltan para el vencimiento (negativo si ya venció); `null` si el
/// lote no tiene fecha.
int? daysToExpiry(DateTime? expirationDate, DateTime today) {
  if (expirationDate == null) return null;
  return calendarDay(expirationDate) - calendarDay(today);
}

/// Vencido = la fecha es ANTERIOR a hoy. El día del vencimiento se vende.
bool isExpiredOn(DateTime? expirationDate, DateTime today) {
  final days = daysToExpiry(expirationDate, today);
  return days != null && days < 0;
}

ExpiryState expiryState(
  DateTime? expirationDate,
  DateTime today,
  int quarantineDays,
) {
  final days = daysToExpiry(expirationDate, today);
  if (days == null) return ExpiryState.none;
  if (days < 0) return ExpiryState.expired;
  if (days <= quarantineDays) return ExpiryState.quarantine;
  return ExpiryState.ok;
}

bool _isActive(String status) => status.toUpperCase() == 'ACTIVE';

bool _isExpiredOrBlocked(String status) {
  final s = status.toUpperCase();
  return s == 'EXPIRED' || s == 'BLOCKED';
}

/// Se puede vender: no está vencido y su estado es activo.
bool isSellable(ExpiryLot lot, DateTime today) =>
    !isExpiredOn(lot.expirationDate, today) && _isActive(lot.status);

/// Orden en que se consumen los lotes en farmacia: primero el que vence
/// antes (los que no tienen fecha, al final); si vencen igual, el comprado
/// antes; y luego por id. Los que no se pueden vender quedan fuera.
List<ExpiryLot<T>> consumptionOrder<T>(
  Iterable<ExpiryLot<T>> lots,
  DateTime today,
) {
  final sellable = lots.where((lot) => isSellable(lot, today)).toList();
  sellable.sort((a, b) {
    final ea = a.expirationDate, eb = b.expirationDate;
    if (ea == null && eb != null) return 1;
    if (ea != null && eb == null) return -1;
    if (ea != null && eb != null) {
      final byExpiry = calendarDay(ea).compareTo(calendarDay(eb));
      if (byExpiry != 0) return byExpiry;
    }
    final da = a.entryDate, db = b.entryDate;
    if (da != null && db != null) {
      final byEntry = da.compareTo(db);
      if (byEntry != 0) return byEntry;
    } else if (da == null && db != null) {
      return 1;
    } else if (da != null && db == null) {
      return -1;
    }
    return a.id.compareTo(b.id);
  });
  return sellable;
}

/// Método de consumo que aplica: en farmacia siempre FEFO; en cualquier otro
/// negocio, el del producto (FIFO si no tiene), exactamente como hoy.
String effectiveMethod(String? profile, String? productMethod) =>
    profile == 'pharmacy' ? 'FEFO' : (productMethod ?? 'FIFO');

/// Revisa una venta de [requested] unidades de un producto con [stock]
/// existencias y esos [lots].
///
/// Solo interviene si hay unidades vencidas: sin vencidos (o sin lotes) no
/// bloquea nada y la venta sigue la preferencia actual de vender sin stock.
PharmacySaleCheck<T> checkPharmacySale<T>(
  double requested,
  double stock,
  Iterable<ExpiryLot<T>> lots,
  DateTime today,
) {
  double expiredQty = 0;
  ExpiryLot<T>? firstExpired;
  for (final lot in lots) {
    if (lot.currentQuantity <= 0) continue;
    final expired = isExpiredOn(lot.expirationDate, today) ||
        _isExpiredOrBlocked(lot.status);
    if (!expired) continue;
    expiredQty += lot.currentQuantity;
    if (firstExpired == null || _expiresBefore(lot, firstExpired)) {
      firstExpired = lot;
    }
  }
  final rawSellable = stock - expiredQty;
  final sellable = rawSellable < 0 ? 0.0 : rawSellable;

  String? code;
  if (expiredQty > 0 && requested > sellable) {
    code = sellable == 0 ? kAllExpired : kNotEnoughUnexpired;
  }
  return PharmacySaleCheck<T>(
    code: code,
    sellable: sellable,
    expiredQty: expiredQty,
    firstExpiredLot: firstExpired,
  );
}

bool _expiresBefore(ExpiryLot a, ExpiryLot b) {
  final ea = a.expirationDate, eb = b.expirationDate;
  if (ea == null) return false;
  if (eb == null) return true;
  final byExpiry = calendarDay(ea).compareTo(calendarDay(eb));
  if (byExpiry != 0) return byExpiry < 0;
  return a.id.compareTo(b.id) < 0;
}

/// Cantidad sin ceros de más: `4` en vez de `4.0`, `2.5` tal cual.
String _qty(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
}

/// Fecha `DD/MM/AAAA` del día de calendario.
String calendarDayLabel(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/'
    '${date.month.toString().padLeft(2, '0')}/'
    '${date.year.toString().padLeft(4, '0')}';

/// Mensaje para el cajero cuando la regla bloquea: qué producto, qué lote,
/// cuándo venció y cuántas unidades sí se pueden vender.
String pharmacyBlockMessage(String productName, PharmacySaleCheck check) {
  final lot = check.firstExpiredLot;
  final lotName = (lot?.lotNumber == null || lot!.lotNumber!.trim().isEmpty)
      ? 'un lote'
      : 'el lote ${lot.lotNumber}';
  final String reason;
  if (lot?.expirationDate != null) {
    reason = '$lotName venció el ${calendarDayLabel(lot!.expirationDate!)}';
  } else {
    reason = '$lotName está bloqueado o marcado como vencido';
  }
  final sellable = check.sellable;
  final String tail;
  if (sellable <= 0) {
    tail = 'No quedan unidades que se puedan vender.';
  } else if (sellable == 1) {
    tail = 'Solo se puede vender 1 unidad.';
  } else {
    tail = 'Solo se pueden vender ${_qty(sellable)} unidades.';
  }
  return 'No se puede vender $productName: $reason. $tail';
}
