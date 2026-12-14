// Recibo de 58 mm: ningún renglón pasa del ancho real del papel (32
// caracteres de la fuente A = 384 puntos), los separadores miden lo mismo
// que el papel, el precio unitario y el total no se pegan, y las tildes
// salen en la página de caracteres PC850.
//
// Vista previa (texto y datos para imagen):
//   BAUDEX_RECEIPT_PREVIEW_OUT=<carpeta> flutter test test/unit/core/printing/receipt58_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:baudex_desktop/app/core/printing/receipt58.dart';
import 'package:baudex_desktop/features/invoices/domain/services/invoice_receipt58.dart';
import 'package:baudex_desktop/features/settings/domain/entities/printer_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../../fixtures/receipt_fixtures.dart';
import '../../../helpers/escpos_emulator.dart';
import '../../../helpers/receipt_capture.dart';

final _printedAt = DateTime(2026, 12, 14, 11, 29, 41);

EscPosEmulator _emulate(List<int> bytes, {int dots = 384}) =>
    EscPosEmulator(dots)..feed(bytes);

void _expectFits58(EscPosEmulator emu, String label) {
  expect(emu.overflows, 0, reason: '$label: algo no cupo en el renglón\n${emu.toText()}');
  for (final line in emu.lines) {
    expect(line.rightEdge, lessThanOrEqualTo(384), reason: '$label\n${emu.toText()}');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final previewDir = Platform.environment['BAUDEX_RECEIPT_PREVIEW_OUT'];

  setUpAll(() async {
    await initializeDateFormatting('es');
    await initializeDateFormatting('es_CO');
  });

  group('reglas de texto de 58 mm', () {
    test('el ancho es 32 caracteres (384 puntos / fuente A de 12)', () {
      expect(receipt58Columns, 32);
      expect(divider58().length, 32);
      expect(divider58('=').length, 32);
    });

    test('parte por palabras y corta palabras más largas que el renglón', () {
      final lines = wrap58(
          '01 IMPRESORA TÉRMICA EPSON TM-T20III USB + ETHERNET CON CORTADOR',
          indent: 3);
      for (final l in lines) {
        expect(l.length, lessThanOrEqualTo(32));
      }
      expect(lines.first, startsWith('01 IMPRESORA'));
      expect(lines[1], startsWith('   '));
      final long = wrap58('A' * 70);
      expect(long, ['A' * 32, 'A' * 32, 'A' * 6]);
    });

    test('izquierda y derecha: el total queda pegado al borde derecho', () {
      final l = leftRight58('   3 x \$ 600', '\$ 1.800');
      expect(l, ['   3 x \$ 600             \$ 1.800']);
      expect(l.single.length, 32);
      // Si no cabe, el texto se parte y el valor queda en el último renglón.
      final long = leftRight58(
          'Bre-B · Nequi tienda principal (2 pagos)', '\$ 39.999.999', indent: 2);
      for (final x in long) {
        expect(x.length, lessThanOrEqualTo(32));
      }
      expect(long.last, endsWith('\$ 39.999.999'));
    });

    test('tildes, ñ y signos en PC850', () {
      expect(encode58('Información'),
          [0x49, 0x6E, 0x66, 0x6F, 0x72, 0x6D, 0x61, 0x63, 0x69, 0xA2, 0x6E]);
      expect(encode58('ÑñáéíóúÁÉÍÓÚüÜ¿¡'), [
        0xA5, 0xA4, 0xA0, 0x82, 0xA1, 0xA2, 0xA3, //
        0xB5, 0x90, 0xD6, 0xE0, 0xE9, 0x81, 0x9A, 0xA8, 0xAD,
      ]);
      // Lo que no existe en PC850 se cambia por algo legible, un carácter
      // por columna (así el ancho no se descuadra).
      expect(normalize58('“Hola” — ok'), '"Hola" - ok');
      expect(receipt58ToEscPos(const [Receipt58Row('x')]).sublist(0, 3),
          receipt58CodePage);
    });
  });

  group('factura de 58 mm (renglones)', () {
    for (final full in [true, false]) {
      for (final withLogo in [true, false]) {
        test('ningún renglón pasa del ancho (negocio ${full ? 'completo' : 'mínimo'}, '
            '${withLogo ? 'con' : 'sin'} logo)', () {
          for (final entry in receiptCases().entries) {
            final rows = buildInvoiceReceipt58(
              invoice: entry.value,
              organization: receiptOrganization(full: full),
              withLogo: withLogo,
              printedAt: _printedAt,
              cashReceived: entry.key == 'foto'
                  ? 59300
                  : entry.key == 'largos_millones_descuento'
                      ? 40000000
                      : 0,
              cashChange: entry.key == 'largos_millones_descuento' ? 1651000 : 0,
            );
            for (final r in rows) {
              expect(normalize58(r.text).length, lessThanOrEqualTo(r.columns),
                  reason: '${entry.key}: "${r.text}"');
            }
          }
        });
      }
    }

    test('la factura de la foto: cada producto en su renglón y debajo cant x v.unit y total', () {
      final text = receipt58ToPlainText(buildInvoiceReceipt58(
        invoice: photoInvoice(),
        organization: receiptOrganization(),
        withLogo: true,
        printedAt: _printedAt,
        cashReceived: 59300,
      ));
      final lines = text.split('\n');
      expect(lines, contains('01 PINZA NAVIDAD'));
      expect(lines, contains('   1 x \$ 3.500           \$ 3.500'));
      expect(lines, contains('02 SILICONA BARRA DELGADA'));
      expect(lines, contains('   3 x \$ 600             \$ 1.800'));
      expect(lines, contains('   1 x \$ 54.000         \$ 54.000'));
      expect(lines, contains('TOTAL A PAGAR:          \$ 59.300'));
      expect(lines, contains('-' * 32));
      expect(lines, contains('=' * 32));
      expect(text, contains('Información: 3138448436'));
      expect(lines, contains('Desarrollado, Impreso y Generado'));
      expect(lines.any((l) => l.trim() == 'por Baudex'), isTrue);
      expect(text, isNot(contains('\$ 3.500\$')));
    });

    test('varias formas de pago, moneda extranjera y crédito con saldo', () {
      final cases = receiptCases();
      final pagos = receipt58ToPlainText(buildInvoiceReceipt58(
        invoice: cases['varios_pagos_moneda']!,
        organization: receiptOrganization(),
        withLogo: false,
        printedAt: _printedAt,
      ));
      expect(pagos, contains('FORMAS DE PAGO'));
      expect(pagos, contains('Bancolombia'));
      expect(pagos, contains('USD 3,5 x 3.857,14'));
      expect(pagos, contains('José Ángel Muñoz Peña'));

      final credito = receipt58ToPlainText(buildInvoiceReceipt58(
        invoice: cases['credito_saldo']!,
        organization: receiptOrganization(),
        withLogo: false,
        printedAt: _printedAt,
      ));
      expect(credito, matches(RegExp(r'SALDO PENDIENTE:\s+\$ 225\.000')));
      expect(credito, matches(RegExp(r'Abonado:\s+\$ 100\.000')));
    });

    test('descuento, cambio y cantidad con decimales', () {
      final text = receipt58ToPlainText(buildInvoiceReceipt58(
        invoice: receiptCases()['largos_millones_descuento']!,
        organization: receiptOrganization(),
        withLogo: false,
        printedAt: _printedAt,
        cashReceived: 40000000,
        cashChange: 1651000,
      ));
      expect(text, matches(RegExp(r'Descuento:\s+-\$ 1\.500\.000')));
      expect(text, matches(RegExp(r'Cambio:\s+\$ 1\.651\.000')));
      expect(text, contains('2,5 x \$ 4.800'));
      expect(text, matches(RegExp(r'2 x \$ 18\.999\.900\s+\$ 37\.999\.800')));
    });
  });

  group('lo que sale hacia la impresora de 58 mm (bytes reales)', () {
    late Directory dataDir;
    late FakeNetworkPrinter printer;

    setUp(() async {
      dataDir = await Directory.systemTemp.createTemp('recibo58_');
      printer = FakeNetworkPrinter();
      await printer.start();
    });

    tearDown(() async {
      await printer.stop();
      Get.reset();
      await dataDir.delete(recursive: true);
    });

    test('factura por red y por USB: nada se pasa del papel ni se parte', () async {
      final controller =
          await setUpPrinterController(receiptOrganization(), dataDir);
      for (final entry in receiptCases().entries) {
        final red = await captureNetworkInvoice(
            controller, printer, PaperSize.mm58, entry.value);
        final usb =
            await captureUsbInvoice(controller, PaperSize.mm58, entry.value);
        for (final (label, bytes) in [('red', red), ('usb', usb)]) {
          final emu = _emulate(bytes);
          _expectFits58(emu, '$label ${entry.key}');
          expect(emu.cut, isTrue);
          // Sin posiciones absolutas (ESC $): eran las que pegaban precios.
          final s = String.fromCharCodes(bytes);
          expect(s.contains('\x1B\$'), isFalse, reason: '$label ${entry.key}');
          expect(bytes.indexOf(0xA2) >= 0, isTrue, reason: 'la ó de Información');
        }
        // Mismo contenido por los dos caminos.
        expect(_emulate(red).toText(), _emulate(usb).toText());
      }
    });

    test('cierre de caja en 58 mm: nada se pasa del papel', () async {
      final controller =
          await setUpPrinterController(receiptOrganization(), dataDir);
      final bytes = await captureNetworkReceiptLines(
          controller, printer, PaperSize.mm58, cashCloseReceiptFixture());
      final emu = _emulate(bytes);
      _expectFits58(emu, 'cierre');
      expect(emu.toText(), contains('CIERRE DE CAJA'));
    });

    test('vista previa (solo si se pide)', () async {
      if (previewDir == null) return;
      final dir = Directory(previewDir)..createSync(recursive: true);
      final controller =
          await setUpPrinterController(receiptOrganization(full: false), dataDir);

      void save(String name, List<int> bytes, int dots) {
        final emu = _emulate(bytes, dots: dots);
        File('${dir.path}/$name.txt').writeAsStringSync(emu.toText());
        File('${dir.path}/$name.json').writeAsStringSync(jsonEncode({
          'dots': dots,
          'lines': [
            for (final l in emu.lines)
              {
                'image': l.image,
                'height': l.height,
                'glyphs': [
                  for (final g in l.glyphs)
                    [g.x, g.ch, g.bold, g.widthMul, g.heightMul, g.fontB]
                ],
              }
          ],
        }));
      }

      final photo = photoInvoice();
      save('58mm_despues_foto',
          await captureNetworkInvoice(controller, printer, PaperSize.mm58, photo), 384);
      save('80mm_despues_foto',
          await captureNetworkInvoice(controller, printer, PaperSize.mm80, photo), 576);
      // Lo que pasa si la impresora de 58 mm quedó configurada como 80 mm.
      save('80mm_en_papel_58_foto',
          await captureNetworkInvoice(controller, printer, PaperSize.mm80, photo), 384);
      final hard = receiptCases()['largos_millones_descuento']!;
      save('58mm_despues_largos',
          await captureNetworkInvoice(controller, printer, PaperSize.mm58, hard), 384);
      save('58mm_despues_varios_pagos',
          await captureNetworkInvoice(controller, printer, PaperSize.mm58,
              receiptCases()['varios_pagos_moneda']!), 384);
      save('58mm_despues_cierre_caja',
          await captureNetworkReceiptLines(
              controller, printer, PaperSize.mm58, cashCloseReceiptFixture()),
          384);
    });
  });
}
