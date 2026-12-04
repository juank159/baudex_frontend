// lib/features/inventory/data/pharmacy_expiry_reader.dart
//
// Lee de la base del equipo (Isar) los lotes con todo lo que necesita la
// lista de cuarentena y el reporte de auditoría: lote → producto, y
// lote → orden de compra → proveedor. No usa la red: funciona sin internet.
import 'package:isar/isar.dart';

import '../../products/data/models/isar/isar_product.dart';
import '../../purchase_orders/data/models/isar/isar_purchase_order.dart';
import '../../suppliers/data/models/isar/isar_supplier.dart';
import '../domain/rules/pharmacy_expiry_rows.dart';
import 'models/isar/isar_inventory_batch.dart';

String? _blankToNull(String? text) =>
    (text == null || text.trim().isEmpty) ? null : text.trim();

/// Todos los lotes del negocio (o solo los de [productId]).
Future<List<PharmacyExpiryRow>> readPharmacyExpiryRows(
  Isar isar, {
  String? productId,
}) async {
  final List<IsarInventoryBatch> batches = productId == null
      ? await isar.isarInventoryBatchs.filter().deletedAtIsNull().findAll()
      : await isar.isarInventoryBatchs
          .where()
          .productIdEqualTo(productId)
          .filter()
          .deletedAtIsNull()
          .findAll();
  if (batches.isEmpty) return const [];

  // Productos, órdenes y proveedores: una lectura por conjunto, por id.
  final productIds = {for (final b in batches) b.productId}.toList();
  final products = <String, IsarProduct>{};
  final foundProducts = await isar.isarProducts.getAllByServerId(productIds);
  for (final product in foundProducts) {
    if (product != null) products[product.serverId] = product;
  }

  final orderIds = {
    for (final b in batches)
      if (b.purchaseOrderId != null && b.purchaseOrderId!.isNotEmpty)
        b.purchaseOrderId!,
  }.toList();
  final orders = <String, IsarPurchaseOrder>{};
  if (orderIds.isNotEmpty) {
    final found = await isar.isarPurchaseOrders.getAllByServerId(orderIds);
    for (final order in found) {
      if (order != null) orders[order.serverId] = order;
    }
  }

  final supplierIds = {
    for (final b in batches)
      if (b.supplierId != null && b.supplierId!.isNotEmpty) b.supplierId!,
    for (final o in orders.values)
      if (o.supplierId != null && o.supplierId!.isNotEmpty) o.supplierId!,
  }.toList();
  final suppliers = <String, IsarSupplier>{};
  if (supplierIds.isNotEmpty) {
    final found = await isar.isarSuppliers.getAllByServerId(supplierIds);
    for (final supplier in found) {
      if (supplier != null) suppliers[supplier.serverId] = supplier;
    }
  }

  return [
    for (final batch in batches)
      () {
        final product = products[batch.productId];
        final order = batch.purchaseOrderId == null
            ? null
            : orders[batch.purchaseOrderId!];
        final supplier = suppliers[order?.supplierId ?? batch.supplierId];
        final lotRegistry = _blankToNull(batch.sanitaryRegistry);
        final productRegistry = _blankToNull(product?.sanitaryRegistry);
        // 'Proveedor Principal' es el relleno que pone la descarga cuando
        // el servidor no manda proveedor: no es un nombre real.
        final batchSupplier = _blankToNull(batch.supplierName);
        return PharmacyExpiryRow(
          batchId: batch.serverId,
          productId: batch.productId,
          productName: product?.name ?? batch.productName,
          sku: product?.sku ?? batch.productSku,
          supplierLotNumber: _blankToNull(batch.supplierLotNumber),
          batchNumber: batch.batchNumber,
          sanitaryRegistry: lotRegistry ?? productRegistry,
          sanitaryRegistryFromProduct:
              lotRegistry == null && productRegistry != null,
          expirationDate: batch.expiryDate,
          status: batch.status.name,
          originalQuantity: batch.originalQty,
          currentQuantity: batch.currentQty,
          supplierName: _blankToNull(supplier?.name) ??
              _blankToNull(order?.supplierName) ??
              (batchSupplier == 'Proveedor Principal' ? null : batchSupplier),
          supplierNit: _blankToNull(supplier?.documentNumber),
          // La factura es la DEL LOTE (una orden recibida en dos entregas
          // tiene dos facturas); solo si el lote no la tiene, la de la orden.
          supplierInvoiceNumber: _blankToNull(batch.supplierInvoiceNumber) ??
              _blankToNull(order?.supplierInvoiceNumber),
          supplierInvoiceDate:
              batch.supplierInvoiceDate ?? order?.supplierInvoiceDate,
          entryDate: batch.entryDate,
          warehouseId: _blankToNull(batch.warehouseId),
        );
      }(),
  ];
}
