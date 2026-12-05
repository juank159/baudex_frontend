// lib/features/products/domain/services/low_stock_report.dart
//
// Filas del reporte "Productos con stock bajo" a partir de los productos.
// Aplica la regla única (low_stock_rule.dart) aunque la lista venga de otra
// fuente, y ordena del más crítico al menos crítico.
import '../entities/product.dart';
import 'low_stock_rule.dart';

List<LowStockRow> lowStockRowsFromProducts(Iterable<Product> products) {
  final seen = <String>{};
  final rows = <LowStockRow>[];
  for (final p in products) {
    if (!p.isLowStock) continue;
    if (!seen.add(p.id)) continue;
    rows.add(LowStockRow(
      name: p.name,
      sku: p.sku,
      stock: p.stock,
      minStock: p.minStock,
      unit: p.unit ?? '',
    ));
  }
  return sortLowStockRows(rows);
}
