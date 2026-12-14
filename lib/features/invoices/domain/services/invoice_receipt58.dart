// lib/features/invoices/domain/services/invoice_receipt58.dart
//
// La factura en papel de 58 mm (32 caracteres por renglón). Función pura:
// recibe la factura y los datos del negocio y devuelve los renglones; el
// controlador de impresión solo los convierte a bytes y los manda.
// El recibo de 80 mm no usa esto y no cambia.

import '../../../../app/core/printing/receipt58.dart';
import '../../../../app/core/utils/formatters.dart';
import '../../../settings/domain/entities/organization.dart';
import '../entities/invoice.dart';

const String _developedBy = 'Desarrollado, Impreso y Generado por Baudex';
const String _contact = 'Información: 3138448436';

String _two(int n) => n.toString().padLeft(2, '0');

String _dateTime(DateTime d, {bool withTime = true}) {
  final date = '${_two(d.day)}/${_two(d.month)}/${d.year}';
  return withTime
      ? '$date ${_two(d.hour)}:${_two(d.minute)}:${_two(d.second)}'
      : date;
}

String _money(double value) => AppFormatters.formatCurrency(value);

/// "cant x v.unit" y el total. Si no caben en un renglón, no se corta
/// dentro de un valor: "cant x v.unit" va entero en el suyo y el total en el
/// siguiente, a la derecha.
List<String> _qtyLine58(String left, String right) {
  const w = receipt58Columns;
  final l = normalize58(left).trimRight();
  final r = normalize58(right).trim();
  if (l.length + 1 + r.length <= w) {
    return ['$l${' ' * (w - l.length - r.length)}$r'];
  }
  final first = l.length <= w ? [l] : wrap58(l, indent: 3);
  return [...first, '${' ' * (w - r.length)}$r'];
}

/// ¿La factura muestra garantía por defecto? (misma regla que en 80 mm).
bool _defaultWarranty(String description) {
  final d = description.toLowerCase();
  return d.contains('impresora') ||
      d.contains('equipo') ||
      d.contains('dispositivo');
}

/// Renglones de la factura para 58 mm.
///
/// [withLogo]: el logo ya sale arriba como imagen; no se repite el nombre.
/// [cashReceived] / [cashChange]: detalle del pago en efectivo (si
/// [cashReceived] es 0 no se muestra), con la misma lectura que en 80 mm.
List<Receipt58Row> buildInvoiceReceipt58({
  required Invoice invoice,
  required Organization? organization,
  required bool withLogo,
  required DateTime printedAt,
  double cashReceived = 0,
  double cashChange = 0,
}) {
  final rows = <Receipt58Row>[];
  void add(Iterable<String> lines, {bool bold = false, bool tall = false}) {
    for (final l in lines) {
      rows.add(Receipt58Row(l, bold: bold, tall: tall));
    }
  }

  void blank() => rows.add(const Receipt58Row.blank());
  void divider([String ch = '-']) => rows.add(Receipt58Row(divider58(ch)));

  // ---- Encabezado del negocio ----
  final org = organization;
  if (!withLogo) {
    final name = org?.businessName ?? 'Mi Negocio';
    for (final l in center58(name, width: receipt58Columns ~/ 2)) {
      rows.add(Receipt58Row(l, bold: true, wide: true));
    }
  }
  if (org != null) {
    if (org.address.isNotEmpty) add(center58(org.address));
    if (org.phone.isNotEmpty) add(center58('Tel: ${org.phone}'));
    if (org.taxId.isNotEmpty) add(center58('NIT: ${org.taxId}'));
    if (org.email.isNotEmpty) add(center58(org.email));
  }
  blank();

  // ---- Datos de la factura ----
  add(center58('FACTURA DE VENTA'), bold: true);
  blank();
  final d = invoice.date;
  final hasTime = d.hour != 0 || d.minute != 0 || d.second != 0;
  add(leftRight58('No.', invoice.number));
  add(leftRight58('Fecha:', _dateTime(d, withTime: hasTime)));
  add(leftRight58('Pago:', invoice.paymentMethodDisplayName));
  divider();

  // ---- Cliente ----
  add(['CLIENTE:'], bold: true);
  add(wrap58(invoice.customerName));
  divider();

  // ---- Productos ----
  add(leftRight58('DESCRIPCIÓN', 'TOTAL'), bold: true);
  add(['CANT x V.UNIT']);
  divider();
  var n = 1;
  for (final item in invoice.items) {
    final number = n.toString().padLeft(2, '0');
    add(wrap58('$number ${item.description.toUpperCase()}', indent: 3),
        bold: true);
    final qty = AppFormatters.formatStock(item.quantity);
    final total = item.quantity * item.unitPrice;
    add(_qtyLine58('   $qty x ${_money(item.unitPrice)}', _money(total)));
    if (item.notes != null && item.notes!.trim().isNotEmpty) {
      add(wrap58('   ${item.notes!}', indent: 3));
    } else if (_defaultWarranty(item.description)) {
      add(wrap58('   GARANTÍA DE 3 MESES POR DEFECTOS DE FÁBRICA', indent: 3));
    }
    n++;
  }
  divider();
  add(['TOTAL ITEMS: ${invoice.items.length}'], bold: true);

  // ---- Totales ----
  if (invoice.discountAmount > 0) {
    add(leftRight58('Subtotal:', _money(invoice.total + invoice.discountAmount)));
    add(leftRight58('Descuento:', '-${_money(invoice.discountAmount)}'));
  }
  divider('=');
  add(leftRight58('TOTAL A PAGAR:', _money(invoice.total)),
      bold: true, tall: true);
  divider('=');

  // ---- Formas de pago (si hay más de una o en otra moneda) ----
  final payments = invoice.payments
      .where((p) => !p.isBrebAdjustment && p.amount > 0)
      .toList();
  final foreign = payments.any((p) =>
      p.paymentCurrency != null && p.paymentCurrencyAmount != null);
  if (payments.length > 1 || foreign) {
    add(center58('FORMAS DE PAGO'), bold: true);
    for (final p in payments) {
      add(leftRight58(p.paymentMethodDisplayName, _money(p.amount), indent: 2));
      if (p.paymentCurrency != null && p.paymentCurrencyAmount != null) {
        final rate = p.exchangeRate;
        final amount =
            '${p.paymentCurrency} ${AppFormatters.formatStock(p.paymentCurrencyAmount)}';
        add(wrap58(
          rate != null && rate > 0
              ? '  $amount x ${AppFormatters.formatStock(rate)}'
              : '  $amount',
          indent: 2,
        ));
      }
    }
    divider();
  }

  // ---- Crédito: lo abonado y lo que falta ----
  if (invoice.balanceDue > 0.009) {
    add(leftRight58('Abonado:', _money(invoice.paidAmount)));
    add(leftRight58('SALDO PENDIENTE:', _money(invoice.balanceDue)), bold: true);
    divider();
  }

  // ---- Efectivo ----
  if (cashReceived > 0) {
    add(center58('DETALLE DE PAGO EN EFECTIVO'), bold: true);
    add(leftRight58('Dinero recibido:', _money(cashReceived)));
    if (cashChange > 0) {
      add(leftRight58('Cambio:', _money(cashChange)), bold: true);
    } else if (cashChange == 0) {
      add(center58('Pago exacto - Sin cambio'));
    }
  }
  blank();

  // ---- Pie ----
  add(center58('Impreso: ${_dateTime(printedAt)}'));
  add(center58(org?.footerMessage ?? 'Gracias por su compra'), bold: true);
  blank();
  add(center58(_developedBy));
  add(center58(_contact));
  return rows;
}
