import '../entities/supplier.dart';

/// Filtros de la lista de proveedores que el servidor NO acepta (responde
/// 400): se aplican en el equipo sobre lo que llega. Regla pura.
bool supplierMatchesLocalFilters(
  Supplier s, {
  DocumentType? documentType,
  String? currency,
  bool? hasEmail,
  bool? hasCreditLimit,
  bool? hasDiscount,
}) {
  if (documentType != null && s.documentType != documentType) return false;
  if (currency != null &&
      currency.isNotEmpty &&
      s.currency.toUpperCase() != currency.toUpperCase()) {
    return false;
  }
  if (hasEmail == true && (s.email == null || s.email!.trim().isEmpty)) {
    return false;
  }
  if (hasCreditLimit == true && s.creditLimit <= 0) return false;
  if (hasDiscount == true && s.discountPercentage <= 0) return false;
  return true;
}
