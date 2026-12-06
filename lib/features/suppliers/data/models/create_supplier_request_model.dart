// lib/features/suppliers/data/models/create_supplier_request_model.dart
import 'package:json_annotation/json_annotation.dart';
import '../../domain/usecases/create_supplier_usecase.dart';
import '../../domain/entities/supplier.dart';

part 'create_supplier_request_model.g.dart';

@JsonSerializable()
class CreateSupplierRequestModel {
  final String name;
  final String? code;
  final String documentType;
  final String documentNumber;
  final String? contactPerson;
  final String? email;
  final String? phone;
  final String? mobile;
  final String? address;
  final String? city;
  final String? state;
  final String? country;
  final String? postalCode;
  final String? website;
  final String? status;
  final String? currency;
  final int? paymentTermsDays;
  final double? creditLimit;
  final double? discountPercentage;
  final String? notes;
  final Map<String, dynamic>? metadata;

  const CreateSupplierRequestModel({
    required this.name,
    this.code,
    required this.documentType,
    required this.documentNumber,
    this.contactPerson,
    this.email,
    this.phone,
    this.mobile,
    this.address,
    this.city,
    this.state,
    this.country,
    this.postalCode,
    this.website,
    this.status,
    this.currency,
    this.paymentTermsDays,
    this.creditLimit,
    this.discountPercentage,
    this.notes,
    this.metadata,
  });

  factory CreateSupplierRequestModel.fromJson(Map<String, dynamic> json) =>
      _$CreateSupplierRequestModelFromJson(json);

  Map<String, dynamic> toJson() => _$CreateSupplierRequestModelToJson(this);

  // Constructor desde parámetros del caso de uso
  factory CreateSupplierRequestModel.fromParams(CreateSupplierParams params) {
    return CreateSupplierRequestModel(
      name: params.name,
      code: params.code,
      documentType: params.documentType.name,
      documentNumber: params.documentNumber,
      contactPerson: params.contactPerson,
      email: params.email,
      phone: params.phone,
      mobile: params.mobile,
      address: params.address,
      city: params.city,
      state: params.state,
      country: params.country,
      postalCode: params.postalCode,
      website: params.website,
      status: params.status?.name,
      currency: params.currency,
      paymentTermsDays: params.paymentTermsDays,
      creditLimit: params.creditLimit,
      discountPercentage: params.discountPercentage,
      notes: params.notes,
      metadata: params.metadata,
    );
  }

  /// Envío de un proveedor creado sin internet, armado con TODO lo que
  /// tiene guardado en el equipo. Antes la cola mandaba un mapa sin
  /// `documentType` (ni código, estado, moneda, descuento): el envío fallaba
  /// siempre y las órdenes de compra de ese proveedor quedaban atascadas.
  factory CreateSupplierRequestModel.fromSupplier(Supplier supplier) {
    String? opt(String? v) => (v == null || v.trim().isEmpty) ? null : v.trim();
    return CreateSupplierRequestModel(
      name: supplier.name,
      code: opt(supplier.code),
      documentType: supplier.documentType.name,
      documentNumber: supplier.documentNumber,
      contactPerson: opt(supplier.contactPerson),
      email: opt(supplier.email),
      phone: opt(supplier.phone),
      mobile: opt(supplier.mobile),
      address: opt(supplier.address),
      city: opt(supplier.city),
      state: opt(supplier.state),
      country: opt(supplier.country),
      postalCode: opt(supplier.postalCode),
      website: opt(supplier.website),
      status: supplier.status.name,
      currency: supplier.currency,
      paymentTermsDays: supplier.paymentTermsDays,
      creditLimit: supplier.creditLimit,
      discountPercentage: supplier.discountPercentage,
      notes: opt(supplier.notes),
      metadata: supplier.metadata,
    );
  }
}
