// Ajustes de diseño de la recepción (farmacia): aviso corto con muchos
// productos, vista hasta el primer error, vencimiento como MM/AAAA, orden de
// Tab, textos compartidos y pantalla completa en celular.
import 'package:baudex_desktop/features/purchase_orders/domain/services/pharmacy_receipt_rules.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/widgets/custom_receive_dialog.dart';
import 'package:baudex_desktop/features/purchase_orders/presentation/widgets/pharmacy_receive_fields.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import '../../../fixtures/purchase_order_fixtures.dart';

void main() {
  final today = DateTime(2026, 12, 4);

  group('fecha de vencimiento: DD/MM/AAAA o MM/AAAA (último día del mes)', () {
    test('mes y año: último día de ese mes', () {
      expect(parseExpiryDate('03/2027'), DateTime(2027, 3, 31));
      expect(parseExpiryDate('032027'), DateTime(2027, 3, 31));
      expect(parseExpiryDate('04/2027'), DateTime(2027, 4, 30));
      expect(parseExpiryDate('12/2026'), DateTime(2026, 12, 31));
      expect(parseExpiryDate('01/2027'), DateTime(2027, 1, 31));
    });

    test('febrero y bisiestos', () {
      expect(parseExpiryDate('02/2027'), DateTime(2027, 2, 28));
      expect(parseExpiryDate('02/2028'), DateTime(2028, 2, 29)); // bisiesto
      expect(parseExpiryDate('02/2100'), DateTime(2100, 2, 28)); // siglo: no
      expect(parseExpiryDate('02/2000'), DateTime(2000, 2, 29)); // ÷400: sí
    });

    test('límites: mes 00 y 13, año fuera de rango, incompletas', () {
      expect(parseExpiryDate('00/2027'), isNull);
      expect(parseExpiryDate('13/2027'), isNull);
      expect(parseExpiryDate('12/2100'), DateTime(2100, 12, 31));
      expect(parseExpiryDate('01/2101'), isNull);
      expect(parseExpiryDate('01/2000'), DateTime(2000, 1, 31));
      expect(parseExpiryDate('03/202'), isNull);
      expect(parseExpiryDate('03/20'), isNull);
      expect(parseExpiryDate(''), isNull);
      // Seis dígitos que no son mes/año (día/mes/año a medias): no pasan.
      expect(parseExpiryDate('15/01/27'), isNull);
    });

    test('la fecha completa sigue igual', () {
      expect(parseExpiryDate('15/01/2027'), DateTime(2027, 1, 15));
      expect(parseExpiryDate('15012027'), DateTime(2027, 1, 15));
      expect(parseExpiryDate('31/02/2027'), isNull);
      expect(parseExpiryDate('29/02/2028'), DateTime(2028, 2, 29));
      // Un día 20 o 21 no se confunde con el siglo.
      expect(parseExpiryDate('20/12/2026'), DateTime(2026, 12, 20));
      expect(parseExpiryDate('12/20/2026'), isNull);
    });

    test('barras mientras se escribe', () {
      String f(String t) => formatTypedDate(t, allowMonthYear: true);
      expect(f('03'), '03');
      expect(f('032'), '03/2');
      expect(f('0320'), '03/20');
      expect(f('032027'), '03/2027');
      expect(f('0320279'), '03/2027');
      expect(f('15012027'), '15/01/2027');
      expect(f('20122026'), '20/12/2026');
      // Sin permitir mes/año (fecha de factura): como siempre.
      expect(formatTypedDate('032027'), '03/20/27');
      expect(isMonthYearInput('03/2027'), isTrue);
      expect(isMonthYearInput('15/01/2027'), isFalse);
    });
  });

  group('aviso de lo que falta', () {
    List<PharmacyReceiptLine> lines(int n) => [
          for (var i = 1; i <= n; i++)
            PharmacyReceiptLine(
              itemId: 'i$i',
              productName: 'Producto $i',
              receivedQuantity: 1,
              tracksExpiry: true,
            ),
        ];
    String message(int n) =>
        pharmacyReceiptErrorMessage(lines(n), pharmacyReceiptErrors(lines(n)));

    test('hasta 3 productos: con sus nombres; más de 3: cuántos y dónde', () {
      expect(message(1),
          'Falta el lote o la fecha de vencimiento de Producto 1.');
      expect(message(3), contains('3 productos: Producto 1, Producto 2'));
      expect(
        message(4),
        'Falta el lote o la fecha de vencimiento en 4 productos. '
        'Están marcados en rojo.',
      );
      expect(message(24), contains('en 24 productos. Están marcados en rojo.'));
    });

    test('primera línea con error, en el orden de la pantalla', () {
      final all = [
        const PharmacyReceiptLine(
            itemId: 'a', productName: 'A', receivedQuantity: 1,
            tracksExpiry: false),
        ...lines(2),
      ];
      expect(firstPharmacyErrorItemId(all, pharmacyReceiptErrors(all)), 'i1');
      expect(firstPharmacyErrorItemId(all, const {}), isNull);
    });
  });

  group('diálogo', () {
    setUp(() => Get.testMode = true);
    tearDown(Get.reset);

    final items = [
      for (var i = 1; i <= 6; i++)
        PurchaseOrderFixtures.createPurchaseOrderItem(
          id: 'item-$i',
          productId: 'prod-$i',
          productName: 'Medicamento $i',
          quantity: 24,
        ),
    ];
    PharmacyReceiveConfig pharmacy({Set<int> without = const {}}) =>
        PharmacyReceiveConfig(today: today, products: {
          for (var i = 1; i <= 6; i++)
            'prod-$i': PharmacyProductInfo(tracksExpiry: !without.contains(i)),
        });

    Future<void> open(
      WidgetTester tester,
      CustomReceiveDialog dialog, {
      Size size = const Size(1100, 700),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GetMaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  showDialog<void>(context: context, builder: (_) => dialog),
              child: const Text('abrir'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
    }

    testWidgets('más de 3 con faltantes: aviso corto y la vista va al primero '
        'con error', (tester) async {
      Map<String, CustomReceiveQuantities>? confirmed;
      await open(
        tester,
        CustomReceiveDialog(
          items: items,
          // El primero no maneja vencimiento: el primer error es el 2.
          pharmacy: pharmacy(without: {1}),
          onConfirm: (q) => confirmed = q,
        ),
      );
      // La persona está al final de la lista.
      final scrollable = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(Scrollable),
      ).first;
      await tester.drag(scrollable, const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pharmacy-lot-item-2')).hitTestable(),
          findsNothing);

      await tester.tap(find.text('Confirmar Recepción'));
      await tester.pumpAndSettle();

      expect(confirmed, isNull);
      expect(
        find.text('Falta el lote o la fecha de vencimiento en 5 productos. '
            'Están marcados en rojo.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('pharmacy-lot-item-2')).hitTestable(),
          findsOneWidget,
          reason: 'la vista se desplazó al primer producto con error');
      expect(find.text('Escribe el lote'), findsWidgets);
    });

    testWidgets('Tab: Lote → Fecha de vencimiento → INVIMA, sin parar en el '
        'calendario; MM/AAAA se guarda como fin de mes', (tester) async {
      Map<String, CustomReceiveQuantities>? confirmed;
      await open(
        tester,
        CustomReceiveDialog(
          items: items.take(1).toList(),
          pharmacy: pharmacy(),
          onConfirm: (q) => confirmed = q,
        ),
        size: const Size(1100, 1300),
      );
      EditableText editable(String key) => tester.widget<EditableText>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(EditableText),
            ),
          );
      await tester.tap(find.byKey(const ValueKey('pharmacy-lot-item-1')));
      await tester.pump();
      expect(editable('pharmacy-lot-item-1').focusNode.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(editable('pharmacy-expiration-item-1').focusNode.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(editable('pharmacy-invima-item-1').focusNode.hasFocus, isTrue);
      // El calendario sigue sirviendo con el ratón.
      expect(find.byTooltip('Elegir en el calendario'), findsWidgets);
      expect(find.text('DD/MM/AAAA o MM/AAAA'), findsOneWidget); // la ayuda

      await tester.enterText(
          find.byKey(const ValueKey('pharmacy-lot-item-1')), 'L-1');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('pharmacy-expiration-item-1')),
          matching: find.byType(TextField),
        ),
        '022028',
      );
      await tester.pumpAndSettle();
      expect(find.text('02/2028'), findsOneWidget);
      expect(find.text('Vence el 29/02/2028 (fin de mes)'), findsOneWidget);
      await tester.tap(find.text('Confirmar Recepción'));
      await tester.pumpAndSettle();
      expect(confirmed!['item-1']!.expirationDate, DateTime(2028, 2, 29));
      expect(confirmed!['item-1']!.supplierLotNumber, 'L-1');
    });

    testWidgets('farmacia: nota de obligatorios, título y etiqueta nuevos',
        (tester) async {
      await open(tester,
          CustomReceiveDialog(items: items, pharmacy: pharmacy(), onConfirm: (_) {}));
      expect(find.text('Recibir mercancía'), findsOneWidget);
      expect(find.text('Recepción Personalizada'), findsNothing);
      expect(
        find.text(
            '* Obligatorio en los productos que tienen fecha de vencimiento.'),
        findsOneWidget,
      );
      expect(find.text('Faltan: 24'), findsWidgets);
      expect(find.text('Por recibir: 24'), findsNothing);
    });

    testWidgets('farmacia en celular: pantalla completa, con Cancelar y '
        'Confirmar en la misma fila', (tester) async {
      await open(
        tester,
        CustomReceiveDialog(items: items, pharmacy: pharmacy(), onConfirm: (_) {}),
        size: const Size(390, 800),
      );
      expect(tester.getSize(find.byType(Dialog)).width, 390);
      final cancel = tester.getCenter(find.text('Cancelar'));
      final confirm = tester.getCenter(find.text('Confirmar Recepción'));
      expect((cancel.dy - confirm.dy).abs(), lessThan(1));
      expect(cancel.dx, lessThan(confirm.dx));
      expect(tester.takeException(), isNull);
    });

    testWidgets('negocio general: solo cambian dos textos; mismo diálogo '
        'flotante (también en celular) y mismas cantidades al confirmar',
        (tester) async {
      Map<String, CustomReceiveQuantities>? confirmed;
      await open(
        tester,
        CustomReceiveDialog(items: items, onConfirm: (q) => confirmed = q),
        size: const Size(390, 800),
      );
      expect(find.text('Recibir mercancía'), findsOneWidget);
      expect(find.text('Faltan: 24'), findsNWidgets(6));
      expect(find.text('Especifica las cantidades recibidas por producto'),
          findsOneWidget);
      expect(find.textContaining('Obligatorio'), findsNothing);
      expect(find.textContaining('Lote'), findsNothing);
      // Diálogo flotante de siempre: no ocupa toda la pantalla.
      final dialog = tester.getSize(find
          .descendant(of: find.byType(Dialog), matching: find.byType(Container))
          .first);
      expect(dialog.width, lessThan(390));
      expect(dialog.height, lessThanOrEqualTo(800 * 0.8));

      await tester.tap(find.text('Confirmar Recepción'));
      await tester.pumpAndSettle();
      expect(confirmed!.keys, [for (var i = 1; i <= 6; i++) 'item-$i']);
      for (final q in confirmed!.values) {
        expect(q.receivedQuantity, 24);
        expect(q.damagedQuantity, 0);
        expect(q.missingQuantity, 0);
        expect(q.supplierLotNumber, isNull);
        expect(q.expirationDate, isNull);
        expect(q.sanitaryRegistry, isNull);
      }
    });
  });
}
