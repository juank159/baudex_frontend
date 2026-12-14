// Prueba "golden" del recibo de 80 mm: los bytes que salen hacia la
// impresora (por red y por USB) deben quedar IDÉNTICOS a los capturados
// antes de rediseñar el recibo de 58 mm. Si esta prueba falla, se cambió
// el formato de 80 mm.
//
// Las capturas están en test/unit/core/printing/golden/80mm/. Se
// regeneran solo a propósito: BAUDEX_GOLDEN_UPDATE=1 flutter test <este archivo>
import 'dart:io';

import 'package:baudex_desktop/features/settings/domain/entities/printer_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../../fixtures/receipt_fixtures.dart';
import '../../../helpers/receipt_capture.dart';

const _goldenDir = 'test/unit/core/printing/golden/80mm';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final update = Platform.environment['BAUDEX_GOLDEN_UPDATE'] == '1';

  late Directory dataDir;
  late FakeNetworkPrinter printer;

  setUpAll(() async {
    await initializeDateFormatting('es');
    await initializeDateFormatting('es_CO');
  });

  setUp(() async {
    dataDir = await Directory.systemTemp.createTemp('recibo80_');
    printer = FakeNetworkPrinter();
    await printer.start();
  });

  tearDown(() async {
    await printer.stop();
    Get.reset();
    await dataDir.delete(recursive: true);
  });

  void check(String name, List<int> bytes) {
    final file = File('$_goldenDir/$name.hex');
    final hex = toHex(bytes);
    if (update) {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(hex);
      return;
    }
    expect(file.existsSync(), isTrue, reason: 'falta la captura $name');
    expect(hex, file.readAsStringSync(), reason: 'cambió el recibo de 80 mm: $name');
  }

  for (final full in [true, false]) {
    final orgLabel = full ? 'negocio_completo' : 'negocio_minimo';
    test('factura 80 mm por red, igual byte a byte ($orgLabel)', () async {
      final controller =
          await setUpPrinterController(receiptOrganization(full: full), dataDir);
      for (final entry in receiptCases().entries) {
        final bytes = await captureNetworkInvoice(
            controller, printer, PaperSize.mm80, entry.value);
        check('red_${orgLabel}_${entry.key}', bytes);
      }
    });

    test('factura 80 mm por USB, igual byte a byte ($orgLabel)', () async {
      final controller =
          await setUpPrinterController(receiptOrganization(full: full), dataDir);
      for (final entry in receiptCases().entries) {
        final bytes =
            await captureUsbInvoice(controller, PaperSize.mm80, entry.value);
        check('usb_${orgLabel}_${entry.key}', bytes);
      }
    });
  }

  test('80 mm con € y emojis en un producto y en el pie: sí imprime (antes fallaba)', () async {
    final org = receiptOrganization();
    final controller = await setUpPrinterController(
        org.copyWith(settings: {...?org.settings, 'footerMessage': 'Gracias 😀 — vuelva €'}),
        dataDir);
    final inv = receiptInvoice(
        number: 'FV-EUR',
        items: [receiptItem(1, 'Perfume importado 15 € ™', 1, 65000)]);
    final red = await captureNetworkInvoice(controller, printer, PaperSize.mm80, inv);
    final usb = await captureUsbInvoice(controller, PaperSize.mm80, inv);
    for (final bytes in [red, usb]) {
      final text = String.fromCharCodes(bytes);
      expect(text, contains('PERFUME IMPORTADO 15 EUR ?'));
      expect(text, contains('Gracias ? - vuelva EUR'));
    }
  });

  test('cierre de caja 80 mm por red, igual byte a byte', () async {
    final controller =
        await setUpPrinterController(receiptOrganization(), dataDir);
    final bytes = await captureNetworkReceiptLines(
        controller, printer, PaperSize.mm80, cashCloseReceiptFixture());
    check('red_cierre_caja', bytes);
  });
}
