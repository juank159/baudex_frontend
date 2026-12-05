// lib/features/products/domain/services/pharmacy_product_defaults.dart
//
// Farmacia: valor inicial del interruptor "Este producto tiene fecha de
// vencimiento" en el formulario de producto.
//
// - Producto NUEVO en farmacia: encendido (casi todo lo que vende una
//   farmacia vence).
// - Al EDITAR: lo que tenga guardado el producto.
// - Cualquier otro negocio: apagado (como siempre; el campo ni se muestra).
bool initialTracksExpiry({
  required bool isPharmacy,
  required bool editing,
  bool? saved,
}) {
  if (editing) return saved == true;
  return isPharmacy;
}
