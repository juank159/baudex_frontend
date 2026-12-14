import 'package:baudex_desktop/features/products/domain/entities/product.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/services/scanned_product_rules.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/product_fixtures.dart';

void main() {
  Product p(String id, {String sku = '', String? barcode, ProductStatus status = ProductStatus.active}) =>
      ProductFixtures.createProductEntity(id: id, sku: sku, barcode: barcode, status: status);

  test('código de barras exacto, también con o sin el cero adelante', () {
    final a = p('a', sku: 'A1', barcode: '7701234567890');
    final b = p('b', sku: 'B1', barcode: '012345');
    expect(pickScannedProduct([a, b], '7701234567890'), a);
    expect(pickScannedProduct([a, b], '07701234567890'), a);
    expect(pickScannedProduct([a, b], '12345'), b);
  });

  test('el SKU exacto (negocios que guardan el código en el SKU)', () {
    final a = p('a', sku: 'ACET-500', barcode: null);
    expect(pickScannedProduct([a], ' acet-500 '), a);
  });

  test('nunca "el primero que se parezca": sin coincidencia exacta no hay producto', () {
    final a = p('a', sku: 'X-77012345', barcode: '77012345999');
    expect(pickScannedProduct([a], '77012345'), isNull);
    expect(pickScannedProduct([], '77012345'), isNull);
    expect(pickScannedProduct([a], '   '), isNull);
  });

  test('un producto inactivo no entra a la orden', () {
    final off = p('off', barcode: '111', status: ProductStatus.inactive);
    final on = p('on', barcode: '111');
    expect(pickScannedProduct([off], '111'), isNull);
    expect(pickScannedProduct([off, on], '111'), on);
  });

  test('el código de barras gana sobre el SKU de otro producto', () {
    final bySku = p('sku', sku: '555');
    final byBarcode = p('bar', sku: 'Z', barcode: '555');
    expect(pickScannedProduct([bySku, byBarcode], '555'), byBarcode);
  });
}
