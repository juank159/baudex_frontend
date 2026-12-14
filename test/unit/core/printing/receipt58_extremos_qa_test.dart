// QA del recibo de 58 mm con datos extremos (independiente de las pruebas
// del desarrollador): ningún renglón pasa de 32 caracteres (16 en los de
// doble ancho), no se pierde texto al partir, los montos no se cortan a la
// mitad y la página de caracteres (ESC t 2, PC850) va antes de cualquier
// texto. También el cierre de caja con fechas reales (a. m./p. m.).
import 'package:baudex_desktop/app/core/printing/receipt58.dart';
import 'package:baudex_desktop/app/core/utils/formatters.dart';
import 'package:baudex_desktop/features/cash_register/domain/entities/cash_register.dart';
import 'package:baudex_desktop/features/cash_register/domain/services/cash_register_receipt.dart';
import 'package:baudex_desktop/features/customers/domain/entities/customer.dart';
import 'package:baudex_desktop/features/invoices/domain/entities/invoice.dart';
import 'package:baudex_desktop/features/invoices/domain/services/invoice_receipt58.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../../fixtures/customer_fixtures.dart';
import '../../../fixtures/receipt_fixtures.dart';
import '../../../helpers/receipt_capture.dart' show cashSummaryFixture;

final _at = DateTime(2026, 12, 31, 23, 59, 58);

void _expectFits(List<Receipt58Row> rows, String label) {
  for (final r in rows) {
    final max = r.wide ? 16 : 32;
    expect(r.text.trimRight().length, lessThanOrEqualTo(max),
        reason: '$label: "${r.text}" (${r.text.length})');
    for (final rune in r.text.runes) {
      final ok = (rune >= 0x20 && rune < 0x7F) || 'áéíóúÁÉÍÓÚàèìòùñÑüÜçÇ¿¡°ºª·'.runes.contains(rune);
      expect(ok, isTrue, reason: '$label: carácter no imprimible U+${rune.toRadixString(16)} en "${r.text}"');
    }
  }
}

String _plain(List<Receipt58Row> rows) => rows.map((r) => r.text).join('\n');

/// Todo el texto [s] (sin espacios) aparece en orden en [rows].
void _expectKeeps(List<Receipt58Row> rows, String s, String label) {
  final all = rows.map((r) => r.text.replaceAll(' ', '')).join();
  expect(all.contains(normalize58(s).replaceAll(' ', '')), isTrue,
      reason: '$label: se perdió texto de "$s"\n${_plain(rows)}');
}

/// El monto sale entero en un solo renglón.
void _expectWhole(List<Receipt58Row> rows, String money, String label) {
  expect(rows.any((r) => r.text.contains(money)), isTrue,
      reason: '$label: "$money" partido o ausente\n${_plain(rows)}');
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('es');
    await initializeDateFormatting('es_CO');
  });

  final word120 = List.generate(120, (i) => 'ABCDEFGHIJ'[i % 10]).join();
  final longCustomer =
      'Cooperativa Multiactiva de Comerciantes, Transportadores y Pequeños Productores '
      'Agropecuarios del Sur de Bolívar y Región Caribe (COOMULTISURBOL) Ltda.';
  final longNotes =
      'Entregar en bodega 3 después de las 2:00 p. m.; preguntar por Ñuño Ávila. '
      'Garantía 6 meses °C ±2 € 15 ™ 😀 “comillas” — guion largo';

  Invoice extreme() => receiptInvoice(
        number: 'FV-2026-999999999-ÑANDÚ-SUCURSAL-NORTE',
        method: PaymentMethod.credit,
        discount: 123456789.5,
        customer: CustomerFixtures.createCustomerEntity(
          id: 'nit',
          firstName: 'Ana',
          lastName: 'Gómez',
          companyName: longCustomer,
          documentType: DocumentType.nit,
          documentNumber: '900123456-7',
        ),
        items: [
          receiptItem(1, word120, 1, 1),
          receiptItem(2, 'Retroexcavadora Caterpillar 420F2 con martillo hidráulico', 3,
              333333333.33),
          receiptItem(3, 'Queso costeño', 2.375, 18990),
          receiptItem(4, 'Termómetro digital -50°C a 300°C', 0.5, 45000,
              notes: longNotes),
          for (var i = 5; i <= 40; i++)
            receiptItem(i, 'Artículo número $i con tilde áéíóú ñ', i * 1.5, 1999.99 * i),
        ],
        payments: [
          receiptPayment('p1', 500000000, PaymentMethod.cash),
          receiptPayment('p2', 99999999.99, PaymentMethod.bankTransfer,
              bank: 'Banco Agrario de Colombia Sucursal Principal'),
          receiptPayment('p3', 12345678, PaymentMethod.cash,
              currency: 'EUR', currencyAmount: 2777.777, rate: 4444.4444),
        ],
        paid: 612345677.99,
      );

  group('factura 58 mm con datos extremos', () {
    for (final withLogo in [false, true]) {
      test('40 ítems, palabra de 120, cientos de millones (logo: $withLogo)', () {
        final inv = extreme();
        final rows = buildInvoiceReceipt58(
          invoice: inv,
          organization: receiptOrganization(),
          withLogo: withLogo,
          printedAt: _at,
          cashReceived: 700000000,
          cashChange: 87654322.01,
        );
        _expectFits(rows, 'extrema');
        _expectKeeps(rows, word120, 'palabra 120');
        _expectKeeps(rows, longCustomer, 'cliente');
        _expectKeeps(rows, inv.number, 'número');
        for (var i = 5; i <= 40; i++) {
          _expectKeeps(rows, 'ARTÍCULO NÚMERO $i CON TILDE ÁÉÍÓÚ Ñ', 'ítem $i');
        }
        expect(_plain(rows), contains('TOTAL ITEMS: 40'));
        for (final m in [
          AppFormatters.formatCurrency(inv.total),
          AppFormatters.formatCurrency(3 * 333333333.33),
          AppFormatters.formatCurrency(inv.balanceDue),
          AppFormatters.formatCurrency(123456789.5),
          AppFormatters.formatCurrency(700000000),
          AppFormatters.formatCurrency(87654322.01),
        ]) {
          _expectWhole(rows, m, 'monto');
        }
        // La cantidad con decimales sale tal cual.
        expect(_plain(rows), contains(AppFormatters.formatStock(2.375)));
        // € se convierte (no rompe la impresión como en 80 mm).
        expect(_plain(rows), contains('EUR'));
      });
    }

    test('cantidad con decimales y precio de cientos de millones: el precio unitario no se parte',
        () {
      final rows = buildInvoiceReceipt58(
        invoice: receiptInvoice(
            number: 'FV-1', items: [receiptItem(1, 'Dispositivo GPS', 0.333, 999999999)]),
        organization: receiptOrganization(),
        withLogo: false,
        printedAt: _at,
      );
      _expectFits(rows, 'gps');
      _expectWhole(rows, AppFormatters.formatCurrency(999999999), 'precio unitario');
    },
        skip: 'FALLA HOY: sale "0,33 x \$" en un renglón y "999.999.999  \$ 333.000.000" '
            'en el siguiente (leftRight58 parte por el espacio de "\$ 999.999.999"). '
            'Quitar el skip cuando se arregle.');

    test('negocio sin datos y nombre del negocio larguísimo en doble ancho', () {
      final rows = buildInvoiceReceipt58(
        invoice: photoInvoice(),
        organization: null,
        withLogo: false,
        printedAt: _at,
      );
      _expectFits(rows, 'sin negocio');
      expect(_plain(rows), contains('Mi Negocio'));
    });
  });

  group('bytes del recibo de 58 mm', () {
    test('ESC t 2 antes del primer texto y solo bytes PC850 conocidos', () {
      final rows = buildInvoiceReceipt58(
        invoice: extreme(),
        organization: receiptOrganization(),
        withLogo: false,
        printedAt: _at,
      );
      final bytes = receipt58ToEscPos(rows);
      expect(bytes.sublist(0, 3), [0x1B, 0x74, 0x02]);
      final allowed = {
        0xA0, 0x82, 0xA1, 0xA2, 0xA3, 0xB5, 0x90, 0xD6, 0xE0, 0xE9, 0x85, 0x8A,
        0x8D, 0x95, 0x97, 0xA4, 0xA5, 0x81, 0x9A, 0x87, 0x80, 0xA8, 0xAD, 0xF8,
        0xA7, 0xA6, 0xFA,
      };
      for (final b in bytes) {
        if (b >= 0x80) expect(allowed.contains(b), isTrue, reason: 'byte 0x${b.toRadixString(16)}');
      }
      // Ñ -> 0xA5, ó -> 0xA2 (las del encabezado y el pie).
      expect(bytes.contains(0xA5), isTrue);
      expect(bytes.contains(0xA2), isTrue);
    });
  });

  group('cierre de caja en 58 mm con fechas reales', () {
    test('apertura/cierre con a. m./p. m. y notas largas caben en 32', () {
      final register = CashRegister(
        id: 'c1',
        status: CashRegisterStatus.closed,
        openingAmount: 999999999,
        closingExpectedAmount: 123456789012,
        closingActualAmount: 123456789000,
        closingDifference: -12,
        closingSummary: cashSummaryFixture,
        openedAt: DateTime(2026, 12, 31, 11, 59),
        openedById: 'u1',
        openedByName: 'María Fernanda de los Ángeles Peña Gutiérrez Ñustes',
        closedAt: DateTime(2026, 12, 31, 23, 59),
        closedByName: 'María Fernanda de los Ángeles Peña Gutiérrez Ñustes',
        closingNotes: longNotes,
        organizationId: 'o1',
        createdAt: _at,
        updatedAt: _at,
      );
      final rows = receiptLinesTo58(buildCashRegisterReceipt(
        register: register,
        businessName: 'Distribuidora Mayorista de Víveres y Abarrotes del Llano',
        printedAt: DateTime(2026, 12, 31, 23, 59, 59),
      ));
      _expectFits(rows, 'cierre');
      _expectWhole(rows, AppFormatters.formatCurrency(123456789012), 'esperado');
    });
  });
}
