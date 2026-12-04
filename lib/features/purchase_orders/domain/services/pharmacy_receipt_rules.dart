// lib/features/purchase_orders/domain/services/pharmacy_receipt_rules.dart
//
// Qué es obligatorio al recibir mercancía en una farmacia. Funciones puras.
//
// El servidor NO exige lote ni vencimiento (para que una recepción encolada
// nunca quede trabada): lo obligatorio se valida aquí, en la app, antes de
// enviar o encolar.

/// Lo que la farmacia sabe del producto de una línea.
class PharmacyProductInfo {
  /// El producto maneja vencimiento: lote y fecha son obligatorios.
  final bool tracksExpiry;

  /// Registro INVIMA guardado en el producto (se propone al recibir).
  final String? sanitaryRegistry;

  const PharmacyProductInfo({
    this.tracksExpiry = false,
    this.sanitaryRegistry,
  });

  static const PharmacyProductInfo none = PharmacyProductInfo();
}

/// Lo escrito para una línea de la recepción.
class PharmacyReceiptLine {
  final String itemId;
  final String productName;
  final int receivedQuantity;
  final bool tracksExpiry;
  final String? supplierLotNumber;
  final DateTime? expirationDate;

  const PharmacyReceiptLine({
    required this.itemId,
    required this.productName,
    required this.receivedQuantity,
    required this.tracksExpiry,
    this.supplierLotNumber,
    this.expirationDate,
  });
}

/// Campos que faltan en una línea.
class PharmacyReceiptLineErrors {
  final bool missingLot;
  final bool missingExpiration;
  const PharmacyReceiptLineErrors({
    this.missingLot = false,
    this.missingExpiration = false,
  });

  bool get hasErrors => missingLot || missingExpiration;
}

bool _blank(String? text) => text == null || text.trim().isEmpty;

/// Revisa una línea: si el producto maneja vencimiento y se está recibiendo
/// al menos una unidad, el lote y la fecha de vencimiento son obligatorios.
PharmacyReceiptLineErrors pharmacyReceiptLineErrors(PharmacyReceiptLine line) {
  if (!line.tracksExpiry || line.receivedQuantity <= 0) {
    return const PharmacyReceiptLineErrors();
  }
  return PharmacyReceiptLineErrors(
    missingLot: _blank(line.supplierLotNumber),
    missingExpiration: line.expirationDate == null,
  );
}

/// Errores de toda la recepción, por id de línea. Vacío = se puede recibir.
Map<String, PharmacyReceiptLineErrors> pharmacyReceiptErrors(
  Iterable<PharmacyReceiptLine> lines,
) {
  final errors = <String, PharmacyReceiptLineErrors>{};
  for (final line in lines) {
    final lineErrors = pharmacyReceiptLineErrors(line);
    if (lineErrors.hasErrors) errors[line.itemId] = lineErrors;
  }
  return errors;
}

/// Mensaje para el usuario con lo que falta.
String pharmacyReceiptErrorMessage(
  Iterable<PharmacyReceiptLine> lines,
  Map<String, PharmacyReceiptLineErrors> errors,
) {
  final names = [
    for (final line in lines)
      if (errors.containsKey(line.itemId)) line.productName,
  ];
  if (names.isEmpty) return '';
  if (names.length == 1) {
    return 'Falta el lote o la fecha de vencimiento de ${names.single}.';
  }
  return 'Falta el lote o la fecha de vencimiento de ${names.length} '
      'productos: ${names.join(', ')}.';
}

/// Texto limpio o `null` si quedó vacío.
String? cleanText(String? text) {
  final value = text?.trim();
  return (value == null || value.isEmpty) ? null : value;
}

/// Lee una fecha escrita como `DD/MM/AAAA` (también `DD-MM-AAAA` o los ocho
/// dígitos seguidos). `null` si está incompleta o no existe (31/02/2027).
DateTime? parseDayMonthYear(String text) {
  final digits = text.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length != 8) return null;
  final day = int.parse(digits.substring(0, 2));
  final month = int.parse(digits.substring(2, 4));
  final year = int.parse(digits.substring(4, 8));
  if (year < 2000 || year > 2100 || month < 1 || month > 12 || day < 1) {
    return null;
  }
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}

/// Pone las barras mientras se escribe: `15012027` → `15/01/2027`.
String formatTypedDate(String text) {
  final digits = text.replaceAll(RegExp(r'[^0-9]'), '');
  final clipped = digits.length > 8 ? digits.substring(0, 8) : digits;
  final buffer = StringBuffer();
  for (var i = 0; i < clipped.length; i++) {
    if (i == 2 || i == 4) buffer.write('/');
    buffer.write(clipped[i]);
  }
  return buffer.toString();
}
