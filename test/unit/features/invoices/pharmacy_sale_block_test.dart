// Venta en farmacia: no se agrega ni se guarda un producto de un lote
// vencido. Y en un negocio general, agregar un producto NO consulta lotes
// ni cambia de comportamiento.
import 'package:baudex_desktop/app/core/services/tenant_datetime_service.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:baudex_desktop/features/inventory/domain/rules/batch_expiry_rules.dart';
import 'package:baudex_desktop/features/invoices/domain/entities/invoice.dart';
import 'package:baudex_desktop/features/invoices/domain/usecases/create_invoice_usecase.dart';
import 'package:baudex_desktop/features/invoices/domain/usecases/get_invoice_by_id_usecase.dart';
import 'package:baudex_desktop/features/invoices/domain/usecases/update_invoice_usecase.dart';
import 'package:baudex_desktop/features/invoices/presentation/controllers/invoice_form_controller.dart';
import 'package:baudex_desktop/features/invoices/presentation/controllers/invoice_tabs_controller.dart';
import 'package:baudex_desktop/features/invoices/presentation/screens/invoice_form_tabs_screen.dart';
import 'package:baudex_desktop/features/products/domain/entities/product.dart';
import 'package:baudex_desktop/features/products/domain/entities/product_price.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import '../pharmacy/pharmacy_profile_helper.dart';

class _Create extends Mock implements CreateInvoiceUseCase {}

class _Update extends Mock implements UpdateInvoiceUseCase {}

class _GetById extends Mock implements GetInvoiceByIdUseCase {}

class _FakeCreateParams extends Fake implements CreateInvoiceParams {}

/// Corre la prueba y deja pasar los temporizadores de la pantalla (resaltado
/// de la fila, avisos) antes de cerrarla.
void _tw(String name, Future<void> Function(WidgetTester t) body) {
  testWidgets(name, (t) async {
    await body(t);
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 400));
    }
  });
}

void main() {
  late _Create create;
  late DateTime today;

  setUpAll(() {
    tzdata.initializeTimeZones();
    registerFallbackValue(_FakeCreateParams());
  });
  setUp(() {
    Get.testMode = true;
    final clock = Get.put<TenantDateTimeService>(TenantDateTimeService());
    today = clock.startOfToday();
    create = _Create();
    Get.put<CreateInvoiceUseCase>(create);
    Get.put<UpdateInvoiceUseCase>(_Update());
    Get.put<GetInvoiceByIdUseCase>(_GetById());
  });
  tearDown(Get.reset);

  Product product(int n, {double stock = 10, String? id}) => Product(
        id: id ?? 'p$n',
        name: 'Medicamento $n',
        sku: 'SKU-$n',
        barcode: '770${n.toString().padLeft(10, '0')}',
        type: ProductType.product,
        status: ProductStatus.active,
        stock: stock,
        minStock: 0,
        categoryId: 'c',
        createdById: 'u',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        prices: [
          ProductPrice(
            id: 'pr$n',
            type: PriceType.price1,
            amount: 1000.0 + n,
            currency: 'COP',
            status: PriceStatus.active,
            discountPercentage: 0,
            minQuantity: 1,
            productId: id ?? 'p$n',
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ),
        ],
      );

  DateTime day(int offset) =>
      DateTime(today.year, today.month, today.day + offset);

  ExpiryLot<IsarInventoryBatch> lot(
    String id, {
    required int expiresIn,
    double qty = 10,
    String status = 'active',
  }) =>
      ExpiryLot<IsarInventoryBatch>(
        id: id,
        lotNumber: 'L-$id',
        expirationDate: day(expiresIn),
        entryDate: DateTime(2026),
        status: status,
        currentQuantity: qty,
      );

  Future<void> frames(WidgetTester t, [int n = 6]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 400));
    }
  }

  Future<InvoiceFormController> open(WidgetTester t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const GetMaterialApp(home: InvoiceFormTabsScreen()));
    await frames(t);
    return Get.find<InvoiceTabsController>().currentTab!.controller;
  }

  /// Lotes en memoria por producto, contando cuántas veces se consultan.
  int reads = 0;
  void useLots(
    InvoiceFormController c,
    Map<String, List<ExpiryLot<IsarInventoryBatch>>> lots, {
    Map<String, double> stock = const {},
  }) {
    reads = 0;
    c.pharmacyLotReader = (productId) async {
      reads++;
      return lots[productId] ?? const [];
    };
    c.pharmacyStockReader = (productId) async => stock[productId];
  }

  double qty(InvoiceFormController c, String productId) => c.invoiceItems
      .where((i) => i.productId == productId)
      .fold(0.0, (sum, i) => sum + i.quantity);

  group('negocio general: agregar un producto es lo de siempre', () {
    for (final profile in <String?>['sin servicio', 'general', null]) {
      _tw('perfil: ${profile ?? 'servidor anterior'}', (t) async {
        if (profile != 'sin servicio') useBusinessProfile(profile);
        final c = await open(t);
        useLots(c, {
          'p1': [lot('V', expiresIn: -30, qty: 10)],
        });

        // Síncrono: la línea está apenas regresa la llamada, sin esperar.
        c.addOrUpdateProductToInvoice(product(1));
        expect(qty(c, 'p1'), 1);
        c.addOrUpdateProductToInvoice(product(1), quantity: 4);
        expect(qty(c, 'p1'), 5);
        c.addOrUpdateProductToInvoice(product(2));
        expect(c.invoiceItems.first.productId, 'p2',
            reason: 'el último agregado entra arriba');
        expect(c.invoiceItems.length, 2);

        await frames(t);
        expect(reads, 0, reason: 'un negocio general nunca consulta lotes');
        expect(find.textContaining('vencido'), findsNothing);
      });
    }
  });

  group('farmacia: al agregar', () {
    _tw('ALL_EXPIRED: todo el stock está en un lote vencido → no se '
        'agrega y dice lote, fecha y cuántas sí', (t) async {
      useBusinessProfile('pharmacy');
      final c = await open(t);
      useLots(c, {
        'p1': [lot('A1', expiresIn: -3, qty: 10)],
      });

      c.addOrUpdateProductToInvoice(product(1));
      await c.pharmacyChecksDone;
      await frames(t, 2);

      expect(c.invoiceItems, isEmpty);
      expect(find.text('Producto vencido'), findsOneWidget);
      final vencio = calendarDayLabel(day(-3));
      expect(
        find.text('No se puede vender Medicamento 1: el lote L-A1 venció el '
            '$vencio. No quedan unidades que se puedan vender.'),
        findsOneWidget,
      );
      await frames(t, 20);
    });

    _tw('NOT_ENOUGH_UNEXPIRED: 6 vencidas + 4 buenas; entran 4, la '
        'quinta no', (t) async {
      useBusinessProfile('pharmacy');
      final c = await open(t);
      useLots(c, {
        'p1': [
          lot('V', expiresIn: -10, qty: 6),
          lot('B', expiresIn: 200, qty: 4),
        ],
      });

      c.addOrUpdateProductToInvoice(product(1), quantity: 4);
      await c.pharmacyChecksDone;
      expect(qty(c, 'p1'), 4);

      c.addOrUpdateProductToInvoice(product(1));
      await c.pharmacyChecksDone;
      await frames(t, 2);
      expect(qty(c, 'p1'), 4, reason: 'la quinta unidad es de un lote vencido');
      expect(find.textContaining('Solo se pueden vender 4 unidades.'),
          findsOneWidget);
      await frames(t, 20);
    });

    _tw('vence hoy: todavía se vende', (t) async {
      useBusinessProfile('pharmacy');
      final c = await open(t);
      useLots(c, {
        'p1': [lot('H', expiresIn: 0, qty: 10)],
      });
      c.addOrUpdateProductToInvoice(product(1), quantity: 10);
      await c.pharmacyChecksDone;
      expect(qty(c, 'p1'), 10);
    });

    _tw('sin lotes: se vende como hoy', (t) async {
      useBusinessProfile('pharmacy');
      final c = await open(t);
      useLots(c, const {});
      c.addOrUpdateProductToInvoice(product(1, stock: 5), quantity: 5);
      await c.pharmacyChecksDone;
      expect(qty(c, 'p1'), 5);
      expect(reads, 1);
    });

    _tw('producto no registrado (500 + Enter): no se revisa', (t) async {
      useBusinessProfile('pharmacy');
      final c = await open(t);
      useLots(c, const {});
      c.addOrUpdateProductToInvoice(product(500, id: 'unregistered_a'));
      await c.pharmacyChecksDone;
      expect(qty(c, 'unregistered_a'), 1);
      expect(reads, 0);
    });

    _tw('lecturas seguidas del lector: entran en el orden leído',
        (t) async {
      useBusinessProfile('pharmacy');
      final c = await open(t);
      useLots(c, const {});
      for (final n in [1, 2, 3, 1, 2, 1]) {
        c.addOrUpdateProductToInvoice(product(n));
      }
      await c.pharmacyChecksDone;
      expect(c.invoiceItems.map((i) => i.productId), ['p3', 'p2', 'p1']);
      expect(qty(c, 'p1'), 3);
      expect(qty(c, 'p2'), 2);
    });

    _tw('si no se pueden leer los lotes, no se bloquea la venta',
        (t) async {
      useBusinessProfile('pharmacy');
      final c = await open(t);
      c.pharmacyLotReader = (_) async => throw StateError('base cerrada');
      c.addOrUpdateProductToInvoice(product(1));
      await c.pharmacyChecksDone;
      expect(qty(c, 'p1'), 1);
    });
  });

  group('farmacia: se repite la revisión antes de guardar', () {
    _tw('la cantidad se subió en la fila hasta tocar el lote vencido: '
        'no se guarda', (t) async {
      useBusinessProfile('pharmacy');
      final c = await open(t);
      final lots = {
        'p1': [
          lot('V', expiresIn: -10, qty: 6),
          lot('B', expiresIn: 200, qty: 4),
        ],
      };
      useLots(c, lots, stock: {'p1': 10});
      c.addOrUpdateProductToInvoice(product(1), quantity: 4);
      await c.pharmacyChecksDone;
      // El cajero cambia la cantidad directamente en la fila.
      c.updateItem(0, c.invoiceItems[0].copyWith(quantity: 7));
      await frames(t, 2);
      reads = 0;

      final saved = await c.saveInvoiceWithPayment(
        7000, 0, PaymentMethod.bankTransfer, InvoiceStatus.paid, false);
      await frames(t, 2);

      expect(saved, isFalse);
      expect(reads, 1, reason: 'se volvieron a leer los lotes');
      expect(find.text('Producto vencido'), findsOneWidget);
      expect(find.textContaining('Solo se pueden vender 4 unidades.'),
          findsOneWidget);
      verifyNever(() => create(any()));
      await frames(t, 20);
    });

    _tw('el lote venció con la factura abierta: no se guarda',
        (t) async {
      useBusinessProfile('pharmacy');
      final c = await open(t);
      final lots = {
        'p1': [lot('B', expiresIn: 200, qty: 4)],
      };
      useLots(c, lots, stock: {'p1': 4});
      c.addOrUpdateProductToInvoice(product(1, stock: 4), quantity: 2);
      await c.pharmacyChecksDone;
      expect(qty(c, 'p1'), 2);

      lots['p1'] = [lot('B', expiresIn: -1, qty: 4)];
      final saved = await c.saveInvoiceWithPayment(
        2000, 0, PaymentMethod.bankTransfer, InvoiceStatus.paid, false);
      await frames(t, 2);
      expect(saved, isFalse);
      expect(find.text('Producto vencido'), findsOneWidget);
      verifyNever(() => create(any()));
      await frames(t, 20);
    });

    _tw('negocio general: guardar no consulta lotes', (t) async {
      useBusinessProfile('general');
      final c = await open(t);
      useLots(c, {
        'p1': [lot('V', expiresIn: -10, qty: 10)],
      }, stock: {'p1': 10});
      c.addOrUpdateProductToInvoice(product(1), quantity: 3);
      try {
        await c.saveInvoiceWithPayment(
          3000, 0, PaymentMethod.bankTransfer, InvoiceStatus.paid, false);
      } catch (_) {}
      await frames(t, 20);
      expect(reads, 0);
      expect(find.text('Producto vencido'), findsNothing);
    });
  });
}
