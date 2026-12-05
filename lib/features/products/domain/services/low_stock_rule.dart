// lib/features/products/domain/services/low_stock_rule.dart
//
// REGLA ÚNICA de "stock bajo" (la misma del servidor).
//
// Un producto está en stock bajo cuando:
//   - está ACTIVO,
//   - es de tipo producto (los servicios no llevan inventario),
//   - tiene un mínimo configurado (minStock > 0), y
//   - su stock es menor o igual a ese mínimo (los agotados SÍ cuentan).
//
// Función pura (sin Flutter, GetX ni Isar) para poder usarla en la lista de
// productos, el tablero, los saldos de inventario y los documentos, y probarla
// sola.

/// `true` si el producto cumple la regla de stock bajo.
bool isLowStockByRule({
  required bool isActive,
  required bool isProductType,
  required double stock,
  required double minStock,
}) {
  if (!isActive || !isProductType) return false;
  if (minStock <= 0) return false;
  return stock <= minStock;
}

/// Unidades que faltan para llegar al mínimo (nunca negativo).
double lowStockShortfall({required double stock, required double minStock}) {
  final missing = minStock - stock;
  return missing > 0 ? missing : 0;
}

/// Qué tan crítico es: proporción del mínimo que falta (1 = agotado o menos).
double lowStockCriticality({required double stock, required double minStock}) {
  if (minStock <= 0) return 0;
  return lowStockShortfall(stock: stock, minStock: minStock) / minStock;
}

/// Orden "más crítico primero": mayor proporción faltante, luego mayor
/// faltante absoluto, luego menor stock y por último por nombre.
int compareLowStockCritical({
  required double stockA,
  required double minStockA,
  required String nameA,
  required double stockB,
  required double minStockB,
  required String nameB,
}) {
  final critA = lowStockCriticality(stock: stockA, minStock: minStockA);
  final critB = lowStockCriticality(stock: stockB, minStock: minStockB);
  final byCrit = critB.compareTo(critA);
  if (byCrit != 0) return byCrit;
  final byMissing = lowStockShortfall(stock: stockB, minStock: minStockB)
      .compareTo(lowStockShortfall(stock: stockA, minStock: minStockA));
  if (byMissing != 0) return byMissing;
  final byStock = stockA.compareTo(stockB);
  if (byStock != 0) return byStock;
  return nameA.toLowerCase().compareTo(nameB.toLowerCase());
}

/// Fila de un reporte de stock bajo (lo que va al PDF/Excel).
class LowStockRow {
  final String name;
  final String sku;
  final double stock;
  final double minStock;
  final String unit;

  const LowStockRow({
    required this.name,
    required this.sku,
    required this.stock,
    required this.minStock,
    this.unit = '',
  });

  double get shortfall => lowStockShortfall(stock: stock, minStock: minStock);
  bool get isOutOfStock => stock <= 0;
}

/// Ordena filas de stock bajo de la más crítica a la menos crítica.
List<LowStockRow> sortLowStockRows(Iterable<LowStockRow> rows) {
  final list = rows.toList();
  list.sort((a, b) => compareLowStockCritical(
        stockA: a.stock,
        minStockA: a.minStock,
        nameA: a.name,
        stockB: b.stock,
        minStockB: b.minStock,
        nameB: b.name,
      ));
  return list;
}

/// Título del reporte de productos con stock bajo.
const String lowStockReportTitle = 'Productos con stock bajo';

/// Columnas del reporte (PDF y Excel), en orden.
const List<String> lowStockReportColumns = [
  'Producto',
  'Código',
  'Stock',
  'Mínimo',
  'Faltante',
];

/// Cantidad legible: sin decimales si es entera, hasta 3 si no.
String lowStockQuantityText(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');
}

/// Celdas de una fila del reporte, en el orden de [lowStockReportColumns].
List<String> lowStockReportCells(LowStockRow row) => [
      row.name,
      row.sku,
      lowStockQuantityText(row.stock),
      lowStockQuantityText(row.minStock),
      lowStockQuantityText(row.shortfall),
    ];

/// Fecha y hora del reporte, "dd/MM/aaaa HH:mm".
String lowStockReportDate(DateTime when) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(when.day)}/${two(when.month)}/${when.year} '
      '${two(when.hour)}:${two(when.minute)}';
}

/// Nombre de archivo sin extensión: `stock_bajo_AAAA-MM-DD`.
String lowStockReportFileName(DateTime when) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'stock_bajo_${when.year}-${two(when.month)}-${two(when.day)}';
}
