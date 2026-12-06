/// Resumen de compras a un proveedor (regla pura, sin Flutter ni GetX).
///
/// Se calcula con las órdenes de compra guardadas en el equipo, así que
/// sirve con o sin internet. Cuando el servidor entregue sus estadísticas
/// por proveedor, [SupplierPurchaseSummary.fromServer] es el punto de
/// enganche: la pantalla no cambia.
library;

/// Lo mínimo de una orden de compra para el resumen.
class SupplierOrderFact {
  final String status; // nombre del estado: draft, pending, received…
  final double totalAmount;
  final DateTime? orderDate;
  final DateTime createdAt;

  const SupplierOrderFact({
    required this.status,
    required this.totalAmount,
    required this.orderDate,
    required this.createdAt,
  });

  DateTime get when => orderDate ?? createdAt;
}

class SupplierPurchaseSummary {
  /// Órdenes que cuentan (sin borradores ni canceladas/rechazadas).
  final int totalOrders;

  /// Suma de esas órdenes.
  final double totalPurchased;

  /// Fecha de la orden más reciente que cuenta.
  final DateTime? lastPurchaseAt;

  /// Total comprado dividido entre los meses desde la primera compra
  /// (contando el mes actual).
  final double monthlyAverage;

  const SupplierPurchaseSummary({
    required this.totalOrders,
    required this.totalPurchased,
    required this.lastPurchaseAt,
    required this.monthlyAverage,
  });

  static const empty = SupplierPurchaseSummary(
    totalOrders: 0,
    totalPurchased: 0,
    lastPurchaseAt: null,
    monthlyAverage: 0,
  );

  /// Estados que no son una compra: borrador (aún no se pide), cancelada y
  /// rechazada (no se compró).
  static const Set<String> _notAPurchase = {'draft', 'cancelled', 'rejected'};

  static SupplierPurchaseSummary fromOrders(
    Iterable<SupplierOrderFact> orders, {
    required DateTime now,
  }) {
    final counted =
        orders.where((o) => !_notAPurchase.contains(o.status)).toList();
    if (counted.isEmpty) return empty;
    final total = counted.fold<double>(0, (sum, o) => sum + o.totalAmount);
    var first = counted.first.when;
    var last = counted.first.when;
    for (final o in counted) {
      if (o.when.isBefore(first)) first = o.when;
      if (o.when.isAfter(last)) last = o.when;
    }
    final months = (now.year - first.year) * 12 + (now.month - first.month) + 1;
    return SupplierPurchaseSummary(
      totalOrders: counted.length,
      totalPurchased: total,
      lastPurchaseAt: last,
      monthlyAverage: total / (months < 1 ? 1 : months),
    );
  }

  /// Estadísticas del servidor (`purchaseStats` en `GET /suppliers/:id` o
  /// `GET /suppliers/:id/purchase-stats`): `{ totalOrders, receivedOrders,
  /// totalPurchased, lastPurchaseAt, firstPurchaseAt,
  /// averageMonthlyPurchase }`. Devuelve null si no llegó nada útil
  /// (servidor viejo), para seguir con el cálculo local.
  static SupplierPurchaseSummary? fromServer(Map<String, dynamic>? json) {
    if (json == null) return null;
    final orders = json['totalOrders'] ?? json['totalPurchaseOrders'];
    final total = json['totalPurchased'] ?? json['totalPurchasesAmount'];
    if (orders == null && total == null) return null;
    double toDouble(dynamic v) =>
        v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
    final lastRaw = json['lastPurchaseAt'] ?? json['lastPurchaseDate'];
    return SupplierPurchaseSummary(
      totalOrders: orders is num ? orders.toInt() : int.tryParse('$orders') ?? 0,
      totalPurchased: toDouble(total),
      lastPurchaseAt: lastRaw == null ? null : DateTime.tryParse('$lastRaw'),
      monthlyAverage: toDouble(json['averageMonthlyPurchase'] ??
          json['monthlyAverage'] ??
          json['averageMonthly']),
    );
  }
}
