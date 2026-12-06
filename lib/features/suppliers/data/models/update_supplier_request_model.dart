// lib/features/suppliers/data/models/update_supplier_request_model.dart
import 'package:json_annotation/json_annotation.dart';
import '../../domain/usecases/update_supplier_usecase.dart';
import '../../domain/rules/supplier_edit_rules.dart';

part 'update_supplier_request_model.g.dart';

@JsonSerializable()
class UpdateSupplierRequestModel {
  final String? name;
  final String? code;
  final String? documentType;
  final String? documentNumber;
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

  const UpdateSupplierRequestModel({
    this.name,
    this.code,
    this.documentType,
    this.documentNumber,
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

  factory UpdateSupplierRequestModel.fromJson(Map<String, dynamic> json) =>
      _$UpdateSupplierRequestModelFromJson(json);

  /// Solo lo que cambió. Un campo opcional que llega vacío ('') es un dato
  /// que el usuario borró: se manda `null` explícito para que se borre.
  Map<String, dynamic> toJson() => supplierUpdateBody({
        'name': name,
        'code': code,
        'documentType': documentType,
        'documentNumber': documentNumber,
        'contactPerson': contactPerson,
        'email': email,
        'phone': phone,
        'mobile': mobile,
        'address': address,
        'city': city,
        'state': state,
        'country': country,
        'postalCode': postalCode,
        'website': website,
        'status': status,
        'currency': currency,
        'paymentTermsDays': paymentTermsDays,
        'creditLimit': creditLimit,
        'discountPercentage': discountPercentage,
        'notes': notes,
        'metadata': metadata,
      });

  // Constructor desde parámetros del caso de uso
  factory UpdateSupplierRequestModel.fromParams(UpdateSupplierParams params) {
    return UpdateSupplierRequestModel(
      name: params.name,
      code: params.code,
      documentType: params.documentType?.name,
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
}
