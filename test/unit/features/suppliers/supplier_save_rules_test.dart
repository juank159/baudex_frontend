import 'package:baudex_desktop/features/purchase_orders/data/models/purchase_order_model.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/entities/purchase_order.dart';
import 'package:baudex_desktop/features/suppliers/data/models/create_supplier_request_model.dart';
import 'package:baudex_desktop/features/suppliers/data/models/update_supplier_request_model.dart';
import 'package:baudex_desktop/features/suppliers/domain/entities/supplier.dart';
import 'package:baudex_desktop/features/suppliers/domain/rules/supplier_edit_rules.dart';
import 'package:baudex_desktop/features/suppliers/domain/rules/supplier_purchase_summary.dart';
import 'package:baudex_desktop/features/suppliers/domain/rules/supplier_list_filters.dart';
import 'package:baudex_desktop/features/suppliers/domain/repositories/supplier_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../fixtures/supplier_fixtures.dart';

void main() {
  group('proveedor creado sin internet: lo que sube la cola', () {
    test('lleva el tipo de documento y todo lo guardado', () {
      final s = SupplierFixtures.createSupplierEntity(
        id: 'supplier_offline_1',
        documentType: DocumentType.cc,
        status: SupplierStatus.active,
        currency: 'USD',
        discountPercentage: 5,
        code: 'P-9',
      );
      final json = CreateSupplierRequestModel.fromSupplier(s).toJson();
      expect(json['documentType'], 'cc', reason: 'antes faltaba y el envío fallaba siempre');
      expect(json['code'], 'P-9');
      expect(json['status'], 'active');
      expect(json['currency'], 'USD');
      expect(json['discountPercentage'], 5);
      // Y se vuelve a leer sin fallar (la cola usa fromJson).
      expect(() => CreateSupplierRequestModel.fromJson(json), returnsNormally);
    });

    test('textos vacíos no se mandan como "" (el servidor valida el correo)', () {
      final s = SupplierFixtures.createSupplierEntity(email: '  ', website: '');
      final json = CreateSupplierRequestModel.fromSupplier(s).toJson();
      expect(json['email'], isNull);
      expect(json['website'], isNull);
    });
  });

  group('editar proveedor: borrar un dato', () {
    test('un campo vaciado se manda como null explícito', () {
      const req = UpdateSupplierRequestModel(
          name: 'Nuevo', email: '', phone: '  ', notes: 'ok');
      final json = req.toJson();
      expect(json.containsKey('email'), isTrue);
      expect(json['email'], isNull);
      expect(json['phone'], isNull);
      expect(json['notes'], 'ok');
      expect(json['name'], 'Nuevo');
    });

    test('un campo no tocado (null) no se manda', () {
      const req = UpdateSupplierRequestModel(name: 'X');
      expect(req.toJson().containsKey('email'), isFalse);
    });

    test('en el equipo: vacío borra, null conserva', () {
      expect(resolveEditedText('', 'viejo@x.com'), isNull);
      expect(resolveEditedText(null, 'viejo@x.com'), 'viejo@x.com');
      expect(resolveEditedText(' nuevo ', 'viejo'), 'nuevo');
    });
  });

  group('resumen de compras del proveedor', () {
    final now = DateTime(2026, 12, 5);
    SupplierOrderFact f(String status, double total, DateTime d) =>
        SupplierOrderFact(status: status, totalAmount: total, orderDate: d, createdAt: d);

    test('cuenta las compras reales, no borradores ni canceladas', () {
      final s = SupplierPurchaseSummary.fromOrders([
        f('received', 100, DateTime(2026, 10, 3)),
        f('sent', 50, DateTime(2026, 12, 1)),
        f('draft', 999, DateTime(2026, 12, 4)),
        f('cancelled', 999, DateTime(2026, 12, 4)),
      ], now: now);
      expect(s.totalOrders, 2);
      expect(s.totalPurchased, 150);
      expect(s.lastPurchaseAt, DateTime(2026, 12, 1));
      // Octubre, noviembre y diciembre: 3 meses.
      expect(s.monthlyAverage, 50);
    });

    test('sin órdenes: todo en cero', () {
      final s = SupplierPurchaseSummary.fromOrders(const [], now: now);
      expect(s.totalOrders, 0);
      expect(s.lastPurchaseAt, isNull);
    });
  });

  test('orden "closed" del servidor se lee como cerrada (antes: borrador editable)', () {
    final m = PurchaseOrderModel.fromJson({
      'id': 'po-1',
      'orderNumber': 'OC-1',
      'status': 'closed',
      'priority': 'medium',
      'subtotal': 0,
      'taxAmount': 0,
      'discountAmount': 0,
      'totalAmount': 0,
      'currency': 'COP',
      'items': <dynamic>[],
    });
    final e = m.toEntity();
    expect(e.status, PurchaseOrderStatus.closed);
    expect(e.canEdit, isFalse);
  });

  test('estadísticas del servidor mandan; servidor viejo (sin campo): cálculo local', () {
    final s = SupplierPurchaseSummary.fromServer({
      'totalOrders': 4,
      'receivedOrders': 3,
      'totalPurchased': 900000,
      'lastPurchaseAt': '2026-11-30T10:00:00.000Z',
      'firstPurchaseAt': '2026-06-01T10:00:00.000Z',
      'averageMonthlyPurchase': 150000,
    })!;
    expect(s.totalOrders, 4);
    expect(s.totalPurchased, 900000);
    expect(s.monthlyAverage, 150000);
    expect(s.lastPurchaseAt, isNotNull);
    expect(SupplierPurchaseSummary.fromServer(null), isNull);
    expect(SupplierPurchaseSummary.fromServer(const {'otra': 1}), isNull);
  });

  group('filtros de la lista que el servidor rechaza (400)', () {
    test('no se mandan al servidor', () {
      const q = SupplierQueryParams(
        documentType: DocumentType.nit,
        currency: 'COP',
        hasEmail: true,
        hasCreditLimit: true,
        hasDiscount: true,
        hasPhone: true,
      );
      final json = q.toJson();
      for (final k in ['documentType', 'currency', 'hasEmail', 'hasCreditLimit', 'hasDiscount']) {
        expect(json.containsKey(k), isFalse, reason: k);
      }
      expect(json['hasPhone'], true);
    });

    test('se aplican en el equipo', () {
      final withAll = SupplierFixtures.createSupplierEntity(discountPercentage: 5);
      final noEmail = SupplierFixtures.createSupplierEntity(email: null);
      expect(supplierMatchesLocalFilters(withAll, hasEmail: true, hasDiscount: true,
          hasCreditLimit: true, currency: 'cop', documentType: DocumentType.nit), isTrue);
      expect(supplierMatchesLocalFilters(noEmail, hasEmail: true), isFalse);
      expect(supplierMatchesLocalFilters(withAll, documentType: DocumentType.cc), isFalse);
      expect(supplierMatchesLocalFilters(noEmail, hasDiscount: true), isFalse);
    });
  });
}
