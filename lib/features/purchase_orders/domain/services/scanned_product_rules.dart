// lib/features/purchase_orders/domain/services/scanned_product_rules.dart
//
// Qué producto corresponde a un código leído con la cámara en la orden de
// compra. Solo vale una coincidencia EXACTA (código de barras, con o sin el
// cero adelante, o SKU): nunca "el primero que se parezca", para no meter
// en la orden un producto equivocado.

import '../../../products/domain/entities/product.dart';
import '../../../products/domain/services/product_code_rules.dart';

Product? pickScannedProduct(Iterable<Product> candidates, String code) {
  final trimmed = code.trim();
  if (trimmed.isEmpty) return null;
  final variants = barcodeVariants(trimmed).map((v) => v.toLowerCase()).toSet();
  final lower = trimmed.toLowerCase();
  final active = candidates.where((p) => p.status == ProductStatus.active);

  for (final p in active) {
    final barcode = (p.barcode ?? '').trim().toLowerCase();
    if (barcode.isNotEmpty && variants.contains(barcode)) return p;
  }
  for (final p in active) {
    if (p.sku.trim().toLowerCase() == lower) return p;
  }
  return null;
}
