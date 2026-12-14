// test/fixtures/receipt_fixtures.dart
//
// Facturas de prueba para los recibos de impresora térmica (80 y 58 mm).
// Los mismos datos sirven para la prueba "golden" de 80 mm (que no cambie
// ni un byte) y para las pruebas de ancho del recibo de 58 mm.
import 'package:baudex_desktop/features/bank_accounts/domain/entities/bank_account.dart';
import 'package:baudex_desktop/features/customers/domain/entities/customer.dart';
import 'package:baudex_desktop/features/invoices/domain/entities/invoice.dart';
import 'package:baudex_desktop/features/invoices/domain/entities/invoice_item.dart';
import 'package:baudex_desktop/features/invoices/domain/entities/invoice_payment.dart';
import 'package:baudex_desktop/features/settings/domain/entities/organization.dart';

import 'customer_fixtures.dart';

final DateTime receiptDate = DateTime(2026, 12, 14, 11, 29, 41);

Organization receiptOrganization({bool full = true}) => Organization(
      id: 'org-recibos',
      name: 'Papelería y Miscelánea La Ñapa',
      slug: 'la-napa',
      settings: full
          ? const {
              'businessName': 'Papelería y Miscelánea La Ñapa',
              'address': 'Calle 12 # 34-56, Barrio Los Ángeles, Bucaramanga',
              'phone': '3001234567',
              'taxId': '900.123.456-7',
              'email': 'contacto@papelerialanapa.com.co',
              'footerMessage': '¡Gracias por su compra! Vuelva pronto',
            }
          : const {'businessName': 'Tienda Pequeña'},
      subscriptionPlan: SubscriptionPlan.premium,
      subscriptionStatus: SubscriptionStatus.active,
      isActive: true,
      currency: 'COP',
      locale: 'es_CO',
      timezone: 'America/Bogota',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

InvoiceItem receiptItem(
  int n,
  String description,
  double quantity,
  double unitPrice, {
  String? notes,
  String invoiceId = 'inv',
}) =>
    InvoiceItem(
      id: 'item-$n',
      description: description,
      quantity: quantity,
      unitPrice: unitPrice,
      discountPercentage: 0,
      discountAmount: 0,
      subtotal: quantity * unitPrice,
      notes: notes,
      invoiceId: invoiceId,
      createdAt: receiptDate,
      updatedAt: receiptDate,
    );

InvoicePayment receiptPayment(
  String id,
  double amount,
  PaymentMethod method, {
  String? bank,
  String? currency,
  double? currencyAmount,
  double? rate,
}) =>
    InvoicePayment(
      id: id,
      amount: amount,
      paymentMethod: method,
      paymentDate: receiptDate,
      invoiceId: 'inv',
      createdById: 'u1',
      organizationId: 'org-recibos',
      bankAccountId: bank == null ? null : 'bank-$id',
      bankAccount: bank == null
          ? null
          : BankAccount(
              id: 'bank-$id',
              name: bank,
              type: BankAccountType.savings,
              isActive: true,
              isDefault: false,
              sortOrder: 0,
              organizationId: 'org-recibos',
              createdAt: receiptDate,
              updatedAt: receiptDate,
            ),
      paymentCurrency: currency,
      paymentCurrencyAmount: currencyAmount,
      exchangeRate: rate,
      createdAt: receiptDate,
      updatedAt: receiptDate,
    );

Customer receiptCustomer({
  String firstName = 'Consumidor',
  String lastName = 'Final',
  String? companyName,
}) =>
    CustomerFixtures.createCustomerEntity(
      id: 'cust-recibo',
      firstName: firstName,
      lastName: lastName,
      companyName: companyName,
    );

Invoice receiptInvoice({
  required String number,
  required List<InvoiceItem> items,
  PaymentMethod method = PaymentMethod.cash,
  double discount = 0,
  String? notes,
  Customer? customer,
  List<InvoicePayment> payments = const [],
  double? paid,
  DateTime? date,
}) {
  final subtotal = items.fold<double>(0, (s, i) => s + i.quantity * i.unitPrice);
  final total = subtotal - discount;
  final paidAmount = paid ?? total;
  return Invoice(
    id: 'id-$number',
    number: number,
    date: date ?? receiptDate,
    dueDate: date ?? receiptDate,
    status: paidAmount >= total ? InvoiceStatus.paid : InvoiceStatus.partiallyPaid,
    paymentMethod: method,
    subtotal: subtotal,
    taxPercentage: 0,
    taxAmount: 0,
    discountPercentage: 0,
    discountAmount: discount,
    total: total,
    paidAmount: paidAmount,
    balanceDue: total - paidAmount,
    notes: notes,
    customerId: customer?.id ?? 'cust-recibo',
    customer: customer ?? receiptCustomer(),
    createdById: 'u1',
    items: items,
    payments: payments,
    createdAt: receiptDate,
    updatedAt: receiptDate,
  );
}

/// La factura de la foto del cliente (papel de 58 mm).
Invoice photoInvoice() => receiptInvoice(
      number: 'INV-2026-727627',
      date: DateTime(2026, 12, 14),
      items: [
        receiptItem(1, 'Pinza navidad', 1, 3500),
        receiptItem(2, 'Silicona barra delgada', 3, 600),
        receiptItem(3, 'Pago deuda Mireya', 1, 54000),
      ],
      notes: 'Recibido: \$ 59.300 | Cambio: \$ 0',
    );

/// Casos difíciles: nombres largos, millones, descuento, notas, cambio,
/// cliente de nombre largo, varias formas de pago, moneda extranjera, crédito.
Map<String, Invoice> receiptCases() => {
      'foto': photoInvoice(),
      'largos_millones_descuento': receiptInvoice(
        number: 'FV-2026-000123456',
        items: [
          receiptItem(1,
              'Impresora térmica Epson TM-T20III USB + Ethernet con cortador automático',
              1, 1250000),
          receiptItem(2, 'Televisor Samsung Neo QLED 85 pulgadas 8K', 2, 18999900,
              notes: 'Garantía extendida de 24 meses con el fabricante, envío incluido'),
          receiptItem(3, 'Ñame', 2.5, 4800),
          receiptItem(4, 'Supercalifragilisticoespialidosoextralargo', 12, 150),
        ],
        discount: 1500000,
        customer: receiptCustomer(
            companyName:
                'Distribuidora de Productos Agrícolas y Pecuarios del Magdalena Medio S.A.S.'),
        notes: 'Recibido: \$ 40.000.000 | Cambio: \$ 1.651.000',
      ),
      'varios_pagos_moneda': receiptInvoice(
        number: 'FV-889',
        method: PaymentMethod.bankTransfer,
        items: [
          receiptItem(1, 'Almuerzo ejecutivo', 3, 18000),
          receiptItem(2, 'Jugo natural de guanábana', 3, 6500),
        ],
        customer: receiptCustomer(firstName: 'José Ángel', lastName: 'Muñoz Peña'),
        payments: [
          receiptPayment('p1', 40000, PaymentMethod.cash),
          receiptPayment('p2', 20000, PaymentMethod.bankTransfer, bank: 'Bancolombia'),
          receiptPayment('p3', 13500, PaymentMethod.cash,
              currency: 'USD', currencyAmount: 3.5, rate: 3857.14),
        ],
      ),
      'credito_saldo': receiptInvoice(
        number: 'FV-1000',
        method: PaymentMethod.credit,
        items: [receiptItem(1, 'Bulto de cemento gris 50 kg', 10, 32500)],
        payments: [receiptPayment('p1', 100000, PaymentMethod.cash)],
        paid: 100000,
      ),
    };
