// lib/features/inventory/domain/rules/pharmacy_expiry_rows.dart
//
// Lista de cuarentena y reporte de auditoría de una farmacia. Funciones
// puras sobre filas ya leídas de la base del equipo.
import 'batch_expiry_rules.dart';

/// Un lote con todo lo que la farmacia necesita ver o auditar.
class PharmacyExpiryRow {
  final String batchId;
  final String productId;
  final String productName;
  final String sku;

  /// Lote del fabricante (el que viene en la caja).
  final String? supplierLotNumber;

  /// Número interno del lote en Baudex.
  final String batchNumber;

  /// Registro INVIMA del lote; si el lote no lo tiene, el del producto.
  final String? sanitaryRegistry;

  /// `true` si [sanitaryRegistry] se tomó del producto y no del lote.
  final bool sanitaryRegistryFromProduct;
  final DateTime? expirationDate;

  /// `active`, `depleted`, `expired`, `blocked`.
  final String status;
  final double originalQuantity;
  final double currentQuantity;
  final String? supplierName;
  final String? supplierNit;
  final String? supplierInvoiceNumber;
  final DateTime? supplierInvoiceDate;
  final DateTime entryDate;

  /// Bodega donde está el lote (para darlo de baja con un ajuste).
  final String? warehouseId;

  const PharmacyExpiryRow({
    required this.batchId,
    required this.productId,
    required this.productName,
    required this.sku,
    this.supplierLotNumber,
    required this.batchNumber,
    this.sanitaryRegistry,
    this.sanitaryRegistryFromProduct = false,
    this.expirationDate,
    required this.status,
    required this.originalQuantity,
    required this.currentQuantity,
    this.supplierName,
    this.supplierNit,
    this.supplierInvoiceNumber,
    this.supplierInvoiceDate,
    required this.entryDate,
    this.warehouseId,
  });

  /// Lote que se le muestra a la persona: el del fabricante; si no se
  /// registró, el número interno.
  String get lotLabel =>
      (supplierLotNumber != null && supplierLotNumber!.trim().isNotEmpty)
          ? supplierLotNumber!
          : batchNumber;

  bool get hasStock => currentQuantity > 0;
}

/// Claves con que "Dar de baja" abre el Ajuste de Stock que ya existe, con
/// el producto y la bodega del lote ya elegidos.
const String kAdjustPreselectProductId = 'preselectProductId';
const String kAdjustPreselectProductSearch = 'preselectProductSearch';
const String kAdjustPreselectProductName = 'preselectProductName';
const String kAdjustPreselectWarehouseId = 'preselectWarehouseId';

/// Claves del lote que se da de baja (solo las manda "Dar de baja").
const String kAdjustWriteOffBatchId = 'writeOffBatchId';
const String kAdjustWriteOffLot = 'writeOffLot';
const String kAdjustWriteOffExpiration = 'writeOffExpiration';
const String kAdjustWriteOffUnits = 'writeOffUnits';

Map<String, String> pharmacyWriteOffArguments(PharmacyExpiryRow row) => {
      kAdjustPreselectProductId: row.productId,
      // El buscador de productos encuentra por SKU o por nombre.
      kAdjustPreselectProductSearch:
          row.sku.trim().isNotEmpty ? row.sku : row.productName,
      kAdjustPreselectProductName: row.productName,
      if (row.warehouseId != null && row.warehouseId!.isNotEmpty)
        kAdjustPreselectWarehouseId: row.warehouseId!,
      kAdjustWriteOffBatchId: row.batchId,
      kAdjustWriteOffLot: row.lotLabel,
      if (row.expirationDate != null)
        kAdjustWriteOffExpiration: calendarDayText(row.expirationDate!),
      kAdjustWriteOffUnits: row.currentQuantity.floor().toString(),
    };

final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// ¿El lote ya existe en el servidor? Un lote creado sin internet tiene un
/// id temporal (`batch_offline_…`) que el servidor no conoce: no se puede
/// dar de baja por lote hasta que suba.
bool isServerBatchId(String batchId) => _uuid.hasMatch(batchId.trim());

/// Aviso cuando se intenta dar de baja un lote que aún no ha subido.
const String kWriteOffUnsyncedBatchMessage =
    'Este lote todavía no se ha sincronizado con el servidor. Conéctate a '
    'internet, espera a que suba y vuelve a darlo de baja.';

/// El lote vencido que se da de baja desde Vencimientos: el ajuste descuenta
/// de ESE lote, no del que entró primero.
class BatchWriteOff {
  final String batchId;

  /// Lote que ve la persona (el del fabricante o el interno).
  final String lotLabel;
  final DateTime? expirationDate;

  /// Unidades que le quedan al lote: no se puede dar de baja más.
  final int units;

  const BatchWriteOff({
    required this.batchId,
    required this.lotLabel,
    required this.expirationDate,
    required this.units,
  });

  /// Lo que mandó "Dar de baja"; `null` si los argumentos no traen lote
  /// (todos los demás accesos al Ajuste de Stock).
  static BatchWriteOff? fromArguments(Map<String, String> arguments) {
    final batchId = arguments[kAdjustWriteOffBatchId];
    if (batchId == null || batchId.trim().isEmpty) return null;
    final lot = arguments[kAdjustWriteOffLot];
    return BatchWriteOff(
      batchId: batchId,
      lotLabel: (lot == null || lot.trim().isEmpty) ? batchId : lot,
      expirationDate: parseCalendarDay(arguments[kAdjustWriteOffExpiration]),
      units: int.tryParse(arguments[kAdjustWriteOffUnits] ?? '') ?? 0,
    );
  }

  String get unitsLabel => units == 1 ? '1 unidad' : '$units unidades';

  /// "Vencía 30/11/2026" o "Sin fecha de vencimiento".
  String get expirationLabel => expirationDate == null
      ? 'Sin fecha de vencimiento'
      : 'Vencía ${calendarDayLabel(expirationDate!)}';

  /// Nota con la que queda el ajuste: "Baja de lote vencido L-1 (vencía
  /// 30/11/2026)". Lo que escriba la persona va después.
  String note([String? extra]) {
    final base = expirationDate == null
        ? 'Baja de lote vencido $lotLabel'
        : 'Baja de lote vencido $lotLabel '
            '(vencía ${calendarDayLabel(expirationDate!)})';
    final more = extra?.trim() ?? '';
    return more.isEmpty ? base : '$base. $more';
  }

  /// Por qué no se puede dar de baja [amount]; `null` si cabe en el lote.
  String? amountError(int amount) => amount > units
      ? 'El lote $lotLabel solo tiene $unitsLabel.'
      : null;
}

enum PharmacyExpiryFilter {
  /// Por vencer (cuarentena): vence hoy o dentro del plazo, con existencias.
  quarantine,

  /// Vencidos con existencias (hay que darlos de baja).
  expired,
}

bool _statusIs(PharmacyExpiryRow row, String status) =>
    row.status.toLowerCase() == status;

/// ¿La fila entra en el filtro? Solo cuentan lotes con existencias: un lote
/// vencido ya agotado no es un problema pendiente.
bool matchesPharmacyFilter(
  PharmacyExpiryRow row,
  PharmacyExpiryFilter filter,
  DateTime today,
  int quarantineDays,
) {
  if (!row.hasStock) return false;
  final state = expiryState(row.expirationDate, today, quarantineDays);
  switch (filter) {
    case PharmacyExpiryFilter.expired:
      return state == ExpiryState.expired || _statusIs(row, 'expired');
    case PharmacyExpiryFilter.quarantine:
      return state == ExpiryState.quarantine && _statusIs(row, 'active');
  }
}

/// Filas del filtro, primero lo que vence (o venció) antes.
List<PharmacyExpiryRow> filterPharmacyRows(
  Iterable<PharmacyExpiryRow> rows,
  PharmacyExpiryFilter filter,
  DateTime today,
  int quarantineDays,
) {
  final result = rows
      .where((row) => matchesPharmacyFilter(row, filter, today, quarantineDays))
      .toList();
  result.sort(_byExpiry);
  return result;
}

int _byExpiry(PharmacyExpiryRow a, PharmacyExpiryRow b) {
  final ea = a.expirationDate, eb = b.expirationDate;
  if (ea == null && eb == null) return a.productName.compareTo(b.productName);
  if (ea == null) return 1;
  if (eb == null) return -1;
  final byDay = calendarDay(ea).compareTo(calendarDay(eb));
  if (byDay != 0) return byDay;
  return a.productName.compareTo(b.productName);
}

/// Cuántos lotes hay por vencer y cuántos vencidos.
({int quarantine, int expired}) pharmacyCounts(
  Iterable<PharmacyExpiryRow> rows,
  DateTime today,
  int quarantineDays,
) {
  var quarantine = 0, expired = 0;
  for (final row in rows) {
    if (matchesPharmacyFilter(
        row, PharmacyExpiryFilter.expired, today, quarantineDays)) {
      expired++;
    } else if (matchesPharmacyFilter(
        row, PharmacyExpiryFilter.quarantine, today, quarantineDays)) {
      quarantine++;
    }
  }
  return (quarantine: quarantine, expired: expired);
}

/// "Vence en 12 días", "Vence hoy", "Venció hace 3 días", "Sin fecha".
String expiryDaysLabel(DateTime? expirationDate, DateTime today) {
  final days = daysToExpiry(expirationDate, today);
  if (days == null) return 'Sin fecha de vencimiento';
  if (days == 0) return 'Vence hoy';
  if (days == 1) return 'Vence mañana';
  if (days > 1) return 'Vence en $days días';
  if (days == -1) return 'Venció ayer';
  return 'Venció hace ${-days} días';
}

/// Estado calculado del lote para el reporte.
String pharmacyStateLabel(
  PharmacyExpiryRow row,
  DateTime today,
  int quarantineDays,
) {
  final state = expiryState(row.expirationDate, today, quarantineDays);
  final String base;
  if (state == ExpiryState.expired || _statusIs(row, 'expired')) {
    base = 'Vencido';
  } else if (_statusIs(row, 'blocked')) {
    base = 'Bloqueado';
  } else if (state == ExpiryState.quarantine) {
    base = 'Por vencer (cuarentena)';
  } else if (state == ExpiryState.none) {
    base = 'Sin fecha de vencimiento';
  } else {
    base = 'Vigente';
  }
  return row.hasStock ? base : '$base · agotado';
}

// ==================== REPORTE DE AUDITORÍA ====================

const List<String> pharmacyAuditColumns = [
  'Producto',
  'SKU',
  'Registro INVIMA',
  'Lote fabricante',
  'Vencimiento',
  'Estado calculado',
  'Cantidad ingresada',
  'Cantidad actual',
  'Proveedor',
  'NIT',
  'N.º factura proveedor',
  'Fecha factura',
  'Fecha de ingreso',
];

String _quantity(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');
}

/// Texto seguro para una celda de Excel: si empieza por `=`, `+`, `-` o `@`
/// (también tras espacios o tabulaciones) Excel lo ejecutaría como fórmula.
/// Se le antepone un apóstrofo para que quede como texto.
String excelSafeText(String? value) {
  if (value == null) return '';
  final trimmed = value.trimLeft();
  if (trimmed.isEmpty) return value;
  const risky = ['=', '+', '-', '@'];
  if (risky.contains(trimmed[0]) ||
      value.startsWith('\t') ||
      value.startsWith('\r')) {
    return "'$value";
  }
  return value;
}

/// Las celdas de una fila del reporte, en el orden de
/// [pharmacyAuditColumns]. Todas son texto y ya vienen protegidas.
List<String> pharmacyAuditCells(
  PharmacyExpiryRow row,
  DateTime today,
  int quarantineDays,
) {
  final registry = (row.sanitaryRegistry == null ||
          row.sanitaryRegistry!.trim().isEmpty)
      ? ''
      : (row.sanitaryRegistryFromProduct
          ? '${row.sanitaryRegistry} (del producto)'
          : row.sanitaryRegistry!);
  return [
    row.productName,
    row.sku,
    registry,
    row.supplierLotNumber ?? '',
    row.expirationDate == null ? '' : calendarDayLabel(row.expirationDate!),
    pharmacyStateLabel(row, today, quarantineDays),
    _quantity(row.originalQuantity),
    _quantity(row.currentQuantity),
    row.supplierName ?? '',
    row.supplierNit ?? '',
    row.supplierInvoiceNumber ?? '',
    row.supplierInvoiceDate == null
        ? ''
        : calendarDayLabel(row.supplierInvoiceDate!),
    calendarDayLabel(row.entryDate),
  ].map(excelSafeText).toList();
}

/// Filas del reporte ordenadas: por producto y, dentro, por vencimiento.
List<PharmacyExpiryRow> sortForAudit(Iterable<PharmacyExpiryRow> rows) {
  final result = rows.toList();
  result.sort((a, b) {
    final byName =
        a.productName.toLowerCase().compareTo(b.productName.toLowerCase());
    if (byName != 0) return byName;
    return _byExpiry(a, b);
  });
  return result;
}
