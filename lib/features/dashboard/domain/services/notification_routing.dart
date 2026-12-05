// lib/features/dashboard/domain/services/notification_routing.dart
//
// ¿A dónde lleva un aviso de la campana? Función pura para probarla sola.
//
// Los avisos de stock bajo (o agotado, que también cuenta como stock bajo)
// llevan a Productos con el filtro de stock bajo puesto. El tipo llega del
// servidor (`stock_low`, `product_low_stock_warning`, `low_stock`,
// `stock_out`…) o del equipo (`lowStock`); se comparan sin guiones ni
// mayúsculas.
const Set<String> _lowStockTypes = {
  'stocklow',
  'lowstock',
  'productlowstockwarning',
  'stockout',
  'outofstock',
};

String _norm(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');

bool notificationOpensLowStock({required String type, String? actionUrl}) {
  if (_lowStockTypes.contains(_norm(type))) return true;
  final url = actionUrl?.toLowerCase() ?? '';
  return url.contains('low-stock') ||
      url.contains('lowstock') ||
      url.contains('low_stock');
}
