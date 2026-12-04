// QA: escribe un Excel real del reporte de auditoría (con textos peligrosos y
// decimales) para revisarlo por fuera. BAUDEX_QA_XLSX=/ruta/archivo.xlsx
import 'dart:io';

import 'package:baudex_desktop/features/inventory/domain/rules/pharmacy_expiry_rows.dart';
import 'package:baudex_desktop/features/inventory/presentation/services/pharmacy_audit_export_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reporte de auditoría a archivo', () {
    final out = Platform.environment['BAUDEX_QA_XLSX'];
    final rows = [
      PharmacyExpiryRow(batchId: 'b1', productId: 'p1', productName: '=HYPERLINK("http://x","clic")',
          sku: '+SKU1', supplierLotNumber: '-L1', batchNumber: 'BATCH-1', sanitaryRegistry: '@INV',
          expirationDate: DateTime(2026, 12, 2), status: 'active', originalQuantity: 10, currentQuantity: 2.5,
          supplierName: ' =cmd|calc', supplierNit: '900123', supplierInvoiceNumber: '\t=1+1',
          supplierInvoiceDate: DateTime(2026, 11, 28), entryDate: DateTime(2026, 11, 29)),
      PharmacyExpiryRow(batchId: 'b2', productId: 'p2', productName: 'Ibuprofeno', sku: 'IBU',
          batchNumber: 'BATCH-2', sanitaryRegistry: 'INVIMA P', sanitaryRegistryFromProduct: true,
          expirationDate: DateTime(2026, 12, 4), status: 'active', originalQuantity: 5, currentQuantity: 5,
          entryDate: DateTime(2026, 12, 1)),
    ];
    final excel = PharmacyAuditExportService.buildExcel(rows: rows, today: DateTime(2026, 12, 4), quarantineDays: 90, businessName: '=Farmacia');
    final bytes = excel.encode()!;
    if (out != null) File(out).writeAsBytesSync(bytes);
    expect(bytes, isNotEmpty);
  });
}
