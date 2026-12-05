// Regla única de stock bajo (igual al servidor) y reporte "Productos con
// stock bajo" (PDF y Excel), más las reglas puras de avisos.
import 'package:baudex_desktop/features/dashboard/domain/services/notification_routing.dart';
import 'package:baudex_desktop/features/inventory/presentation/services/inventory_export_service.dart';
import 'package:baudex_desktop/features/products/data/models/product_model.dart';
import 'package:baudex_desktop/features/products/domain/entities/product.dart';
import 'package:baudex_desktop/features/products/domain/services/low_stock_report.dart';
import 'package:baudex_desktop/features/products/domain/services/low_stock_rule.dart';
import 'package:baudex_desktop/features/products/domain/services/pharmacy_product_defaults.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/product_fixtures.dart';

void main() {
  group('regla única de stock bajo', () {
    bool rule({
      bool active = true,
      bool product = true,
      required double stock,
      required double min,
    }) =>
        isLowStockByRule(
          isActive: active,
          isProductType: product,
          stock: stock,
          minStock: min,
        );

    test('stock por debajo o igual al mínimo', () {
      expect(rule(stock: 3, min: 5), isTrue);
      expect(rule(stock: 5, min: 5), isTrue);
      expect(rule(stock: 6, min: 5), isFalse);
    });

    test('los agotados SÍ cuentan (y los negativos)', () {
      expect(rule(stock: 0, min: 5), isTrue);
      expect(rule(stock: -2, min: 5), isTrue);
    });

    test('sin mínimo configurado no es stock bajo', () {
      expect(rule(stock: 0, min: 0), isFalse);
      expect(rule(stock: -1, min: 0), isFalse);
    });

    test('inactivos y servicios no cuentan', () {
      expect(rule(stock: 0, min: 5, active: false), isFalse);
      expect(rule(stock: 0, min: 5, product: false), isFalse);
    });

    test('entidad y modelo usan la misma regla', () {
      Product p({
        double stock = 1,
        double min = 5,
        ProductType type = ProductType.product,
        ProductStatus status = ProductStatus.active,
      }) =>
          ProductFixtures.createProductEntity(
              stock: stock, minStock: min, type: type, status: status);
      expect(p().isLowStock, isTrue);
      expect(p(stock: 0, min: 0).isLowStock, isFalse);
      expect(p(type: ProductType.service).isLowStock, isFalse);
      expect(p(status: ProductStatus.inactive).isLowStock, isFalse);
      expect(ProductModel.fromEntity(p()).isLowStock, isTrue);
      expect(ProductModel.fromEntity(p(type: ProductType.service)).isLowStock,
          isFalse);
    });
  });

  group('reporte de stock bajo', () {
    test('faltante y orden del más crítico al menos crítico', () {
      final rows = sortLowStockRows(const [
        LowStockRow(name: 'Arroz', sku: 'A', stock: 8, minStock: 10), // 20 %
        LowStockRow(name: 'Café', sku: 'C', stock: 0, minStock: 5), // 100 %
        LowStockRow(name: 'Sal', sku: 'S', stock: 1, minStock: 10), // 90 %
        LowStockRow(name: 'Azúcar', sku: 'Z', stock: 0, minStock: 20), // 100 %
      ]);
      expect(rows.map((r) => r.name), ['Azúcar', 'Café', 'Sal', 'Arroz']);
      expect(rows.first.shortfall, 20);
      expect(rows.last.shortfall, 2);
      expect(lowStockReportCells(rows[2]), ['Sal', 'S', '1', '10', '9']);
      expect(lowStockQuantityText(2.5), '2.5');
    });

    test('desde productos: aplica la regla aunque la lista traiga otros', () {
      final rows = lowStockRowsFromProducts([
        ProductFixtures.createProductEntity(
            id: '1', name: 'Bajo', stock: 1, minStock: 5),
        ProductFixtures.createProductEntity(
            id: '2', name: 'Normal', stock: 50, minStock: 5),
        ProductFixtures.createProductEntity(
            id: '3', name: 'Servicio', stock: 0, minStock: 5,
            type: ProductType.service),
        ProductFixtures.createProductEntity(
            id: '1', name: 'Bajo', stock: 1, minStock: 5), // repetido
      ]);
      expect(rows.map((r) => r.name), ['Bajo']);
    });

    test('Excel: título, negocio, fecha, columnas y fórmulas como texto', () {
      final excel = InventoryExportService.buildLowStockExcel(
        rows: const [
          LowStockRow(name: '=HYPERLINK("x")', sku: '+1', stock: 2, minStock: 4),
          LowStockRow(name: 'Café', sku: 'C1', stock: 0, minStock: 6),
        ],
        generatedAt: DateTime(2026, 12, 5, 9, 7),
        businessName: 'Droguería Central',
      );
      final sheet = excel['Stock bajo'];
      String cell(int c, int r) =>
          (sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: r))
                  .value as TextCellValue)
              .value
              .toString();
      expect(cell(0, 0), 'Productos con stock bajo');
      expect(cell(0, 1), 'Droguería Central');
      expect(cell(0, 2), contains('05/12/2026 09:07'));
      expect([for (var c = 0; c < 5; c++) cell(c, 4)],
          ['Producto', 'Código', 'Stock', 'Mínimo', 'Faltante']);
      // Más crítico primero: Café (agotado).
      expect([for (var c = 0; c < 5; c++) cell(c, 5)],
          ['Café', 'C1', '0', '6', '6']);
      expect(cell(0, 6), "'=HYPERLINK(\"x\")");
      expect(cell(1, 6), "'+1");
      expect(excel.encode(), isNotNull);
      expect(lowStockReportFileName(DateTime(2026, 12, 5)),
          'stock_bajo_2026-12-05');
    });

    test('PDF: se genera con y sin productos', () async {
      final pdf = InventoryExportService.buildLowStockPdf(
        rows: const [
          LowStockRow(name: 'Acetaminofén 500 mg', sku: 'ACE', stock: 0, minStock: 10),
        ],
        generatedAt: DateTime(2026, 12, 5),
        businessName: 'Droguería Central',
      );
      final bytes = await pdf.save();
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      final empty = InventoryExportService.buildLowStockPdf(
          rows: const [], generatedAt: DateTime(2026, 12, 5));
      expect((await empty.save()).length, greaterThan(100));
    });
  });

  group('inventario › saldos: título del documento', () {
    test('con el filtro de stock bajo se titula "Stock bajo"', () {
      expect(
          InventoryExportService.balancesReportTitle(
              {'filterType': InventoryExportService.lowStockFilterName}),
          'Stock bajo');
      expect(InventoryExportService.balancesReportTitle({'filterType': 'Sin Stock'}),
          'Reporte de Balances de Inventario');
      expect(InventoryExportService.balancesReportTitle(null),
          'Reporte de Balances de Inventario');
      expect(
          InventoryExportService.balancesReportFileName(
              {'filterType': InventoryExportService.lowStockFilterName}),
          'inventario_stock_bajo');
    });
  });

  group('farmacia: vencimiento al crear producto', () {
    test('nuevo en farmacia: encendido; en general: apagado', () {
      expect(initialTracksExpiry(isPharmacy: true, editing: false), isTrue);
      expect(initialTracksExpiry(isPharmacy: false, editing: false), isFalse);
    });
    test('al editar respeta lo guardado', () {
      expect(initialTracksExpiry(isPharmacy: true, editing: true, saved: false),
          isFalse);
      expect(initialTracksExpiry(isPharmacy: true, editing: true, saved: null),
          isFalse);
      expect(initialTracksExpiry(isPharmacy: true, editing: true, saved: true),
          isTrue);
      expect(initialTracksExpiry(isPharmacy: false, editing: true, saved: true),
          isTrue);
    });
  });

  group('campana: a dónde lleva un aviso', () {
    test('avisos de stock bajo o agotado van a Productos filtrado', () {
      for (final t in [
        'stock_low',
        'product_low_stock_warning',
        'low_stock',
        'lowStock',
        'stock_out',
        'LOW_STOCK',
      ]) {
        expect(notificationOpensLowStock(type: t), isTrue, reason: t);
      }
      expect(
          notificationOpensLowStock(
              type: 'system', actionUrl: '/products/low-stock'),
          isTrue);
    });
    test('los demás no', () {
      expect(notificationOpensLowStock(type: 'invoice_overdue'), isFalse);
      expect(notificationOpensLowStock(type: 'payment_received'), isFalse);
      expect(notificationOpensLowStock(type: 'system', actionUrl: '/invoices/1'),
          isFalse);
    });
  });
}
