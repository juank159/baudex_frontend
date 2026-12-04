// lib/features/invoices/domain/rules/pharmacy_sale_check_rule.dart
//
// ¿Al guardar esta factura hay que revisar que no lleve unidades de un lote
// vencido? Regla pura (sin Flutter ni GetX).
//
// Un BORRADOR no descuenta inventario al guardarse (ni en el equipo ni en el
// servidor: se descuenta al confirmarlo o cobrarlo). Por eso, finalizar un
// borrador editándolo es, para el inventario, una venta nueva y lleva la
// misma revisión. En cambio una factura ya procesada (pendiente, parcial…)
// ya descontó sus unidades: revisarla otra vez contra el stock que queda
// daría bloqueos falsos, así que se salta.

/// [editedWasDraft]: estado con que se cargó la factura que se edita
/// (`null` si todavía no se sabe: no se revisa, para no bloquear en falso).
bool needsPharmacyExpiryCheck({
  required bool isPharmacy,
  required bool savingAsDraft,
  required bool isEditMode,
  bool? editedWasDraft,
}) {
  if (!isPharmacy || savingAsDraft) return false;
  if (!isEditMode) return true;
  return editedWasDraft == true;
}
