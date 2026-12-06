import 'package:baudex_desktop/app/core/errors/server_rejection.dart';
import 'package:baudex_desktop/app/core/utils/list_changes.dart';
import 'package:flutter_test/flutter_test.dart';

class _Row {
  final String id;
  final String name;
  const _Row(this.id, this.name);
}

String _id(_Row r) => r.id;

/// Una lista muestra al instante lo creado, editado o eliminado.
void main() {
  const a = _Row('a', 'A');
  const b = _Row('b', 'B');

  group('upsertFirst', () {
    test('lo nuevo va de primero (se ve sin buscarlo)', () {
      final out = upsertFirst([a, b], const _Row('c', 'C'), _id);
      expect(out.map(_id), ['c', 'a', 'b']);
    });

    test('lo editado queda en su mismo lugar con los datos nuevos', () {
      final out = upsertFirst([a, b], const _Row('b', 'B2'), _id);
      expect(out.map(_id), ['a', 'b']);
      expect(out[1].name, 'B2');
    });

    test('creado sin internet que ya subió: reemplaza el id temporal, sin duplicar', () {
      const temp = _Row('po_offline_1', 'Temp');
      final out = upsertFirst([temp, a], const _Row('uuid-1', 'Real'), _id,
          replacesId: 'po_offline_1');
      expect(out.map(_id), ['uuid-1', 'a']);
    });

    test('no cambia la lista original', () {
      final original = [a, b];
      upsertFirst(original, const _Row('c', 'C'), _id);
      expect(original.length, 2);
    });
  });

  test('removeById quita solo ese registro', () {
    expect(removeById([a, b], 'a', _id).map(_id), ['b']);
    expect(removeById([a, b], 'zz', _id).map(_id), ['a', 'b']);
  });

  group('orden de gastos leídos del equipo', () {
    final older = DateTime(2026, 12, 5, 8);
    final newer = DateTime(2026, 12, 5, 9);
    final day = DateTime(2026, 12, 5);

    int cmp(String? orderBy, String? dir,
            {DateTime? aDate, DateTime? bDate, DateTime? aCreated, DateTime? bCreated}) =>
        compareExpensesForList(
          aDate: aDate ?? day,
          aCreatedAt: aCreated ?? older,
          aAmount: 1,
          bDate: bDate ?? day,
          bCreatedAt: bCreated ?? newer,
          bAmount: 1,
          orderBy: orderBy,
          orderDirection: dir,
        );

    test("la pantalla manda 'DESC' en mayúscula: lo recién creado va primero", () {
      // a es el viejo, b el recién creado: con DESC, b antes que a (> 0).
      expect(cmp('createdAt', 'DESC'), greaterThan(0));
      expect(cmp('createdAt', 'desc'), greaterThan(0));
      expect(cmp('createdAt', 'ASC'), lessThan(0));
    });

    test('por fecha del gasto: empate del mismo día lo desempata la creación', () {
      expect(cmp('date', 'DESC'), greaterThan(0));
    });

    test('por fecha del gasto: el día manda sobre la hora de creación', () {
      expect(
          cmp('date', 'DESC',
              aDate: DateTime(2026, 12, 6), aCreated: older, bCreated: newer),
          lessThan(0));
    });
  });

  test('isDescending no depende de mayúsculas', () {
    expect(isDescending('DESC'), isTrue);
    expect(isDescending(' desc '), isTrue);
    expect(isDescending('ASC'), isFalse);
    expect(isDescending(null), isTrue);
    expect(isDescending(null, fallback: false), isFalse);
  });

  test('reasonForUser quita el código "[409]" del mensaje', () {
    expect(reasonForUser('[409] El proveedor está bloqueado'),
        'El proveedor está bloqueado');
    expect(reasonForUser('Solicitud incorrecta: Documento repetido'),
        'Documento repetido');
  });

  group('páginas y filtro activo', () {
    test('appendPageUnique: tras crear, la página siguiente no repite', () {
      final out = appendPageUnique([const _Row('z', 'Z'), a, b], [b, const _Row('c', 'C')], _id);
      expect(out.map(_id), ['z', 'a', 'b', 'c']);
    });

    test('firstPageToFetch: tras eliminar se vuelve a pedir lo necesario', () {
      expect(firstPageToFetch(nextPage: 2, removed: 0, limit: 20), 2);
      expect(firstPageToFetch(nextPage: 2, removed: 1, limit: 20), 1);
      expect(firstPageToFetch(nextPage: 3, removed: 21, limit: 20), 1);
      expect(firstPageToFetch(nextPage: 5, removed: 3, limit: 2), 3);
    });

    test('upsertFirst con filtro: lo que no cumple no entra, y lo editado que deja de cumplir sale', () {
      bool onlyA(_Row r) => r.name.startsWith('A');
      expect(upsertFirst([a], const _Row('c', 'C'), _id, keep: onlyA).map(_id), ['a']);
      expect(upsertFirst([a], const _Row('a', 'Z'), _id, keep: onlyA), isEmpty);
      expect(upsertFirst([a], const _Row('n', 'Ana'), _id, keep: onlyA).map(_id), ['n', 'a']);
    });
  });
}
