// Tabla de casos del contrato de farmacia (sección 2). El servidor corre la
// misma tabla en `batch-expiry.rules.spec.ts`.
import 'package:baudex_desktop/features/inventory/domain/rules/batch_expiry_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  final today = DateTime(2026, 12, 3);
  const n = 90;

  ExpiryLot<String> lot(
    String id, {
    String? exp,
    String entry = '2026-01-01',
    String status = 'ACTIVE',
    double qty = 10,
  }) =>
      ExpiryLot<String>(
        id: id,
        lotNumber: 'L-$id',
        expirationDate: parseCalendarDay(exp),
        entryDate: parseCalendarDay(entry),
        status: status,
        currentQuantity: qty,
        source: id,
      );

  group('estado y días (hoy = 2026-12-03, N = 90)', () {
    final casos = <String?, (ExpiryState, int?, bool)>{
      null: (ExpiryState.none, null, true),
      '2026-12-02': (ExpiryState.expired, -1, false),
      '2026-12-03': (ExpiryState.quarantine, 0, true),
      '2026-12-04': (ExpiryState.quarantine, 1, true),
      '2027-03-03': (ExpiryState.quarantine, 90, true),
      '2027-03-04': (ExpiryState.ok, 91, true),
    };
    casos.forEach((exp, esperado) {
      final (estado, dias, vendible) = esperado;
      test('vence ${exp ?? 'sin fecha'} → ${estado.name}', () {
        final fecha = parseCalendarDay(exp);
        expect(expiryState(fecha, today, n), estado);
        expect(daysToExpiry(fecha, today), dias);
        expect(isSellable(lot('x', exp: exp), today), vendible);
      });
    });

    test('23:30 de Bogotá del 3 (04:30 UTC del 4): hoy es el 3 y el lote que '
        'vence el 3 sigue vendible', () {
      tzdata.initializeTimeZones();
      final bogota = tz.getLocation('America/Bogota');
      final instante = DateTime.utc(2026, 12, 4, 4, 30);
      final ahora = tz.TZDateTime.from(instante, bogota);
      final hoy = tz.TZDateTime(bogota, ahora.year, ahora.month, ahora.day);
      expect(calendarDayText(hoy), '2026-12-03');
      final vence = parseCalendarDay('2026-12-03');
      expect(expiryState(vence, hoy, n), ExpiryState.quarantine);
      expect(isSellable(lot('x', exp: '2026-12-03'), hoy), isTrue);
    });

    test('la fecha no se mueve por zona: un ISO con Z es ese mismo día', () {
      expect(calendarDayText(parseCalendarDay('2026-12-03T00:00:00.000Z')!),
          '2026-12-03');
      expect(daysToExpiry(DateTime.utc(2026, 12, 3), today), 0);
    });

    test('estado del lote: solo ACTIVE/active se vende', () {
      expect(isSellable(lot('a', status: 'active'), today), isTrue);
      expect(isSellable(lot('a', status: 'ACTIVE'), today), isTrue);
      expect(isSellable(lot('a', status: 'blocked'), today), isFalse);
      expect(isSellable(lot('a', status: 'EXPIRED'), today), isFalse);
      expect(isSellable(lot('a', status: 'depleted'), today), isFalse);
    });

    test('N configurable', () {
      final vence = parseCalendarDay('2026-12-20'); // 17 días
      expect(expiryState(vence, today, 10), ExpiryState.ok);
      expect(expiryState(vence, today, 17), ExpiryState.quarantine);
      expect(expiryState(vence, today, 30), ExpiryState.quarantine);
    });
  });

  group('orden de consumo', () {
    test('A 2027-01-15, B 2026-12-10, C sin fecha, D 2026-11-30 → B, A, C', () {
      final orden = consumptionOrder([
        lot('A', exp: '2027-01-15'),
        lot('B', exp: '2026-12-10'),
        lot('C'),
        lot('D', exp: '2026-11-30'),
      ], today);
      expect(orden.map((l) => l.id), ['B', 'A', 'C']);
    });

    test('si dos vencen igual, va primero el comprado antes; luego por id', () {
      final orden = consumptionOrder([
        lot('Z', exp: '2027-01-15', entry: '2026-06-01'),
        lot('Y', exp: '2027-01-15', entry: '2026-05-01'),
        lot('B', exp: '2027-01-15', entry: '2026-06-01'),
      ], today);
      expect(orden.map((l) => l.id), ['Y', 'B', 'Z']);
    });

    test('bloqueados y marcados vencidos quedan fuera', () {
      final orden = consumptionOrder([
        lot('A', exp: '2027-01-15', status: 'BLOCKED'),
        lot('B', exp: '2027-02-15', status: 'expired'),
        lot('C', exp: '2027-03-15'),
      ], today);
      expect(orden.map((l) => l.id), ['C']);
    });
  });

  group('método efectivo', () {
    test('farmacia → FEFO siempre', () {
      expect(effectiveMethod('pharmacy', 'FIFO'), 'FEFO');
      expect(effectiveMethod('pharmacy', null), 'FEFO');
      expect(effectiveMethod('pharmacy', 'AVERAGE'), 'FEFO');
    });
    test('general → el del producto, FIFO si no tiene (como hoy)', () {
      expect(effectiveMethod('general', null), 'FIFO');
      expect(effectiveMethod('general', 'FEFO'), 'FEFO');
      expect(effectiveMethod('general', 'AVERAGE'), 'AVERAGE');
      expect(effectiveMethod(null, null), 'FIFO');
      expect(effectiveMethod('otro', 'FIFO'), 'FIFO');
    });
  });

  group('venta', () {
    test('stock 10 todo en lote vencido → ALL_EXPIRED', () {
      final r = checkPharmacySale(
          1, 10, [lot('V', exp: '2026-12-02', qty: 10)], today);
      expect(r.code, kAllExpired);
      expect(r.sellable, 0);
      expect(r.expiredQty, 10);
      expect(r.firstExpiredLot!.id, 'V');
    });

    final mixto = [
      lot('V', exp: '2026-11-30', qty: 6),
      lot('B', exp: '2027-06-30', qty: 4),
    ];
    test('6 vencidas + 4 buenas, pido 5 → NOT_ENOUGH_UNEXPIRED (vendibles 4)',
        () {
      final r = checkPharmacySale(5, 10, mixto, today);
      expect(r.code, kNotEnoughUnexpired);
      expect(r.sellable, 4);
      expect(r.expiredQty, 6);
      expect(r.firstExpiredLot!.id, 'V');
    });

    test('6 vencidas + 4 buenas, pido 4 → ok', () {
      final r = checkPharmacySale(4, 10, mixto, today);
      expect(r.blocked, isFalse);
      expect(r.sellable, 4);
    });

    test('stock 5 sin lotes → ok', () {
      final r = checkPharmacySale<String>(5, 5, const [], today);
      expect(r.blocked, isFalse);
      expect(r.expiredQty, 0);
    });

    test('stock 0 sin lotes y se permite vender sin stock → ok (como hoy)', () {
      final r = checkPharmacySale<String>(3, 0, const [], today);
      expect(r.blocked, isFalse);
    });

    test('sin vencidos la regla no interviene aunque se pida más que el stock',
        () {
      final r = checkPharmacySale(
          50, 4, [lot('B', exp: '2027-06-30', qty: 4)], today);
      expect(r.blocked, isFalse);
    });

    test('vence hoy: todavía se vende', () {
      final r = checkPharmacySale(
          10, 10, [lot('H', exp: '2026-12-03', qty: 10)], today);
      expect(r.blocked, isFalse);
      expect(r.sellable, 10);
    });

    test('lote bloqueado o marcado EXPIRED cuenta como vencido', () {
      final r = checkPharmacySale(
          1, 5, [lot('X', exp: '2027-06-30', status: 'BLOCKED', qty: 5)], today);
      expect(r.code, kAllExpired);
      final e = checkPharmacySale(
          1, 5, [lot('X', status: 'expired', qty: 5)], today);
      expect(e.code, kAllExpired);
    });

    test('lote vencido ya agotado no cuenta', () {
      final r = checkPharmacySale(5, 5, [
        lot('V', exp: '2026-01-01', qty: 0, status: 'depleted'),
        lot('B', exp: '2027-06-30', qty: 5),
      ], today);
      expect(r.blocked, isFalse);
    });

    test('el mensaje dice producto, lote, fecha y cuántas sí', () {
      final r = checkPharmacySale(5, 10, mixto, today);
      expect(
        pharmacyBlockMessage('Acetaminofén 500 mg', r),
        'No se puede vender Acetaminofén 500 mg: el lote L-V venció el '
        '30/11/2026. Solo se pueden vender 4 unidades.',
      );
      final todo = checkPharmacySale(
          1, 10, [lot('V', exp: '2026-12-02', qty: 10)], today);
      expect(
        pharmacyBlockMessage('Ibuprofeno', todo),
        'No se puede vender Ibuprofeno: el lote L-V venció el 02/12/2026. '
        'No quedan unidades que se puedan vender.',
      );
    });
  });
}
