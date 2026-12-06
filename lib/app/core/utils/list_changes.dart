/// Reglas puras para que una lista muestre al instante lo que se acaba de
/// crear, editar o eliminar, sin volver a cargarla (con o sin internet).
///
/// Antes, al volver de un formulario, varias listas solo "invalidaban" su
/// caché y nadie las recargaba: el registro nuevo no aparecía hasta tocar
/// refrescar. Ahora el formulario le pasa el registro guardado a la lista
/// y la lista lo pone arriba (nuevo) o en su mismo lugar (editado).
library;

/// Devuelve una lista nueva con [item]:
/// - si ya estaba (mismo id), se reemplaza en su mismo lugar;
/// - si es nuevo, va de primero para que se vea sin buscarlo.
///
/// [replacesId] sirve cuando el registro cambió de id (p. ej. una orden
/// creada sin internet que ya subió): se reemplaza la versión vieja.
///
/// [keep] es el filtro o búsqueda activos de la lista: si el registro no lo
/// cumple, no entra (y si estaba, sale: p. ej. se editó y ya no cumple).
List<T> upsertFirst<T>(
  List<T> list,
  T item,
  String Function(T) idOf, {
  String? replacesId,
  bool Function(T)? keep,
}) {
  final id = idOf(item);
  if (keep != null && !keep(item)) {
    return list
        .where((e) => idOf(e) != id && (replacesId == null || idOf(e) != replacesId))
        .toList();
  }
  final result = List<T>.of(list);
  var index = result.indexWhere((e) => idOf(e) == id);
  if (index < 0 && replacesId != null && replacesId != id) {
    index = result.indexWhere((e) => idOf(e) == replacesId);
  }
  if (index >= 0) {
    result[index] = item;
    // Si quedó repetido (versión con el id viejo y con el nuevo), dejar uno.
    for (var i = result.length - 1; i >= 0; i--) {
      if (i != index && idOf(result[i]) == id) result.removeAt(i);
    }
    return result;
  }
  return [item, ...result];
}

/// Agrega una página nueva sin repetir lo que ya se ve. Tras crear un
/// registro (que se mostró arriba) el servidor corre una posición todo lo
/// demás, y la página siguiente traía de nuevo el último de la anterior.
List<T> appendPageUnique<T>(
    List<T> list, Iterable<T> page, String Function(T) idOf) {
  final seen = list.map(idOf).toSet();
  final result = List<T>.of(list);
  for (final item in page) {
    if (seen.add(idOf(item))) result.add(item);
  }
  return result;
}

/// Desde qué página hay que volver a pedir para no saltarse registros tras
/// eliminar [removed] de la lista (el servidor corre todo hacia atrás). Se
/// pide desde ahí hasta [nextPage] y se agrega sin repetir.
int firstPageToFetch({
  required int nextPage,
  required int removed,
  required int limit,
}) {
  if (removed <= 0 || limit <= 0) return nextPage;
  final back = (removed + limit - 1) ~/ limit;
  final first = nextPage - back;
  return first < 1 ? 1 : first;
}

/// Devuelve una lista nueva sin el registro [id].
List<T> removeById<T>(List<T> list, String id, String Function(T) idOf) =>
    list.where((e) => idOf(e) != id).toList();

/// Dirección de orden sin importar mayúsculas: los controladores mandan
/// 'DESC' y algunas lecturas locales comparaban contra 'desc' (la lista de
/// gastos salía al revés: lo más viejo arriba y lo recién creado al final).
bool isDescending(String? direction, {bool fallback = true}) {
  if (direction == null || direction.trim().isEmpty) return fallback;
  return direction.trim().toLowerCase() == 'desc';
}

/// Orden de la lista de gastos leída del equipo.
///
/// - `createdAt` (lo que usa la pantalla): por fecha de creación.
/// - `amount`: por monto.
/// - cualquier otro (`date`): por la fecha del gasto y, si empatan (varios
///   gastos del mismo día), el creado más reciente primero.
int compareExpensesForList({
  required DateTime aDate,
  required DateTime aCreatedAt,
  required double aAmount,
  required DateTime bDate,
  required DateTime bCreatedAt,
  required double bAmount,
  String? orderBy,
  String? orderDirection,
}) {
  final desc = isDescending(orderDirection);
  int primary;
  switch (orderBy) {
    case 'createdAt':
      primary = aCreatedAt.compareTo(bCreatedAt);
      break;
    case 'amount':
      primary = aAmount.compareTo(bAmount);
      break;
    default:
      primary = aDate.compareTo(bDate);
  }
  if (primary == 0) primary = aCreatedAt.compareTo(bCreatedAt);
  return desc ? -primary : primary;
}
