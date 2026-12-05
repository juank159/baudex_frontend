// lib/features/products/domain/entities/product.dart - CORRECCIÓN FINAL
import 'package:equatable/equatable.dart';
import 'product_price.dart';
import 'tax_enums.dart';
import '../services/low_stock_rule.dart';

enum ProductStatus { active, inactive, outOfStock }

enum ProductType { product, service }

class Product extends Equatable {
  final String id;
  final String name;
  final String? description;
  final String sku;
  final String? barcode;
  final ProductType type;
  final ProductStatus status;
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
  final List<ProductPrice>? prices;
  final ProductCategory? category;
  final ProductCreator? createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  // ========== CAMPOS PARA FACTURACIÓN ELECTRÓNICA ==========
  final TaxCategory taxCategory;
  final double taxRate;
  final bool isTaxable;
  final String? taxDescription;
  final RetentionCategory? retentionCategory;
  final double? retentionRate;
  final bool hasRetention;

  /// Farmacia: exige lote y vencimiento al recibirlo; registro INVIMA.
  final bool? hasExpirationTracking;
  final String? sanitaryRegistry;
  // ========== FIN CAMPOS FACTURACIÓN ELECTRÓNICA ==========

  const Product({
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
    // Campos de facturación electrónica
    // Sin IVA por defecto: el POS no maneja impuestos salvo que el producto
    // se configure explícitamente como gravado.
    this.taxCategory = TaxCategory.noGravado,
    this.taxRate = 0.0,
    this.isTaxable = false,
    this.taxDescription,
    this.retentionCategory,
    this.retentionRate,
    this.hasRetention = false,
    this.hasExpirationTracking,
    this.sanitaryRegistry,
  });

  @override
  List<Object?> get props => [
    id,
    name,
    description,
    sku,
    barcode,
    type,
    status,
    stock,
    minStock,
    unit,
    weight,
    length,
    width,
    height,
    images,
    metadata,
    categoryId,
    createdById,
    prices,
    category,
    createdBy,
    createdAt,
    updatedAt,
    taxCategory,
    taxRate,
    isTaxable,
    taxDescription,
    retentionCategory,
    retentionRate,
    hasRetention,
    hasExpirationTracking,
    sanitaryRegistry,
  ];

  // ✅ GETTERS CORREGIDOS - SOLUCIÓN FINAL
  bool get isActive => status == ProductStatus.active;
  bool get isInStock => stock > 0 && status != ProductStatus.outOfStock;

  // Regla única de stock bajo (igual al servidor): activo, tipo producto,
  // mínimo configurado (> 0) y stock <= mínimo (los agotados cuentan).
  bool get isLowStock => isLowStockByRule(
        isActive: status == ProductStatus.active,
        isProductType: type == ProductType.product,
        stock: stock,
        minStock: minStock,
      );

  String? get primaryImage => images?.isNotEmpty == true ? images!.first : null;

  // Métodos de utilidad
  ProductPrice? getPriceByType(PriceType priceType) {
    return prices
        ?.where((price) => price.type == priceType && price.isActive)
        .firstOrNull;
  }

  ProductPrice? get defaultPrice {
    return getPriceByType(PriceType.price1) ??
        prices?.where((price) => price.isActive).firstOrNull;
  }

  double? get costPrice {
    return getPriceByType(PriceType.cost)?.finalAmount;
  }

  double? get sellingPrice {
    return defaultPrice?.finalAmount;
  }

  bool hasValidPrice() {
    return prices?.any((price) => price.isActive) == true;
  }

  bool canBeSold() {
    return isActive && isInStock && hasValidPrice();
  }

  // Método para copyWith
  Product copyWith({
    String? id,
    String? name,
    String? description,
    String? sku,
    String? barcode,
    ProductType? type,
    ProductStatus? status,
    double? stock,
    double? minStock,
    String? unit,
    double? weight,
    double? length,
    double? width,
    double? height,
    List<String>? images,
    Map<String, dynamic>? metadata,
    String? categoryId,
    String? createdById,
    List<ProductPrice>? prices,
    ProductCategory? category,
    ProductCreator? createdBy,
    DateTime? createdAt,
    DateTime? updatedAt,
    TaxCategory? taxCategory,
    double? taxRate,
    bool? isTaxable,
    String? taxDescription,
    RetentionCategory? retentionCategory,
    double? retentionRate,
    bool? hasRetention,
    bool? hasExpirationTracking,
    String? sanitaryRegistry,
  }) {
    return Product(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      sku: sku ?? this.sku,
      barcode: barcode ?? this.barcode,
      type: type ?? this.type,
      status: status ?? this.status,
      stock: stock ?? this.stock,
      minStock: minStock ?? this.minStock,
      unit: unit ?? this.unit,
      weight: weight ?? this.weight,
      length: length ?? this.length,
      width: width ?? this.width,
      height: height ?? this.height,
      images: images ?? this.images,
      metadata: metadata ?? this.metadata,
      categoryId: categoryId ?? this.categoryId,
      createdById: createdById ?? this.createdById,
      prices: prices ?? this.prices,
      category: category ?? this.category,
      createdBy: createdBy ?? this.createdBy,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      taxCategory: taxCategory ?? this.taxCategory,
      taxRate: taxRate ?? this.taxRate,
      isTaxable: isTaxable ?? this.isTaxable,
      taxDescription: taxDescription ?? this.taxDescription,
      retentionCategory: retentionCategory ?? this.retentionCategory,
      retentionRate: retentionRate ?? this.retentionRate,
      hasRetention: hasRetention ?? this.hasRetention,
      hasExpirationTracking:
          hasExpirationTracking ?? this.hasExpirationTracking,
      sanitaryRegistry: sanitaryRegistry ?? this.sanitaryRegistry,
    );
  }

  // ✅ MÉTODO DE DEBUG PARA VERIFICAR CÁLCULOS
  void debugStock() {
  }
}

// Entidades relacionadas
class ProductCategory extends Equatable {
  final String id;
  final String name;
  final String slug;

  const ProductCategory({
    required this.id,
    required this.name,
    required this.slug,
  });

  @override
  List<Object> get props => [id, name, slug];
}

class ProductCreator extends Equatable {
  final String id;
  final String firstName;
  final String lastName;
  final String fullName;

  const ProductCreator({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.fullName,
  });

  @override
  List<Object> get props => [id, firstName, lastName, fullName];
}
