/// Reglas puras de la edición de proveedores (sin Flutter ni GetX).
///
/// Al editar, un campo opcional puede llegar de tres formas:
/// - `null`: el formulario no lo tocó → no se envía ni se cambia.
/// - `''` (texto vacío): el usuario lo borró → se envía `null` explícito y
///   el dato queda vacío (antes el vacío se volvía "no enviar" y el correo,
///   el teléfono o las notas viejas nunca se podían quitar).
/// - texto: el valor nuevo.
library;

/// Campos de texto opcionales que el usuario puede dejar vacíos al editar.
const Set<String> supplierClearableFields = {
  'code',
  'contactPerson',
  'email',
  'phone',
  'mobile',
  'address',
  'city',
  'state',
  'country',
  'postalCode',
  'website',
  'notes',
};

/// Texto para el formulario de edición: vacío significa "borrarlo".
String editedText(String raw) => raw.trim();

/// Valor final de un campo opcional tras editar ([edited] según las reglas
/// de arriba; [previous] es lo que tenía).
String? resolveEditedText(String? edited, String? previous) {
  if (edited == null) return previous;
  final t = edited.trim();
  return t.isEmpty ? null : t;
}

/// Cuerpo de la petición de edición: solo lo que cambió, y `null`
/// explícito para lo que el usuario borró.
Map<String, dynamic> supplierUpdateBody(Map<String, dynamic> fields) {
  final body = <String, dynamic>{};
  fields.forEach((key, value) {
    if (value == null) return;
    if (value is String && supplierClearableFields.contains(key)) {
      final t = value.trim();
      body[key] = t.isEmpty ? null : t;
    } else {
      body[key] = value;
    }
  });
  return body;
}
