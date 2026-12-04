// lib/features/purchase_orders/data/models/purchase_order_request_model.dart
import '../../../../app/core/services/business_profile_service.dart';
import 'package:json_annotation/json_annotation.dart';
import '../../domain/entities/purchase_order.dart';
import '../../domain/repositories/purchase_order_repository.dart';

part 'purchase_order_request_model.g.dart';

@JsonSerializable()
class CreatePurchaseOrderRequestModel {
  final String supplierId;
  final String? warehouseId;
  final String? expectedDeliveryDate;
  final String? currency;
  final double? taxPercentage;
  final double? shippingCost;
  final String? notes;
  final Map<String, dynamic>? metadata;
  final List<CreatePurchaseOrderItemRequestModel> items;

  // Multi-moneda (opcional). Si se envía purchaseCurrency, los 3 deben venir.
  final String? purchaseCurrency;
  final double? purchaseCurrencyAmount;
  final double? exchangeRate;

  const CreatePurchaseOrderRequestModel({
    required this.supplierId,
    this.warehouseId,
    this.expectedDeliveryDate,
    this.currency,
    this.taxPercentage,
    this.shippingCost,
    this.notes,
    this.metadata,
    required this.items,
    this.purchaseCurrency,
    this.purchaseCurrencyAmount,
    this.exchangeRate,
  });

  factory CreatePurchaseOrderRequestModel.fromJson(Map<String, dynamic> json) =>
      _$CreatePurchaseOrderRequestModelFromJson(json);

  Map<String, dynamic> toJson() {
    // Build JSON manually to only include what the backend DTO accepts
    final Map<String, dynamic> json = {
      'supplierId': supplierId,
      'items': items.map((item) => item.toJson()).toList(),
    };

    // Only add optional fields if they have values
    if (warehouseId != null) json['warehouseId'] = warehouseId;
    if (expectedDeliveryDate != null) json['expectedDeliveryDate'] = expectedDeliveryDate;
    if (currency != null) json['currency'] = currency;
    if (taxPercentage != null) json['taxPercentage'] = taxPercentage;
    if (shippingCost != null) json['shippingCost'] = shippingCost;
    if (notes != null) json['notes'] = notes;
    if (metadata != null) json['metadata'] = metadata;
    if (purchaseCurrency != null) json['purchaseCurrency'] = purchaseCurrency;
    if (purchaseCurrencyAmount != null) {
      json['purchaseCurrencyAmount'] = purchaseCurrencyAmount;
    }
    if (exchangeRate != null) json['exchangeRate'] = exchangeRate;

    return json;
  }

  factory CreatePurchaseOrderRequestModel.fromParams(CreatePurchaseOrderParams params) {
    return CreatePurchaseOrderRequestModel(
      supplierId: params.supplierId,
      expectedDeliveryDate: params.expectedDeliveryDate.toIso8601String(),
      currency: params.currency,
      items: params.items
          .map((item) => CreatePurchaseOrderItemRequestModel.fromParams(item))
          .toList(),
      notes: params.notes,
      metadata: {
        'priority': params.priority.name,
        'orderDate': params.orderDate.toIso8601String(),
        'internalNotes': params.internalNotes,
        'deliveryAddress': params.deliveryAddress,
        'contactPerson': params.contactPerson,
        'contactPhone': params.contactPhone,
        'contactEmail': params.contactEmail,
        'attachments': params.attachments,
      },
      purchaseCurrency: params.purchaseCurrency,
      purchaseCurrencyAmount: params.purchaseCurrencyAmount,
      exchangeRate: params.exchangeRate,
    );
  }
}

@JsonSerializable()
class CreatePurchaseOrderItemRequestModel {
  final String productId;
  final int lineNumber;
  final int quantity;
  final double unitCost;
  final double? taxPercentage;
  final double? discountPercentage;
  final String? expectedDate;
  final String? notes;
  final Map<String, dynamic>? metadata;

  const CreatePurchaseOrderItemRequestModel({
    required this.productId,
    required this.lineNumber,
    required this.quantity,
    required this.unitCost,
    this.taxPercentage,
    this.discountPercentage,
    this.expectedDate,
    this.notes,
    this.metadata,
  });

  factory CreatePurchaseOrderItemRequestModel.fromJson(Map<String, dynamic> json) =>
      _$CreatePurchaseOrderItemRequestModelFromJson(json);

  Map<String, dynamic> toJson() => _$CreatePurchaseOrderItemRequestModelToJson(this);

  factory CreatePurchaseOrderItemRequestModel.fromParams(CreatePurchaseOrderItemParams params) {
    return CreatePurchaseOrderItemRequestModel(
      productId: params.productId,
      lineNumber: params.lineNumber ?? 1,
      quantity: params.quantity,
      unitCost: params.unitPrice,
      taxPercentage: params.taxPercentage > 0 ? params.taxPercentage : null,
      discountPercentage: params.discountPercentage > 0 ? params.discountPercentage : null,
      notes: params.notes,
    );
  }
}

@JsonSerializable()
class UpdatePurchaseOrderRequestModel {
  // Solo campos permitidos por el backend DTO
  final String? supplierId;
  final String? warehouseId;
  final String? expectedDeliveryDate;
  final String? status;
  final String? currency;
  final double? taxPercentage;
  final double? shippingCost;
  final String? notes;
  final Map<String, dynamic>? metadata;
  final List<UpdatePurchaseOrderItemRequestModel>? items;

  // Multi-moneda (opcional). Si los 3 vienen, el backend actualiza la
  // trazabilidad en moneda extranjera de la PO.
  final String? purchaseCurrency;
  final double? purchaseCurrencyAmount;
  final double? exchangeRate;

  const UpdatePurchaseOrderRequestModel({
    this.supplierId,
    this.warehouseId,
    this.expectedDeliveryDate,
    this.status,
    this.currency,
    this.taxPercentage,
    this.shippingCost,
    this.notes,
    this.metadata,
    this.items,
    this.purchaseCurrency,
    this.purchaseCurrencyAmount,
    this.exchangeRate,
  });

  factory UpdatePurchaseOrderRequestModel.fromJson(Map<String, dynamic> json) =>
      _$UpdatePurchaseOrderRequestModelFromJson(json);

  Map<String, dynamic> toJson() {
    // Build JSON manually to only include what the backend DTO accepts
    final Map<String, dynamic> json = {};

    if (supplierId != null) json['supplierId'] = supplierId;
    if (warehouseId != null) json['warehouseId'] = warehouseId;
    if (expectedDeliveryDate != null) json['expectedDeliveryDate'] = expectedDeliveryDate;
    if (status != null) json['status'] = status;
    if (currency != null) json['currency'] = currency;
    if (taxPercentage != null) json['taxPercentage'] = taxPercentage;
    if (shippingCost != null) json['shippingCost'] = shippingCost;
    if (notes != null) json['notes'] = notes;
    if (metadata != null) json['metadata'] = metadata;
    if (items != null) json['items'] = items!.map((item) => item.toJson()).toList();
    if (purchaseCurrency != null) json['purchaseCurrency'] = purchaseCurrency;
    if (purchaseCurrencyAmount != null) {
      json['purchaseCurrencyAmount'] = purchaseCurrencyAmount;
    }
    if (exchangeRate != null) json['exchangeRate'] = exchangeRate;

    return json;
  }

  factory UpdatePurchaseOrderRequestModel.fromParams(UpdatePurchaseOrderParams params) {
    // Build metadata only if there are actual values (avoid sending empty {})
    final metadataMap = <String, dynamic>{
      if (params.priority != null) 'priority': params.priority!.name,
      if (params.orderDate != null) 'orderDate': params.orderDate!.toIso8601String(),
      if (params.deliveredDate != null) 'deliveredDate': params.deliveredDate!.toIso8601String(),
      if (params.internalNotes != null) 'internalNotes': params.internalNotes,
      if (params.deliveryAddress != null) 'deliveryAddress': params.deliveryAddress,
      if (params.contactPerson != null) 'contactPerson': params.contactPerson,
      if (params.contactPhone != null) 'contactPhone': params.contactPhone,
      if (params.contactEmail != null) 'contactEmail': params.contactEmail,
      if (params.attachments != null) 'attachments': params.attachments,
    };

    return UpdatePurchaseOrderRequestModel(
      supplierId: params.supplierId,
      expectedDeliveryDate: params.expectedDeliveryDate?.toIso8601String(),
      status: params.status != null ? _statusToBackend(params.status!) : null,
      currency: params.currency,
      notes: params.notes,
      items: params.items
          ?.map((item) => UpdatePurchaseOrderItemRequestModel.fromParams(item))
          .toList(),
      // Only include metadata if it has actual values
      metadata: metadataMap.isNotEmpty ? metadataMap : null,
      purchaseCurrency: params.purchaseCurrency,
      purchaseCurrencyAmount: params.purchaseCurrencyAmount,
      exchangeRate: params.exchangeRate,
    );
  }

  /// Convierte enum de status a formato backend (snake_case)
  /// Backend usa: draft, pending, approved, sent, partially_received, received, cancelled, closed
  /// Dart .name produce: partiallyReceived (camelCase) — incorrecto para backend
  static String _statusToBackend(PurchaseOrderStatus status) {
    switch (status) {
      case PurchaseOrderStatus.partiallyReceived:
        return 'partially_received';
      default:
        return status.name; // draft, pending, approved, sent, received, cancelled
    }
  }
}

@JsonSerializable()
class UpdatePurchaseOrderItemRequestModel {
  final String? id;
  final String productId; // camelCase como espera el backend
  final int quantity;
  final int? receivedQuantity; // camelCase como espera el backend
  final double unitCost; // cambiar de unitPrice a unitCost
  final double discountPercentage; // camelCase como espera el backend
  final double taxPercentage; // camelCase como espera el backend
  final String? notes;

  const UpdatePurchaseOrderItemRequestModel({
    this.id,
    required this.productId,
    required this.quantity,
    this.receivedQuantity,
    required this.unitCost,
    required this.discountPercentage,
    required this.taxPercentage,
    this.notes,
  });

  factory UpdatePurchaseOrderItemRequestModel.fromJson(Map<String, dynamic> json) =>
      _$UpdatePurchaseOrderItemRequestModelFromJson(json);

  Map<String, dynamic> toJson() {
    // Custom toJson to omit null fields (generated version sends id: null which
    // causes backend to treat existing items as NEW, duplicating them)
    final Map<String, dynamic> json = {
      'productId': productId,
      'quantity': quantity,
      'unitCost': unitCost,
      'discountPercentage': discountPercentage,
      'taxPercentage': taxPercentage,
    };
    if (id != null && id!.isNotEmpty && !id!.startsWith('item_offline_')) json['id'] = id;
    if (receivedQuantity != null) json['receivedQuantity'] = receivedQuantity;
    if (notes != null) json['notes'] = notes;
    return json;
  }

  factory UpdatePurchaseOrderItemRequestModel.fromParams(UpdatePurchaseOrderItemParams params) {
    return UpdatePurchaseOrderItemRequestModel(
      id: params.id,
      productId: params.productId,
      quantity: params.quantity,
      receivedQuantity: params.receivedQuantity,
      unitCost: params.unitPrice, // mapear unitPrice a unitCost
      discountPercentage: params.discountPercentage,
      taxPercentage: params.taxPercentage,
      notes: params.notes,
    );
  }
}

@JsonSerializable()
class ReceivePurchaseOrderRequestModel {
  @JsonKey(name: 'receivedItems')
  final List<ReceivePurchaseOrderItemRequestModel> receivedItems;
  final String? receivedDate;
  final String? notes;

  // Farmacia: factura del proveedor. No pasan por el código generado: solo
  // se envían desde [toJson] y solo si el negocio es farmacia.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final String? supplierInvoiceNumber;
  @JsonKey(includeFromJson: false, includeToJson: false)
  final String? supplierInvoiceDate;

  const ReceivePurchaseOrderRequestModel({
    required this.receivedItems,
    this.receivedDate,
    this.notes,
    this.supplierInvoiceNumber,
    this.supplierInvoiceDate,
  });

  factory ReceivePurchaseOrderRequestModel.fromJson(Map<String, dynamic> json) =>
      _$ReceivePurchaseOrderRequestModelFromJson(json);

  /// Único punto por donde sale una recepción hacia el servidor (en línea y
  /// al reenviar la cola). En un negocio general el cuerpo es exactamente el
  /// de siempre: los campos de farmacia solo se agregan si el perfil está
  /// encendido Y tienen valor, así que también se quitan si el perfil se
  /// apagó con recepciones en cola.
  Map<String, dynamic> toJson() {
    final json = _$ReceivePurchaseOrderRequestModelToJson(this);
    if (!BusinessProfileService.isPharmacy) return json;
    if (supplierInvoiceNumber != null) {
      json['supplierInvoiceNumber'] = supplierInvoiceNumber;
    }
    if (supplierInvoiceDate != null) {
      json['supplierInvoiceDate'] = supplierInvoiceDate;
    }
    return json;
  }

  factory ReceivePurchaseOrderRequestModel.fromParams(ReceivePurchaseOrderParams params) {
    return ReceivePurchaseOrderRequestModel(
      receivedItems: params.items
          .map((item) => ReceivePurchaseOrderItemRequestModel.fromParams(item))
          .toList(),
      receivedDate: params.receivedDate?.toIso8601String(),
      notes: params.notes,
      supplierInvoiceNumber: params.supplierInvoiceNumber,
      supplierInvoiceDate: params.supplierInvoiceDate,
    );
  }
}

@JsonSerializable()
class ReceivePurchaseOrderItemRequestModel {
  final String purchaseOrderItemId;
  final double receivedQuantity;
  final double? actualUnitCost;
  final String? supplierLotNumber;
  final String? expirationDate;
  final String? notes;

  // Farmacia: registro INVIMA del lote. Solo sale desde [toJson] y solo si
  // el negocio es farmacia.
  @JsonKey(includeFromJson: false, includeToJson: false)
  final String? sanitaryRegistry;

  const ReceivePurchaseOrderItemRequestModel({
    required this.purchaseOrderItemId,
    required this.receivedQuantity,
    this.actualUnitCost,
    this.supplierLotNumber,
    this.expirationDate,
    this.notes,
    this.sanitaryRegistry,
  });

  factory ReceivePurchaseOrderItemRequestModel.fromJson(Map<String, dynamic> json) =>
      _$ReceivePurchaseOrderItemRequestModelFromJson(json);

  Map<String, dynamic> toJson() {
    final json = _$ReceivePurchaseOrderItemRequestModelToJson(this);
    if (sanitaryRegistry != null && BusinessProfileService.isPharmacy) {
      json['sanitaryRegistry'] = sanitaryRegistry;
    }
    return json;
  }

  factory ReceivePurchaseOrderItemRequestModel.fromParams(ReceivePurchaseOrderItemParams params) {
    return ReceivePurchaseOrderItemRequestModel(
      purchaseOrderItemId: params.itemId,
      receivedQuantity: params.receivedQuantity.toDouble(),
      actualUnitCost: params.actualUnitCost,
      supplierLotNumber: params.supplierLotNumber,
      expirationDate: params.expirationDate,
      notes: params.notes,
      sanitaryRegistry: params.sanitaryRegistry,
    );
  }
}