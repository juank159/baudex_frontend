// El servidor responde pago múltiple, aplicar saldo a favor, quitar pago y
// los movimientos de saldo a favor envueltos en `{success, data:{...}}`
// (SmartResponseInterceptor). Antes la app leía el resultado desde la raíz:
// con internet mostraba "Error inesperado…" aunque el servidor SÍ lo había
// guardado, y en la cola el pago múltiple quedaba pendiente para siempre.
import 'package:baudex_desktop/app/core/network/dio_client.dart';
import 'package:baudex_desktop/app/core/utils/tolerant_json.dart';
import 'package:baudex_desktop/features/customer_credits/data/datasources/customer_credit_remote_datasource.dart';
import 'package:baudex_desktop/features/customer_credits/data/models/customer_credit_model.dart';
import 'package:baudex_desktop/features/invoices/data/datasources/invoice_remote_datasource.dart';
import 'package:baudex_desktop/features/invoices/data/models/add_payment_request_model.dart';
import 'package:baudex_desktop/features/invoices/data/models/multi_payment_result_model.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const _at = '2026-12-05T10:00:00.000Z';
const _invId = 'f0000000-0000-4000-8000-000000000001';
const _customerId = 'b0000000-0000-4000-8000-000000000001';

Map<String, dynamic> _invoice({double paid = 5000}) => {
      'id': _invId,
      'number': 'FV-001',
      'date': _at,
      'dueDate': _at,
      'status': paid >= 10000 ? 'paid' : 'partially_paid',
      'paymentMethod': 'credit',
      'subtotal': 10000,
      'taxPercentage': 0,
      'taxAmount': 0,
      'discountPercentage': 0,
      'discountAmount': 0,
      'total': 10000,
      'paidAmount': paid,
      'balanceDue': 10000 - paid,
      'customerId': _customerId,
      'createdById': 'user-1',
      'items': const [],
      'payments': const [],
      'createdAt': _at,
      'updatedAt': _at,
    };

Map<String, dynamic> _payment(String id, double amount) => {
      'id': id,
      'amount': amount,
      'paymentMethod': 'cash',
      'paymentDate': _at,
      'invoiceId': _invId,
      'createdById': 'user-1',
      'organizationId': 'org-1',
      'createdAt': _at,
      'updatedAt': _at,
    };

Map<String, dynamic> _multiResult() => {
      'invoice': _invoice(),
      'payments': [
        _payment('c1000000-0000-4000-8000-000000000001', 3000),
        _payment('c1000000-0000-4000-8000-000000000002', 2000),
      ],
      'remainingBalance': 5000,
      'creditCreated': false,
      'creditId': null,
    };

Map<String, dynamic> _applyResult() => {
      'invoice': _invoice(paid: 7000),
      'balanceUsed': 2000,
      'remainingBalance': 500,
      'remainingDebt': 3000,
    };

Map<String, dynamic> _wrap(Object data) =>
    {'success': true, 'data': data, 'timestamp': _at};

/// Cliente HTTP falso: contesta lo que se le diga y anota las rutas.
class _Http implements DioClient {
  _Http(this.body);
  final Object body;
  final paths = <String>[];

  Response _r(String path) {
    paths.add(path);
    return Response(
      requestOptions: RequestOptions(path: path),
      statusCode: 200,
      data: body,
    );
  }

  @override
  Future<Response> post(String endpoint,
          {dynamic data, Map<String, dynamic>? queryParameters, Options? options}) async =>
      _r(endpoint);

  @override
  Future<Response> delete(String endpoint,
          {dynamic data, Map<String, dynamic>? queryParameters, Options? options}) async =>
      _r(endpoint);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final _request = AddMultiplePaymentsRequestModel(payments: [
  PaymentItemModel(amount: 3000, paymentMethod: 'cash', idempotencyKey: 'k1'),
  PaymentItemModel(amount: 2000, paymentMethod: 'cash', idempotencyKey: 'k2'),
]);

void main() {
  group('MultiPaymentResultModel.fromJson', () {
    void expectOk(MultiPaymentResultModel r) {
      expect(r.invoice.id, _invId);
      expect(r.invoice.paidAmount, 5000);
      expect(r.invoice.balanceDue, 5000);
      expect(r.payments, hasLength(2));
      expect(r.totalPaid, 5000);
      expect(r.remainingBalance, 5000);
      expect(r.creditCreated, isFalse);
    }

    test('forma real del servidor: {success, data:{invoice, ...}}', () {
      expectOk(MultiPaymentResultModel.fromJson(_wrap(_multiResult())));
    });

    test('envuelta dos veces', () {
      expectOk(MultiPaymentResultModel.fromJson(_wrap(_wrap(_multiResult()))));
    });

    test('sin envolver (forma anterior) sigue funcionando', () {
      expectOk(MultiPaymentResultModel.fromJson(_multiResult()));
    });

    test('respuesta sin resultado sigue siendo un error (no se inventa nada)', () {
      expect(() => MultiPaymentResultModel.fromJson(_wrap(<String, dynamic>{})),
          throwsA(isA<TypeError>()));
    });
  });

  group('ApplyBalanceResultModel.fromJson', () {
    void expectOk(ApplyBalanceResultModel r) {
      expect(r.invoice.id, _invId);
      expect(r.invoice.paidAmount, 7000);
      expect(r.balanceUsed, 2000);
      expect(r.remainingBalance, 500);
      expect(r.remainingDebt, 3000);
    }

    test('forma real del servidor', () {
      expectOk(ApplyBalanceResultModel.fromJson(_wrap(_applyResult())));
    });

    test('envuelta dos veces', () {
      expectOk(ApplyBalanceResultModel.fromJson(_wrap(_wrap(_applyResult()))));
    });

    test('sin envolver', () {
      expectOk(ApplyBalanceResultModel.fromJson(_applyResult()));
    });
  });

  group('unwrapResultBody', () {
    test('si el dato ya trae el campo en la raíz no se desenvuelve', () {
      // Un resultado que tiene su propio campo `data` no se confunde.
      final body = {'invoice': 1, 'data': 'propio'};
      expect(unwrapResultBody(body, 'invoice'), body);
    });

    test('sin el campo buscado devuelve el último nivel', () {
      expect(unwrapResultBody(_wrap({'x': 1}), 'invoice'), {'x': 1});
    });
  });

  group('datasource de facturas con la respuesta real', () {
    test('addMultiplePayments ya no da "Error inesperado"', () async {
      final http = _Http(_wrap(_multiResult()));
      final ds = InvoiceRemoteDataSourceImpl(dioClient: http);
      final r = await ds.addMultiplePayments(_invId, _request);
      expect(http.paths, ['/invoices/$_invId/payments/multiple']);
      expect(r.invoice.paidAmount, 5000);
      expect(r.paymentCount, 2);
    });

    test('applyClientBalance lee la factura y los montos', () async {
      final http = _Http(_wrap(_applyResult()));
      final ds = InvoiceRemoteDataSourceImpl(dioClient: http);
      final r = await ds.applyClientBalance(_invId, amount: 2000);
      expect(http.paths, ['/invoices/$_invId/apply-balance']);
      expect(r.invoice.paidAmount, 7000);
      expect(r.balanceUsed, 2000);
    });

    test('removePayment devuelve la factura de adentro, no la envoltura', () async {
      final http = _Http(_wrap(_invoice(paid: 3000)));
      final ds = InvoiceRemoteDataSourceImpl(dioClient: http);
      final inv = await ds.removePayment(_invId, 'c1000000-0000-4000-8000-000000000001');
      expect(inv.id, _invId);
      expect(inv.paidAmount, 3000);
    });
  });

  group('saldo a favor (depositar/usar/reembolsar/ajustar) con la respuesta real', () {
    final balance = {
      'id': 'e0000000-0000-4000-8000-000000000001',
      'balance': 12500,
      'customerId': _customerId,
      'organizationId': 'org-1',
      'createdById': 'user-1',
      'createdAt': _at,
      'updatedAt': _at,
    };

    void expectOk(ClientBalanceModel m) {
      expect(m.id, 'e0000000-0000-4000-8000-000000000001');
      expect(m.balance, 12500);
      expect(m.customerId, _customerId);
    }

    for (final wrapped in [true, false]) {
      test('${wrapped ? 'envuelta' : 'sin envolver'}: los cuatro movimientos', () async {
        final ds = CustomerCreditRemoteDataSourceImpl(
            dioClient: _Http(wrapped ? _wrap(balance) : balance));
        expectOk(await ds.depositBalance(
            DepositBalanceDto(customerId: _customerId, amount: 100, description: 'd')));
        expectOk(await ds.useBalance(
            UseBalanceDto(clientId: _customerId, amount: 100, description: 'u')));
        expectOk(await ds.refundBalance(
            RefundBalanceDto(clientId: _customerId, amount: 100, description: 'r', paymentMethod: 'cash')));
        expectOk(await ds.adjustBalance(
            AdjustBalanceDto(clientId: _customerId, amount: 100, description: 'a')));
      });
    }
  });
}
