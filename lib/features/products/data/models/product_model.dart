import '../../domain/entities/product.dart';
import '../../domain/entities/tax_enums.dart';
import 'product_price_model.dart';
import '../../domain/services/low_stock_rule.dart';

class ProductModel {
  final String id;
  final String name;
  final String? description;
  final String sku;
  final String? barcode;
  final String type;
  final String status;
  final double stock;
  final double minStock;
  final String? unit;
  final double? weight;
  final double? length;
  final double? width;
  final double? height;
  final List<String>? images;
  final Map<String, dynamic>? metadata;
  final String categoryId;
  final String createdById;
  final List<ProductPriceModel>? prices;
  final ProductCategoryModel? category;
  final ProductCreatorModel? createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  // ========== CAMPOS PARA FACTURACIÓN ELECTRÓNICA ==========
  final String taxCategory;
  final double taxRate;
  final bool isTaxable;
  final String? taxDescription;
  final String? retentionCategory;
  final double? retentionRate;
  final bool hasRetention;
  final bool? hasExpirationTracking;
  final String? sanitaryRegistry;
  // ========== FIN CAMPOS FACTURACIÓN ELECTRÓNICA ==========

  const ProductModel({
    required this.id,
    required this.name,
    this.description,
    required this.sku,
    this.barcode,
    required this.type,
    required this.status,
    required this.stock,
    required this.minStock,
    this.unit,
    this.weight,
    this.length,
    this.width,
    this.height,
    this.images,
    this.metadata,
    required this.categoryId,
    required this.createdById,
    this.prices,
    this.category,
    this.createdBy,
    required this.createdAt,
    required this.updatedAt,
    this.taxCategory = 'NO_GRAVADO',
    this.taxRate = 0.0,
    this.isTaxable = false,
    this.taxDescription,
    this.retentionCategory,
    this.retentionRate,
    this.hasRetention = false,
    this.hasExpirationTracking,
    this.sanitaryRegistry,
  });

  factory ProductModel.fromJson(Map<String, dynamic> json) {
    try {
      return ProductModel(
        id: json['id'] as String,
        name: json['name'] as String,
        // ✅ CORRECCIÓN: Manejo seguro de campos nullable
        description: json['description'] as String?,
        sku: json['sku'] as String,
        barcode: json['barcode'] as String?,
        type: json['type'] as String,
        status: json['status'] as String,
        // ✅ CORRECCIÓN: Manejo seguro de números que pueden venir como strings
        stock: _parseDouble(json['stock']),
        minStock: _parseDouble(json['minStock']),
        unit: json['unit'] as String?,
        weight: json['weight'] != null ? _parseDouble(json['weight']) : null,
        length: json['length'] != null ? _parseDouble(json['length']) : null,
        width: json['width'] != null ? _parseDouble(json['width']) : null,
        height: json['height'] != null ? _parseDouble(json['height']) : null,
        // ✅ CORRECCIÓN: Manejo seguro de arrays que pueden venir como null
        images:
            json['images'] != null
                ? (json['images'] is List
                    ? List<String>.from(json['images'])
                    : <String>[])
                : null,
        // ✅ CORRECCIÓN: Manejo seguro de metadata
        metadata:
            json['metadata'] != null
                ? (json['metadata'] is Map
                    ? Map<String, dynamic>.from(json['metadata'])
                    : null)
                : null,
        categoryId: json['categoryId'] as String,
        createdById: json['createdById'] as String,
        // ✅ CORRECCIÓN: Manejo seguro de arrays de precios
        prices:
            json['prices'] != null
                ? (json['prices'] as List)
                    .map((price) => ProductPriceModel.fromJson(price))
                    .toList()
                : null,
        // ✅ CORRECCIÓN: Manejo seguro de objetos anidados
        category:
            json['category'] != null
                ? ProductCategoryModel.fromJson(json['category'])
                : null,
        createdBy:
            json['createdBy'] != null
                ? ProductCreatorModel.fromJson(json['createdBy'])
                : null,
        // ✅ CORRECCIÓN: Manejo seguro de fechas
        createdAt:
            json['createdAt'] != null
                ? DateTime.parse(json['createdAt'] as String)
                : DateTime.now(),
        updatedAt:
            json['updatedAt'] != null
                ? DateTime.parse(json['updatedAt'] as String)
                : DateTime.now(),
        // ✅ CAMPOS DE FACTURACIÓN ELECTRÓNICA
        // Si el dato no viene, sin IVA (nunca suponer impuesto).
        taxCategory: json['taxCategory'] as String? ?? 'NO_GRAVADO',
        taxRate: json['taxRate'] != null ? _parseDouble(json['taxRate']) : 0.0,
        isTaxable: json['isTaxable'] as bool? ?? false,
        taxDescription: json['taxDescription'] as String?,
        retentionCategory: json['retentionCategory'] as String?,
        retentionRate:
            json['retentionRate'] != null ? _parseDouble(json['retentionRate']) : null,
        hasRetention: json['hasRetention'] as bool? ?? false,
        hasExpirationTracking: json['hasExpirationTracking'] is bool
            ? json['hasExpirationTracking'] as bool
            : null,
        sanitaryRegistry: json['sanitaryRegistry'] is String
            ? json['sanitaryRegistry'] as String
            : null,
      );
    } catch (e, stackTrace) {
      rethrow;
    }
  }

  // ✅ FUNCIÓN HELPER: Parsear double de forma segura
  static double _parseDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is double) return value;
    if (value is int) return value.toDouble();
    if (value is String) {
      // Manejar números con formato "15.00" que vienen como string
      return double.tryParse(value) ?? 0.0;
    }
    return 0.0;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'description': description,
      'sku': sku,
      'barcode': barcode,
      'type': type,
      'status': status,
      'stock': stock,
      'minStock': minStock,
      'unit': unit,
      'weight': weight,
      'length': length,
      'width': width,
      'height': height,
      'images': images,
      'metadata': metadata,
      'categoryId': categoryId,
      'createdById': createdById,
      'prices': prices?.map((price) => price.toJson()).toList(),
      'category': category?.toJson(),
      'createdBy': createdBy?.toJson(),
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      // Campos de facturación electrónica
      'taxCategory': taxCategory,
      'taxRate': taxRate,
      'isTaxable': isTaxable,
      'taxDescription': taxDescription,
      'retentionCategory': retentionCategory,
      'retentionRate': retentionRate,
      'hasRetention': hasRetention,
      if (hasExpirationTracking != null)
        'hasExpirationTracking': hasExpirationTracking,
      if (sanitaryRegistry != null) 'sanitaryRegistry': sanitaryRegistry,
    };
  }

  // Conversión a entidad del dominio
  /// Regla única de stock bajo (ver low_stock_rule.dart).
  bool get isLowStock => isLowStockByRule(
        isActive: status.toLowerCase() == 'active',
        isProductType: type.toLowerCase() != 'service',
        stock: stock,
        minStock: minStock,
      );

  Product toEntity() {
    return Product(
      id: id,
      name: name,
      description: description,
      sku: sku,
      barcode: barcode,
      type: _mapStringToProductType(type),
      status: _mapStringToProductStatus(status),
      stock: stock,
      minStock: minStock,
      unit: unit,
      weight: weight,
      length: length,
      width: width,
      height: height,
      images: images,
      metadata: metadata,
      categoryId: categoryId,
      createdById: createdById,
      prices: prices?.map((price) => price.toEntity()).toList(),
      category: category?.toEntity(),
      createdBy: createdBy?.toEntity(),
      createdAt: createdAt,
      updatedAt: updatedAt,
      // Mapear campos de facturación electrónica
      taxCategory: TaxCategory.fromString(taxCategory),
      taxRate: taxRate,
      isTaxable: isTaxable,
      taxDescription: taxDescription,
      retentionCategory: RetentionCategory.fromString(retentionCategory),
      retentionRate: retentionRate,
      hasRetention: hasRetention,
      hasExpirationTracking: hasExpirationTracking,
      sanitaryRegistry: sanitaryRegistry,
    );
  }

  // Crear modelo desde entidad
  factory ProductModel.fromEntity(Product product) {
    return ProductModel(
      id: product.id,
      name: product.name,
      description: product.description,
      sku: product.sku,
      barcode: product.barcode,
      type: product.type.name,
      status: product.status.name,
      stock: product.stock,
      minStock: product.minStock,
      unit: product.unit,
      weight: product.weight,
      length: product.length,
      width: product.width,
      height: product.height,
      images: product.images,
      metadata: product.metadata,
      categoryId: product.categoryId,
      createdById: product.createdById,
      prices:
          product.prices
              ?.map((price) => ProductPriceModel.fromEntity(price))
              .toList(),
      category:
          product.category != null
              ? ProductCategoryModel.fromEntity(product.category!)
              : null,
      createdBy:
          product.createdBy != null
              ? ProductCreatorModel.fromEntity(product.createdBy!)
              : null,
      createdAt: product.createdAt,
      updatedAt: product.updatedAt,
      // Mapear campos de facturación electrónica desde enum a string
      taxCategory: product.taxCategory.value,
      taxRate: product.taxRate,
      isTaxable: product.isTaxable,
      taxDescription: product.taxDescription,
      retentionCategory: product.retentionCategory?.value,
      retentionRate: product.retentionRate,
      hasRetention: product.hasRetention,
      hasExpirationTracking: product.hasExpirationTracking,
      sanitaryRegistry: product.sanitaryRegistry,
    );
  }

  // Mappers privados
  ProductType _mapStringToProductType(String type) {
    switch (type.toLowerCase()) {
      case 'product':
        return ProductType.product;
      case 'service':
        return ProductType.service;
      default:
        return ProductType.product;
    }
  }

  ProductStatus _mapStringToProductStatus(String status) {
    switch (status.toLowerCase()) {
      case 'active':
        return ProductStatus.active;
      case 'inactive':
        return ProductStatus.inactive;
      case 'out_of_stock':
        return ProductStatus.outOfStock;
      default:
        return ProductStatus.active;
    }
  }
}

class ProductCategoryModel {
  final String id;
  final String name;
  final String slug;

  const ProductCategoryModel({
    required this.id,
    required this.name,
    required this.slug,
  });

  factory ProductCategoryModel.fromJson(Map<String, dynamic> json) {
    return ProductCategoryModel(
      id: json['id'] as String,
      name: json['name'] as String,
      slug: json['slug'] as String,
    );
  }

  Map<String, dynamic> toJson() {
    return {'id': id, 'name': name, 'slug': slug};
  }

  ProductCategory toEntity() {
    return ProductCategory(id: id, name: name, slug: slug);
  }

  factory ProductCategoryModel.fromEntity(ProductCategory category) {
    return ProductCategoryModel(
      id: category.id,
      name: category.name,
      slug: category.slug,
    );
  }
}

class ProductCreatorModel {
  final String id;
  final String firstName;
  final String lastName;
  final String fullName;

  const ProductCreatorModel({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.fullName,
  });

  factory ProductCreatorModel.fromJson(Map<String, dynamic> json) {
    return ProductCreatorModel(
      id: json['id'] as String,
      firstName: json['firstName'] as String,
      lastName: json['lastName'] as String,
      fullName: json['fullName'] as String,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'firstName': firstName,
      'lastName': lastName,
      'fullName': fullName,
    };
  }

  ProductCreator toEntity() {
    return ProductCreator(
      id: id,
      firstName: firstName,
      lastName: lastName,
      fullName: fullName,
    );
  }

  factory ProductCreatorModel.fromEntity(ProductCreator creator) {
    return ProductCreatorModel(
      id: creator.id,
      firstName: creator.firstName,
      lastName: creator.lastName,
      fullName: creator.fullName,
    );
  }
}
