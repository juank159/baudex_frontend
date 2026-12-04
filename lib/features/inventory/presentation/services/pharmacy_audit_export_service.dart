// lib/features/inventory/presentation/services/pharmacy_audit_export_service.dart
//
// Reporte de auditoría de una farmacia (Excel): qué lote entró, con qué
// registro INVIMA, cuándo vence, de qué proveedor y con qué factura.
//
// Sale solo de la base del equipo: se puede generar sin internet.
import 'dart:io';

import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../domain/rules/batch_expiry_rules.dart';
import '../../domain/rules/pharmacy_expiry_rows.dart';

class PharmacyAuditExportService {
  static const String sheetName = 'Auditoría de lotes';

  /// Arma el libro de Excel. Todas las celdas son TEXTO y ya vienen
  /// protegidas contra fórmulas (`=1+1` queda como texto, no se ejecuta).
  static Excel buildExcel({
    required List<PharmacyExpiryRow> rows,
    required DateTime today,
    required int quarantineDays,
    String? businessName,
  }) {
    final excel = Excel.createExcel();
    final sheet = excel[sheetName];
    excel.delete('Sheet1');

    var rowIndex = 0;
    void writeLine(String text, {bool bold = false, double? fontSize}) {
      final cell = sheet.cell(
        CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIndex),
      );
      cell.value = TextCellValue(excelSafeText(text));
      cell.cellStyle = CellStyle(bold: bold, fontSize: fontSize?.round());
      rowIndex++;
    }

    writeLine('Reporte de auditoría de lotes', bold: true, fontSize: 14);
    if (businessName != null && businessName.trim().isNotEmpty) {
      writeLine(businessName, bold: true);
    }
    writeLine('Generado el ${calendarDayLabel(today)} · '
        'Por vencer = vence en $quarantineDays días o menos');
    rowIndex++; // línea en blanco

    for (var column = 0; column < pharmacyAuditColumns.length; column++) {
      final cell = sheet.cell(
        CellIndex.indexByColumnRow(columnIndex: column, rowIndex: rowIndex),
      );
      cell.value = TextCellValue(pharmacyAuditColumns[column]);
      cell.cellStyle = CellStyle(bold: true);
    }
    rowIndex++;

    for (final row in sortForAudit(rows)) {
      final cells = pharmacyAuditCells(row, today, quarantineDays);
      for (var column = 0; column < cells.length; column++) {
        sheet
            .cell(CellIndex.indexByColumnRow(
              columnIndex: column,
              rowIndex: rowIndex,
            ))
            .value = TextCellValue(cells[column]);
      }
      rowIndex++;
    }

    const widths = <double>[36, 16, 28, 18, 14, 26, 12, 12, 30, 16, 20, 14, 14];
    for (var column = 0; column < widths.length; column++) {
      sheet.setColumnWidth(column, widths[column]);
    }
    return excel;
  }

  static String fileName(DateTime today) =>
      'auditoria_lotes_${calendarDayText(today)}';

  static List<int> _encode(Excel excel) {
    final bytes = excel.encode();
    if (bytes == null) throw Exception('No se pudo generar el archivo Excel');
    return bytes;
  }

  /// Guarda el reporte donde el usuario elija. Devuelve la ruta, o `null`
  /// si canceló.
  static Future<String?> download({
    required List<PharmacyExpiryRow> rows,
    required DateTime today,
    required int quarantineDays,
    String? businessName,
  }) async {
    final bytes = _encode(buildExcel(
      rows: rows,
      today: today,
      quarantineDays: quarantineDays,
      businessName: businessName,
    ));
    final outputPath = await FilePicker.platform.saveFile(
      dialogTitle: 'Guardar reporte de auditoría',
      fileName: '${fileName(today)}.xlsx',
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
    );
    if (outputPath == null) return null;
    await File(outputPath).writeAsBytes(bytes);
    return outputPath;
  }

  /// Comparte el reporte (correo, WhatsApp…).
  static Future<void> share({
    required List<PharmacyExpiryRow> rows,
    required DateTime today,
    required int quarantineDays,
    String? businessName,
  }) async {
    final bytes = _encode(buildExcel(
      rows: rows,
      today: today,
      quarantineDays: quarantineDays,
      businessName: businessName,
    ));
    final directory = await getApplicationDocumentsDirectory();
    final file = File('${directory.path}/${fileName(today)}.xlsx');
    await file.writeAsBytes(bytes);
    await Share.shareXFiles(
      [XFile(file.path)],
      text: 'Reporte de auditoría de lotes',
      subject: 'Reporte de auditoría de lotes',
    );
  }
}
