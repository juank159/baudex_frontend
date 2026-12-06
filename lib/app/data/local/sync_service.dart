import 'sync/purchase_order_receive_mapper.dart';
import 'package:baudex_desktop/app/core/session/user_activity.dart';
import 'package:baudex_desktop/app/core/diagnostics/startup_trace.dart';
import 'package:baudex_desktop/app/core/session/session_gate.dart';
import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart' show Colors, Icon, Icons;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:isar/isar.dart';
import '../../core/network/network_info.dart';
import '../../core/network/dio_client.dart';
import '../../core/storage/secure_storage_service.dart';
import 'isar_database.dart';
import 'sync_queue.dart';
import 'sync_event_log.dart';
import 'sync_event_log_service.dart';
import 'sync_config.dart';
import 'sync_failure_policy.dart';
import 'sync_lock.dart';
import '../../../features/auth/presentation/controllers/auth_controller.dart';
import '../../core/errors/exceptions.dart';
import '../../core/errors/server_rejection.dart';
import '../../core/theme/futuristic_notifications.dart';
import '../../core/services/business_profile_service.dart';
import '../../../features/cash_register/data/datasources/cash_register_remote_datasource.dart';
import '../../../features/cash_register/presentation/controllers/cash_register_controller.dart';
import '../../core/network/api_interceptor.dart';
import '../../core/services/idempotency_service.dart';
import '../../core/services/conflict_resolution_service.dart';
import '../../core/utils/app_logger.dart';
import '../../shared/widgets/subscription_error_dialog.dart';
import '../../shared/services/subscription_alert_service.dart';
import '../../../features/subscriptions/domain/entities/subscription.dart'
    show SubscriptionAlertLevel;

// Products
import '../../../features/products/data/datasources/product_remote_datasource.dart';
import '../../../features/products/data/sync/queued_product_request.dart';
import 'sync_enum_parse.dart';
import '../../../features/products/data/repositories/product_offline_repository.dart';
import '../../../features/products/data/models/isar/isar_product.dart';
import '../../../features/products/domain/services/product_deletion_rules.dart';

// Product Presentations
import '../../../features/products/data/datasources/product_presentation_remote_datasource.dart';
import '../../../features/products/data/models/create_product_presentation_request_model.dart';
import '../../../features/products/data/models/update_product_presentation_request_model.dart';
import '../../../features/products/data/models/isar/isar_product_presentation.dart';
import '../../../features/products/data/models/register_product_waste_request_model.dart';

// Categories
import '../../../features/categories/data/datasources/category_remote_datasource.dart';
import '../../../features/categories/data/datasources/category_local_datasource.dart';
import '../../../features/categories/data/models/create_category_request_model.dart';
import '../../../features/categories/data/models/update_category_request_model.dart';
import '../../../features/categories/data/models/isar/isar_category.dart';
import '../../../features/categories/domain/entities/category.dart';
import '../../../features/categories/data/repositories/category_offline_repository.dart'; // ⭐ FASE 1 - Problema 3

// Customers
import '../../../features/customers/data/datasources/customer_remote_datasource.dart';
import '../../../features/customers/data/models/customer_model.dart';
import '../../../features/customers/data/final_consumer_resolver.dart';
import '../../../features/customers/data/models/create_customer_request_model.dart';
import '../../../features/customers/data/models/update_customer_request_model.dart';
import '../../../features/customers/data/models/isar/isar_customer.dart';
import '../../../features/customers/data/repositories/customer_offline_repository.dart'; // ⭐ FASE 1 - Problema 3

// Suppliers
import '../../../features/suppliers/data/datasources/supplier_remote_datasource.dart';
import '../../../features/suppliers/data/models/create_supplier_request_model.dart';
import '../../../features/suppliers/data/models/update_supplier_request_model.dart';
import '../../../features/suppliers/data/models/isar/isar_supplier.dart';
import '../../../features/suppliers/data/repositories/supplier_offline_repository.dart'; // ⭐ FASE 1 - Problema 3

// Expenses
import '../../../features/expenses/data/datasources/expense_remote_datasource.dart';
import '../../../features/expenses/data/datasources/expense_local_datasource.dart';
import '../../../features/expenses/data/models/create_expense_request_model.dart';
import '../../../features/expenses/data/models/update_expense_request_model.dart';
import '../../../features/expenses/data/models/create_expense_category_request_model.dart';
import '../../../features/expenses/data/models/isar/isar_expense.dart';
import '../../../features/expenses/domain/entities/expense.dart';
import '../../../features/expenses/data/repositories/expense_offline_repository.dart'; // ⭐ FASE 1 - Problema 3

// Bank Accounts
import '../../../features/bank_accounts/data/datasources/bank_account_remote_datasource.dart';
import '../../../features/bank_accounts/data/models/bank_account_model.dart';
import '../../../features/bank_accounts/data/models/isar/isar_bank_account.dart';
import '../../../features/bank_accounts/data/models/isar/isar_bank_account_movement.dart';
import '../../../features/bank_accounts/data/repositories/bank_account_offline_repository.dart'; // ⭐ FASE 1 - Problema 3
import '../../../features/bank_accounts/domain/entities/bank_account_movement.dart';

// User Preferences
import '../../../features/settings/presentation/controllers/user_preferences_controller.dart';

// Invoices
import '../../../features/invoices/data/datasources/invoice_remote_datasource.dart';
import '../../../features/invoices/data/models/add_payment_request_model.dart';
import '../../../features/invoices/data/models/invoice_model.dart';
import '../../../features/inventory/domain/repositories/inventory_repository.dart';
import '../../../features/inventory/data/datasources/inventory_local_datasource.dart';
import '../../../features/invoices/data/models/create_invoice_request_model.dart';
import '../../../features/invoices/data/models/update_invoice_request_model.dart';
import '../../../features/invoices/data/models/invoice_item_model.dart';
import '../../../features/invoices/data/models/isar/isar_invoice.dart';
import '../../../features/invoices/domain/entities/invoice.dart' show InvoiceStatus;
import 'enums/isar_enums.dart' show IsarInvoiceStatus;
import '../../../features/invoices/data/repositories/invoice_offline_repository.dart'; // ⭐ FASE 1 - Problema 3

// Purchase Orders
import '../../../features/purchase_orders/data/datasources/purchase_order_remote_datasource.dart';
import '../../../features/purchase_orders/domain/entities/purchase_order.dart';
import '../../../features/purchase_orders/domain/repositories/purchase_order_repository.dart';
import '../../../features/purchase_orders/data/models/isar/isar_purchase_order.dart';
import '../../../features/purchase_orders/data/models/isar/isar_purchase_order_item.dart';
// PurchaseOrderOfflineRepository ya no se usa aquí - lectura directa de ISAR en sync handler

// Inventory
import '../../../features/inventory/data/datasources/inventory_remote_datasource.dart';
import '../../../features/inventory/data/inventory_adjustment_payload.dart';
import '../../../features/inventory/domain/inventory_adjust_permission.dart';
import '../../../features/inventory/data/models/inventory_movement_model.dart';
import '../../../features/inventory/data/models/isar/isar_inventory_movement.dart';
import '../../../features/inventory/data/models/isar/isar_inventory_batch.dart';
import '../../../features/inventory/data/models/inventory_batch_model.dart';
import '../../../features/inventory/data/repositories/inventory_offline_repository.dart'; // ⭐ FASE 1 - Problema 3

// Credit Notes
import '../../../features/credit_notes/data/datasources/credit_note_remote_datasource.dart';
import '../../../features/credit_notes/data/models/credit_note_model.dart';
import '../../../features/credit_notes/data/models/credit_note_item_model.dart';
import '../../../features/credit_notes/data/models/isar/isar_credit_note.dart';
import '../../../features/credit_notes/data/repositories/credit_note_offline_repository.dart'; // ⭐ FASE 1 - Problema 3

// Customer Credits
import '../../../features/customer_credits/data/datasources/customer_credit_remote_datasource.dart';
import '../../../features/customer_credits/data/models/customer_credit_model.dart';
import '../../../features/customer_credits/data/models/isar/isar_customer_credit.dart';
import '../../../features/customer_credits/domain/entities/customer_credit.dart';
import '../../../features/customer_credits/data/repositories/customer_credit_offline_repository.dart'; // ⭐ FASE 1 - Problema 3

// Printer Settings
import '../../../features/settings/data/datasources/printer_settings_remote_datasource.dart';
import '../../../features/settings/data/models/printer_settings_model.dart';

// Settings/Organizations
import '../../../features/settings/data/datasources/organization_remote_datasource.dart';
import '../../../features/settings/data/repositories/organization_offline_repository.dart';

// Auth (User Profile)
import '../../../features/auth/data/datasources/auth_remote_datasource.dart';
import '../../../features/auth/data/datasources/auth_local_datasource.dart';
import '../../../features/auth/data/models/update_profile_request_model.dart';

// Notifications
import '../../../features/notifications/data/datasources/notification_remote_datasource.dart';
import '../../../features/notifications/data/datasources/notification_local_datasource.dart';
import '../../../features/notifications/data/notification_data_layer.dart';

// User Preferences
import '../../../features/settings/data/datasources/user_preferences_remote_datasource.dart';
import '../../../features/settings/data/datasources/user_preferences_local_datasource.dart';

// FASE 5: Pull automático al reconectar
import 'full_sync_service.dart';
import 'isar_rekey.dart';
import 'sync_refresh_policy.dart';

/// Resultado de una operación de sync individual
enum _SyncOpResult { success, failure, skipped }


/// Estados de sincronización
enum SyncState {
  idle, // Sin sincronización en progreso
  syncing, // Sincronizando actualmente
  error, // Error en sincronización
}

/// Servicio de sincronización offline-first
///
/// Responsabilidades:
/// - Detectar cambios de conectividad (WiFi, Mobile Data, None)
/// - Sincronizar automáticamente cuando vuelve internet
/// - Trackear estado de sincronización
/// - Proveer métodos para sincronización manual
class SyncService extends GetxService {
  final dynamic
  _isarDatabase; // Use dynamic to support both IsarDatabase and MockIsarDatabase
  final Connectivity _connectivity = Connectivity();

  // Guard: pausar pull periódico cuando hay formularios activos
  static int _activeFormCount = 0;
  static DateTime? _formOpenedAt;
  static void notifyFormOpened() {
    if (_activeFormCount == 0) _formOpenedAt = DateTime.now();
    _activeFormCount++;
  }
  static void notifyFormClosed() {
    if (_activeFormCount > 0) _activeFormCount--;
  }

  /// Un formulario abierto pausa la descarga automática, pero como mucho
  /// unos minutos: si una pantalla no avisa que se cerró, la descarga no
  /// queda apagada hasta reiniciar la app.
  static bool get hasActiveForm =>
      _activeFormCount > 0 &&
      _formOpenedAt != null &&
      DateTime.now().difference(_formOpenedAt!) < const Duration(minutes: 5);

  // Mapeo temp→real IDs para resolver referencias entre sesiones
  static final Map<String, String> _tempToRealIdMap = {};
  static const String _tempIdMapPrefix = 'temp_id_map_';

  // Cuando el backend responde 403 por suscripción expirada, pausamos el sync
  // completo por un rato. Evita reintentar 10 veces cada operación offline
  // (productos, facturas, etc.) y spam al backend. Se re-arma automáticamente
  // al vencer el timeout. `resetSubscriptionBlock()` debe llamarse cuando el
  // usuario renueva su plan.
  static DateTime? _subscriptionBlockedUntil;
  static bool _subscriptionDialogShown = false;
  static const Duration _subscriptionBlockDuration = Duration(minutes: 30);

  /// Llamar cuando el usuario renueva su suscripción para reanudar sync
  /// inmediatamente (en vez de esperar los 30 min del bloqueo).
  static void resetSubscriptionBlock() {
    _subscriptionBlockedUntil = null;
    _subscriptionDialogShown = false;
  }

  /// True si el sync está bloqueado por error de suscripción en curso.
  static bool get isBlockedBySubscription {
    final until = _subscriptionBlockedUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  /// Registrar mapeo de temp ID → real ID (persistido en SharedPreferences)
  static Future<void> registerTempIdMapping(String tempId, String realId) async {
    _tempToRealIdMap[tempId] = realId;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_tempIdMapPrefix$tempId', realId);
    } catch (_) {}
  }

  /// El servidor rechazó una anulación hecha sin conexión: el equipo vuelve a
  /// quedar como el servidor (la factura en su estado real, el inventario que
  /// se había devuelto se vuelve a descontar y el crédito vuelve a su estado)
  /// y se avisa. La operación se da por terminada para que no siga
  /// bloqueando la factura ni los productos.
  Future<void> _revertOfflineCancel({
    required InvoiceRemoteDataSource remoteDataSource,
    required String invoiceId,
    required String localInvoiceId,
    required Map<String, dynamic> data,
    required String reason,
  }) async {
    final isar = IsarDatabase.instance.database;
    String number = invoiceId;

    // 1. Factura como está en el servidor.
    try {
      final serverInvoice = await remoteDataSource.getInvoiceById(invoiceId);
      number = serverInvoice.number;
      final isarInv = await isar.isarInvoices
              .filter()
              .serverIdEqualTo(localInvoiceId)
              .findFirst() ??
          await isar.isarInvoices.filter().serverIdEqualTo(invoiceId).findFirst();
      if (isarInv != null) {
        isarInv.status = _mapInvoiceStatusToIsar(serverInvoice.status);
        isarInv.paidAmount = serverInvoice.paidAmount;
        isarInv.balanceDue = serverInvoice.balanceDue;
        isarInv.paymentsJson = IsarInvoice.encodePayments(serverInvoice.payments);
        isarInv.isSynced = true;
        isarInv.lastSyncAt = DateTime.now();
        await isar.writeTxn(() => isar.isarInvoices.put(isarInv));
      }
    } catch (e) {
      AppLogger.w('Anulación rechazada: no se pudo traer la factura $invoiceId: $e', tag: 'SYNC');
    }

    // 2. Volver a descontar lo que la anulación devolvió en el equipo
    //    (mismas unidades: cantidad × presentación; el lote más reciente
    //    primero, al revés de como se devolvió).
    if (data['inventoryRestored'] == true) {
      try {
        final units = <String, int>{};
        for (final item in (data['items'] as List? ?? const [])) {
          if (item is! Map) continue;
          final productId = item['productId']?.toString();
          if (productId == null || productId.isEmpty) continue;
          final qty = ((item['quantity'] as num? ?? 0) *
                  ((item['presentationFactor'] as num?) ?? 1))
              .round();
          if (qty > 0) units[productId] = (units[productId] ?? 0) + qty;
        }
        await isar.writeTxn(() async {
          for (final entry in units.entries) {
            final batches = await isar.isarInventoryBatchs
                .filter()
                .deletedAtIsNull()
                .and()
                .productIdEqualTo(entry.key)
                .findAll();
            batches.sort((a, b) => b.entryDate.compareTo(a.entryDate));
            var remaining = entry.value;
            for (final batch in batches) {
              if (remaining <= 0) break;
              final take = remaining > batch.currentQuantity
                  ? batch.currentQuantity
                  : remaining;
              if (take <= 0) continue;
              batch.consume(take, modifiedBy: 'offline_invoice_cancel_rejected');
              await isar.isarInventoryBatchs.put(batch);
              remaining -= take;
            }
            final product = await isar.isarProducts
                .filter()
                .serverIdEqualTo(entry.key)
                .findFirst();
            if (product != null) {
              final newStock = product.stock - entry.value;
              product.stock = newStock < 0 ? 0 : newStock;
              await isar.isarProducts.put(product);
            }
          }
        });
      } catch (e) {
        AppLogger.w('Anulación rechazada: no se pudo volver a descontar el inventario: $e', tag: 'SYNC');
      }
    }

    // 3. Crédito de la factura como está en el servidor.
    try {
      final credits = await isar.isarCustomerCredits
          .filter()
          .group((q) => q
              .invoiceIdEqualTo(localInvoiceId)
              .or()
              .invoiceIdEqualTo(invoiceId))
          .findAll();
      if (credits.isNotEmpty) {
        final CustomerCreditRemoteDataSource creditRemote =
            Get.isRegistered<CustomerCreditRemoteDataSource>()
                ? Get.find<CustomerCreditRemoteDataSource>()
                : CustomerCreditRemoteDataSourceImpl(dioClient: Get.find<DioClient>());
        for (final credit in credits) {
          try {
            final server = await creditRemote.getCreditById(credit.serverId);
            credit.status = IsarCreditStatus.values.firstWhere(
              (s) => s.name == server.status.name,
              orElse: () => credit.status,
            );
            credit.paidAmount = server.paidAmount;
            credit.balanceDue = server.balanceDue;
          } catch (_) {
            // Crédito provisional (aún sin id real): estado según su saldo.
            credit.status = credit.balanceDue <= 0
                ? IsarCreditStatus.paid
                : (credit.paidAmount > 0
                    ? IsarCreditStatus.partiallyPaid
                    : IsarCreditStatus.pending);
          }
          credit.updatedAt = DateTime.now();
        }
        await isar.writeTxn(() => isar.isarCustomerCredits.putAll(credits));
      }
    } catch (e) {
      AppLogger.w('Anulación rechazada: no se pudo restaurar el crédito: $e', tag: 'SYNC');
    }

    AppLogger.w('Anulación de $number rechazada por el servidor: $reason', tag: 'SYNC');
    try {
      Get.snackbar(
        'La anulación NO se aplicó',
        'La factura $number no se pudo anular en el servidor:\n$reason\n\n'
            'Se dejó como está en el servidor (inventario y crédito incluidos).',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.orange.shade800,
        colorText: Colors.white,
        icon: const Icon(Icons.info_outline, color: Colors.white),
        duration: const Duration(seconds: 30),
        isDismissible: true,
        shouldIconPulse: false,
      );
    } catch (_) {}
  }

  /// Ajuste o traslado de inventario hecho sin conexión. Lleva su clave de
  /// idempotencia: si ya se aplicó (respuesta perdida), el servidor no lo
  /// repite. Si el servidor lo RECHAZA (p. ej. stock insuficiente), el equipo
  /// vuelve al stock del servidor y se avisa.
  Future<void> _syncInventoryStockOperation(SyncOperation operation) async {
    final InventoryRemoteDataSource remote =
        Get.isRegistered<InventoryRemoteDataSource>()
            ? Get.find<InventoryRemoteDataSource>()
            : InventoryRemoteDataSourceImpl(dio: Get.find<DioClient>().dio);
    final data = Map<String, dynamic>.from(jsonDecode(operation.payload) as Map);
    final productId = await _resolveSyncedProductId(data['productId'] as String);
    data['productId'] = productId;
    for (final field in ['warehouseId', 'fromWarehouseId', 'toWarehouseId']) {
      final value = data[field] as String?;
      if (value != null) data[field] = await _resolveSyncedWarehouseId(value);
    }
    final isTransfer = operation.entityType == 'InventoryTransfer';

    try {
      if (isTransfer) {
        await remote.createTransfer({
          'items': [
            {'productId': productId, 'quantity': data['quantity']},
          ],
          'fromWarehouseId': data['fromWarehouseId'],
          'toWarehouseId': data['toWarehouseId'],
          'notes': data['notes'],
          'idempotencyKeys': [data['idempotencyKey']],
        });
      } else {
        // Solo los campos del servidor: los ajustes masivos encolados por
        // versiones anteriores traen `reason`, que el servidor rechaza (400).
        await remote.createStockAdjustment(relativeAdjustmentPayload(data));
      }
    } catch (e) {
      final failure = classifyInventoryStockFailure(e, isTransfer: isTransfer);
      if (failure == InventoryStockFailure.retry) rethrow;
      // El servidor dijo que no: se revierte en el equipo y no se reintenta.
      await _discardLocalInventoryOp(operation.entityId);
      // Baja de un lote vencido (farmacia): el lote vuelve a tener lo que
      // se le había descontado en el equipo.
      final writeOffBatchId = isTransfer ? null : adjustmentBatchId(data);
      if (writeOffBatchId != null) {
        await _restoreWrittenOffBatch(
          remote,
          productId: productId,
          batchId: writeOffBatchId,
          units: -(data['adjustmentQuantity'] as num).round(),
        );
      }
      await _refreshProductStockFromServer(productId);
      final reason = e.toString().replaceFirst('Exception: ', '');
      final adminOnly = failure == InventoryStockFailure.adminOnly;
      AppLogger.w('${isTransfer ? 'Traslado' : 'Ajuste'} rechazado por el servidor: $reason', tag: 'SYNC');
      _logEventSafe(
        severity: SyncEventSeverity.error,
        eventType: SyncEventType.pushOperation,
        operation: operation.operationType.name,
        entityType: operation.entityType,
        entityId: operation.entityId,
        message: adminOnly
            ? kAdjustRejectedAdminOnlyMessage
            : 'RECHAZADA POR EL SERVIDOR — se revirtió en el equipo',
        details: reason,
        retryCount: operation.retryCount,
      );
      if (adminOnly) {
        _noticeAdminOnlyAdjustRejected();
      } else if (writeOffBatchId != null) {
        _notifyInventoryRejected(
          'La baja del lote NO se aplicó',
          '${reasonForUser(writeOffRejectionReason(reason))}\n\n'
              'El lote quedó como estaba. Revisa Vencimientos y vuelve a '
              'darlo de baja.',
        );
      } else {
        _notifyInventoryRejected(
          isTransfer ? 'El traslado NO se aplicó' : 'El ajuste NO se aplicó',
          'El servidor lo rechazó:\n$reason\n\nEl inventario quedó como está en el servidor.',
        );
      }
      return;
    }

    // El servidor ya lo tiene: quitar los movimientos/lotes temporales (los
    // reales llegan con la descarga).
    await _discardLocalInventoryOp(operation.entityId);
    AppLogger.i('${isTransfer ? 'Traslado' : 'Ajuste'} ${operation.entityId} sincronizado', tag: 'SYNC');
  }

  /// El servidor rechazó la baja de un lote: se le devuelven al lote las
  /// unidades descontadas en el equipo y, si el servidor lo tiene, se deja
  /// tal como está allá. Nunca hace fallar la subida.
  Future<void> _restoreWrittenOffBatch(
    InventoryRemoteDataSource remote, {
    required String productId,
    required String batchId,
    required int units,
  }) async {
    try {
      final isar = IsarDatabase.instance.database;
      final local = await isar.isarInventoryBatchs
          .filter()
          .serverIdEqualTo(batchId)
          .findFirst();
      if (local == null) return;
      final back = units > local.consumedQty ? local.consumedQty : units;
      if (back > 0) {
        local.addQuantity(back, modifiedBy: 'write_off_rejected');
      }
      await isar.writeTxn(() => isar.isarInventoryBatchs.put(local));
      try {
        final server = (await remote
                .getBatches(productId: productId)
                .timeout(const Duration(seconds: 8)))
            .where((json) => json['id']?.toString() == batchId)
            .toList();
        if (server.isEmpty) return;
        final fresh = IsarInventoryBatch.fromEntity(
            InventoryBatchModel.fromJson(server.first).toEntity());
        await isar.writeTxn(
            () => isar.isarInventoryBatchs.putAllByServerId([fresh]));
      } catch (_) {
        // Sin el lote del servidor queda la cuenta del equipo, ya corregida.
      }
    } catch (e) {
      AppLogger.w('No se pudo devolver al lote $batchId lo descontado: $e', tag: 'SYNC');
    }
  }

  /// Último aviso de "solo el administrador puede ajustar": varios ajustes
  /// rechazados en la misma subida dan un solo aviso.
  DateTime? _lastAdminOnlyAdjustNoticeAt;
  static const Duration _adminOnlyAdjustNoticeWindow = Duration(minutes: 2);

  /// Pruebas: recibe los avisos de ajuste/traslado rechazado en lugar del
  /// snackbar.
  @visibleForTesting
  void Function(String title, String message)? debugOnInventoryRejectedNotice;

  /// Pruebas: sube un ajuste/traslado encolado como lo hace la cola.
  @visibleForTesting
  Future<void> debugSyncInventoryStockOperation(SyncOperation operation) =>
      _syncInventoryStockOperation(operation);

  /// Pruebas: sube un movimiento de inventario encolado como lo hace la cola.
  @visibleForTesting
  Future<void> debugSyncInventoryMovementOperation(SyncOperation operation) =>
      _syncInventoryMovementOperation(operation);

  /// "Solo el administrador puede ajustar": un solo aviso aunque haya varios
  /// ajustes encolados (ajustes de stock y movimientos tipo ajuste).
  void _noticeAdminOnlyAdjustRejected() {
    final now = DateTime.now();
    final last = _lastAdminOnlyAdjustNoticeAt;
    if (last != null && now.difference(last) <= _adminOnlyAdjustNoticeWindow) {
      return;
    }
    _lastAdminOnlyAdjustNoticeAt = now;
    _notifyInventoryRejected(
      'El ajuste NO se aplicó',
      '$kAdjustRejectedAdminOnlyMessage.\n\n'
          'El inventario quedó como está en el servidor.',
    );
  }

  void _notifyInventoryRejected(String title, String message) {
    final hook = debugOnInventoryRejectedNotice;
    if (hook != null) {
      hook(title, message);
      return;
    }
    try {
      Get.snackbar(
        title,
        message,
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.orange.shade800,
        colorText: Colors.white,
        duration: const Duration(seconds: 30),
        isDismissible: true,
      );
    } catch (_) {}
  }

  /// Movimientos y lotes temporales de un ajuste/traslado hecho sin conexión.
  Future<void> _discardLocalInventoryOp(String key) async {
    try {
      final isar = IsarDatabase.instance.database;
      await isar.writeTxn(() async {
        await isar.isarInventoryMovements.filter().serverIdStartsWith(key).deleteAll();
        await isar.isarInventoryBatchs
            .filter()
            .serverIdStartsWith('batch_offline_$key')
            .deleteAll();
      });
    } catch (e) {
      AppLogger.w('No se pudieron quitar los registros temporales de $key: $e', tag: 'SYNC');
    }
  }

  /// Deshace en este equipo un borrado hecho sin conexión que el servidor
  /// rechazó al sincronizar (proveedor con órdenes abiertas, cliente con
  /// deuda...). [restore] vuelve a dejar visible el registro local.
  Future<void> _undoRejectedDelete(
    String label,
    String id,
    String reason,
    Future<void> Function(Isar isar) restore,
  ) async {
    AppLogger.w('El servidor rechazó eliminar $label $id: $reason. Se restaura en este equipo.', tag: 'SYNC');
    try {
      await restore(IsarDatabase.instance.database);
    } catch (e) {
      AppLogger.w('No se pudo restaurar $label $id: $e', tag: 'SYNC');
    }
  }

  /// Un borrado hecho sin conexión que el servidor rechazó: se deshace en local
  /// para que este equipo muestre lo mismo que el servidor.
  Future<void> _restoreProductAfterRejectedDelete(String productId, String reason) async {
    AppLogger.w('El servidor rechazó eliminar el producto $productId: $reason. Se restaura en este equipo.', tag: 'SYNC');
    try {
      final isar = IsarDatabase.instance.database;
      final local = await isar.isarProducts.filter().serverIdEqualTo(productId).findFirst();
      if (local == null) return;
      local.deletedAt = null;
      local.markAsSynced();
      await isar.writeTxn(() => isar.isarProducts.put(local));
      await _refreshProductStockFromServer(productId);
    } catch (e) {
      AppLogger.w('No se pudo restaurar el producto $productId: $e', tag: 'SYNC');
    }
  }

  /// Stock del producto como está en el servidor.
  Future<void> _refreshProductStockFromServer(String productId) async {
    try {
      final product = await Get.find<ProductRemoteDataSource>().getProductById(productId);
      final isar = IsarDatabase.instance.database;
      final local = await isar.isarProducts.filter().serverIdEqualTo(productId).findFirst();
      if (local != null) {
        local.stock = product.stock;
        local.isSynced = true;
        local.lastSyncAt = DateTime.now();
        await isar.writeTxn(() => isar.isarProducts.put(local));
      }
    } catch (e) {
      AppLogger.w('No se pudo traer el stock de $productId: $e', tag: 'SYNC');
    }
  }

  /// Id real de un almacén (pudo crearse sin conexión).
  Future<String> _resolveSyncedWarehouseId(String warehouseId) async {
    if (!warehouseId.startsWith('warehouse_offline_')) return warehouseId;
    final mapped = await lookupTempIdMapping(warehouseId);
    if (mapped != null && mapped.isNotEmpty) return mapped;
    throw Exception('Almacén $warehouseId aún no sincronizado - reintentando después');
  }

  /// Almacén creado/editado/eliminado sin conexión.
  Future<void> _syncWarehouseOperation(SyncOperation operation) async {
    final InventoryRemoteDataSource remote =
        Get.isRegistered<InventoryRemoteDataSource>()
            ? Get.find<InventoryRemoteDataSource>()
            : InventoryRemoteDataSourceImpl(dio: Get.find<DioClient>().dio);
    final data = Map<String, dynamic>.from(jsonDecode(operation.payload) as Map);

    switch (operation.operationType) {
      case SyncOperationType.create:
        final created = await remote.createWarehouse(CreateWarehouseParams(
          name: data['name'] as String,
          code: data['code'] as String,
          description: data['description'] as String?,
          address: data['address'] as String?,
          isActive: data['isActive'] as bool? ?? true,
        ));
        final tempId = operation.entityId;
        await registerTempIdMapping(tempId, created.id);
        // Lo creado en el equipo con el id temporal pasa al real.
        try {
          final isar = IsarDatabase.instance.database;
          final batches = await isar.isarInventoryBatchs
              .filter()
              .warehouseIdEqualTo(tempId)
              .findAll();
          final movements = await isar.isarInventoryMovements
              .filter()
              .warehouseIdEqualTo(tempId)
              .findAll();
          for (final b in batches) {
            b.warehouseId = created.id;
          }
          for (final m in movements) {
            m.warehouseId = created.id;
          }
          await isar.writeTxn(() async {
            await isar.isarInventoryBatchs.putAll(batches);
            await isar.isarInventoryMovements.putAll(movements);
          });
          final localDs = Get.isRegistered<InventoryLocalDataSource>()
              ? Get.find<InventoryLocalDataSource>()
              : null;
          if (localDs != null) {
            final cached = await localDs.getCachedWarehouses();
            await localDs.cacheWarehouses([
              for (final w in cached)
                w.id == tempId ? created : w,
            ]);
          }
        } catch (e) {
          AppLogger.w('Almacén $tempId: no se pudo actualizar el id local: $e', tag: 'SYNC');
        }
        AppLogger.i('Almacén creado en servidor: $tempId → ${created.id}', tag: 'SYNC');
        break;
      case SyncOperationType.update:
        final id = await _resolveSyncedWarehouseId(operation.entityId);
        await remote.updateWarehouse(
          id,
          UpdateWarehouseParams(
            name: data['name'] as String?,
            code: data['code'] as String?,
            description: data['description'] as String?,
            address: data['address'] as String?,
            isActive: data['isActive'] as bool?,
          ),
        );
        break;
      case SyncOperationType.delete:
        final id = await _resolveSyncedWarehouseId(operation.entityId);
        try {
          await remote.deleteWarehouse(id);
        } catch (e) {
          // Ya no existe: no hay nada que eliminar.
          if (!e.toString().contains('404')) rethrow;
        }
        break;
    }
  }

  /// Id real de un producto (pudo crearse sin conexión).
  Future<String> _resolveSyncedProductId(String productId) async {
    if (!productId.startsWith('product_offline_')) return productId;
    final mapped = await lookupTempIdMapping(productId);
    if (mapped != null && mapped.isNotEmpty) return mapped;
    throw Exception('Producto $productId aún no sincronizado - reintentando después');
  }

  /// Id real (del servidor) de una factura para una operación encolada. Si
  /// la factura se creó sin conexión y aún no ha subido, lanza una excepción
  /// para que la operación se reintente después (misma regla que addPayment).
  Future<String> _resolveSyncedInvoiceId(String invoiceId) async {
    if (!invoiceId.startsWith('invoice_offline_') && !invoiceId.startsWith('inv_')) {
      return invoiceId;
    }
    final isar = IsarDatabase.instance.database;
    final isarInv = await isar.isarInvoices
        .filter()
        .serverIdEqualTo(invoiceId)
        .findFirst();
    if (isarInv != null &&
        !isarInv.serverId.startsWith('invoice_offline_') &&
        !isarInv.serverId.startsWith('inv_')) {
      return isarInv.serverId;
    }
    final mapped = await lookupTempIdMapping(invoiceId);
    if (mapped != null && mapped.isNotEmpty) return mapped;
    throw Exception(
      'Invoice $invoiceId aún no sincronizada - reintentando después',
    );
  }

  /// Buscar ID real para un temp ID (en memoria primero, luego SharedPreferences)
  static Future<String?> lookupTempIdMapping(String tempId) async {
    // Primero buscar en memoria
    if (_tempToRealIdMap.containsKey(tempId)) {
      return _tempToRealIdMap[tempId];
    }
    // Luego en SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final realId = prefs.getString('$_tempIdMapPrefix$tempId');
      if (realId != null) {
        _tempToRealIdMap[tempId] = realId; // Cache en memoria
      }
      return realId;
    } catch (_) {
      return null;
    }
  }

  // ── Claves heredadas de un intento en línea incierto (por operación) ──────
  static const String _inheritedKeysPrefix = 'sync_op_inherited_keys_';

  static String _inheritedKeysStorageKey(SyncOperation operation) =>
      '$_inheritedKeysPrefix${operation.id}_${operation.createdAt.microsecondsSinceEpoch}';

  static Future<void> _saveInheritedKeys(
    SyncOperation operation,
    List<UncertainWrite> writes,
  ) async {
    if (writes.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _inheritedKeysStorageKey(operation),
        jsonEncode(writes.map((w) => w.toJson()).toList()),
      );
    } catch (e) {
      AppLogger.w('No se pudieron guardar las claves heredadas: $e', tag: 'SYNC');
    }
  }

  static Future<List<UncertainWrite>> _loadInheritedKeys(SyncOperation operation) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_inheritedKeysStorageKey(operation));
      if (raw == null || raw.isEmpty) return <UncertainWrite>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <UncertainWrite>[];
      return decoded
          .map(UncertainWrite.fromJson)
          .whereType<UncertainWrite>()
          .toList();
    } catch (_) {
      return <UncertainWrite>[];
    }
  }

  static Future<void> _clearInheritedKeys(SyncOperation operation) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_inheritedKeysStorageKey(operation));
    } catch (_) {}
  }

  // Estado de conectividad
  final Rx<bool> _isOnline = false.obs;
  bool get isOnline => _isOnline.value;

  // Estado de sincronización
  final Rx<SyncState> _syncState = SyncState.idle.obs;
  SyncState get syncState => _syncState.value;
  Rx<SyncState> get syncStateObs => _syncState;

  // Operaciones pendientes
  final RxInt _pendingOperationsCount = 0.obs;
  int get pendingOperationsCount => _pendingOperationsCount.value;
  /// Observable del conteo: sube cuando se guarda algo en el equipo sin
  /// internet (p. ej. una venta). Las pantallas lo usan para recalcular.
  RxInt get pendingOperationsCountObs => _pendingOperationsCount;

  // Operaciones que excedieron el límite de reintentos y quedaron bloqueadas.
  // Cuando este contador es > 0, hay datos que NUNCA se sincronizarán hasta
  // que el usuario las desbloquee manualmente (ej: tras arreglar un bug del
  // backend o restaurar conexión después de mucho tiempo).
  final RxInt _permanentlyFailedCount = 0.obs;
  int get permanentlyFailedCount => _permanentlyFailedCount.value;

  // Stream subscription para connectivity
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  // Timer para sincronización periódica
  Timer? _periodicSyncTimer;

  // Última sincronización
  final Rx<DateTime?> _lastSyncTime = Rx<DateTime?>(null);
  DateTime? get lastSyncTime => _lastSyncTime.value;

  // FASE 5: Última descarga (pull) del servidor - throttle cada 5 minutos
  DateTime? _lastPullTime;

  // Conteos del último pull exitoso — sirven para detectar si algo cambió
  // en el servidor. Si los conteos son idénticos al pull anterior Y el
  // intervalo es menor a 3 minutos, no notificamos a los controllers (evita
  // recargas innecesarias cuando nada ha cambiado realmente).
  Map<String, int> _lastPullCounts = {};
  DateTime? _lastControllerNotificationAt;

  // Marca de actividad de navegación reciente. El NavigationGuard lo
  // actualiza en cada `offAllNamed`/`toNamed`. Si el usuario está
  // navegando activamente, postergamos el pull periódico para no
  // saturar el isolate (cargar 273 registros en paralelo mientras
  // Flutter está desmontando árboles deja la UI congelada).
  DateTime? _lastNavigationAt;
  static const Duration _navigationQuietPeriod = Duration(seconds: 3);

  /// El NavigationGuard llama a esto en cada navegación. No hace
  /// nada más que actualizar el timestamp — el chequeo se hace en
  /// [_shouldPeriodicPull].
  void markNavigationActivity() {
    _lastNavigationAt = DateTime.now();
  }

  // 🔒 Lock para prevenir sincronizaciones concurrentes
  final SyncServiceLock _lock = SyncServiceLock();

  // 📊 Estado de salud del sistema de sincronización (observable)
  final Rx<SyncHealthInfo> _healthInfo = Rx<SyncHealthInfo>(
    const SyncHealthInfo(
      status: SyncHealthStatus.healthy,
      pendingCount: 0,
      failedCount: 0,
      permanentlyFailedCount: 0,
      completedCount: 0,
      isOnline: false,
    ),
  );
  SyncHealthInfo get healthInfo => _healthInfo.value;

  // 🚨 Stream de problemas críticos que requieren atención del usuario
  final RxList<SyncIssue> _criticalIssues = <SyncIssue>[].obs;
  List<SyncIssue> get criticalIssues => _criticalIssues;
  bool get hasCriticalIssues => _criticalIssues.isNotEmpty;

  // 📈 Contadores de sesión para métricas
  int _sessionSyncSuccessCount = 0;
  int _sessionSyncFailureCount = 0;
  int _sessionSyncSkippedCount = 0;

  SyncService(this._isarDatabase);

  bool _initStarted = false;

  /// Operaciones que este proceso está enviando ahora mismo. Evita que dos
  /// ciclos de sync envíen la misma operación en paralelo.
  final Set<int> _opsInFlight = <int>{};

  @override
  Future<void> onInit() async {
    super.onInit();
    // Guard: GetX llama onInit al registrar el servicio y app_binding lo
    // vuelve a llamar a mano. Sin esto quedaban DOS escuchas de conectividad
    // y DOS temporizadores de sync corriendo a la vez.
    if (_initStarted) return;
    _initStarted = true;
    AppLogger.i('Inicializando SyncService...', tag: 'SYNC');

    // Verificar conectividad inicial
    await StartupTrace.instance.task('sincronización al abrir: checkConnectivity', _checkConnectivity);

    // Escuchar cambios de conectividad
    _listenToConnectivityChanges();

    // Actualizar conteo de operaciones pendientes
    await StartupTrace.instance.task('sincronización al abrir: updatePendingCount', _updatePendingCount);

    // Las limpiezas y reparaciones de la cola leen la cola entera varias
    // veces y recorren productos y lotes. Sin sesión no hay nada que subir:
    // se dejan para cuando haya sesión (antes de la primera subida), para
    // no competir con el tecleo en la pantalla de iniciar sesión.
    if (sessionKnownClosed()) {
      AppLogger.i('Sin sesión: mantenimiento de la cola aplazado', tag: 'SYNC');
    } else {
      await _ensureStartupMaintenance(spaced: false);
    }

    // Configurar sincronización periódica (cada 5 minutos si hay internet)
    _setupPeriodicSync();

    AppLogger.i('SyncService inicializado', tag: 'SYNC');
    AppLogger.i(
      'Estado inicial: ${isOnline ? "Online" : "Offline"}',
      tag: 'SYNC',
    );
    AppLogger.i('Operaciones pendientes: $pendingOperationsCount', tag: 'SYNC');
  }

  Future<void>? _startupMaintenance;

  /// Limpiezas y reparaciones de la cola: una vez por ejecución y siempre
  /// antes de la primera subida. [spaced]: con un respiro entre pasos para
  /// que la pantalla siga atendiendo (cuando corre ya con la app en uso).
  Future<void> _ensureStartupMaintenance({bool spaced = true}) =>
      _startupMaintenance ??= _runStartupMaintenance(spaced: spaced);

  /// Silencio (sin teclas ni clics) que se espera antes de cada paso del
  /// mantenimiento cuando corre con la app en uso.
  static const Duration maintenanceQuiet = Duration(seconds: 20);

  Future<void> _runStartupMaintenance({required bool spaced}) async {
    final steps = <(String, Future<void> Function())>[
      ('cleanInvalidOfflineReferences', _cleanInvalidOfflineReferences),
      ('cleanupBrokenOperation9', _cleanupBrokenOperation9),
      ('cleanupDynamicNotificationOperations', _cleanupDynamicNotificationOperations),
      ('repairMovementsWithTempReferenceId', _repairMovementsWithTempReferenceId),
      ('repairInvoiceOperationsWithMissingItems', repairInvoiceOperationsWithMissingItems),
      ('cleanupOrphanedOfflineInventoryRecords', _cleanupOrphanedOfflineInventoryRecords),
      ('cleanupOrphanedFifoOperations', _cleanupOrphanedFifoOperations),
      ('purgeBlockedFifoOperations', _purgeBlockedFifoOperations),
    ];
    _maintenanceDone = false;
    for (final (name, step) in steps) {
      // Con la app en uso: solo en ratos libres. Cada paso espera a que el
      // usuario lleve un rato sin tocar nada (si entra una tecla entre dos
      // pasos, el siguiente vuelve a esperar). Tope de 2 minutos por paso
      // para que la subida de ventas nunca quede esperando indefinidamente.
      if (spaced) await _waitForMaintenanceSlot();
      try {
        await StartupTrace.instance.task('mantenimiento de la cola: $name', step);
      } catch (e) {
        AppLogger.e('Mantenimiento de la cola ($name) falló: $e', tag: 'SYNC');
      }
      if (spaced && !_maintenanceUrgent) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    }
    _maintenanceDone = true;
  }

  bool _maintenanceDone = false;

  /// Hay una subida esperando: el mantenimiento deja de esperar ratos
  /// libres y termina ya (una venta por subir no espera a nadie).
  bool _maintenanceUrgent = false;

  Future<void> _waitForMaintenanceSlot() async {
    final deadline = DateTime.now().add(const Duration(minutes: 2));
    while (!_maintenanceUrgent &&
        UserActivity.idleFor < maintenanceQuiet &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  @override
  void onClose() {
    _connectivitySubscription?.cancel();
    _periodicSyncTimer?.cancel();
    super.onClose();
    AppLogger.i('SyncService cerrado', tag: 'SYNC');
  }

  /// Verificar conectividad actual
  Future<void> _checkConnectivity() async {
    try {
      final results = await _connectivity.checkConnectivity();
      final wasOnline = _isOnline.value;
      _isOnline.value = _hasInternetConnection(results);

      // Si cambia de offline a online, sincronizar
      if (!wasOnline && _isOnline.value) {
        AppLogger.i('Conectividad restaurada', tag: 'SYNC');
        // Solo sincronizar si el usuario está autenticado
        if (await _isUserAuthenticated() && await _waitForServer()) {
          await syncAll(ignoreBackoff: true);
          await _pullServerChanges();
        } else {
          AppLogger.d('Sync omitido - usuario no autenticado', tag: 'SYNC');
        }
      } else if (wasOnline && !_isOnline.value) {
        AppLogger.i('Conectividad perdida', tag: 'SYNC');
      }
    } catch (e) {
      AppLogger.e('Error verificando conectividad: $e', tag: 'SYNC');
      _isOnline.value = false;
    }
  }

  /// Al reconectar, el sistema avisa "wifi conectado" un instante antes de
  /// que el internet funcione (el nombre del servidor aún no resuelve). Se
  /// espera a que el servidor responda (hasta ~20 s) antes de subir y
  /// descargar; si no responde, la revisión periódica lo hará después.
  Future<bool> _waitForServer() async {
    try {
      final networkInfo = Get.find<NetworkInfo>();
      for (var attempt = 0; attempt < 6; attempt++) {
        if (!_isOnline.value) return false;
        if (await networkInfo.canReachServer(timeout: const Duration(seconds: 3))) {
          networkInfo.resetServerReachability();
          return true;
        }
        await Future.delayed(const Duration(seconds: 2));
      }
      AppLogger.d('Servidor aún no responde tras reconectar; se reintenta luego', tag: 'SYNC');
      return false;
    } catch (_) {
      return true; // sin NetworkInfo: comportamiento de siempre
    }
  }

  /// Escuchar cambios de conectividad
  void _listenToConnectivityChanges() {
    _connectivitySubscription = _connectivity.onConnectivityChanged.listen(
      (List<ConnectivityResult> results) async {
        final wasOnline = _isOnline.value;
        _isOnline.value = _hasInternetConnection(results);

        if (!wasOnline && _isOnline.value) {
          AppLogger.i('Conectividad restaurada: $results', tag: 'SYNC');
          // Solo sincronizar si el usuario está autenticado
          if (await _isUserAuthenticated()) {
            // Resetear cooldown de NetworkInfo para permitir reconexión inmediata
            try {
              final networkInfo = Get.find<NetworkInfo>();
              networkInfo.resetServerReachability();
              AppLogger.i('NetworkInfo cooldown reseteado por restauración de conectividad', tag: 'SYNC');
            } catch (_) {}
            if (await _waitForServer()) {
              await syncAll(ignoreBackoff: true);
              await _pullServerChanges();
            }
          } else {
            AppLogger.d('Sync omitido - usuario no autenticado', tag: 'SYNC');
          }
        } else if (wasOnline && !_isOnline.value) {
          AppLogger.i('Conectividad perdida: $results', tag: 'SYNC');
        }
      },
      onError: (error) {
        AppLogger.e('Error en stream de conectividad: $error', tag: 'SYNC');
      },
    );
  }

  /// Verificar si hay conexión a internet
  bool _hasInternetConnection(List<ConnectivityResult> results) {
    return results.any(
      (result) =>
          // Cualquier interfaz que pueda dar salida a internet cuenta como
          // "hay red" (incluye VPN y otras). Que el servidor responda de
          // verdad lo confirma el health-check antes de cada sync.
          result == ConnectivityResult.wifi ||
          result == ConnectivityResult.mobile ||
          result == ConnectivityResult.ethernet ||
          result == ConnectivityResult.vpn ||
          result == ConnectivityResult.other,
    );
  }

  /// Verificar si el usuario está autenticado (tiene token almacenado)
  Future<bool> _isUserAuthenticated() async {
    try {
      final storage = Get.find<SecureStorageService>();
      return await storage.hasToken();
    } catch (_) {
      return false;
    }
  }

  /// Configurar sincronización periódica optimizada
  /// - Verificación cada 10 segundos para sync ultra-rápido
  void _setupPeriodicSync() {
    _periodicSyncTimer = Timer.periodic(
      const Duration(seconds: 10), // Verificar cada 10 segundos
      (timer) async {
        // Sin sesión (pantalla de iniciar sesión) no hay nada que subir ni
        // que bajar: ni se lee el almacén ni se toca la cola.
        if (sessionKnownClosed()) return;
        // El mantenimiento de la cola espera a un rato libre: mientras no
        // termine, este ciclo no sube ni baja nada (no se le espera aquí,
        // para no apilar ciclos).
        var maintained = false;
        unawaited(_ensureStartupMaintenance().then((_) => maintained = true));
        await Future<void>.delayed(Duration.zero);
        if (!maintained && !_maintenanceDone) return;

        // Si figuramos sin red, re-verificar: no siempre llega el evento de
        // "volvió la conexión" (red que cambia sin desconectarse, arranque
        // con error al consultar la interfaz...). `_checkConnectivity`
        // dispara el sync por sí mismo cuando detecta que volvió.
        if (!_isOnline.value) {
          await _checkConnectivity();
          return;
        }

        // Hay trabajo si existen operaciones activas O rechazadas en espera
        // de su reintento automático.
        final hasQueuedWork = _pendingOperationsCount.value > 0 ||
            _permanentlyFailedCount.value > 0;
        if (_isOnline.value && hasQueuedWork) {
          // Si hay operaciones pendientes, verificar si NetworkInfo está en cooldown
          // y resetear si el servidor ya responde
          try {
            final networkInfo = Get.find<NetworkInfo>();
            if (!networkInfo.isServerReachable) {
              final reachable = await networkInfo.canReachServer(
                timeout: const Duration(seconds: 3),
              );
              if (reachable) {
                networkInfo.resetServerReachability();
                AppLogger.i('Servidor recuperado en verificación periódica', tag: 'SYNC');
              } else {
                // Servidor sigue inalcanzable, omitir silenciosamente
                return;
              }
            }
          } catch (_) {}

          AppLogger.d(
            'Sincronización automática iniciada (${_pendingOperationsCount.value} operaciones pendientes)',
            tag: 'SYNC',
          );
          await syncAll();
        }

        // Pull periódico cada ~60s para sincronización multi-usuario.
        // No se arranca una tanda mientras el usuario está tecleando o
        // haciendo clic (última entrada hace menos de 3 s): el siguiente
        // ciclo lo reintenta.
        if (_isOnline.value && !UserActivity.busy() && _shouldPeriodicPull()) {
          await _periodicPull();
        }
      },
    );
  }

  /// Verifica si es momento de hacer un pull periódico (cada 60s).
  ///
  /// Skip si:
  ///  - hay formularios abiertos (evita perder datos en edición)
  ///  - hubo navegación en los últimos [_navigationQuietPeriod]
  ///    segundos (el isolate está ocupado armando la nueva pantalla,
  ///    arrancar un fetch de 273 registros encima cuelga la UI)
  ///  - el último pull fue hace menos de 60s
  bool _shouldPeriodicPull() {
    if (hasActiveForm) return false;
    if (_lastNavigationAt != null &&
        DateTime.now().difference(_lastNavigationAt!) <
            _navigationQuietPeriod) {
      return false;
    }
    if (_lastPullTime == null) return true;
    // Mientras un módulo termina su descarga completa (una sola vez por
    // equipo), los pulls van cada 15 s para que no tarde una hora; después,
    // cada 60 s y solo con lo que cambió.
    final fullDownloadPending = Get.isRegistered<FullSyncService>() &&
        Get.find<FullSyncService>().hasPendingFullDownload;
    // Descarga completa pendiente (equipo nuevo o versión nueva): pulls
    // seguidos (cada uno con tiempo límite por módulo, así la pantalla
    // respira entre tandas). Antes cada 15 s: tardaba muchísimo y había que
    // forzarla desde Diagnóstico.
    final interval = fullDownloadPending
        ? const Duration(seconds: 2)
        : const Duration(seconds: 60);
    return DateTime.now().difference(_lastPullTime!) > interval;
  }

  /// Pull periódico: descarga cambios del servidor y notifica controllers si hay novedades
  Future<void> _periodicPull() async {
    try {
      if (!await _isUserAuthenticated()) return;
      if (!Get.isRegistered<FullSyncService>()) return;

      final fullSyncService = Get.find<FullSyncService>();
      if (fullSyncService.isSyncing.value) return;

      AppLogger.d('Pull periódico multi-usuario iniciado...', tag: 'SYNC');
      _lastPullTime = DateTime.now();

      final result = await fullSyncService.performFullSync(skipCleanup: true);
      // Contar los 60 s desde que TERMINA el pull, no desde que empezó: si
      // un pull tarda, el siguiente no debe arrancar pegado a él.
      _lastPullTime = DateTime.now();

      // Falta terminar una descarga completa: la siguiente tanda en 2 s, sin
      // esperar el reloj de 10 s.
      if (fullSyncService.hasPendingFullDownload) {
        Future.delayed(const Duration(seconds: 2), () {
          if (_isOnline.value && !UserActivity.busy() && _shouldPeriodicPull()) {
            _periodicPull();
          }
        });
      }

      await _refreshScreensAfterPull(result, fullSyncService, 'Pull periódico');
    } catch (e) {
      AppLogger.e('Error en pull periódico: $e', tag: 'SYNC');
    }
  }

  /// Se omitió alguna recarga de pantallas durante una descarga completa.
  bool _refreshPostponed = false;

  /// Tras un pull: avisa a las pantallas que recarguen (ver
  /// [shouldRefreshScreensAfterPull]).
  Future<void> _refreshScreensAfterPull(
    FullSyncResult result,
    FullSyncService fullSyncService,
    String label,
  ) async {
    final brought = result.totalSynced > 0 &&
        !result.wasAborted &&
        _pullBroughtChanges(result.syncedCounts);
    final now = DateTime.now();
    final since = _lastControllerNotificationAt == null
        ? null
        : now.difference(_lastControllerNotificationAt!);
    final pending = fullSyncService.hasPendingFullDownload;
    final refresh = shouldRefreshScreensAfterPull(
      broughtChanges: brought,
      sinceLastRefresh: since,
      fullDownloadPending: pending,
      refreshPostponed: _refreshPostponed,
    ) && (result.totalSynced > 0 || _refreshPostponed);
    if (!refresh) {
      if (pending && result.totalSynced > 0) _refreshPostponed = true;
      AppLogger.d(
        '$label: ${result.totalSynced} registros — pantallas sin recargar${pending ? " (descarga completa en curso)" : ""}',
        tag: 'SYNC',
      );
      return;
    }
    _refreshPostponed = false;
    _lastPullCounts = Map<String, int>.from(result.syncedCounts);
    _lastControllerNotificationAt = now;
    AppLogger.i(
      '$label: ${result.totalSynced} registros — notificando controllers',
      tag: 'SYNC',
    );
    _syncState.value = SyncState.syncing;
    await Future.delayed(const Duration(milliseconds: 100));
    _syncState.value = SyncState.idle;
  }

  // ── Una venta = un solo conteo de la cola ────────────────────────────────
  // Guardar una venta en el equipo encola varias operaciones seguidas (la
  // factura y un movimiento por producto). Contar la cola después de cada
  // una leía todas las pendientes una y otra vez mientras el cajero espera.
  // Entre [beginQueueBurst] y [endQueueBurst] el conteo se hace una vez, al
  // final.
  int _queueBurstDepth = 0;
  bool _queueBurstDirty = false;

  /// Empieza una ráfaga de operaciones: el conteo de la cola se aplaza.
  void beginQueueBurst() => _queueBurstDepth++;

  /// Termina la ráfaga: cuenta la cola una vez si se encoló algo.
  Future<void> endQueueBurst() async {
    if (_queueBurstDepth > 0) _queueBurstDepth--;
    if (_queueBurstDepth == 0 && _queueBurstDirty) {
      _queueBurstDirty = false;
      await _updatePendingCount();
    }
  }

  /// Actualizar conteo de operaciones pendientes
  Future<void> _updatePendingCount() async {
    try {
      // `getPendingSyncOperations()` ya retorna pending + failed.
      // Una op bloqueada (retryCount >= maxRetries) puede tener status
      // pending O failed dependiendo del momento del fallo, así que filtramos
      // por retryCount aquí en vez de por status.
      final List<SyncOperation> all = List<SyncOperation>.from(
        await _isarDatabase.getPendingSyncOperations() as Iterable,
      );
      int blocked = 0;
      int active = 0;
      for (final op in all) {
        if (op.retryCount >= SyncConfig.maxRetries) {
          blocked++;
        } else {
          active++;
        }
      }
      _pendingOperationsCount.value = active;
      _permanentlyFailedCount.value = blocked;
    } catch (e) {
      AppLogger.e('Error actualizando conteo pendientes: $e', tag: 'SYNC');
    }
  }

  /// 📊 Actualizar información de salud del sistema de sincronización
  Future<void> _updateHealthInfo() async {
    try {
      final stats = await _isarDatabase.getSyncOperationsCounts();
      final failedOperations = await _isarDatabase.getFailedSyncOperations();

      // Contar operaciones permanentemente fallidas
      int permanentlyFailed = 0;
      for (final op in failedOperations) {
        if (op.retryCount >= SyncConfig.maxRetries) {
          permanentlyFailed++;
        }
      }

      // Determinar estado de salud
      SyncHealthStatus status;
      final warnings = <String>[];
      final issues = <SyncIssue>[];

      if (!_isOnline.value) {
        status = SyncHealthStatus.offline;
      } else if (permanentlyFailed >= SyncConfig.criticalThresholdPermanentlyFailed) {
        status = SyncHealthStatus.critical;
        issues.add(SyncIssue(
          code: SyncErrorCodes.maxRetriesExceeded,
          message: '$permanentlyFailed operación(es) no pudieron sincronizarse después de múltiples intentos',
          severity: IssueSeverity.critical,
        ));
      } else if ((stats['failed'] ?? 0) >= SyncConfig.degradedThresholdFailedOps) {
        status = SyncHealthStatus.degraded;
        warnings.add('${stats['failed']} operaciones fallidas pendientes de reintento');
      } else if ((stats['pending'] ?? 0) >= SyncConfig.overloadedThresholdPendingOps) {
        status = SyncHealthStatus.overloaded;
        warnings.add('${stats['pending']} operaciones pendientes en cola');
      } else {
        status = SyncHealthStatus.healthy;
      }

      // Agregar issues existentes de _criticalIssues
      issues.addAll(_criticalIssues);

      _healthInfo.value = SyncHealthInfo(
        status: status,
        pendingCount: stats['pending'] ?? 0,
        failedCount: stats['failed'] ?? 0,
        permanentlyFailedCount: permanentlyFailed,
        completedCount: stats['completed'] ?? 0,
        lastSyncTime: _lastSyncTime.value,
        isOnline: _isOnline.value,
        warnings: warnings,
        issues: issues,
      );
    } catch (e) {
      AppLogger.e('Error actualizando health info: $e', tag: 'SYNC');
      _healthInfo.value = SyncHealthInfo(
        status: SyncHealthStatus.error,
        pendingCount: 0,
        failedCount: 0,
        permanentlyFailedCount: 0,
        completedCount: 0,
        isOnline: _isOnline.value,
        errorMessage: e.toString(),
        issues: const [],
      );
    }
  }

  /// 🚨 Agregar un problema crítico que requiere atención del usuario
  void _addCriticalIssue(SyncIssue issue) {
    // Evitar duplicados por código
    if (!_criticalIssues.any((i) => i.code == issue.code && i.entityId == issue.entityId)) {
      _criticalIssues.add(issue);
      AppLogger.w(
        'Problema crítico de sync: [${issue.code}] ${issue.message}',
        tag: 'SYNC',
      );
    }
  }

  /// 🧹 Limpiar problemas críticos resueltos
  void clearCriticalIssue(String code, {String? entityId}) {
    _criticalIssues.removeWhere(
      (i) => i.code == code && (entityId == null || i.entityId == entityId),
    );
  }

  /// 🧹 Limpiar todos los problemas críticos
  void clearAllCriticalIssues() {
    _criticalIssues.clear();
  }

  /// 📊 Obtener métricas de la sesión actual
  Map<String, int> getSessionMetrics() => {
        'successCount': _sessionSyncSuccessCount,
        'failureCount': _sessionSyncFailureCount,
        'skippedCount': _sessionSyncSkippedCount,
        'totalAttempts': _sessionSyncSuccessCount + _sessionSyncFailureCount,
      };

  /// Sincronizar todas las operaciones pendientes
  ///
  /// Este método usa un mutex para garantizar que solo una sincronización
  /// se ejecute a la vez, previniendo race conditions.
  Future<void> syncAll({bool ignoreBackoff = false}) async {
    // Sin sesión el servidor rechazaría cada operación: no se intenta.
    if (sessionKnownClosed()) return;
    if (!_maintenanceDone) {
      _maintenanceUrgent = true;
      await _ensureStartupMaintenance();
    }
    if (!_isOnline.value) {
      AppLogger.w('Sin conexión, no se puede sincronizar', tag: 'SYNC');
      return;
    }

    // ✅ FAST CHECK: Si el servidor está marcado como inalcanzable, no intentar sync
    try {
      final networkInfo = Get.find<NetworkInfo>();
      if (!networkInfo.isServerReachable) {
        AppLogger.w('Servidor no alcanzable, omitiendo sincronización', tag: 'SYNC');
        return;
      }
    } catch (_) {}

    // 🔒 Si la suscripción está expirada, no machacamos el backend. Cuando el
    // usuario renueve, llamar SyncService.resetSubscriptionBlock() para
    // reanudar inmediatamente (o esperar que venza el timeout de 30 min).
    if (isBlockedBySubscription) {
      AppLogger.w(
        'Sync pausado: suscripción expirada. Bloqueado hasta ${_subscriptionBlockedUntil!.toIso8601String()}',
        tag: 'SYNC',
      );
      return;
    }

    // 🔒 Usar tryAcquire para verificación no bloqueante
    if (!_lock.syncAll.tryAcquire(holderInfo: 'syncAll')) {
      AppLogger.w('Sincronización ya en progreso (lock activo)', tag: 'SYNC');
      return;
    }

    try {
      // El estado pasa a "sincronizando" solo si hay algo que subir (más
      // abajo). Antes cambiaba en cada revisión aunque la cola estuviera
      // vacía, y al volver a "listo" todas las pantallas abiertas se
      // recargaban sin que nada hubiera cambiado.
      AppLogger.i('Iniciando sincronización...', tag: 'SYNC');

      // 🧹 PRE-LIMPIEZA: Eliminar ops `inventory_movement_fifo` bloqueadas
      // (retry max alcanzado). Estas ops apuntan a un endpoint que NO existe
      // en el backend (process-outbound-fifo) — el server hoy maneja FIFO
      // automáticamente al crear factura. Si quedan en la cola, bloquean
      // el contador de pendientes para siempre. Se ejecuta en cada syncAll
      // para que el usuario nunca tenga que limpiar manualmente.
      await _purgeBlockedFifoOperations();
      // DELETE que quedaron fallidos por un 404: ya están borrados allá.
      await _confirmFailedDeletesAlreadyGone();

      final operations = await _isarDatabase.getPendingSyncOperations();

      if (operations.isEmpty) {
        AppLogger.i('No hay operaciones pendientes', tag: 'SYNC');
        _syncState.value = SyncState.idle;
        return;
      }

      // ✅ LIMPIAR AUTOMÁTICAMENTE OPERACIONES DUPLICADAS
      // Elimina UPDATE si existe CREATE para la misma entidad
      await _cleanupDuplicateOperations(operations);

      // Recargar operaciones después de limpieza
      final cleanedOperations = await _isarDatabase.getPendingSyncOperations();

      if (cleanedOperations.isEmpty) {
        AppLogger.i(
          'No hay operaciones pendientes después de limpieza',
          tag: 'SYNC',
        );
        _syncState.value = SyncState.idle;
        return;
      }

      _syncState.value = SyncState.syncing;

      // ✅ ORDENAR OPERACIONES POR DEPENDENCIAS
      // Categories primero, luego Products, luego el resto
      final sortedOperations = _sortOperationsByDependencies(cleanedOperations);

      AppLogger.i(
        'Sincronizando ${sortedOperations.length} operaciones (procesamiento por lotes)...',
        tag: 'SYNC',
      );

      int successCount = 0;
      int failureCount = 0;
      int skippedCount = 0;

      // ⚡ AGRUPAR POR TIER DE DEPENDENCIA para procesamiento paralelo
      final tiers = _groupOperationsByTier(sortedOperations);

      for (final tier in tiers) {
        // Decidir qué operaciones toca intentar en este ciclo. NINGUNA se
        // descarta: las que no tocan ahora se quedan en la cola para el
        // siguiente ciclo.
        final validOps = <SyncOperation>[];
        final now = DateTime.now();
        for (final op in tier) {
          final lastAttempt = op.updatedAt;
          if (op.retryCount >= SyncConfig.maxRetries) {
            // Rechazada por el servidor ("requiere atención"): se reintenta
            // sola cada cierto tiempo por si la causa ya se resolvió, o de
            // inmediato si el usuario pidió sincronizar.
            final due = ignoreBackoff ||
                lastAttempt == null ||
                now.difference(lastAttempt) >= SyncConfig.rejectedRetryInterval;
            if (due) {
              validOps.add(op);
            } else {
              skippedCount++;
            }
          } else if (!ignoreBackoff &&
              op.retryCount >= 3 &&
              lastAttempt != null &&
              now.difference(lastAttempt) < _transientBackoff(op.retryCount)) {
            // Falla transitoria repetida: espaciar los reintentos para no
            // martillar un servidor caído. Sigue viva; se reintenta sola.
            skippedCount++;
          } else {
            validOps.add(op);
          }
        }

        if (validOps.isEmpty) continue;

        // ⚡ Agrupar por entityId para garantizar orden secuencial dentro de la misma entidad
        // (ej: PO UPDATE approve → send → receive deben ir en orden FIFO)
        // Diferentes entityIds se ejecutan en paralelo
        final groupedByEntity = <String, List<SyncOperation>>{};
        for (final op in validOps) {
          groupedByEntity.putIfAbsent(op.entityId, () => []).add(op);
        }
        // Ordenar cada grupo por id (FIFO - id autoincrementable de ISAR)
        for (final group in groupedByEntity.values) {
          group.sort((a, b) => a.id.compareTo(b.id));
        }

        // Crear cadenas secuenciales por entidad, ejecutar en paralelo entre entidades
        final entityIds = groupedByEntity.keys.toList();
        const maxConcurrency = 5;
        for (int i = 0; i < entityIds.length; i += maxConcurrency) {
          final batchIds = entityIds.skip(i).take(maxConcurrency).toList();
          final chainFutures = batchIds.map((entityId) async {
            final chainResults = <_SyncOpResult>[];
            for (final op in groupedByEntity[entityId]!) {
              // Orden estricto por entidad: si una operación no quedó
              // confirmada, las siguientes de la MISMA entidad esperan al
              // próximo ciclo (no se puede abonar a un crédito cuya creación
              // aún no subió, ni aplicar el 2.º cambio antes que el 1.º).
              if (chainResults.isNotEmpty &&
                  chainResults.last == _SyncOpResult.failure) {
                break;
              }
              try {
                chainResults.add(await _processSingleOperation(op));
              } catch (e, st) {
                // Defensa en profundidad: _processSingleOperation YA tiene
                // su propio try/catch global, pero un IsarError o un
                // Error fatal podría escapar y romper la chain de OTRA
                // entidad por Future.wait. Capturamos aquí para que el
                // resto de chains continúe procesándose sin interrupción.
                AppLogger.e(
                  'Excepción inesperada en chain de $entityId (op ${op.id}): $e',
                  tag: 'SYNC',
                  stackTrace: st,
                );
                try {
                  await _isarDatabase.markSyncOperationFailed(
                    op.id,
                    'Excepción no manejada: $e',
                  );
                } catch (_) {
                  // Si ni siquiera podemos marcar falla, ISAR está roto.
                  // Cortamos esta chain pero NO el bucle global.
                }
                chainResults.add(_SyncOpResult.failure);
              }
            }
            return chainResults;
          }).toList();

          // eagerError: false → si una chain falla, NO cancela las demás.
          final allChainResults = await Future.wait(
            chainFutures,
            eagerError: false,
          );
          for (final chainResults in allChainResults) {
            for (final result in chainResults) {
              if (result == _SyncOpResult.success) {
                successCount++;
              } else if (result == _SyncOpResult.skipped) {
                skippedCount++;
              } else {
                failureCount++;
              }
            }
          }
        }
      }

      _lastSyncTime.value = DateTime.now();
      await _updatePendingCount();

      // 📊 Actualizar métricas de sesión
      _sessionSyncSuccessCount += successCount;
      _sessionSyncFailureCount += failureCount;
      _sessionSyncSkippedCount += skippedCount;

      if (successCount > 0 || failureCount > 0 || skippedCount > 0) {
        AppLogger.i(
          'Sincronización completada: $successCount exitosas, $failureCount fallidas${skippedCount > 0 ? ', $skippedCount omitidas (excedieron reintentos)' : ''}',
          tag: 'SYNC',
        );
      }

      _syncState.value = SyncState.idle;

      // 📊 Actualizar información de salud
      await _updateHealthInfo();
    } catch (e) {
      AppLogger.e('Error en sincronización: $e', tag: 'SYNC');
      _syncState.value = SyncState.error;
      await _updatePendingCount();

      // 🚨 Registrar problema crítico
      _addCriticalIssue(SyncIssue(
        code: SyncErrorCodes.unknownError,
        message: 'Error crítico en sincronización: ${e.toString().substring(0, e.toString().length.clamp(0, 200))}',
        severity: IssueSeverity.error,
      ));
    } finally {
      // 🔓 SIEMPRE liberar el lock
      _lock.syncAll.release();
    }
  }

  /// FASE 5: Pull automático - descarga cambios del servidor a ISAR
  ///
  /// Se ejecuta después del PUSH cuando se restaura la conectividad.
  /// Throttle: máximo una vez cada 5 minutos para evitar carga excesiva.
  Future<void> _pullServerChanges() async {
    // No hacer pull si el usuario no está autenticado
    if (!await _isUserAuthenticated()) {
      AppLogger.d('Pull omitido - usuario no autenticado', tag: 'SYNC');
      return;
    }

    // Throttle: actualizar _lastPullTime INMEDIATAMENTE (antes de cualquier
    // await) para que llamadas concurrentes (ej: _checkConnectivity +
    // _listenToConnectivityChanges disparando al mismo tiempo) no pasen ambas
    // el check de 45 segundos.
    final now = DateTime.now();
    if (_lastPullTime != null) {
      final elapsed = now.difference(_lastPullTime!);
      if (elapsed.inSeconds < 45) {
        AppLogger.d(
          'Pull omitido - último pull hace ${elapsed.inSeconds}s (mínimo 45s)',
          tag: 'SYNC',
        );
        return;
      }
    }
    _lastPullTime = now; // ← Fijado antes del primer await — mutex de tiempo

    try {
      if (!Get.isRegistered<FullSyncService>()) {
        AppLogger.w('FullSyncService no registrado, omitiendo pull', tag: 'SYNC');
        return;
      }

      final fullSyncService = Get.find<FullSyncService>();

      if (fullSyncService.isSyncing.value) {
        AppLogger.d('Full sync ya en progreso, omitiendo pull', tag: 'SYNC');
        return;
      }

      AppLogger.i('Iniciando PULL de datos del servidor...', tag: 'SYNC');

      // Solo cambios, sin borrar el caché: vaciarlo y volver a bajar todo
      // dejaba la app sin datos mientras descargaba (y perdía de vista lo
      // creado sin conexión).
      final result = await fullSyncService.performFullSync(skipCleanup: true);

      if (result.hasErrors) {
        AppLogger.w('PULL con errores: ${result.errors}', tag: 'SYNC');
      }

      await _refreshScreensAfterPull(result, fullSyncService, 'PULL');
    } catch (e) {
      AppLogger.e('Error en PULL del servidor: $e', tag: 'SYNC');
    }
  }

  /// Compara dos Map<String,int> por valor (sin importar el orden de las keys).
  /// ¿La descarga trajo algo nuevo? Los módulos incrementales solo cuentan
  /// lo que cambió (> 0 = hubo cambios). Los pequeños que se bajan completos
  /// (organización, cuentas, categorías…) siempre traen lo mismo, así que
  /// solo cuentan si su cantidad varió. Antes se comparaba el total con la
  /// descarga anterior y "14 → 10" se tomaba como cambio, recargando las
  /// pantallas sin motivo.
  bool _pullBroughtChanges(Map<String, int> counts) {
    final full = <String, int>{};
    for (final entry in counts.entries) {
      if (FullSyncService.isIncrementalModule(entry.key)) {
        if (entry.value > 0) return true;
      } else {
        full[entry.key] = entry.value;
      }
    }
    final lastFull = <String, int>{
      for (final entry in _lastPullCounts.entries)
        if (!FullSyncService.isIncrementalModule(entry.key))
          entry.key: entry.value,
    };
    return !_mapsEqualInt(full, lastFull);
  }

  static bool _mapsEqualInt(Map<String, int> a, Map<String, int> b) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (a[key] != b[key]) return false;
    }
    return true;
  }

  /// ✅ LIMPIAR OPERACIONES DUPLICADAS AUTOMÁTICAMENTE
  /// Elimina operaciones UPDATE si existe CREATE para la misma entidad
  /// Para PurchaseOrders: extrae warehouseId de transiciones antes de eliminar
  /// `true` si la operación es un MOVIMIENTO propio sobre una venta, un
  /// crédito o un saldo a favor (abono, aumento de deuda, aplicar saldo,
  /// cancelar...), identificado por `action` en su payload.
  ///
  /// Esos UPDATE no son "ediciones de campos" que el CREATE ya incluya: cada
  /// uno es dinero que debe llegar al servidor. Nunca se limpian como
  /// "UPDATE obsoleto"; se envían después del CREATE de su entidad.
  bool _isMoneyActionUpdate(SyncOperation op) {
    if (op.operationType != SyncOperationType.update) return false;
    const moneyEntities = <String>{
      'Invoice',
      'invoice',
      'CustomerCredit',
      'customer_credit',
      'ClientBalance',
      'client_balance',
    };
    if (!moneyEntities.contains(op.entityType)) return false;
    try {
      final decoded = jsonDecode(op.payload);
      final action = decoded is Map ? decoded['action'] : null;
      return action is String && action.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> _cleanupDuplicateOperations(
    List<SyncOperation> operations,
  ) async {
    try {
      final toDelete = <int>[];

      // Agrupar por entityId
      final byEntity = <String, List<SyncOperation>>{};
      for (final op in operations) {
        byEntity.putIfAbsent(op.entityId, () => []).add(op);
      }

      // Para cada entidad, si tiene CREATE y UPDATE, eliminar UPDATE
      for (final entry in byEntity.entries) {
        final entityOps = entry.value;
        final createOps = entityOps.where(
          (op) => op.operationType == SyncOperationType.create,
        );
        final createOp = createOps.isNotEmpty ? createOps.first : null;
        final updateOps =
            entityOps
                .where((op) =>
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op))
                .toList();

        if (createOp != null && updateOps.isNotEmpty) {
          // Para PurchaseOrders: extraer datos de transiciones (warehouseId, receiveItems, finalStatus)
          // ANTES de eliminar las UPDATEs, para que el CREATE handler pueda usarlos
          if (createOp.entityType == 'PurchaseOrder' || createOp.entityType == 'purchase_order') {
            String? warehouseId;
            List<dynamic>? receiveItems;
            Map<String, dynamic>? receiveHeader;
            // Determinar el estado final basándose en las acciones de las UPDATEs
            // Prioridad: receive > send > approve
            String? finalStatus;

            for (final updateOp in updateOps) {
              try {
                final opData = jsonDecode(updateOp.payload);
                final action = opData['action'] as String?;
                if (action == 'receive') {
                  warehouseId = opData['warehouseId'] as String?;
                  receiveItems = opData['items'] as List?;
                  // Factura del proveedor (solo la trae una farmacia).
                  if (opData['supplierInvoiceNumber'] != null ||
                      opData['supplierInvoiceDate'] != null) {
                    receiveHeader = {
                      if (opData['supplierInvoiceNumber'] != null)
                        'supplierInvoiceNumber':
                            opData['supplierInvoiceNumber'],
                      if (opData['supplierInvoiceDate'] != null)
                        'supplierInvoiceDate': opData['supplierInvoiceDate'],
                    };
                  }
                  finalStatus = 'received'; // Mayor prioridad
                } else if (action == 'send' && finalStatus != 'received') {
                  finalStatus = 'sent';
                } else if (action == 'approve' && finalStatus == null) {
                  finalStatus = 'approved';
                }
              } catch (_) {}
            }

            // Inyectar datos de transición en el payload del CREATE
            if (warehouseId != null || receiveItems != null || finalStatus != null) {
              try {
                final createData = jsonDecode(createOp.payload);
                if (warehouseId != null) createData['_receiveWarehouseId'] = warehouseId;
                if (receiveItems != null) createData['_receiveItems'] = receiveItems;
                if (receiveHeader != null) createData['_receiveHeader'] = receiveHeader;
                if (finalStatus != null) createData['_finalStatus'] = finalStatus;
                await _isarDatabase.updateSyncOperationPayload(createOp.id, jsonEncode(createData));
                AppLogger.d(
                  'PO CREATE payload enriquecido con datos de transición (finalStatus: $finalStatus, warehouseId: $warehouseId)',
                  tag: 'SYNC',
                );
              } catch (e) {
                AppLogger.w('Error inyectando datos de transición en CREATE: $e', tag: 'SYNC');
              }
            }
          }

          // Productos: los UPDATE que se van a borrar traen ediciones (precios,
          // nombre, unidad, impuesto) que deben quedar en el CREATE.
          if (createOp.entityType == 'Product' || createOp.entityType == 'product') {
            try {
              final createData = Map<String, dynamic>.from(
                jsonDecode(createOp.payload) as Map,
              );
              final ordered = [...updateOps]..sort((a, b) => a.id.compareTo(b.id));
              final merged = mergeProductUpdatesIntoCreate(
                createData,
                ordered.map(
                  (u) => Map<String, dynamic>.from(jsonDecode(u.payload) as Map),
                ),
              );
              await _isarDatabase.updateSyncOperationPayload(
                createOp.id,
                jsonEncode(merged),
              );
            } catch (e) {
              // Si no se pudo fundir, no se borra ningún UPDATE de este
              // producto: mejor un envío de más que una edición perdida.
              AppLogger.w('Error fundiendo UPDATE en CREATE de producto: $e', tag: 'SYNC');
              continue;
            }
          }

          // Eliminar todas las operaciones UPDATE (el CREATE handler se encarga de las transiciones)
          for (final updateOp in updateOps) {
            toDelete.add(updateOp.id);
            AppLogger.d(
              'Limpiando operación UPDATE duplicada: ${updateOp.entityType} ${updateOp.entityId} (CREATE ya existe)',
              tag: 'SYNC',
            );
          }
        }
      }

      // Eliminar operaciones duplicadas usando el método de IsarDatabase
      if (toDelete.isNotEmpty) {
        for (final id in toDelete) {
          await _isarDatabase.deleteSyncOperation(id);
        }
        AppLogger.i(
          '${toDelete.length} operaciones duplicadas eliminadas automáticamente',
          tag: 'SYNC',
        );
      }
    } catch (e) {
      AppLogger.w('Error limpiando operaciones duplicadas: $e', tag: 'SYNC');
    }
  }

  /// ⚡ Agrupa operaciones ya ordenadas en tiers de dependencia para procesamiento paralelo
  List<List<SyncOperation>> _groupOperationsByTier(List<SyncOperation> sorted) {
    // Tiers: entidades del mismo nivel de prioridad pueden ejecutarse en paralelo
    final tierMap = <int, List<SyncOperation>>{};
    final priorityOrder = {
      'organization': 0, 'organization_profit_margin': 0, 'user_profile': 0,
      'Category': 1, 'category': 1, 'BankAccount': 1, 'bank_account': 1,
      'Warehouse': 1,
      'Product': 2, 'product': 2, 'Customer': 3, 'customer': 3,
      'Supplier': 3, 'supplier': 3,
      'Invoice': 4, 'invoice': 4, 'Expense': 4, 'expense': 4,
      'PurchaseOrder': 4, 'purchase_order': 4,
      'InventoryMovement': 5, 'inventory_movement': 5, 'inventory_movement_fifo': 5,
      'InventoryAdjustment': 5, 'InventoryTransfer': 5,
      'CreditNote': 5, 'credit_note': 5, 'CustomerCredit': 5, 'customer_credit': 5,
      'ClientBalance': 5, 'client_balance': 5,
      'notification': 6, 'user_preferences': 6,
      // Después de ventas, gastos y créditos: el cierre de caja necesita que
      // el efectivo del turno ya esté en el servidor.
      'CashRegister': 7,
    };

    for (final op in sorted) {
      final tier = priorityOrder[op.entityType] ?? 99;
      tierMap.putIfAbsent(tier, () => []).add(op);
    }

    final keys = tierMap.keys.toList()..sort();
    return keys.map((k) => tierMap[k]!).toList();
  }

  /// ⚡ Procesa una operación individual de sync (para ejecución paralela)
  /// Aviso cuando el servidor responde "ya existe" (409) a una operación de
  /// la cola. Casi siempre es el reenvío de algo que sí llegó, pero también
  /// puede ser un registro DISTINTO con el mismo dato único (documento, SKU,
  /// número). La operación se cierra, pero el usuario debe saberlo para
  /// revisar que no haya quedado un duplicado o un dato sin subir.
  /// Vuelve a mostrar en el equipo una orden cuyo borrado el servidor no
  /// pudo hacer.
  Future<void> _restoreDeletedPurchaseOrder(String serverId) async {
    try {
      final isar = IsarDatabase.instance.database;
      final po = await isar.isarPurchaseOrders
          .filter()
          .serverIdEqualTo(serverId)
          .findFirst();
      if (po != null) {
        po.deletedAt = null;
        po.markAsSynced();
        await isar.writeTxn(() => isar.isarPurchaseOrders.put(po));
      }
    } catch (_) {}
  }

  void _notifyPurchaseOrderDeleteNotSupported() {
    try {
      FuturisticNotifications.showWarning(
        'La orden no se eliminó',
        purchaseOrderDeleteNeedsServerUpdate,
      );
    } catch (_) {}
  }

  void _notifyAlreadyOnServer(SyncOperation operation, Object error) {
    if (!_rejectionNotifiedOps.add(operation.id)) return;
    _logEventSafe(
      severity: SyncEventSeverity.warning,
      eventType: SyncEventType.pushOperation,
      operation: operation.operationType.name,
      entityType: operation.entityType,
      entityId: operation.entityId,
      message: 'El servidor ya tenía un registro igual — revisar posible duplicado',
      details: error.toString(),
      retryCount: operation.retryCount,
    );
    try {
      Get.snackbar(
        'El servidor ya tenía este registro',
        'Al sincronizar ${operation.entityType}, el servidor respondió que ya '
            'existe un registro igual. Revisa que no esté duplicado:\n$error',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.orange.shade800,
        colorText: Colors.white,
        icon: const Icon(Icons.error_outline, color: Colors.white),
        duration: const Duration(seconds: 15),
        isDismissible: true,
        shouldIconPulse: false,
      );
    } catch (_) {}
  }

  /// Operaciones cuyo rechazo ya se le mostró al usuario (un aviso por
  /// operación, aunque se reintente varias veces).
  final Set<int> _rejectionNotifiedOps = <int>{};

  /// Muestra un aviso visible cuando el servidor rechaza una operación de la
  /// cola por una regla de negocio o validación (4xx). Los errores de red o
  /// del servidor (5xx, timeouts) no avisan: esos se reintentan solos.
  void _notifyUserIfRejected(SyncOperation operation, Object error) {
    String? reason;
    if (error is _PermanentValidationException) {
      reason = error.backendMessage;
    } else if (error is ServerException) {
      final code = error.statusCode;
      final isRejection = code != null &&
          code >= 400 &&
          code < 500 &&
          code != 401 &&
          code != 408 &&
          code != 429;
      if (isRejection) reason = error.message;
    }
    reason ??= error.toString();
    reason = rejectionReasonForNotice(
      reason,
      isPharmacy: BusinessProfileService.isPharmacy,
    );
    if (!_rejectionNotifiedOps.add(operation.id)) return;

    const labels = <String, String>{
      'Invoice': 'Una venta',
      'CustomerCredit': 'Un movimiento de crédito',
      'ClientBalance': 'Un movimiento de saldo a favor',
      'Customer': 'Un cliente',
      'Product': 'Un producto',
      'Expense': 'Un gasto',
      'CashRegister': 'Una apertura o cierre de caja',
    };
    final what = labels[operation.entityType] ?? 'Una operación (${operation.entityType})';

    try {
      Get.snackbar(
        'NO se guardó en el servidor',
        '$what hecha en este dispositivo fue rechazada por el servidor:\n$reason\n\n'
            'Revísala en Diagnóstico de sincronización.',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.red.shade700,
        colorText: Colors.white,
        icon: const Icon(Icons.error_outline, color: Colors.white),
        duration: const Duration(seconds: 30),
        isDismissible: true,
        shouldIconPulse: false,
      );
    } catch (notifyError) {
      AppLogger.w(
        'No se pudo mostrar el aviso de operación rechazada: $notifyError',
        tag: 'SYNC',
      );
    }
  }

  Future<_SyncOpResult> _processSingleOperation(SyncOperation operation) async {
    // Si otro ciclo de este mismo proceso ya la está enviando, no duplicar.
    if (!_opsInFlight.add(operation.id)) {
      return _SyncOpResult.skipped;
    }
    try {
      // Todas las peticiones que haga el handler de esta operación llevan
      // una clave de idempotencia ESTABLE derivada de la operación (ver
      // ApiInterceptor): si la respuesta se pierde y la operación se
      // reintenta, el servidor devuelve lo ya procesado y no duplica nada.
      // Vale para todos los módulos, sin tocar cada handler.
      final inheritedKeys = await _loadInheritedKeys(operation);
      final result = await runZoned(
        () => _processSingleOperationUnguarded(operation),
        zoneValues: <Object?, Object?>{
          ApiInterceptor.syncOperationZoneKey:
              '${operation.id}_${operation.createdAt.microsecondsSinceEpoch}',
          ApiInterceptor.syncOperationSeqZoneKey: <String, int>{},
          ApiInterceptor.syncOperationInheritedKeysZoneKey: inheritedKeys,
        },
      );
      if (result == _SyncOpResult.success && inheritedKeys.isNotEmpty) {
        await _clearInheritedKeys(operation);
      }
      return result;
    } finally {
      _opsInFlight.remove(operation.id);
    }
  }

  /// Espera entre reintentos de una falla transitoria: 20s, 40s, 80s... con
  /// tope en [SyncConfig.maxTransientBackoff].
  Duration _transientBackoff(int retryCount) {
    final exponent = (retryCount - 3).clamp(0, 5);
    final seconds = 20 * (1 << exponent);
    final capped = seconds > SyncConfig.maxTransientBackoff.inSeconds
        ? SyncConfig.maxTransientBackoff.inSeconds
        : seconds;
    return Duration(seconds: capped);
  }

  Future<_SyncOpResult> _processSingleOperationUnguarded(SyncOperation operation) async {
    try {
      // ✅ Verificar si la operación aún existe en DB
      // (puede haber sido eliminada por el handler de otra operación, ej: Invoice borra FIFO ops)
      final isar = IsarDatabase.instance.database;
      final stillExists = await isar.syncOperations.get(operation.id);
      if (stillExists == null) {
        AppLogger.i(
          'Operación ${operation.entityType}:${operation.entityId} ya fue eliminada por otro handler, omitiendo',
          tag: 'SYNC',
        );
        return _SyncOpResult.skipped;
      }

      // IDEMPOTENCIA: Verificar si ya fue procesada
      // Incluir operation.id para distinguir diferentes operaciones sobre la misma entidad
      // (ej: dos UPDATEs distintos al mismo PO deben tener claves diferentes)
      final idempotencyService = Get.find<IdempotencyService>();
      final idempotencyKey =
          '${operation.operationType.name}_${operation.entityType}_${operation.entityId}_${operation.id}';

      // Solo se da por hecha si quedó CONFIRMADA como completada. Un
      // registro "en proceso" de una sesión anterior (app cerrada o sin red
      // a mitad del envío) NO significa que el servidor la recibió: antes se
      // marcaba como completada sin enviarla y el dato se perdía. Ahora se
      // vuelve a enviar; el servidor evita el duplicado.
      final alreadyCompleted =
          await idempotencyService.isOperationCompleted(idempotencyKey);
      if (alreadyCompleted) {
        await _isarDatabase.markSyncOperationCompleted(operation.id);
        return _SyncOpResult.success;
      }

      await idempotencyService.registerOperationWithKey(
        idempotencyKey: idempotencyKey,
        operationType: operation.operationType.name,
        entityType: operation.entityType,
        entityId: operation.entityId,
      );
      await idempotencyService.markAsProcessing(idempotencyKey);

      // Sincronizar según el tipo de entidad
      switch (operation.entityType) {
        case 'Product':
        case 'product':
          await _syncProductOperation(operation);
          break;
        case 'ProductPresentation':
        case 'product_presentation':
          await _syncProductPresentationOperation(operation);
          break;
        case 'ProductWaste':
        case 'product_waste':
          await _syncProductWasteOperation(operation);
          break;
        case 'Category':
        case 'category':
          await _syncCategoryOperation(operation);
          break;
        case 'Customer':
        case 'customer':
          await _syncCustomerOperation(operation);
          break;
        case 'Supplier':
        case 'supplier':
          await _syncSupplierOperation(operation);
          break;
        case 'Expense':
        case 'expense':
          await _syncExpenseOperation(operation);
          break;
        case 'ExpenseCategory':
        case 'expense_category':
          await _syncExpenseCategoryOperation(operation);
          break;
        case 'BankAccount':
        case 'bank_account':
          await _syncBankAccountOperation(operation);
          break;
        case 'BankAccountMovement':
        case 'bank_account_movement':
          await _syncBankAccountMovementOperation(operation);
          break;
        case 'BankAccountTransfer':
        case 'bank_account_transfer':
          await _syncBankAccountTransferOperation(operation);
          break;
        case 'Invoice':
        case 'invoice':
          await _syncInvoiceOperation(operation);
          break;
        case 'PurchaseOrder':
        case 'purchase_order':
          await _syncPurchaseOrderOperation(operation);
          break;
        case 'InventoryMovement':
        case 'inventory_movement':
        case 'inventory_movement_fifo':
          await _syncInventoryMovementOperation(operation);
          break;
        case 'InventoryAdjustment':
        case 'InventoryTransfer':
          await _syncInventoryStockOperation(operation);
          break;
        case 'Warehouse':
          await _syncWarehouseOperation(operation);
          break;
        case 'CreditNote':
        case 'credit_note':
          await _syncCreditNoteOperation(operation);
          break;
        case 'CustomerCredit':
        case 'customer_credit':
          await _syncCustomerCreditOperation(operation);
          break;
        case 'ClientBalance':
        case 'client_balance':
          await _syncClientBalanceOperation(operation);
          break;
        case 'organization':
        case 'organization_profit_margin':
          await _syncOrganizationOperation(operation);
          break;
        case 'user_profile':
          await _syncUserProfileOperation(operation);
          break;
        case 'notification':
          await _syncNotificationOperation(operation);
          break;
        case 'user_preferences':
          await _syncUserPreferencesOperation(operation);
          break;
        case 'PrinterSettings':
        case 'printer_settings':
          await _syncPrinterSettingsOperation(operation);
          break;
        case 'CashRegister':
          await _syncCashRegisterOperation(operation);
          break;
        default:
          throw Exception('Tipo de entidad no soportado: ${operation.entityType}');
      }

      await _isarDatabase.markSyncOperationCompleted(operation.id);
      await idempotencyService.markAsCompleted(idempotencyKey: idempotencyKey);

      AppLogger.i(
        'Sincronizada: ${operation.entityType} ${operation.operationType.name}',
        tag: 'SYNC',
      );

      // Log persistente para módulo de diagnóstico. Tolerante a fallas:
      // si el log no se puede escribir, NO afecta el resultado del sync.
      _logEventSafe(
        severity: SyncEventSeverity.info,
        eventType: SyncEventType.pushOperation,
        operation: operation.operationType.name,
        entityType: operation.entityType,
        entityId: operation.entityId,
        message: 'Operación sincronizada exitosamente',
        retryCount: operation.retryCount,
      );

      return _SyncOpResult.success;
    } catch (e) {
      try {
        final idempotencyService = Get.find<IdempotencyService>();
        final idempotencyKey =
            '${operation.operationType.name}_${operation.entityType}_${operation.entityId}_${operation.id}';
        await idempotencyService.markAsFailed(
          idempotencyKey: idempotencyKey,
          errorMessage: e.toString(),
        );
      } catch (_) {}

      // ================================================================
      // REGLA DE ORO DE LA COLA: una operación solo sale de la cola cuando
      // el servidor confirmó que la tiene. Un error NUNCA la borra ni la
      // marca como completada.
      //
      //  - Falla transitoria (red, timeout, servidor caído, dependencia que
      //    aún no sube): se reintenta sola, siempre, sin límite.
      //  - Rechazo del servidor (regla de negocio / validación): se conserva
      //    como "requiere atención" con el motivo, se avisa al usuario y se
      //    reintenta sola cada cierto tiempo por si la causa se resolvió.
      //  - Ya existe en el servidor (reenvío de algo que sí llegó): es la
      //    única falla que cuenta como confirmación.
      // ================================================================
      final errorText = e.toString();
      final errorMsg = errorText.toLowerCase();

      // DELETE con 404: el registro ya no existe en el servidor, que es lo
      // que se pedía. Se confirma y no se cuenta como rechazo.
      if (isDeleteAlreadyGone(
        isDelete: operation.operationType == SyncOperationType.delete,
        error: e,
      )) {
        AppLogger.i(
          '${operation.entityType}:${operation.entityId} ya no existe en el servidor — DELETE confirmado',
          tag: 'SYNC',
        );
        await _isarDatabase.markSyncOperationCompleted(operation.id);
        _logEventSafe(
          severity: SyncEventSeverity.info,
          eventType: SyncEventType.pushOperation,
          operation: operation.operationType.name,
          entityType: operation.entityType,
          entityId: operation.entityId,
          message: 'Ya no existía en el servidor — eliminación confirmada',
          details: errorText,
          retryCount: operation.retryCount,
        );
        return _SyncOpResult.success;
      }

      final kind = classifySyncFailure(
        entityType: operation.entityType,
        error: e,
        isPermanentValidation: e is _PermanentValidationException,
      );

      // Caso legado: ops `inventory_movement_fifo` que apuntan a un endpoint
      // que ya no existe (el backend hoy maneja FIFO al crear la factura).
      // Es el ÚNICO tipo que se elimina, y solo ante "endpoint inexistente".
      final isLegacyFifoOp = operation.entityType == 'inventory_movement_fifo';
      final isEndpointNotFound = errorMsg.contains('cannot post') ||
          errorMsg.contains('cannot get') ||
          errorMsg.contains('cannot patch') ||
          errorMsg.contains('cannot delete') ||
          (e is ServerException && e.statusCode == 404);
      if (isLegacyFifoOp && isEndpointNotFound) {
        AppLogger.w(
          '🚫 Op FIFO legada ${operation.entityId} apunta a endpoint inexistente. Eliminando.',
          tag: 'SYNC',
        );
        try {
          await _isarDatabase.deleteSyncOperation(operation.id);
        } catch (_) {}
        unawaited(_cleanupOrphanedFifoOperations());
        await _updatePendingCount();
        return _SyncOpResult.failure;
      }

      // Log persistente para módulo de diagnóstico
      _logEventSafe(
        severity: kind == SyncFailureKind.transient
            ? SyncEventSeverity.warning // se reintentará sola
            : SyncEventSeverity.error, // requiere atención
        eventType: kind == SyncFailureKind.transient
            ? SyncEventType.network
            : SyncEventType.pushOperation,
        operation: operation.operationType.name,
        entityType: operation.entityType,
        entityId: operation.entityId,
        message: switch (kind) {
          SyncFailureKind.transient => 'Operación pendiente — se reintentará sola',
          SyncFailureKind.alreadyOnServer => 'El servidor ya tenía esta operación',
          SyncFailureKind.subscription => 'Sync en pausa — suscripción vencida',
          SyncFailureKind.rejected => 'El servidor rechazó la operación — requiere atención',
        },
        details: errorText,
        retryCount: operation.retryCount,
      );

      switch (kind) {
        case SyncFailureKind.alreadyOnServer:
          // El servidor ya tiene este registro: un envío anterior sí llegó
          // y solo se perdió la respuesta.
          AppLogger.w(
            '${operation.entityType}:${operation.entityId} ya existe en el servidor — confirmada: $e',
            tag: 'SYNC',
          );
          await _isarDatabase.markSyncOperationCompleted(operation.id);
          return _SyncOpResult.success;

        case SyncFailureKind.subscription:
          // 🔒 Suscripción vencida: se pausa todo el sync, pero la operación
          // SE CONSERVA. Al renovar se sube sola. (Antes se marcaba como
          // completada y ese dato se perdía.)
          _subscriptionBlockedUntil = DateTime.now().add(_subscriptionBlockDuration);
          AppLogger.w(
            'Sync en pausa por suscripción vencida hasta ${_subscriptionBlockedUntil!.toIso8601String()}. La operación se conserva en la cola.',
            tag: 'SYNC',
          );
          // Mostrar el diálogo una sola vez por sesión para no hostigar.
          if (!_subscriptionDialogShown) {
            _subscriptionDialogShown = true;
            _showSubscriptionExpiredDialog();
          }
          await _isarDatabase.markSyncOperationRetryLater(
            operation.id,
            'SUSCRIPCIÓN VENCIDA: se subirá sola al renovar. $errorText',
            maxRetries: SyncConfig.maxRetries,
          );
          return _SyncOpResult.failure;

        case SyncFailureKind.rejected:
          final reason = e is _PermanentValidationException
              ? 'RECHAZADA POR EL SERVIDOR: ${e.backendMessage} (HTTP ${e.statusCode})'
              : 'RECHAZADA POR EL SERVIDOR: $errorText';
          AppLogger.w(
            '${operation.entityType}:${operation.entityId} rechazada por el servidor — se conserva y requiere atención: $e',
            tag: 'SYNC',
          );
          await _isarDatabase.markSyncOperationRejected(
            operation.id,
            reason,
            maxRetries: SyncConfig.maxRetries,
          );
          // El usuario tiene que enterarse: no se guardó en el servidor.
          _notifyUserIfRejected(operation, e);
          return _SyncOpResult.failure;

        case SyncFailureKind.transient:
          AppLogger.d(
            '${operation.entityType}:${operation.entityId} pendiente — se reintentará sola: $e',
            tag: 'SYNC',
          );
          await _isarDatabase.markSyncOperationRetryLater(
            operation.id,
            errorText,
            maxRetries: SyncConfig.maxRetries,
          );
          return _SyncOpResult.failure;
      }
    }
  }

  /// Muestra el diálogo de suscripción expirada de forma segura (post-frame).
  /// Llamado cuando el sync detecta un 403 por primera vez en la sesión.
  ///
  /// Pasa por el `SubscriptionAlertService` para no duplicar el aviso
  /// si el usuario ya lo vio recientemente desde otro flujo (validation
  /// service, error handler, dashboard onReady). Cooldown 2h en
  /// memoria/storage centralizado.
  void _showSubscriptionExpiredDialog() {
    try {
      Future.microtask(() async {
        try {
          // Consulta central — si está en cooldown, no mostramos.
          if (Get.isRegistered<SubscriptionAlertService>()) {
            final svc = Get.find<SubscriptionAlertService>();
            final allowed = await svc.tryShow(
              level: SubscriptionAlertLevel.expired,
              daysUntilExpiration: 0,
            );
            if (!allowed) {
              AppLogger.d(
                'Dialog de sync expirado suprimido por cooldown central',
                tag: 'SYNC',
              );
              return;
            }
          }
          SubscriptionErrorDialog.showSubscriptionExpired(
            customMessage:
                'Algunas operaciones creadas sin internet (productos, '
                'facturas, etc.) no pudieron sincronizarse porque tu '
                'suscripción expiró. Renueva tu plan para continuar.',
            onUpgradePressed: () {
              Get.toNamed('/settings/subscription');
            },
          );
        } catch (e) {
          AppLogger.w('No se pudo mostrar diálogo de suscripción: $e', tag: 'SYNC');
        }
      });
    } catch (_) {}
  }

  /// ✅ ORDENAR OPERACIONES POR DEPENDENCIAS
  /// - Categories primero (CREATE antes que UPDATE/DELETE)
  /// - Products después (dependen de Categories)
  /// - Customers después
  /// - Otros tipos al final
  List<SyncOperation> _sortOperationsByDependencies(
    List<SyncOperation> operations,
  ) {
    // Definir orden de prioridad por tipo de entidad
    final priorityOrder = {
      'Category': 1, // Primero: Categories
      'Product': 2, // Segundo: Products (dependen de categories)
      'Customer': 3, // Tercero: Customers
      'Expense': 4, // Cuarto: Expenses
    };

    // Definir orden de prioridad por tipo de operación
    final operationOrder = {
      SyncOperationType.create: 1, // CREATE primero
      SyncOperationType.update: 2, // UPDATE segundo
      SyncOperationType.delete: 3, // DELETE al final
    };

    // Ordenar primero por tipo de entidad, luego por tipo de operación
    final sorted = List<SyncOperation>.from(operations);
    sorted.sort((a, b) {
      final aPriority = priorityOrder[a.entityType] ?? 999;
      final bPriority = priorityOrder[b.entityType] ?? 999;

      if (aPriority != bPriority) {
        return aPriority.compareTo(bPriority);
      }

      // Si mismo tipo de entidad, ordenar por tipo de operación
      final aOpPriority = operationOrder[a.operationType] ?? 999;
      final bOpPriority = operationOrder[b.operationType] ?? 999;

      return aOpPriority.compareTo(bOpPriority);
    });

    // Debug: Mostrar orden de sincronización
    if (sorted.isNotEmpty) {
      AppLogger.d(
        'Orden de sincronización: ${sorted.map((op) => '${op.entityType}:${op.operationType.name}').join(', ')}',
        tag: 'SYNC',
      );
    }

    return sorted;
  }

  /// Agregar operación a la cola de sincronización
  Future<void> addOperation({
    required String entityType,
    required String entityId,
    required SyncOperationType operationType,
    required Map<String, dynamic> data,
    required String organizationId,
    int priority = 0,
  }) async {
    try {
      await _addOperationUnguarded(
        entityType: entityType,
        entityId: entityId,
        operationType: operationType,
        data: data,
        organizationId: organizationId,
        priority: priority,
      );
    } catch (e) {
      // Un cambio que no se pudo encolar NO va a llegar al servidor. Muchos
      // llamadores solo registran este error en el log; por eso el aviso al
      // usuario se da aquí, de forma central, y luego se relanza.
      _alertOperationNotQueued(entityType, e);
      rethrow;
    }
  }

  /// Aviso visible cuando un cambio local no pudo guardarse en la cola.
  void _alertOperationNotQueued(String entityType, Object error) {
    AppLogger.e(
      'CRÍTICO: no se pudo encolar operación de $entityType: $error',
      tag: 'SYNC',
    );
    _addCriticalIssue(SyncIssue(
      code: SyncErrorCodes.unknownError,
      message: 'No se pudo guardar una operación pendiente ($entityType): $error',
      severity: IssueSeverity.error,
    ));
    try {
      Get.snackbar(
        'Cambio NO guardado para sincronizar',
        'No se pudo guardar este cambio en la cola de sincronización, así que '
            'no llegará al servidor. Vuelve a intentarlo.\n$error',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.red.shade700,
        colorText: Colors.white,
        icon: const Icon(Icons.error_outline, color: Colors.white),
        duration: const Duration(seconds: 30),
        isDismissible: true,
        shouldIconPulse: false,
      );
    } catch (_) {}
  }

  static const String _lastOrganizationIdPrefKey = 'sync_last_organization_id';
  String? _lastKnownOrganizationId;

  /// Recuerda la organización con la que trabaja este dispositivo.
  void _rememberOrganizationId(String organizationId) {
    if (organizationId.isEmpty || organizationId == _lastKnownOrganizationId) return;
    _lastKnownOrganizationId = organizationId;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_lastOrganizationIdPrefKey, organizationId);
      } catch (_) {}
    }());
  }

  /// Organización a usar cuando el llamador no la proporcionó: la del usuario
  /// en sesión y, si aún no está cargado, la última conocida. Solo se usa la
  /// última conocida si hay una sesión iniciada (al cerrar sesión se limpia).
  Future<String> _resolveOrganizationIdFallback() async {
    try {
      if (Get.isRegistered<AuthController>()) {
        final current = Get.find<AuthController>().currentUser?.organizationId;
        if (current != null && current.isNotEmpty) return current;
      }
    } catch (_) {}
    if (!await _isUserAuthenticated()) return '';
    if (_lastKnownOrganizationId != null && _lastKnownOrganizationId!.isNotEmpty) {
      return _lastKnownOrganizationId!;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_lastOrganizationIdPrefKey) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> _addOperationUnguarded({
    required String entityType,
    required String entityId,
    required SyncOperationType operationType,
    required Map<String, dynamic> data,
    required String organizationId,
    int priority = 0,
  }) async {
    // ✅ VALIDACIONES DE DATOS
    // 1. Validar tipo de entidad
    //
    // 1.a Read-only: si algo intenta encolar una entidad que sólo se
    // descarga del servidor (suscripciones, almacenes, lotes regenerados
    // por FIFO, notificaciones), descartamos sin crash. Antes esto
    // crasheaba con ArgumentError → quedaban fallos silenciosos
    // imposibles de debuggear. Ahora dejamos rastro en log y la
    // operación simplemente no entra a la cola.
    if (SyncConfig.isReadOnlyEntity(entityType)) {
      AppLogger.w(
        'Operación descartada — $entityType es read-only (solo PULL, backend la genera). '
        'entityId=$entityId op=$operationType',
        tag: 'SYNC',
      );
      return;
    }

    if (!SyncConfig.isEntityTypeSupported(entityType)) {
      AppLogger.e(
        'Tipo de entidad no soportado: $entityType',
        tag: 'SYNC',
      );
      throw ArgumentError('Tipo de entidad no soportado: $entityType');
    }

    // 2. Validar entityId
    if (entityId.isEmpty) {
      AppLogger.e('entityId no puede estar vacío', tag: 'SYNC');
      throw ArgumentError('entityId no puede estar vacío');
    }
    if (entityId.length > SyncConfig.maxEntityIdLength) {
      AppLogger.e(
        'entityId excede longitud máxima: ${entityId.length} > ${SyncConfig.maxEntityIdLength}',
        tag: 'SYNC',
      );
      throw ArgumentError('entityId excede longitud máxima permitida');
    }

    // 3. Resolver organizationId. Si el llamador no lo tiene a mano (usuario
    // aún cargando, sesión recién restaurada), se usa el último conocido en
    // este dispositivo en vez de perder la operación.
    if (organizationId.isEmpty) {
      organizationId = await _resolveOrganizationIdFallback();
    }
    if (organizationId.isEmpty) {
      AppLogger.e('organizationId no puede estar vacío', tag: 'SYNC');
      throw ArgumentError('organizationId no puede estar vacío');
    }
    _rememberOrganizationId(organizationId);

    // 4. Validar tamaño del payload
    final payloadJson = jsonEncode(data);
    if (payloadJson.length > SyncConfig.maxPayloadSizeBytes) {
      AppLogger.e(
        'Payload excede tamaño máximo: ${payloadJson.length} bytes > ${SyncConfig.maxPayloadSizeBytes} bytes',
        tag: 'SYNC',
      );
      throw ArgumentError('Payload excede el tamaño máximo permitido');
    }

    // 5. Para Invoice: validar que tenga items
    if ((entityType == 'Invoice' || entityType == 'invoice') &&
        operationType == SyncOperationType.create) {
      final items = data['items'];
      if (items == null || (items is List && items.isEmpty)) {
        AppLogger.e(
          'Factura sin items no puede ser sincronizada: $entityId',
          tag: 'SYNC',
        );
        throw ArgumentError('Una factura debe tener al menos un item');
      }
    }

    try {
      final operation = SyncOperation.create(
        entityType: entityType,
        entityId: entityId,
        operationType: operationType,
        payload: payloadJson,
        organizationId: organizationId,
        priority: priority,
      );

      // Escribir en la cola con reintentos: un fallo momentáneo de la base
      // local no puede costar la operación.
      Object? lastWriteError;
      for (var attempt = 1; attempt <= 3; attempt++) {
        try {
          await _isarDatabase.addSyncOperation(operation);
          lastWriteError = null;
          break;
        } catch (writeError) {
          lastWriteError = writeError;
          AppLogger.w(
            'Fallo al escribir en la cola (intento $attempt/3): $writeError',
            tag: 'SYNC',
          );
          await Future<void>.delayed(Duration(milliseconds: 150 * attempt));
        }
      }
      if (lastWriteError != null) {
        throw lastWriteError;
      }

      // Si esta operación se encola porque un intento EN LÍNEA acaba de
      // quedar incierto (sin respuesta / 5xx), hereda su clave de
      // idempotencia: al subir la cola, el servidor devolverá lo que ya
      // había procesado en vez de crearlo otra vez. No aplica a operaciones
      // encoladas desde dentro del propio proceso de sync.
      if (Zone.current[ApiInterceptor.syncOperationZoneKey] == null) {
        await _saveInheritedKeys(
          operation,
          ApiInterceptor.claimUncertainWrites(entityType: entityType),
        );
      }

      if (_queueBurstDepth > 0) {
        // Dentro de una venta: se cuenta una sola vez al terminar.
        _queueBurstDirty = true;
      } else {
        await _updatePendingCount();
      }

      AppLogger.i(
        'Operación agregada a cola: $entityType ${operationType.name} (ID: $entityId)',
        tag: 'SYNC',
      );

      // Subir enseguida si hay conexión, SIN esperar: quien guardó (p. ej.
      // una venta) ya terminó; antes esperaba toda la subida de la cola y,
      // con internet lento, el cajero quedaba esperando.
      if (_isOnline.value) {
        try {
          final networkInfo = Get.find<NetworkInfo>();
          if (networkInfo.isServerReachable) {
            unawaited(syncAll().catchError((_) {}));
          }
        } catch (_) {
          // Si no se puede obtener NetworkInfo, intentar sync de todos modos
          unawaited(syncAll().catchError((_) {}));
        }
      }
    } catch (e) {
      AppLogger.e('Error agregando operación a cola: $e', tag: 'SYNC');
      rethrow;
    }
  }

  /// Agregar operación para el usuario actual autenticado
  ///
  /// Este método helper obtiene automáticamente el organizationId del usuario
  /// autenticado, evitando tener que pasarlo manualmente en cada llamada.
  ///
  /// Lanza excepción si no hay usuario autenticado.
  Future<void> addOperationForCurrentUser({
    required String entityType,
    required String entityId,
    required SyncOperationType operationType,
    required Map<String, dynamic> data,
    int priority = 0,
  }) async {
    try {
      // Obtener organizationId del usuario autenticado
      final authController = Get.find<AuthController>();
      final currentUser = authController.currentUser;

      if (currentUser == null) {
        throw Exception(
          'No hay usuario autenticado para agregar operación de sincronización',
        );
      }

      final organizationId = currentUser.organizationId;

      // Llamar al método addOperation con el organizationId obtenido
      return addOperation(
        entityType: entityType,
        entityId: entityId,
        operationType: operationType,
        data: data,
        organizationId: organizationId,
        priority: priority,
      );
    } catch (e) {
      AppLogger.e(
        'Error agregando operación para usuario actual: $e',
        tag: 'SYNC',
      );
      rethrow;
    }
  }

  /// Forzar sincronización manual.
  ///
  /// Cuando el usuario pide explícitamente sincronizar (botón en la
  /// pantalla de Diagnóstico, retry de operaciones fallidas, etc.), NO
  /// confiamos en el cache de `isServerReachable`. El cache puede estar
  /// stale: el servidor pudo haberse caído por minutos y el flag quedó
  /// en false, pero ya está vivo y el usuario quiere usarlo.
  ///
  /// Hacemos un health-check fresh (~5s) y, si el servidor responde,
  /// reseteamos el flag antes de proceder. Sin este reset, `syncAll()`
  /// aborta inmediatamente con "Servidor no alcanzable, omitiendo
  /// sincronización" y las operaciones offline jamás se sincronizan.
  Future<void> forceSyncNow() async {
    AppLogger.i('Sincronización manual forzada', tag: 'SYNC');

    try {
      final networkInfo = Get.find<NetworkInfo>();
      if (!networkInfo.isServerReachable) {
        AppLogger.d(
          'Sync manual: cache marca servidor como inalcanzable, '
          'verificando con health-check fresh...',
          tag: 'SYNC',
        );
        final reachable = await networkInfo.canReachServer(
          timeout: const Duration(seconds: 5),
        );
        if (reachable) {
          networkInfo.resetServerReachability();
          AppLogger.i(
            'Sync manual: servidor recuperado, procediendo',
            tag: 'SYNC',
          );
        } else {
          AppLogger.w(
            'Sync manual: servidor confirmado inalcanzable',
            tag: 'SYNC',
          );
          // syncAll() detectará el flag false y abortará igualmente,
          // pero ahora con confirmación real, no cache stale.
        }
      }
    } catch (e) {
      AppLogger.w(
        'Error verificando servidor en sync manual: $e',
        tag: 'SYNC',
      );
    }

    await syncAll(ignoreBackoff: true);
  }

  /// Limpiar operaciones antiguas completadas
  Future<void> cleanOldOperations() async {
    try {
      await _isarDatabase.cleanOldSyncOperations();
      await _updatePendingCount();
    } catch (e) {
      AppLogger.e('Error limpiando operaciones antiguas: $e', tag: 'SYNC');
    }
  }

  /// Obtener estadísticas de sincronización
  Future<Map<String, int>> getSyncStats() async {
    return await _isarDatabase.getSyncOperationsCounts();
  }

  /// 📊 Obtener información de salud de la cola de sincronización
  ///
  /// Retorna un mapa con información útil para diagnóstico:
  /// - totalPending: operaciones pendientes
  /// - totalFailed: operaciones fallidas
  /// - permanentlyFailed: operaciones que excedieron reintentos (>= 10)
  /// - invoicesWithoutItems: facturas con items vacíos
  /// - hasIssues: true si hay problemas que requieren atención
  Future<Map<String, dynamic>> getSyncQueueHealth() async {
    try {
      final stats = await _isarDatabase.getSyncOperationsCounts();
      final failedOperations = await _isarDatabase.getFailedSyncOperations();
      final pendingOperations = await _isarDatabase.getPendingSyncOperations();

      // Contar operaciones permanentemente fallidas
      int permanentlyFailed = 0;
      int invoicesWithoutItems = 0;

      for (final op in failedOperations) {
        if (op.retryCount >= SyncConfig.maxRetries) {
          permanentlyFailed++;
        }
      }

      // Verificar facturas sin items en operaciones pendientes
      for (final op in pendingOperations.where((o) => o.entityType == 'Invoice')) {
        try {
          final data = jsonDecode(op.payload);
          final items = data['items'];
          if (items == null || (items is List && items.isEmpty)) {
            invoicesWithoutItems++;
          }
        } catch (_) {}
      }

      final hasIssues = permanentlyFailed > 0 || invoicesWithoutItems > 0;

      return {
        'totalPending': stats['pending'] ?? 0,
        'totalFailed': stats['failed'] ?? 0,
        'totalCompleted': stats['completed'] ?? 0,
        'permanentlyFailed': permanentlyFailed,
        'invoicesWithoutItems': invoicesWithoutItems,
        'hasIssues': hasIssues,
        'lastSyncTime': _lastSyncTime.value?.toIso8601String(),
        'isOnline': _isOnline.value,
        'syncState': _syncState.value.name,
      };
    } catch (e) {
      AppLogger.e('Error obteniendo salud de cola de sync: $e', tag: 'SYNC');
      return {
        'error': e.toString(),
        'hasIssues': true,
      };
    }
  }

  /// Reanudar sincronización de operaciones fallidas
  ///
  /// Este método:
  /// 1. Obtiene todas las operaciones con estado 'failed'
  /// 2. Las marca como 'pending' para reintentar
  /// 3. Aplica exponential backoff si han fallado múltiples veces
  /// 4. Llama a syncAll() para procesarlas
  Future<void> retryFailedOperations() async {
    if (!_isOnline.value) {
      AppLogger.w('Sin conexión, no se puede reintentar', tag: 'SYNC');
      return;
    }

    AppLogger.i('Reintentando operaciones fallidas...', tag: 'SYNC');

    try {
      // Obtener operaciones fallidas
      final failedOperations = await _isarDatabase.getFailedSyncOperations();

      if (failedOperations.isEmpty) {
        AppLogger.i('No hay operaciones fallidas para reintentar', tag: 'SYNC');
        return;
      }

      AppLogger.i(
        'Encontradas ${failedOperations.length} operaciones fallidas',
        tag: 'SYNC',
      );

      int retriedCount = 0;
      int skippedCount = 0;

      for (final operation in failedOperations) {
        // Verificar si ha excedido el máximo de reintentos (10)
        if (operation.retryCount >= SyncConfig.maxRetries) {
          AppLogger.d(
            'Operación ${operation.entityType}:${operation.entityId} excedió máximo de reintentos (${operation.retryCount})',
            tag: 'SYNC',
          );
          skippedCount++;
          continue;
        }

        // Aplicar exponential backoff
        final delay = _getRetryDelay(operation.retryCount);
        final lastAttempt = operation.updatedAt ?? operation.createdAt;
        final timeSinceLastAttempt = DateTime.now().difference(lastAttempt);

        if (timeSinceLastAttempt < delay) {
          AppLogger.d(
            'Operación ${operation.entityType}:${operation.entityId} en backoff (esperar ${delay.inSeconds - timeSinceLastAttempt.inSeconds}s más)',
            tag: 'SYNC',
          );
          skippedCount++;
          continue;
        }

        // Marcar como pending para reintentar
        await _isarDatabase.markSyncOperationPending(operation.id);
        retriedCount++;
        AppLogger.d(
          'Operación ${operation.entityType}:${operation.entityId} marcada para reintento (#${operation.retryCount + 1})',
          tag: 'SYNC',
        );
      }

      await _updatePendingCount();

      if (retriedCount > 0) {
        AppLogger.i(
          'Reintentos: $retriedCount operaciones, $skippedCount omitidas',
          tag: 'SYNC',
        );
        await syncAll();
      } else {
        AppLogger.d(
          'Todas las operaciones están en período de backoff o excedieron reintentos',
          tag: 'SYNC',
        );
      }
    } catch (e) {
      AppLogger.e('Error reintentando operaciones fallidas: $e', tag: 'SYNC');
    }
  }

  /// Forzar reintento de operaciones que excedieron el máximo de reintentos.
  ///
  /// `retryFailedOperations()` ignora ops con retryCount >= maxRetries para
  /// no spammear al servidor con datos rotos. Pero cuando la causa del
  /// fallo se corrige (ej: bug de backend, datos del servidor cambiados),
  /// esas ops quedan zombi sin forma de revivir.
  ///
  /// Este método las desbloquea: resetea retryCount=0, limpia el error y
  /// las pasa a `pending`. Luego dispara `syncAll()` para procesarlas en
  /// el ciclo normal.
  ///
  /// USO: SOLO bajo acción explícita del usuario (botón "Reintentar
  /// bloqueadas"). NUNCA llamar automáticamente — defeats el propósito
  /// del límite de retries.
  Future<int> forceRetryPermanentlyFailed() async {
    if (!_isOnline.value) {
      AppLogger.w(
        'Sin conexión, no se puede reintentar bloqueadas',
        tag: 'SYNC',
      );
      return 0;
    }

    try {
      // Cubrir ops con status pending Y failed que excedieron reintentos.
      // `_isarDatabase` está tipado como `dynamic` (para mocks), así que
      // casteamos explícitamente para que el `.where()` infiera bien.
      final List<SyncOperation> all = List<SyncOperation>.from(
        await _isarDatabase.getPendingSyncOperations() as Iterable,
      );
      final blocked = all
          .where((op) => op.retryCount >= SyncConfig.maxRetries)
          .toList();

      if (blocked.isEmpty) {
        AppLogger.i('No hay operaciones bloqueadas', tag: 'SYNC');
        return 0;
      }

      AppLogger.i(
        'Desbloqueando ${blocked.length} operaciones (reset retryCount=0)',
        tag: 'SYNC',
      );

      for (final op in blocked) {
        await _isarDatabase.resetSyncOperationRetry(op.id);
      }

      await _updatePendingCount();
      // Trigger sync para que se procesen en el siguiente ciclo
      await syncAll();

      return blocked.length;
    } catch (e) {
      AppLogger.e('Error desbloqueando operaciones: $e', tag: 'SYNC');
      return 0;
    }
  }

  /// Eliminar permanentemente todas las operaciones bloqueadas.
  ///
  /// Alternativa a `forceRetryPermanentlyFailed()` cuando los datos ya
  /// no son válidos o el usuario decide descartarlos. Útil cuando el
  /// dato local quedó stale (ej: factura con cliente borrado, ítem que
  /// ya se vendió por otra vía, etc).
  ///
  /// USO: SOLO bajo acción explícita del usuario, idealmente con
  /// confirmación que indique cuántas operaciones se descartarán.
  Future<int> discardPermanentlyFailed() async {
    try {
      // Cubrir ops con status pending Y failed que excedieron reintentos.
      final List<SyncOperation> all = List<SyncOperation>.from(
        await _isarDatabase.getPendingSyncOperations() as Iterable,
      );
      final blocked = all
          .where((op) => op.retryCount >= SyncConfig.maxRetries)
          .toList();

      if (blocked.isEmpty) return 0;

      AppLogger.w(
        'Descartando ${blocked.length} operaciones bloqueadas',
        tag: 'SYNC',
      );

      for (final op in blocked) {
        await _isarDatabase.deleteSyncOperation(op.id);
      }

      await _updatePendingCount();
      return blocked.length;
    } catch (e) {
      AppLogger.e('Error descartando operaciones: $e', tag: 'SYNC');
      return 0;
    }
  }

  /// Calcula el delay de reintento usando exponential backoff
  ///
  /// Fórmula: 2^retryCount segundos, máximo 5 minutos (300s)
  /// Ejemplo: retry 0 = 1s, retry 1 = 2s, retry 2 = 4s, retry 3 = 8s, etc.
  Duration _getRetryDelay(int retryCount) {
    final seconds = (1 << retryCount).clamp(1, 300); // 2^retryCount, max 300s
    return Duration(seconds: seconds);
  }

  // ==================== MÉTODOS DE DEBUGGING Y LIMPIEZA ====================

  /// Listar todas las operaciones de sync (para debugging)
  Future<void> listAllSyncOperations() async {
    await _isarDatabase.listAllSyncOperations();
  }

  /// Eliminar una operación de sync específica por ID
  Future<void> deleteSyncOperation(int operationId) async {
    try {
      await _isarDatabase.deleteSyncOperation(operationId);
      await _updatePendingCount();
      AppLogger.i('Operación de sync eliminada correctamente', tag: 'SYNC');
    } catch (e) {
      AppLogger.e('Error eliminando operación de sync: $e', tag: 'SYNC');
    }
  }

  /// Eliminar todas las operaciones de sync para un entityId específico
  Future<void> deleteSyncOperationsByEntityId(String entityId) async {
    try {
      await _isarDatabase.deleteSyncOperationsByEntityId(entityId);
      await _updatePendingCount();
      AppLogger.i(
        'Operaciones de sync eliminadas para entityId: $entityId',
        tag: 'SYNC',
      );
    } catch (e) {
      AppLogger.e('Error eliminando operaciones de sync: $e', tag: 'SYNC');
    }
  }

  /// 🗑️ Limpiar operaciones permanentemente fallidas (>10 reintentos)
  ///
  /// Repara operaciones de InventoryMovement que tienen referenceId temporal
  /// (po_offline_xxx) porque la PO ya fue sincronizada pero el referenceId
  /// no fue actualizado en el payload del movimiento.
  /// Resetea el retryCount y status para que se reintenten.
  Future<void> _repairMovementsWithTempReferenceId() async {
    try {
      // Reparar operaciones fallidas Y pendientes
      final allOps = await _isarDatabase.getPendingSyncOperations();
      int repairedCount = 0;

      // Mapeo de tipos frontend → backend
      const typeMapping = {
        'inbound': 'purchase',
        'outbound': 'sale',
        'transferIn': 'transfer_in',
        'transferOut': 'transfer_out',
      };

      for (final op in allOps) {
        if ((op.entityType == 'InventoryMovement' || op.entityType == 'inventory_movement') &&
            op.operationType == SyncOperationType.create) {
          try {
            final data = jsonDecode(op.payload);
            bool needsRepair = false;

            // Fix 1: Corregir type de frontend enum a backend value
            final currentType = data['type'] as String?;
            if (currentType != null && typeMapping.containsKey(currentType)) {
              data['type'] = typeMapping[currentType];
              needsRepair = true;
              AppLogger.d(
                'Corrigiendo type en InventoryMovement ${op.entityId}: $currentType → ${data['type']}',
                tag: 'SYNC',
              );
            }

            // Fix 2: Resolver referenceId temporal
            final refId = data['referenceId'] as String?;
            if (refId != null &&
                (refId.startsWith('po_offline_') || refId.startsWith('po_'))) {
              final isar = IsarDatabase.instance.database;
              final isarPO = await isar.isarPurchaseOrders
                  .filter()
                  .serverIdEqualTo(refId)
                  .findFirst();

              if (isarPO == null) {
                data['referenceId'] = null;
                needsRepair = true;
                AppLogger.d(
                  'Eliminando referenceId temporal en InventoryMovement ${op.entityId}: $refId',
                  tag: 'SYNC',
                );
              }
            }

            if (needsRepair) {
              await _isarDatabase.updateSyncOperationPayload(
                op.id,
                jsonEncode(data),
              );

              // Resetear retryCount si la operación estaba fallida
              if (op.retryCount > 0) {
                final isar = IsarDatabase.instance.database;
                await isar.writeTxn(() async {
                  final freshOp = await isar.syncOperations.get(op.id);
                  if (freshOp != null) {
                    freshOp.retryCount = 0;
                    freshOp.status = SyncStatus.pending;
                    freshOp.error = null;
                    freshOp.updatedAt = DateTime.now();
                    await isar.syncOperations.put(freshOp);
                  }
                });
              }

              repairedCount++;
              AppLogger.i(
                'Reparado InventoryMovement ${op.entityId}: payload corregido y reseteado para reintento',
                tag: 'SYNC',
              );
            }
          } catch (e) {
            AppLogger.w('Error reparando operación ${op.entityId}: $e', tag: 'SYNC');
          }
        }
      }

      if (repairedCount > 0) {
        await _updatePendingCount();
        AppLogger.i(
          'Reparadas $repairedCount operaciones de InventoryMovement',
          tag: 'SYNC',
        );
      }
    } catch (e) {
      AppLogger.w('Error en reparación de movimientos: $e', tag: 'SYNC');
    }
  }

  /// Este método elimina operaciones que han excedido el máximo de reintentos
  /// y ya no pueden sincronizarse. Útil para limpiar la cola de operaciones
  /// que nunca podrán completarse.
  ///
  /// 🧹 Purga ops `inventory_movement_fifo` bloqueadas (retry >= maxRetries).
  ///
  /// Estas ops apuntan a `POST /inventory/movements/process-outbound-fifo`
  /// que NO existe en el backend actual (404). El backend descuenta FIFO
  /// automáticamente al crear factura via `registerSale()`. Una op FIFO en
  /// la cola es ruido — no se puede sincronizar y bloquea el contador.
  ///
  /// A diferencia de `_cleanupOrphanedFifoOperations`, esto NO mira si la
  /// factura asociada está pendiente: el endpoint NO existe, no hay nada
  /// que esperar. Si la op alcanzó el max de retries, fuera.
  /// Cierra los DELETE que quedaron "fallidos" porque el servidor respondió
  /// 404: el registro ya no existe allá, así que la eliminación está hecha.
  Future<void> _confirmFailedDeletesAlreadyGone() async {
    try {
      final isar = IsarDatabase.instance.database;
      final failedDeletes = await isar.syncOperations
          .filter()
          .statusEqualTo(SyncStatus.failed)
          .and()
          .operationTypeEqualTo(SyncOperationType.delete)
          .findAll();
      var confirmed = 0;
      for (final op in failedDeletes) {
        if (isFailedDeleteAlreadyGone(isDelete: true, storedError: op.error)) {
          await _isarDatabase.markSyncOperationCompleted(op.id);
          confirmed++;
        }
      }
      if (confirmed > 0) {
        AppLogger.i(
          '$confirmed eliminaciones fallidas con 404 confirmadas (ya no existían en el servidor)',
          tag: 'SYNC',
        );
        await _updatePendingCount();
      }
    } catch (e) {
      AppLogger.w('Error confirmando eliminaciones con 404: $e', tag: 'SYNC');
    }
  }

  Future<void> _purgeBlockedFifoOperations() async {
    try {
      final isar = IsarDatabase.instance.database;
      final blocked = await isar.syncOperations
          .filter()
          .entityTypeEqualTo('inventory_movement_fifo')
          .findAll();

      if (blocked.isEmpty) return;

      int deleted = 0;
      for (final op in blocked) {
        if (op.retryCount >= SyncConfig.maxRetries) {
          await _isarDatabase.deleteSyncOperation(op.id);
          deleted++;
        }
      }
      if (deleted > 0) {
        AppLogger.i(
          '🧹 Purgadas $deleted ops inventory_movement_fifo bloqueadas (endpoint 404)',
          tag: 'SYNC',
        );
        await _updatePendingCount();
      }
    } catch (e) {
      AppLogger.w('Error purgando ops FIFO bloqueadas: $e', tag: 'SYNC');
    }
  }

  /// Retorna el número de operaciones eliminadas.
  /// 🧹 Elimina operaciones inventory_movement_fifo huérfanas.
  ///
  /// Estas ops se crean cuando una venta offline descuenta inventario FIFO.
  /// El backend ya descuenta inventario automáticamente al crear la factura
  /// (invoices.service.ts → registerSale), así que enviar estas ops causaría
  /// DOBLE DEDUCCIÓN. Además, el endpoint process-outbound-fifo NO existe (404).
  ///
  /// Si la Invoice asociada ya se sincronizó (no está en pending ops),
  /// estas ops FIFO deben eliminarse.
  Future<void> _cleanupOrphanedFifoOperations() async {
    try {
      final isar = IsarDatabase.instance.database;
      final allOps = await isar.syncOperations
          .filter()
          .entityTypeEqualTo('inventory_movement_fifo')
          .findAll();

      if (allOps.isEmpty) return;

      // Obtener entityIds de Invoices pendientes de sync
      final pendingInvoiceIds = (await isar.syncOperations
          .filter()
          .group((q) => q
              .entityTypeEqualTo('Invoice')
              .or()
              .entityTypeEqualTo('invoice'))
          .and()
          .group((q) => q
              .statusEqualTo(SyncStatus.pending)
              .or()
              .statusEqualTo(SyncStatus.failed))
          .findAll())
          .map((op) => op.entityId)
          .toSet();

      int deleted = 0;
      for (final op in allOps) {
        try {
          final payload = jsonDecode(op.payload);
          final refId = payload['referenceId'] as String?;
          final refType = payload['referenceType'] as String?;

          // Si es una op FIFO de factura y la factura ya NO está pendiente → eliminar
          if (refType == 'invoice' && refId != null && !pendingInvoiceIds.contains(refId)) {
            // Invoice ya sincronizada → FIFO op no necesaria (backend ya descontó)
            await _isarDatabase.deleteSyncOperation(op.id);
            deleted++;
          } else if (refType != 'invoice') {
            // No es referencia a invoice → huérfana, eliminar
            await _isarDatabase.deleteSyncOperation(op.id);
            deleted++;
          }
        } catch (_) {
          // Payload corrupto → eliminar
          await _isarDatabase.deleteSyncOperation(op.id);
          deleted++;
        }
      }

      if (deleted > 0) {
        await _updatePendingCount();
        AppLogger.i(
          '🧹 Eliminadas $deleted ops inventory_movement_fifo huérfanas (backend ya maneja FIFO al crear factura)',
          tag: 'SYNC',
        );
      }
    } catch (e) {
      AppLogger.w('Error limpiando ops FIFO huérfanas: $e', tag: 'SYNC');
    }
  }

  /// 🧹 Limpia registros offline huérfanos de inventario que causan stock duplicado.
  ///
  /// Problema: Cuando un PO se recibe offline, se crean batches con serverId 'batch_offline_*'.
  /// Cuando el PO se sincroniza y FullSync trae los batches reales del servidor,
  /// los batch_offline_ no se eliminan → el stock se cuenta doble.
  ///
  /// Esta rutina elimina batch_offline_ cuyo PO ya no está pendiente de sync,
  /// y también elimina product_offline_ huérfanos.
  Future<void> _cleanupOrphanedOfflineInventoryRecords() async {
    try {
      final isar = IsarDatabase.instance.database;

      // Obtener IDs de entidades con operaciones pendientes de sync
      final pendingOps = await _isarDatabase.getPendingSyncOperations();
      final pendingEntityIds = pendingOps.map((op) => op.entityId).toSet();

      int totalCleaned = 0;

      // 1. Limpiar batches con prefijo batch_offline_
      final offlineBatches = await isar.isarInventoryBatchs
          .filter()
          .serverIdStartsWith('batch_offline_')
          .findAll();

      if (offlineBatches.isNotEmpty) {
        // Solo borrar si el PO asociado ya NO está pendiente de sync
        final toDelete = offlineBatches.where((b) {
          if (b.purchaseOrderId != null &&
              b.purchaseOrderId!.isNotEmpty &&
              pendingEntityIds.contains(b.purchaseOrderId)) {
            return false; // PO aún pendiente, preservar batch
          }
          return true;
        }).toList();

        if (toDelete.isNotEmpty) {
          await isar.writeTxn(() async {
            await isar.isarInventoryBatchs
                .deleteAll(toDelete.map((b) => b.id).toList());
          });
          totalCleaned += toDelete.length;
          AppLogger.i(
            '🧹 Eliminados ${toDelete.length} batches batch_offline_ huérfanos',
            tag: 'SYNC',
          );
        }
      }

      // 2. Limpiar productos con prefijo product_offline_
      final offlineProducts = (await isar.isarProducts
              .filter()
              .serverIdStartsWith('product_offline_')
              .findAll())
          .where((p) => !pendingEntityIds.contains(p.serverId))
          .toList();

      if (offlineProducts.isNotEmpty) {
        await isar.writeTxn(() async {
          await isar.isarProducts
              .deleteAll(offlineProducts.map((p) => p.id).toList());
        });
        totalCleaned += offlineProducts.length;
        AppLogger.i(
          '🧹 Eliminados ${offlineProducts.length} productos product_offline_ huérfanos',
          tag: 'SYNC',
        );
      }

      if (totalCleaned > 0) {
        AppLogger.i(
          '🧹 Total registros de inventario huérfanos eliminados: $totalCleaned',
          tag: 'SYNC',
        );
      }
    } catch (e) {
      AppLogger.w('Error limpiando registros de inventario huérfanos: $e', tag: 'SYNC');
    }
  }

  Future<int> cleanPermanentlyFailedOperations() async {
    try {
      AppLogger.i('Limpiando operaciones permanentemente fallidas...', tag: 'SYNC');

      final failedOperations = await _isarDatabase.getFailedSyncOperations();
      int cleanedCount = 0;

      for (final operation in failedOperations) {
        if (operation.retryCount >= SyncConfig.maxRetries) {
          AppLogger.d(
            'Eliminando operación permanentemente fallida: ${operation.entityType}:${operation.entityId} (${operation.retryCount} reintentos)',
            tag: 'SYNC',
          );
          await _isarDatabase.deleteSyncOperation(operation.id);
          cleanedCount++;
        }
      }

      if (cleanedCount > 0) {
        await _updatePendingCount();
        AppLogger.i(
          '🗑️ Eliminadas $cleanedCount operaciones permanentemente fallidas',
          tag: 'SYNC',
        );
      } else {
        AppLogger.d('No hay operaciones permanentemente fallidas para eliminar', tag: 'SYNC');
      }

      return cleanedCount;
    } catch (e) {
      AppLogger.e('Error limpiando operaciones permanentemente fallidas: $e', tag: 'SYNC');
      return 0;
    }
  }

  /// 🔧 Reparar operaciones de facturas con items vacíos
  ///
  /// Este método busca operaciones de facturas en la cola que tienen items vacíos
  /// e intenta reconstruirlos desde ISAR. Útil para reparar operaciones
  /// que se crearon antes del fix de itemsJson.
  ///
  /// Retorna el número de operaciones reparadas.
  Future<int> repairInvoiceOperationsWithMissingItems() async {
    try {
      AppLogger.i('Reparando operaciones de facturas con items vacíos...', tag: 'SYNC');

      final operations = await _isarDatabase.getPendingSyncOperations();
      int repairedCount = 0;

      for (final operation in operations.where((op) => op.entityType == 'Invoice')) {
        try {
          final data = jsonDecode(operation.payload);
          final items = data['items'];

          // Verificar si los items están vacíos o son nulos
          if (items == null || (items is List && items.isEmpty)) {
            AppLogger.d(
              'Factura ${operation.entityId} tiene items vacíos - intentando reparar',
              tag: 'SYNC',
            );

            // Intentar obtener los items desde ISAR
            final offlineRepo = Get.find<InvoiceOfflineRepository>();
            final invoiceResult = await offlineRepo.getInvoiceById(operation.entityId);

            await invoiceResult.fold(
              (failure) async {
                AppLogger.w(
                  'No se pudo obtener factura ${operation.entityId} de ISAR: ${failure.toString()}',
                  tag: 'SYNC',
                );
              },
              (invoice) async {
                if (invoice.items.isNotEmpty) {
                  // Reconstruir items desde la factura en ISAR
                  final repairedItems = invoice.items.map((item) => {
                    'productId': item.productId,
                    'description': item.description,
                    'quantity': item.quantity,
                    'unitPrice': item.unitPrice,
                    'unit': item.unit,
                    'discountPercentage': item.discountPercentage,
                    'discountAmount': item.discountAmount,
                    'notes': item.notes,
                    if (item.presentationId != null)
                      'presentationId': item.presentationId,
                  }).toList();

                  // Actualizar el payload con los items reparados
                  data['items'] = repairedItems;
                  final updatedPayload = jsonEncode(data);

                  // Actualizar la operación en la base de datos
                  await _isarDatabase.updateSyncOperationPayload(
                    operation.id,
                    updatedPayload,
                  );

                  AppLogger.i(
                    '✅ Factura ${operation.entityId} reparada con ${repairedItems.length} items',
                    tag: 'SYNC',
                  );
                  repairedCount++;
                } else {
                  AppLogger.w(
                    'Factura ${operation.entityId} también tiene items vacíos en ISAR - no se puede reparar',
                    tag: 'SYNC',
                  );
                }
              },
            );
          }
        } catch (e) {
          AppLogger.w(
            'Error procesando operación ${operation.id}: $e',
            tag: 'SYNC',
          );
        }
      }

      if (repairedCount > 0) {
        AppLogger.i(
          '🔧 Reparadas $repairedCount operaciones de facturas',
          tag: 'SYNC',
        );
      } else {
        AppLogger.d('No hay operaciones de facturas para reparar', tag: 'SYNC');
      }

      return repairedCount;
    } catch (e) {
      AppLogger.e('Error reparando operaciones de facturas: $e', tag: 'SYNC');
      return 0;
    }
  }

  /// 🧹 Limpiar operaciones con referencias offline inválidas
  /// Este método detecta y elimina operaciones de productos que referencian
  /// categorías offline que no tienen operación de sync pendiente (huérfanas)
  Future<void> _cleanInvalidOfflineReferences() async {
    try {
      AppLogger.d('Verificando referencias offline inválidas...', tag: 'SYNC');

      final operations = await _isarDatabase.getPendingSyncOperations();

      // Obtener todas las operaciones de categorías pendientes
      final categoryOperations =
          operations
              .where((op) => op.entityType == 'Category')
              .map((op) => op.entityId)
              .toSet();

      int cleaned = 0;

      // Revisar operaciones de productos
      for (final operation in operations.where(
        (op) => op.entityType == 'Product',
      )) {
        try {
          final data = jsonDecode(operation.payload);
          final categoryId = data['categoryId'] as String?;

          // Si el producto referencia una categoría offline...
          if (categoryId != null &&
              categoryId.startsWith('category_offline_')) {
            // ...y esa categoría NO tiene operación de sync pendiente...
            if (!categoryOperations.contains(categoryId)) {
              // NO se elimina: borrar aquí hacía perder el producto en
              // silencio (por ejemplo cuando su categoría ya había subido y
              // por eso ya no estaba "pendiente"). La operación se conserva;
              // si el servidor la rechaza quedará como "requiere atención"
              // con el motivo visible en Diagnóstico.
              AppLogger.w(
                'Producto con categoría offline sin operación pendiente: ${data['name']} (SKU: ${data['sku']}) - categoría: $categoryId. Se conserva en la cola.',
                tag: 'SYNC',
              );
            }
          }
        } catch (e) {
          AppLogger.w(
            'Error procesando operación ${operation.id}: $e',
            tag: 'SYNC',
          );
        }
      }

      if (cleaned > 0) {
        await _updatePendingCount();
        AppLogger.i(
          'Limpiadas $cleaned operaciones con referencias inválidas',
          tag: 'SYNC',
        );
      } else {
        AppLogger.d('No se encontraron referencias inválidas', tag: 'SYNC');
      }
    } catch (e) {
      AppLogger.e('Error en limpieza automática: $e', tag: 'SYNC');
    }
  }

  /// Limpieza one-time: Eliminar operación rota ID 9
  /// Esta operación intenta UPDATE de un producto offline que ya fue creado en el servidor
  Future<void> _cleanupBrokenOperation9() async {
    try {
      // Verificar que la base de datos esté inicializada correctamente
      if (!_isarDatabase.isInitialized) {
        AppLogger.d('ISAR no inicializado, saltando limpieza', tag: 'SYNC');
        return;
      }

      final operation = await _isarDatabase.database.syncOperations.get(9);

      if (operation != null) {
        AppLogger.d(
          'Operación rota encontrada: ${operation.entityType} (${operation.entityId}) - ${operation.operationType.name} - ${operation.status.name}',
          tag: 'SYNC',
        );

        // Verificar que es el producto offline específico que ya fue creado
        if (operation.entityId == 'product_offline_1766860497475_711632557' &&
            operation.operationType == SyncOperationType.update) {
          AppLogger.d(
            'Eliminando operación rota (producto ya fue creado en servidor)...',
            tag: 'SYNC',
          );
          await _isarDatabase.deleteSyncOperation(9);
          await _updatePendingCount();
          AppLogger.i('Operación ID 9 eliminada exitosamente', tag: 'SYNC');
        } else {
          AppLogger.w(
            'Operación ID 9 existe pero no coincide con el patrón esperado',
            tag: 'SYNC',
          );
        }
      }
      // Si operation es null, ya fue limpiada - no es necesario loggear
    } catch (e) {
      // Silenciar errores de schema mismatch - no son críticos
      if (e.toString().contains('syncOperations') ||
          e.toString().contains('NoSuchMethodError')) {
        // Schema mismatch - la base de datos necesita ser recreada
        // Esto se resuelve automáticamente al cerrar y reabrir la app
        return;
      }
      AppLogger.e('Error limpiando operación ID 9: $e', tag: 'SYNC');
    }
  }

  /// Limpieza automática: Eliminar operaciones de notificaciones dinámicas
  /// Las notificaciones dinámicas (stock_*, invoice_*, payment_*, etc.) son generadas
  /// por el dashboard y no existen como registros en la base de datos del servidor.
  /// No deben intentar sincronizarse.
  Future<void> _cleanupDynamicNotificationOperations() async {
    try {
      // Verificar que la base de datos esté inicializada correctamente
      if (!_isarDatabase.isInitialized) {
        AppLogger.d(
          'ISAR no inicializado, saltando limpieza de notificaciones dinámicas',
          tag: 'SYNC',
        );
        return;
      }

      final operations = await _isarDatabase.getPendingOperations();
      int cleaned = 0;

      // Buscar operaciones de notificaciones con IDs dinámicos
      for (final operation in operations.where(
        (op) => op.entityType == 'Notification',
      )) {
        if (_isDynamicNotification(operation.entityId)) {
          AppLogger.d(
            'Eliminando operación de notificación dinámica: ${operation.entityId}',
            tag: 'SYNC',
          );
          await _isarDatabase.deleteSyncOperation(operation.id);
          cleaned++;
        }
      }

      if (cleaned > 0) {
        await _updatePendingCount();
        AppLogger.i(
          'Limpiadas $cleaned operaciones de notificaciones dinámicas',
          tag: 'SYNC',
        );
      }
    } catch (e) {
      // Silenciar errores de schema mismatch
      if (e.toString().contains('syncOperations') ||
          e.toString().contains('NoSuchMethodError')) {
        return;
      }
      AppLogger.e(
        'Error limpiando operaciones de notificaciones dinámicas: $e',
        tag: 'SYNC',
      );
    }
  }

  // ==================== MÉTODOS DE SINCRONIZACIÓN POR ENTIDAD ====================

  /// Sincronizar operación de Product
  Future<void> _syncProductOperation(SyncOperation operation) async {
    try {
      // Importar dinámicamente el datasource de productos
      final ProductRemoteDataSource remoteDataSource =
          Get.find<ProductRemoteDataSource>();

      // Parsear payload como JSON
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d('Creando producto en servidor: ${data['name']}');

          // ✅ IMPORTANTE: Si es producto offline, leer datos ACTUALES de ISAR
          // Los datos del payload pueden estar desactualizados si el usuario editó el producto
          Map<String, dynamic> finalData = data;

          if (operation.entityId.startsWith('product_offline_')) {
            AppLogger.d(
              'Producto offline detectado - leyendo datos actuales de ISAR',
              tag: 'SYNC',
            );
            try {
              // Obtener producto actual de ISAR usando el repositorio offline
              final offlineRepo = Get.find<ProductOfflineRepository>();
              final productResult = await offlineRepo.getProductById(
                operation.entityId,
              );

              productResult.fold(
                (failure) {
                  AppLogger.w(
                    'Error obteniendo producto offline: ${failure.toString()} - usando datos del payload',
                    tag: 'SYNC',
                  );
                },
                (product) {
                  // Datos actuales de Isar; lo que falte (impuesto incluido)
                  // sale del payload de la cola.
                  finalData = productCreateDataFromLocal(
                    product,
                    Map<String, dynamic>.from(data as Map),
                  );
                  AppLogger.d(
                    'Datos actuales obtenidos de ISAR - ${product.prices?.length ?? 0} precios',
                    tag: 'SYNC',
                  );
                },
              );
            } catch (e) {
              AppLogger.w(
                'Error leyendo producto de ISAR: $e - usando datos del payload',
                tag: 'SYNC',
              );
            }
          }

          // Resolver categoryId temporal si es necesario
          String? resolvedCategoryId = finalData['categoryId'];
          if (resolvedCategoryId != null &&
              resolvedCategoryId.startsWith('category_offline_')) {
            AppLogger.d(
              'CategoryId temporal detectado: $resolvedCategoryId - buscando ID real en ISAR...',
              tag: 'SYNC',
            );
            try {
              final isar = IsarDatabase.instance.database;
              final isarCategory = await isar.isarCategorys
                  .filter()
                  .serverIdEqualTo(resolvedCategoryId)
                  .findFirst();
              if (isarCategory != null && !isarCategory.serverId.startsWith('category_offline_')) {
                resolvedCategoryId = isarCategory.serverId;
                AppLogger.d(
                  'CategoryId resuelto: $resolvedCategoryId',
                  tag: 'SYNC',
                );
              } else {
                AppLogger.w(
                  'CategoryId temporal no resuelto, enviando sin categoría',
                  tag: 'SYNC',
                );
                resolvedCategoryId = null;
              }
            } catch (e) {
              AppLogger.w(
                'Error resolviendo categoryId temporal: $e',
                tag: 'SYNC',
              );
              resolvedCategoryId = null;
            }
          }

          // Preparar request de creación
          // Acepta impuesto encolado como valor ('IVA') o nombre ('iva');
          // un texto desconocido se envía tal cual, nunca se inventa otro.
          final request = createProductRequestFromQueue(
            finalData,
            categoryId: resolvedCategoryId ?? finalData['categoryId'] ?? '',
          );

          final createdProduct = await remoteDataSource.createProduct(request);
          AppLogger.i(
            'Producto creado en servidor con ID: ${createdProduct.id}',
            tag: 'SYNC',
          );

          // ✅ Actualizar producto offline en ISAR con el nuevo ID del servidor
          if (operation.entityId.startsWith('product_offline_')) {
            try {
              final isar = IsarDatabase.instance.database;

              // 1. Actualizar serverId en ISAR con ID real del servidor
              final isarProduct = await isar.isarProducts
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarProduct != null) {
                isarProduct.serverId = createdProduct.id;
                isarProduct.markAsSynced();
                await isar.writeTxn(() async {
                  await dropServerCopy(isar.isarProducts, isarProduct.id, isarProduct.serverId);
                  await isar.isarProducts.put(isarProduct);
                });
                // Persistir mapeo temp→real para resolver referencias en futuras sesiones
                await registerTempIdMapping(operation.entityId, createdProduct.id);
                AppLogger.i(
                  'ISAR producto actualizado: ${operation.entityId} → ${createdProduct.id}',
                  tag: 'SYNC',
                );
              }

              // 2. Eliminar operaciones UPDATE obsoletas
              final pendingOps = await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                  AppLogger.d(
                    'Operación UPDATE obsoleta eliminada para ${operation.entityId}',
                    tag: 'SYNC',
                  );
                }
              }

              // 3. Actualizar productId en ops pendientes que referencian el temp ID
              final tempProductId = operation.entityId;
              final realProductId = createdProduct.id;
              for (final op in pendingOps) {
                // Actualizar en Invoice y PurchaseOrder (create + update)
                final isInvoice = op.entityType == 'Invoice' || op.entityType == 'invoice';
                final isPO = op.entityType == 'PurchaseOrder' || op.entityType == 'purchase_order';
                if (isInvoice || isPO) {
                  try {
                    final opPayload = jsonDecode(op.payload);
                    bool updated = false;

                    // Actualizar productId en items
                    if (opPayload['items'] != null) {
                      for (final item in opPayload['items']) {
                        if (item['productId'] == tempProductId) {
                          item['productId'] = realProductId;
                          updated = true;
                        }
                      }
                    }

                    if (updated) {
                      await _isarDatabase.updateSyncOperationPayload(
                        op.id,
                        jsonEncode(opPayload),
                      );
                      AppLogger.i(
                        'ProductId actualizado en ${op.entityType} pendiente: $tempProductId → $realProductId',
                        tag: 'SYNC',
                      );
                    }
                  } catch (e) {
                    AppLogger.w('Error actualizando productId en op ${op.id}: $e', tag: 'SYNC');
                  }
                }

                // Actualizar productId en InventoryMovement pendientes
                final isMovement = op.entityType == 'InventoryMovement' || op.entityType == 'inventory_movement';
                if (isMovement && op.operationType == SyncOperationType.create) {
                  try {
                    final opPayload = jsonDecode(op.payload);
                    if (opPayload['productId'] == tempProductId) {
                      opPayload['productId'] = realProductId;
                      await _isarDatabase.updateSyncOperationPayload(
                        op.id,
                        jsonEncode(opPayload),
                      );
                      AppLogger.i(
                        'ProductId actualizado en InventoryMovement pendiente ${op.entityId}: $tempProductId → $realProductId',
                        tag: 'SYNC',
                      );
                    }
                  } catch (e) {
                    AppLogger.w('Error actualizando productId en InventoryMovement op ${op.id}: $e', tag: 'SYNC');
                  }
                }
              }

              // 4. Actualizar productId en IsarPurchaseOrderItem que referencian el temp ID
              try {
                final isar = IsarDatabase.instance.database;
                final poItems = await isar.isarPurchaseOrderItems
                    .filter()
                    .productIdEqualTo(tempProductId)
                    .findAll();
                if (poItems.isNotEmpty) {
                  await isar.writeTxn(() async {
                    for (final poItem in poItems) {
                      poItem.productId = realProductId;
                    }
                    await isar.isarPurchaseOrderItems.putAll(poItems);
                  });
                  AppLogger.i(
                    'ProductId actualizado en ${poItems.length} IsarPurchaseOrderItems: $tempProductId → $realProductId',
                    tag: 'SYNC',
                  );
                }
              } catch (e) {
                AppLogger.w(
                  'Error actualizando productId en PO items ISAR: $e',
                  tag: 'SYNC',
                );
              }

              AppLogger.i(
                'Producto offline sincronizado: ${operation.entityId} → ${createdProduct.id}',
                tag: 'SYNC',
              );
            } catch (e) {
              AppLogger.w(
                'Error en post-sync de producto: $e',
                tag: 'SYNC',
              );
              // No hacer rethrow - la creación fue exitosa, este es solo cleanup
            }
          }
          break;

        case SyncOperationType.update:
          AppLogger.d(
            'Actualizando producto en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );

          // Resolver categoryId temporal en UPDATE también
          String? updateCategoryId = data['categoryId'];
          if (updateCategoryId != null &&
              updateCategoryId.startsWith('category_offline_')) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarCat = await isar.isarCategorys
                  .filter()
                  .serverIdEqualTo(updateCategoryId)
                  .findFirst();
              if (isarCat != null && !isarCat.serverId.startsWith('category_offline_')) {
                updateCategoryId = isarCat.serverId;
              } else {
                updateCategoryId = null;
              }
            } catch (_) {
              updateCategoryId = null;
            }
          }

          // Preparar request de actualización
          final updateRequest = updateProductRequestFromQueue(
            data,
            categoryId: updateCategoryId,
          );

          await remoteDataSource.updateProduct(
            operation.entityId,
            updateRequest,
          );
          AppLogger.i(
            'Producto actualizado en servidor exitosamente',
            tag: 'SYNC',
          );
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando producto en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          try {
            await remoteDataSource.deleteProduct(operation.entityId);
          } on ServerException catch (e) {
            if (!isDeleteRejection(e.statusCode)) rethrow;
            // El servidor no dejó borrarlo (existencias u órdenes abiertas): el
            // producto sigue existiendo, así que vuelve a aparecer en este equipo.
            await _restoreProductAfterRejectedDelete(operation.entityId, e.message);
            return;
          }
          AppLogger.i(
            'Producto eliminado en servidor exitosamente',
            tag: 'SYNC',
          );
          break;

        default:
          throw Exception('Operación no soportada: ${operation.operationType}');
      }
    } catch (e) {
      // Detectar errores 409 (Conflict) - Item ya existe en servidor
      if (e is ServerException && e.statusCode == 409) {
        // NO hacer rethrow - esto marcará la operación como exitosa
        return;
      }

      // Solo mostrar stackTrace si NO es error de conexión
      if (e.toString().contains('Connection refused') ||
          e.toString().contains('Connection error') ||
          e.toString().contains('Error de conexión') ||
          e.toString().contains('SocketException')) {
        // Error de conexión esperado cuando backend está offline
        rethrow;
      } else {
        // Error inesperado que necesita debugging
        rethrow;
      }
    }
  }

  /// Sincronizar operación de ProductPresentation
  Future<void> _syncProductPresentationOperation(
    SyncOperation operation,
  ) async {
    try {
      final ProductPresentationRemoteDataSource remoteDS;
      if (Get.isRegistered<ProductPresentationRemoteDataSource>()) {
        remoteDS = Get.find<ProductPresentationRemoteDataSource>();
      } else {
        remoteDS = ProductPresentationRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }

      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d(
            'Creando presentación en servidor: ${data['name']}',
            tag: 'SYNC',
          );

          // Leer datos frescos de ISAR si es presentación offline
          Map<String, dynamic> finalData = data;

          if (operation.entityId.startsWith('presentation_offline_')) {
            AppLogger.d(
              'Presentación offline detectada – leyendo datos actuales de ISAR',
              tag: 'SYNC',
            );
            try {
              final isar = IsarDatabase.instance.database;
              final isarPresentation = await isar.isarProductPresentations
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarPresentation != null) {
                finalData = {
                  'productId': isarPresentation.productId,
                  'name': isarPresentation.name,
                  'factor': isarPresentation.factor,
                  'price': isarPresentation.price,
                  'currency': isarPresentation.currency,
                  'barcode': isarPresentation.barcode,
                  'sku': isarPresentation.sku,
                  'isDefault': isarPresentation.isDefault,
                  'isActive': isarPresentation.isActive,
                  'sortOrder': isarPresentation.sortOrder,
                };
                AppLogger.d(
                  'Datos actuales obtenidos de ISAR para presentación: ${isarPresentation.name}',
                  tag: 'SYNC',
                );
              }
            } catch (e) {
              AppLogger.w(
                'Error leyendo presentación de ISAR: $e – usando datos del payload',
                tag: 'SYNC',
              );
            }
          }

          // Resolver productId temporal si el producto aún no se sincronizó
          String productId = finalData['productId'] as String? ?? '';
          if (productId.startsWith('product_offline_')) {
            AppLogger.d(
              'ProductId temporal detectado: $productId – buscando ID real en ISAR...',
              tag: 'SYNC',
            );
            try {
              final isar = IsarDatabase.instance.database;
              final isarProduct = await isar.isarProducts
                  .filter()
                  .serverIdEqualTo(productId)
                  .findFirst();

              if (isarProduct != null &&
                  !isarProduct.serverId.startsWith('product_offline_')) {
                productId = isarProduct.serverId;
                AppLogger.d(
                  'ProductId resuelto: $productId',
                  tag: 'SYNC',
                );
              } else {
                // Product not yet synced – abort and let the queue retry
                AppLogger.w(
                  'ProductId temporal no resuelto ($productId) – abortando para reintentar después',
                  tag: 'SYNC',
                );
                throw Exception(
                  'productId temporal no resuelto: $productId',
                );
              }
            } catch (e) {
              if (e.toString().contains('productId temporal no resuelto')) {
                rethrow;
              }
              AppLogger.w(
                'Error resolviendo productId temporal: $e',
                tag: 'SYNC',
              );
              throw Exception(
                'Error resolviendo productId temporal: $e',
              );
            }
          }

          final request = CreateProductPresentationRequestModel(
            name: finalData['name'] as String,
            factor: (finalData['factor'] as num).toDouble(),
            price: (finalData['price'] as num).toDouble(),
            currency: finalData['currency'] as String?,
            barcode: finalData['barcode'] as String?,
            sku: finalData['sku'] as String?,
            isDefault: finalData['isDefault'] as bool?,
            isActive: finalData['isActive'] as bool?,
            sortOrder: finalData['sortOrder'] as int?,
          );

          final created = await remoteDS.createPresentation(productId, request);
          AppLogger.i(
            'Presentación creada en servidor con ID: ${created.id}',
            tag: 'SYNC',
          );

          // Actualizar ISAR con el ID real del servidor
          if (operation.entityId.startsWith('presentation_offline_')) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarPresentation = await isar.isarProductPresentations
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarPresentation != null) {
                isarPresentation.serverId = created.id;
                isarPresentation.markAsSynced();
                await isar.writeTxn(() async {
                  await dropServerCopy(isar.isarProductPresentations, isarPresentation.id, isarPresentation.serverId);
                  await isar.isarProductPresentations.put(isarPresentation);
                });
                AppLogger.i(
                  'ISAR presentación actualizada: ${operation.entityId} → ${created.id}',
                  tag: 'SYNC',
                );
              }

              // Eliminar operaciones UPDATE obsoletas para el temp ID
              final pendingOps =
                  await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                  AppLogger.d(
                    'Operación UPDATE obsoleta eliminada para ${operation.entityId}',
                    tag: 'SYNC',
                  );
                }
              }

              // Reference resolution: actualizar payloads pendientes que
              // referencian el temp ID de la presentación
              final oldId = operation.entityId;
              final newId = created.id;
              for (final op in pendingOps) {
                final isPresentation =
                    op.entityType == 'ProductPresentation' ||
                    op.entityType == 'product_presentation';
                if (isPresentation && op.entityId == oldId) {
                  try {
                    final payload = jsonDecode(op.payload);
                    await _isarDatabase.updateSyncOperationPayload(
                      op.id,
                      jsonEncode(payload),
                    );
                  } catch (_) {}
                }
              }

              AppLogger.i(
                'Presentación offline sincronizada: $oldId → $newId',
                tag: 'SYNC',
              );
            } catch (e) {
              AppLogger.w(
                'Error en post-sync de presentación: $e',
                tag: 'SYNC',
              );
            }
          }
          break;

        case SyncOperationType.update:
          AppLogger.d(
            'Actualizando presentación en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );

          // Skip update if entityId is still a temp (CREATE not yet synced)
          if (operation.entityId.startsWith('presentation_offline_')) {
            AppLogger.w(
              'UPDATE para presentación temporal ${operation.entityId} – ignorando (CREATE pendiente)',
              tag: 'SYNC',
            );
            return;
          }

          // Resolve productId from payload
          String updateProductId = data['productId'] as String? ?? '';
          if (updateProductId.startsWith('product_offline_')) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarProduct = await isar.isarProducts
                  .filter()
                  .serverIdEqualTo(updateProductId)
                  .findFirst();
              if (isarProduct != null &&
                  !isarProduct.serverId.startsWith('product_offline_')) {
                updateProductId = isarProduct.serverId;
              }
            } catch (_) {}
          }

          // If productId not yet available, get it from ISAR presentation record
          if (updateProductId.isEmpty ||
              updateProductId.startsWith('product_offline_')) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarPresentation = await isar.isarProductPresentations
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();
              if (isarPresentation != null &&
                  !isarPresentation.productId.startsWith('product_offline_')) {
                updateProductId = isarPresentation.productId;
              }
            } catch (_) {}
          }

          final updateRequest = UpdateProductPresentationRequestModel(
            name: data['name'] as String?,
            factor: data['factor'] != null
                ? (data['factor'] as num).toDouble()
                : null,
            price: data['price'] != null
                ? (data['price'] as num).toDouble()
                : null,
            currency: data['currency'] as String?,
            barcode: data['barcode'] as String?,
            sku: data['sku'] as String?,
            isDefault: data['isDefault'] as bool?,
            isActive: data['isActive'] as bool?,
            sortOrder: data['sortOrder'] as int?,
          );

          await remoteDS.updatePresentation(
            updateProductId,
            operation.entityId,
            updateRequest,
          );
          AppLogger.i(
            'Presentación actualizada en servidor exitosamente',
            tag: 'SYNC',
          );
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando presentación en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );

          // Temp IDs should never reach DELETE in queue (cleaned up at source)
          if (operation.entityId.startsWith('presentation_offline_')) {
            AppLogger.w(
              'DELETE para presentación temporal ${operation.entityId} – ignorando',
              tag: 'SYNC',
            );
            return;
          }

          // Determine productId
          String deleteProductId = data['productId'] as String? ?? '';
          if (deleteProductId.isEmpty ||
              deleteProductId.startsWith('product_offline_')) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarPresentation = await isar.isarProductPresentations
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();
              if (isarPresentation != null) {
                deleteProductId = isarPresentation.productId;
              }
            } catch (_) {}
          }

          await remoteDS.deletePresentation(deleteProductId, operation.entityId);
          AppLogger.i(
            'Presentación eliminada en servidor exitosamente',
            tag: 'SYNC',
          );

          // Remove from ISAR (soft-delete on server; we delete local copy)
          try {
            final isar = IsarDatabase.instance.database;
            final isarPresentation = await isar.isarProductPresentations
                .filter()
                .serverIdEqualTo(operation.entityId)
                .findFirst();
            if (isarPresentation != null) {
              await isar.writeTxn(() async {
                await isar.isarProductPresentations
                    .delete(isarPresentation.id);
              });
              AppLogger.d(
                'Presentación eliminada de ISAR: ${operation.entityId}',
                tag: 'SYNC',
              );
            }
          } catch (e) {
            AppLogger.w(
              'Error limpiando presentación de ISAR: $e',
              tag: 'SYNC',
            );
          }
          break;

        default:
          throw Exception('Operación no soportada: ${operation.operationType}');
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        return;
      }

      if (e.toString().contains('Connection refused') ||
          e.toString().contains('Connection error') ||
          e.toString().contains('Error de conexión') ||
          e.toString().contains('SocketException') ||
          e.toString().contains('productId temporal no resuelto')) {
        rethrow;
      } else {
        rethrow;
      }
    }
  }

  /// Sincronizar operación de **Merma de producto** (ProductWaste).
  ///
  /// Reproduce contra el backend (POST /products/:id/waste) una merma que el
  /// usuario registró offline. El stock local ya fue descontado en el momento
  /// del registro, pero el FIFO real (lotes) lo descuenta el backend ahora y
  /// se reconcilia en el próximo PULL.
  ///
  /// Solo soporta `create` — actualizar/eliminar mermas no es semánticamente
  /// válido (una vez ocurrida, queda registrada como movimiento histórico).
  Future<void> _syncProductWasteOperation(SyncOperation operation) async {
    if (operation.operationType != SyncOperationType.create) {
      AppLogger.w(
        'ProductWaste solo soporta CREATE — operación ${operation.operationType} ignorada',
        tag: 'SYNC',
      );
      return;
    }

    final data = jsonDecode(operation.payload) as Map<String, dynamic>;
    final productId = data['productId']?.toString() ?? '';
    final rawQty = data['quantity'];
    final reason = data['reason']?.toString() ?? '';
    final warehouseId = data['warehouseId']?.toString();

    if (productId.isEmpty) {
      throw Exception('ProductWaste sin productId — operación inválida');
    }
    final quantity = rawQty is num ? rawQty.toDouble() : 0.0;
    if (quantity <= 0) {
      throw Exception('ProductWaste con quantity inválida: $quantity');
    }

    // Si el productId aún es temporal (producto creado offline y no
    // sincronizado), abortamos para que se reintente cuando el producto
    // ya tenga su id real en ISAR.
    if (productId.startsWith('product_offline_') ||
        productId.startsWith('temp_')) {
      throw Exception(
        'ProductWaste apunta a producto temp ($productId) — productId temporal no resuelto, reintentar',
      );
    }

    AppLogger.d(
      'Reproduciendo merma offline: productId=$productId qty=$quantity',
      tag: 'SYNC',
    );

    final remote = Get.find<ProductRemoteDataSource>();
    await remote.registerWaste(
      productId,
      RegisterProductWasteRequestModel(
        quantity: quantity,
        reason: reason,
        warehouseId: warehouseId,
      ),
    );

    AppLogger.i(
      'Merma sincronizada con servidor: producto=$productId qty=$quantity',
      tag: 'SYNC',
    );
  }

  /// Sincronizar operación de Category
  Future<void> _syncCategoryOperation(SyncOperation operation) async {
    try {
      final CategoryRemoteDataSource remoteDataSource =
          Get.find<CategoryRemoteDataSource>();
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d(
            'Creando categoría en servidor: ${data['name']}',
            tag: 'SYNC',
          );

          // ✅ FASE 1 - PROBLEMA 3: Leer datos frescos de ISAR para categorías offline
          Map<String, dynamic> finalData = data;

          if (operation.entityId.startsWith('category_offline_')) {
            AppLogger.d(
              'Categoría offline detectada - leyendo datos actuales de ISAR',
              tag: 'SYNC',
            );
            try {
              final offlineRepo = Get.find<CategoryOfflineRepository>();
              final categoryResult = await offlineRepo.getCategoryById(
                operation.entityId,
              );

              categoryResult.fold(
                (failure) {
                  AppLogger.w(
                    'Error obteniendo categoría offline: ${failure.toString()} - usando datos del payload',
                    tag: 'SYNC',
                  );
                },
                (category) {
                  // Usar datos actuales de la categoría en lugar del payload
                  finalData = {
                    'name': category.name,
                    'description': category.description,
                    'slug': category.slug,
                    'image': category.image,
                    'status': category.status.name,
                    'sortOrder': category.sortOrder,
                    'parentId': category.parentId,
                  };
                  AppLogger.d(
                    'Datos actuales obtenidos de ISAR para categoría: ${category.name}',
                    tag: 'SYNC',
                  );
                },
              );
            } catch (e) {
              AppLogger.w(
                'Error leyendo categoría de ISAR: $e - usando datos del payload',
                tag: 'SYNC',
              );
            }
          }

          final request = CreateCategoryRequestModel.fromParams(
            name: finalData['name'],
            description: finalData['description'],
            slug: finalData['slug'],
            image: finalData['image'],
            status:
                enumFromQueue(CategoryStatus.values, finalData['status']),
            sortOrder: finalData['sortOrder'],
            parentId: finalData['parentId'],
          );
          final createdCategory = await remoteDataSource.createCategory(request);
          AppLogger.i(
            'Categoría creada en servidor con ID: ${createdCategory.id}',
            tag: 'SYNC',
          );

          // ✅ Actualizar ISAR con el ID real del servidor
          if (operation.entityId.startsWith('category_offline_')) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarCategory = await isar.isarCategorys
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarCategory != null) {
                isarCategory.serverId = createdCategory.id;
                isarCategory.markAsSynced();
                await isar.writeTxn(() async {
                  await dropServerCopy(isar.isarCategorys, isarCategory.id, isarCategory.serverId);
                  await isar.isarCategorys.put(isarCategory);
                });
                AppLogger.i(
                  'ISAR categoría actualizada: ${operation.entityId} → ${createdCategory.id}',
                  tag: 'SYNC',
                );
              }

              // Cachear en SecureStorage
              try {
                final localDataSource = Get.find<CategoryLocalDataSource>();
                await localDataSource.cacheCategory(createdCategory);
              } catch (e) {
                AppLogger.w('Error cacheando categoría: $e', tag: 'SYNC');
              }

              // Limpiar operaciones UPDATE obsoletas
              final pendingOps = await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                }
              }

              // --- REFERENCE RESOLUTION: Actualizar productos que referencian esta categoría offline ---
              try {
                final oldCategoryId = operation.entityId;
                final newCategoryId = createdCategory.id;

                // 1. Actualizar IsarProducts en ISAR
                final productsWithOldCategory = await isar.isarProducts
                    .filter()
                    .categoryIdEqualTo(oldCategoryId)
                    .findAll();

                if (productsWithOldCategory.isNotEmpty) {
                  await isar.writeTxn(() async {
                    for (final product in productsWithOldCategory) {
                      product.categoryId = newCategoryId;
                      await isar.isarProducts.put(product);
                    }
                  });
                  AppLogger.i(
                    'Actualizados ${productsWithOldCategory.length} productos: categoryId $oldCategoryId → $newCategoryId',
                    tag: 'SYNC',
                  );
                }

                // 2. Actualizar payloads de SyncQueue pendientes de Product
                final allPendingOps = await _isarDatabase.getPendingSyncOperations();
                for (final op in allPendingOps) {
                  if (op.entityType == 'Product' || op.entityType == 'product') {
                    try {
                      final payload = jsonDecode(op.payload);
                      if (payload['categoryId'] == oldCategoryId) {
                        payload['categoryId'] = newCategoryId;
                        await _isarDatabase.updateSyncOperationPayload(
                          op.id,
                          jsonEncode(payload),
                        );
                        AppLogger.d(
                          'Payload actualizado para producto ${op.entityId}: categoryId → $newCategoryId',
                          tag: 'SYNC',
                        );
                      }
                    } catch (_) {}
                  }
                }
              } catch (e) {
                AppLogger.w('Error en reference resolution category→product: $e', tag: 'SYNC');
              }
            } catch (e) {
              AppLogger.w('Error actualizando categoría en ISAR: $e', tag: 'SYNC');
            }
          }
          break;

        case SyncOperationType.update:
          AppLogger.d(
            'Actualizando categoría en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          final updateRequest = UpdateCategoryRequestModel.fromParams(
            name: data['name'],
            description: data['description'],
            slug: data['slug'],
            image: data['image'],
            status:
                enumFromQueue(CategoryStatus.values, data['status']),
            sortOrder: data['sortOrder'],
            parentId: data['parentId'],
          );
          await remoteDataSource.updateCategory(
            operation.entityId,
            updateRequest,
          );
          AppLogger.i('Categoría actualizada en servidor', tag: 'SYNC');
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando categoría en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          try {
            await remoteDataSource.deleteCategory(operation.entityId);
          } on ServerException catch (e) {
            if (!isDeleteRejection(e.statusCode)) rethrow;
            // El servidor no dejó eliminarlo: sigue existiendo, así que vuelve
            // a aparecer en este equipo.
            await _undoRejectedDelete('la categoría', operation.entityId, e.message, (isar) async {
              final local = await isar.isarCategorys.filter().serverIdEqualTo(operation.entityId).findFirst();
              if (local == null) return;
              local.deletedAt = null;
              local.markAsSynced();
              await isar.writeTxn(() => isar.isarCategorys.put(local));
            });
            return;
          }
          AppLogger.i('Categoría eliminada en servidor', tag: 'SYNC');

          // Limpiar categoría de ISAR después de eliminar en servidor
          try {
            final isar = IsarDatabase.instance.database;
            final isarCategory = await isar.isarCategorys
                .filter()
                .serverIdEqualTo(operation.entityId)
                .findFirst();
            if (isarCategory != null) {
              await isar.writeTxn(() async {
                await isar.isarCategorys.delete(isarCategory.id);
              });
              AppLogger.d(
                'Categoría eliminada de ISAR: ${operation.entityId}',
                tag: 'SYNC',
              );
            }
          } catch (e) {
            AppLogger.w('Error limpiando categoría de ISAR: $e', tag: 'SYNC');
          }
          break;

        default:
          throw Exception('Operación no soportada: ${operation.operationType}');
      }
    } catch (e) {
      // Detectar errores 409 (Conflict) - Item ya existe en servidor
      if (e is ServerException && e.statusCode == 409) {
        // NO hacer rethrow - esto marcará la operación como exitosa
        return;
      }

      // Solo mostrar stackTrace si NO es error de conexión
      if (e.toString().contains('Connection refused') ||
          e.toString().contains('Connection error') ||
          e.toString().contains('Error de conexión') ||
          e.toString().contains('SocketException')) {
        // Error de conexión esperado cuando backend está offline
        rethrow;
      } else {
        // Error inesperado que necesita debugging
        rethrow;
      }
    }
  }

  /// Sincronizar operación de Customer
  Future<void> _syncCustomerOperation(SyncOperation operation) async {
    try {
      final CustomerRemoteDataSource remoteDataSource;
      if (Get.isRegistered<CustomerRemoteDataSource>()) {
        remoteDataSource = Get.find<CustomerRemoteDataSource>();
      } else {
        remoteDataSource = CustomerRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d(
            'Creando cliente en servidor: ${data['firstName']} ${data['lastName']}',
            tag: 'SYNC',
          );

          // ✅ FASE 1 - PROBLEMA 3: Leer datos frescos de ISAR para clientes offline
          Map<String, dynamic> finalData = data;

          if (operation.entityId.startsWith('customer_offline_')) {
            AppLogger.d(
              'Cliente offline detectado - leyendo datos actuales de ISAR',
              tag: 'SYNC',
            );
            try {
              final offlineRepo = Get.find<CustomerOfflineRepository>();
              final customerResult = await offlineRepo.getCustomerById(
                operation.entityId,
              );

              customerResult.fold(
                (failure) {
                  AppLogger.w(
                    'Error obteniendo cliente offline: ${failure.toString()} - usando datos del payload',
                    tag: 'SYNC',
                  );
                },
                (customer) {
                  // Usar datos actuales del cliente en lugar del payload
                  finalData = {
                    'firstName': customer.firstName,
                    'lastName': customer.lastName,
                    'companyName': customer.companyName,
                    'email': customer.email,
                    'phone': customer.phone,
                    'mobile': customer.mobile,
                    'documentType': customer.documentType.name,
                    'documentNumber': customer.documentNumber,
                    'address': customer.address,
                    'city': customer.city,
                    'state': customer.state,
                    'zipCode': customer.zipCode,
                    'country': customer.country,
                    'creditLimit': customer.creditLimit,
                    'paymentTerms': customer.paymentTerms,
                    'notes': customer.notes,
                    'metadata': customer.metadata,
                  };
                  AppLogger.d(
                    'Datos actuales obtenidos de ISAR para cliente: ${customer.firstName} ${customer.lastName}',
                    tag: 'SYNC',
                  );
                },
              );
            } catch (e) {
              AppLogger.w(
                'Error leyendo cliente de ISAR: $e - usando datos del payload',
                tag: 'SYNC',
              );
            }
          }

          // ✅ Sanitizar campos antes del POST para evitar HTTP 400 del
          // backend (que silenciaba el dato del usuario en versiones
          // previas).
          //
          // 1) Phone/mobile: el backend EXIGE formato +57XXXXXXXXXX.
          //    Si la normalización no produjo un valor válido, OMITIMOS
          //    el campo (es opcional) en vez de enviar basura que el
          //    backend rechaza.
          //
          // 2) paymentTerms: el backend exige >= 1 día. Si el cliente
          //    offline lo dejó en 0/null/negativo, fallback a 30 (default
          //    estándar de "30 días neto").
          String? normalizedPhone = _normalizeColombianPhone(finalData['phone']);
          if (normalizedPhone != null &&
              !RegExp(r'^\+57\d{10}$').hasMatch(normalizedPhone)) {
            AppLogger.w(
              'Sync Customer: phone "$normalizedPhone" no es colombiano válido — omitiendo del payload',
              tag: 'SYNC',
            );
            normalizedPhone = null;
          }
          String? normalizedMobile = _normalizeColombianPhone(finalData['mobile']);
          if (normalizedMobile != null &&
              !RegExp(r'^\+57\d{10}$').hasMatch(normalizedMobile)) {
            AppLogger.w(
              'Sync Customer: mobile "$normalizedMobile" no es colombiano válido — omitiendo del payload',
              tag: 'SYNC',
            );
            normalizedMobile = null;
          }

          final rawPaymentTerms = finalData['paymentTerms'];
          int safePaymentTerms = 30; // default 30 días
          if (rawPaymentTerms is int && rawPaymentTerms >= 1) {
            safePaymentTerms = rawPaymentTerms;
          } else if (rawPaymentTerms is num && rawPaymentTerms >= 1) {
            safePaymentTerms = rawPaymentTerms.toInt();
          }

          final request = CreateCustomerRequestModel(
            firstName: finalData['firstName'],
            lastName: finalData['lastName'],
            companyName: finalData['companyName'],
            email: finalData['email'] ?? '',
            phone: normalizedPhone,
            mobile: normalizedMobile,
            documentType: finalData['documentType'] ?? 'cc',
            documentNumber: finalData['documentNumber'] ?? '',
            address: finalData['address'],
            city: finalData['city'],
            state: finalData['state'],
            zipCode: finalData['zipCode'],
            country: finalData['country'] ?? 'Colombia',
            status: 'active',
            creditLimit: finalData['creditLimit']?.toDouble() ?? 0,
            paymentTerms: safePaymentTerms,
            notes: finalData['notes'],
            metadata: finalData['metadata'],
          );
          CustomerModel createdCustomer;
          try {
            createdCustomer = await remoteDataSource.createCustomer(request);
          } on ServerException catch (e) {
            // "Ya existe" con el MISMO documento = es este mismo cliente: se
            // creó con internet pero la respuesta no llegó y se volvió a
            // guardar sin conexión. Se usa el del servidor; si no, el cliente
            // quedaba fallando para siempre y sus facturas no subían.
            if (e.statusCode != 409) rethrow;
            try {
              createdCustomer = await remoteDataSource.getCustomerByDocument(
                request.documentType,
                request.documentNumber,
              );
            } catch (_) {
              // No es el mismo documento (p. ej. solo el email coincide):
              // hay que corregirlo a mano; se conserva el error original.
              throw e;
            }
            AppLogger.i(
              'Cliente ${operation.entityId} ya existía en el servidor (${createdCustomer.id}) — se vincula',
              tag: 'SYNC',
            );
          }
          AppLogger.i(
            'Cliente creado en servidor con ID: ${createdCustomer.id}',
            tag: 'SYNC',
          );

          // ✅ Actualizar ISAR con el ID real del servidor
          if (operation.entityId.startsWith('customer_')) {
            // Las facturas/créditos que usen el id temporal lo resuelven con
            // este mapeo aunque ya no esté en la cola.
            await registerTempIdMapping(operation.entityId, createdCustomer.id);
            try {
              final isar = IsarDatabase.instance.database;
              final isarCustomer = await isar.isarCustomers
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();
              final alreadyLocal = await isar.isarCustomers
                  .filter()
                  .serverIdEqualTo(createdCustomer.id)
                  .findFirst();

              if (isarCustomer != null && alreadyLocal != null) {
                // El cliente real ya está en el equipo: quitar la copia
                // temporal para que no aparezca dos veces en el buscador.
                await isar.writeTxn(() async {
                  await isar.isarCustomers.delete(isarCustomer.id);
                });
                AppLogger.i(
                  'ISAR: copia temporal ${operation.entityId} unida a ${createdCustomer.id}',
                  tag: 'SYNC',
                );
              } else if (isarCustomer != null) {
                isarCustomer.serverId = createdCustomer.id;
                isarCustomer.markAsSynced();
                await isar.writeTxn(() async {
                  await dropServerCopy(isar.isarCustomers, isarCustomer.id, isarCustomer.serverId);
                  await isar.isarCustomers.put(isarCustomer);
                });
                AppLogger.i(
                  'ISAR cliente actualizado: ${operation.entityId} → ${createdCustomer.id}',
                  tag: 'SYNC',
                );
              }

              // Limpiar operaciones UPDATE obsoletas
              final pendingOps = await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                }
              }

              // ✅ CRÍTICO: Actualizar customerId temporal en Invoice/CreditNote/CustomerCredit/ClientBalance pendientes
              final tempCustomerId = operation.entityId;
              final realCustomerId = createdCustomer.id;
              if (tempCustomerId != realCustomerId) {
                for (final op in pendingOps) {
                  if ((op.entityType == 'Invoice' || op.entityType == 'invoice' ||
                       op.entityType == 'CreditNote' || op.entityType == 'credit_note' ||
                       op.entityType == 'CustomerCredit' || op.entityType == 'customer_credit' ||
                       op.entityType == 'ClientBalance' || op.entityType == 'client_balance') &&
                      op.operationType == SyncOperationType.create) {
                    try {
                      final opPayload = jsonDecode(op.payload);
                      final opCustomerId = opPayload['customerId'] as String?;
                      if (opCustomerId == tempCustomerId) {
                        opPayload['customerId'] = realCustomerId;
                        await _isarDatabase.updateSyncOperationPayload(
                          op.id,
                          jsonEncode(opPayload),
                        );
                        AppLogger.i(
                          'Actualizado customerId en ${op.entityType}:${op.entityId}: $tempCustomerId → $realCustomerId',
                          tag: 'SYNC',
                        );
                      }
                    } catch (e) {
                      AppLogger.w('Error actualizando customerId en ${op.entityType}: $e', tag: 'SYNC');
                    }
                  }
                }
              }
            } catch (e) {
              AppLogger.w('Error actualizando cliente en ISAR: $e', tag: 'SYNC');
            }
          }
          break;

        case SyncOperationType.update:
          AppLogger.d(
            'Actualizando cliente en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          // Misma defensa que en CREATE: phone/mobile sólo si normalizan
          // a +57XXXXXXXXXX exacto; paymentTerms sólo si es >= 1.
          String? upPhone = _normalizeColombianPhone(data['phone']);
          if (upPhone != null && !RegExp(r'^\+57\d{10}$').hasMatch(upPhone)) {
            AppLogger.w(
              'Sync Customer UPDATE: phone "$upPhone" inválido — omitiendo',
              tag: 'SYNC',
            );
            upPhone = null;
          }
          String? upMobile = _normalizeColombianPhone(data['mobile']);
          if (upMobile != null && !RegExp(r'^\+57\d{10}$').hasMatch(upMobile)) {
            AppLogger.w(
              'Sync Customer UPDATE: mobile "$upMobile" inválido — omitiendo',
              tag: 'SYNC',
            );
            upMobile = null;
          }
          final rawUpPaymentTerms = data['paymentTerms'];
          int? safeUpPaymentTerms;
          if (rawUpPaymentTerms is int && rawUpPaymentTerms >= 1) {
            safeUpPaymentTerms = rawUpPaymentTerms;
          } else if (rawUpPaymentTerms is num && rawUpPaymentTerms >= 1) {
            safeUpPaymentTerms = rawUpPaymentTerms.toInt();
          }
          // ✅ Usar constructor directo (no fromParams) porque data ya tiene strings
          final updateRequest = UpdateCustomerRequestModel(
            firstName: data['firstName'],
            lastName: data['lastName'],
            companyName: data['companyName'],
            email: data['email'],
            phone: upPhone,
            mobile: upMobile,
            documentType: data['documentType'],
            documentNumber: data['documentNumber'],
            address: data['address'],
            city: data['city'],
            state: data['state'],
            zipCode: data['zipCode'],
            country: data['country'],
            status: data['status'],
            creditLimit: data['creditLimit']?.toDouble(),
            paymentTerms: safeUpPaymentTerms,
            notes: data['notes'],
            metadata: data['metadata'] != null
                ? Map<String, dynamic>.from(data['metadata'])
                : null,
          );
          await remoteDataSource.updateCustomer(
            operation.entityId,
            updateRequest,
          );
          AppLogger.i('Cliente actualizado en servidor', tag: 'SYNC');

          // ✅ Marcar como synced en ISAR (patrón Supplier)
          try {
            final isar = IsarDatabase.instance.database;
            final isarCustomer = await isar.isarCustomers
                .filter()
                .serverIdEqualTo(operation.entityId)
                .findFirst();
            if (isarCustomer != null) {
              isarCustomer.markAsSynced();
              await isar.writeTxn(() => isar.isarCustomers.put(isarCustomer));
              AppLogger.d('Cliente marcado como synced en ISAR', tag: 'SYNC');
            }
          } catch (e) {
            AppLogger.w('Error marcando cliente como synced en ISAR: $e', tag: 'SYNC');
          }
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando cliente en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          try {
            await remoteDataSource.deleteCustomer(operation.entityId);
          } on ServerException catch (e) {
            if (!isDeleteRejection(e.statusCode)) rethrow;
            // El servidor no dejó eliminarlo: sigue existiendo, así que vuelve
            // a aparecer en este equipo.
            await _undoRejectedDelete('el cliente', operation.entityId, e.message, (isar) async {
              final local = await isar.isarCustomers.filter().serverIdEqualTo(operation.entityId).findFirst();
              if (local == null) return;
              local.deletedAt = null;
              local.markAsSynced();
              await isar.writeTxn(() => isar.isarCustomers.put(local));
            });
            return;
          }
          AppLogger.i('Cliente eliminado en servidor', tag: 'SYNC');
          break;

        default:
          throw Exception('Operación no soportada: ${operation.operationType}');
      }
    } catch (e) {
      AppLogger.e(
        'Error en sync Customer ${operation.operationType}: $e (tipo: ${e.runtimeType})',
        tag: 'SYNC',
      );
      if (e is ServerException) {
        AppLogger.e(
          'ServerException statusCode=${e.statusCode}, message=${e.message}',
          tag: 'SYNC',
        );
        // 409 Conflict - cliente ya existe en servidor
        if (e.statusCode == 409) {
          AppLogger.w(
            'Cliente ya existe en servidor - marcando como completado',
            tag: 'SYNC',
          );
          return;
        }
        // 400/422 - errores de validación que no se resolverán con retries.
        // ANTES: return → outer marcaba como completed (datos del usuario
        // descartados silenciosamente). Bug detectado en sesión real con
        // un teléfono no-colombiano que el backend rechazó: el cliente
        // jamás llegó al servidor pero la app dijo "Sincronizado" y el
        // dato se perdió.
        // AHORA: lanzamos _PermanentValidationException, el outer catch
        // marca como failed + retryCount=maxRetries (no se reintenta) +
        // log persistente para que el usuario corrija desde Diagnóstico.
        if (e.statusCode == 400 || e.statusCode == 422) {
          AppLogger.e(
            'Error de validación en sync Customer (${e.statusCode}): ${e.message}',
            tag: 'SYNC',
          );
          throw _PermanentValidationException(
            entityType: 'Customer',
            entityId: operation.entityId,
            statusCode: e.statusCode ?? 400,
            backendMessage: e.message,
          );
        }
      }
      rethrow;
    }
  }

  /// Sincronizar operación de Supplier
  Future<void> _syncSupplierOperation(SyncOperation operation) async {
    try {
      final SupplierRemoteDataSource remoteDataSource;
      if (Get.isRegistered<SupplierRemoteDataSource>()) {
        remoteDataSource = Get.find<SupplierRemoteDataSource>();
      } else {
        remoteDataSource = SupplierRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d(
            'Creando proveedor en servidor: ${data['name']}',
            tag: 'SYNC',
          );

          // ✅ FASE 1 - PROBLEMA 3: Leer datos frescos de ISAR para proveedores offline
          Map<String, dynamic> finalData = data;

          if (operation.entityId.startsWith('supplier_offline_')) {
            AppLogger.d(
              'Proveedor offline detectado - leyendo datos actuales de ISAR',
              tag: 'SYNC',
            );
            try {
              final offlineRepo = Get.find<SupplierOfflineRepository>();
              final supplierResult = await offlineRepo.getSupplierById(
                operation.entityId,
              );

              supplierResult.fold(
                (failure) {
                  AppLogger.w(
                    'Error obteniendo proveedor offline: ${failure.toString()} - usando datos del payload',
                    tag: 'SYNC',
                  );
                },
                (supplier) {
                  // TODO lo guardado (tipo de documento, código, estado,
                  // moneda, descuento…). Antes faltaba `documentType` y el
                  // envío fallaba siempre.
                  finalData =
                      CreateSupplierRequestModel.fromSupplier(supplier).toJson();
                  AppLogger.d(
                    'Datos actuales obtenidos de ISAR para proveedor: ${supplier.name}',
                    tag: 'SYNC',
                  );
                },
              );
            } catch (e) {
              AppLogger.w(
                'Error leyendo proveedor de ISAR: $e - usando datos del payload',
                tag: 'SYNC',
              );
            }
          }

          final request = CreateSupplierRequestModel.fromJson(finalData);
          final createdSupplier = await remoteDataSource.createSupplier(request);
          AppLogger.i(
            'Proveedor creado en servidor con ID: ${createdSupplier.id}',
            tag: 'SYNC',
          );

          // ✅ Actualizar ISAR con el ID real del servidor
          if (operation.entityId.startsWith('supplier_')) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarSupplier = await isar.isarSuppliers
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarSupplier != null) {
                isarSupplier.serverId = createdSupplier.id;
                isarSupplier.markAsSynced();
                await isar.writeTxn(() async {
                  await dropServerCopy(isar.isarSuppliers, isarSupplier.id, isarSupplier.serverId);
                  await isar.isarSuppliers.put(isarSupplier);
                });
                AppLogger.i(
                  'ISAR proveedor actualizado: ${operation.entityId} → ${createdSupplier.id}',
                  tag: 'SYNC',
                );
              }

              // Limpiar operaciones UPDATE obsoletas
              final pendingOps = await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                }
              }

              // ✅ CRÍTICO: Actualizar supplierId temporal en PurchaseOrder pendientes
              // DRY: Replica patrón Customer CREATE → Invoice (L2705-2733)
              final tempSupplierId = operation.entityId;
              final realSupplierId = createdSupplier.id;
              if (tempSupplierId != realSupplierId) {
                for (final op in pendingOps) {
                  if ((op.entityType == 'PurchaseOrder' || op.entityType == 'purchase_order') &&
                      op.operationType == SyncOperationType.create) {
                    try {
                      final opPayload = jsonDecode(op.payload);
                      final opSupplierId = opPayload['supplierId'] as String?;
                      if (opSupplierId == tempSupplierId) {
                        opPayload['supplierId'] = realSupplierId;
                        await _isarDatabase.updateSyncOperationPayload(
                          op.id,
                          jsonEncode(opPayload),
                        );

                        // También actualizar en ISAR
                        final isarPO = await isar.isarPurchaseOrders
                            .filter()
                            .serverIdEqualTo(op.entityId)
                            .findFirst();
                        if (isarPO != null) {
                          isarPO.supplierId = realSupplierId;
                          await isar.writeTxn(() => isar.isarPurchaseOrders.put(isarPO));
                        }

                        AppLogger.i(
                          'Actualizado supplierId en PO:${op.entityId}: $tempSupplierId → $realSupplierId',
                          tag: 'SYNC',
                        );
                      }
                    } catch (e) {
                      AppLogger.w('Error actualizando supplierId en PO: $e', tag: 'SYNC');
                    }
                  }
                }
              }
            } catch (e) {
              AppLogger.w('Error actualizando proveedor en ISAR: $e', tag: 'SYNC');
            }
          }
          break;

        case SyncOperationType.update:
          final action = data['action'] as String?;
          AppLogger.d(
            'Actualizando proveedor en servidor: ${operation.entityId} (action: $action)',
            tag: 'SYNC',
          );

          if (action == 'updateStatus') {
            final status = data['status'] as String? ?? 'active';
            await remoteDataSource.updateSupplierStatus(
              operation.entityId,
              status,
            );
            AppLogger.i('Estado de proveedor actualizado en servidor: $status', tag: 'SYNC');
          } else if (action == 'restore') {
            // Ruta inexistente en el servidor: versiones viejas la
            // encolaban. Se descarta en vez de reintentarla sin fin.
            AppLogger.w('Restaurar proveedor no existe en el servidor: se descarta', tag: 'SYNC');
          } else {
            final updateRequest = UpdateSupplierRequestModel.fromJson(data);
            await remoteDataSource.updateSupplier(
              operation.entityId,
              updateRequest,
            );
            AppLogger.i('Proveedor actualizado en servidor', tag: 'SYNC');
          }

          // Marcar como synced en ISAR
          try {
            final isar = IsarDatabase.instance.database;
            final isarSupplier = await isar.isarSuppliers
                .filter()
                .serverIdEqualTo(operation.entityId)
                .findFirst();
            if (isarSupplier != null) {
              isarSupplier.markAsSynced();
              await isar.writeTxn(() => isar.isarSuppliers.put(isarSupplier));
            }
          } catch (_) {}
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando proveedor en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          try {
            await remoteDataSource.deleteSupplier(operation.entityId);
          } on ServerException catch (e) {
            if (!isDeleteRejection(e.statusCode)) rethrow;
            // El servidor no dejó eliminarlo: sigue existiendo, así que vuelve
            // a aparecer en este equipo.
            await _undoRejectedDelete('el proveedor', operation.entityId, e.message, (isar) async {
              final local = await isar.isarSuppliers.filter().serverIdEqualTo(operation.entityId).findFirst();
              if (local == null) return;
              local.deletedAt = null;
              local.markAsSynced();
              await isar.writeTxn(() => isar.isarSuppliers.put(local));
            });
            return;
          }
          AppLogger.i('Proveedor eliminado en servidor', tag: 'SYNC');
          break;
      }
    } catch (e) {
      // 409 = "ya existe" solo al CREAR. Al editar o eliminar (p. ej. tiene
      // órdenes abiertas) es un rechazo: se conserva y se avisa.
      if (e is ServerException &&
          e.statusCode == 409 &&
          operation.operationType == SyncOperationType.create) {
        AppLogger.w(
          'Proveedor ya existe en servidor - marcando como completado',
          tag: 'SYNC',
        );
        _notifyAlreadyOnServer(operation, e);
        return;
      }
      rethrow;
    }
  }

  /// Sincronizar operación de Expense
  Future<void> _syncExpenseOperation(SyncOperation operation) async {
    try {
      final ExpenseRemoteDataSource remoteDataSource =
          Get.find<ExpenseRemoteDataSource>();
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d(
            'Creando gasto en servidor: ${data['description']}',
            tag: 'SYNC',
          );

          // ✅ FASE 1 - PROBLEMA 3: Leer datos frescos de ISAR para gastos offline
          Map<String, dynamic> finalData = data;

          if (operation.entityId.startsWith('expense_')) {
            AppLogger.d(
              'Gasto offline detectado - leyendo datos actuales de ISAR',
              tag: 'SYNC',
            );
            try {
              final offlineRepo = Get.find<ExpenseOfflineRepository>();
              final expenseResult = await offlineRepo.getExpenseById(
                operation.entityId,
              );

              expenseResult.fold(
                (failure) {
                  AppLogger.w(
                    'Error obteniendo gasto offline: ${failure.toString()} - usando datos del payload',
                    tag: 'SYNC',
                  );
                },
                (expense) {
                  finalData = {
                    'description': expense.description,
                    'amount': expense.amount,
                    'date': expense.date.toIso8601String(),
                    'categoryId': expense.categoryId,
                    'type': expense.type.name,
                    'paymentMethod': expense.paymentMethod.name,
                    'vendor': expense.vendor,
                    'invoiceNumber': expense.invoiceNumber,
                    'reference': expense.reference,
                    'notes': expense.notes,
                    'attachments': expense.attachments,
                    'tags': expense.tags,
                    'metadata': expense.metadata,
                    'status': expense.status.name,
                  };
                  AppLogger.d(
                    'Datos actuales obtenidos de ISAR para gasto: ${expense.description}',
                    tag: 'SYNC',
                  );
                },
              );
            } catch (e) {
              AppLogger.w(
                'Error leyendo gasto de ISAR: $e - usando datos del payload',
                tag: 'SYNC',
              );
            }
          }

          final request = CreateExpenseRequestModel.fromParams(
            description: finalData['description'],
            amount: (finalData['amount'] as num).toDouble(),
            date:
                finalData['date'] is DateTime
                    ? finalData['date']
                    : DateTime.parse(finalData['date']),
            categoryId: finalData['categoryId'],
            type:
                requiredEnumFromQueue(
                  ExpenseType.values,
                  finalData['type'],
                  field: 'type',
                ),
            paymentMethod:
                requiredEnumFromQueue(
                  PaymentMethod.values,
                  finalData['paymentMethod'],
                  field: 'paymentMethod',
                ),
            vendor: finalData['vendor'],
            invoiceNumber: finalData['invoiceNumber'],
            reference: finalData['reference'],
            notes: finalData['notes'],
            attachments:
                finalData['attachments'] != null
                    ? List<String>.from(finalData['attachments'])
                    : null,
            tags:
                finalData['tags'] != null
                    ? List<String>.from(finalData['tags'])
                    : null,
            // `recordedAt`: hora en que se registró el gasto en este equipo.
            // Si se pagó con la caja y sube después de cerrarla, el servidor
            // lo acepta igual (ya ocurrió) en vez de rechazarlo.
            metadata: _withOccurredAt(
              finalData['metadata'],
              'recordedAt',
              operation.createdAt,
            ),
            status:
                enumFromQueue(ExpenseStatus.values, finalData['status']),
          );
          final createdExpense = await remoteDataSource.createExpense(request);
          AppLogger.i(
            'Gasto creado en servidor con ID: ${createdExpense.id}',
            tag: 'SYNC',
          );

          // ✅ CRÍTICO: Actualizar ISAR con el ID real del servidor
          if (operation.entityId.startsWith('expense_offline_') ||
              operation.entityId.startsWith('expense_')) {
            try {
              final isar = IsarDatabase.instance.database;

              // Buscar el registro ISAR con el ID temporal
              final isarExpense = await isar.isarExpenses
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarExpense != null) {
                // Actualizar con el ID real del servidor
                isarExpense.serverId = createdExpense.id;
                isarExpense.markAsSynced();

                await isar.writeTxn(() async {
                  await dropServerCopy(isar.isarExpenses, isarExpense.id, isarExpense.serverId);
                  await isar.isarExpenses.put(isarExpense);
                });

                AppLogger.i(
                  'ISAR actualizado: ${operation.entityId} → ${createdExpense.id}',
                  tag: 'SYNC',
                );
              } else {
                AppLogger.w(
                  'No se encontró gasto en ISAR con serverId: ${operation.entityId}',
                  tag: 'SYNC',
                );
              }

              // Cachear en SecureStorage
              try {
                final localDataSource = Get.find<ExpenseLocalDataSource>();
                await localDataSource.cacheExpense(createdExpense);
                AppLogger.d(
                  'Gasto cacheado en SecureStorage: ${createdExpense.id}',
                  tag: 'SYNC',
                );
              } catch (e) {
                AppLogger.w(
                  'Error cacheando gasto en SecureStorage: $e',
                  tag: 'SYNC',
                );
              }

              // Eliminar operaciones UPDATE obsoletas para este gasto offline
              final pendingOps = await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                  AppLogger.d(
                    'Operación UPDATE obsoleta eliminada para ${operation.entityId}',
                    tag: 'SYNC',
                  );
                }
              }
            } catch (e) {
              AppLogger.w(
                'Error actualizando gasto offline en ISAR: $e',
                tag: 'SYNC',
              );
              // No rethrow - la creación en servidor fue exitosa
            }
          }
          break;

        case SyncOperationType.update:
          AppLogger.d(
            'Actualizando gasto en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );

          // Verificar si es una acción de cambio de estado
          final action = data['action'] as String?;

          if (action != null) {
            // Operación de cambio de estado específica
            AppLogger.d(
              'Procesando acción de estado: $action para gasto ${operation.entityId}',
              tag: 'SYNC',
            );
            switch (action) {
              case 'expense_submit':
                await remoteDataSource.submitExpense(operation.entityId);
                AppLogger.i('Gasto enviado para aprobación en servidor', tag: 'SYNC');
                break;
              case 'expense_approve':
                await remoteDataSource.approveExpense(
                  operation.entityId,
                  data['notes'] as String?,
                );
                AppLogger.i('Gasto aprobado en servidor', tag: 'SYNC');
                break;
              case 'expense_reject':
                await remoteDataSource.rejectExpense(
                  operation.entityId,
                  data['reason'] as String? ?? '',
                );
                AppLogger.i('Gasto rechazado en servidor', tag: 'SYNC');
                break;
              case 'expense_paid':
                await remoteDataSource.markAsPaid(operation.entityId);
                AppLogger.i('Gasto marcado como pagado en servidor', tag: 'SYNC');
                break;
              default:
                AppLogger.w(
                  'Acción de gasto desconocida: $action - intentando update regular',
                  tag: 'SYNC',
                );
                await _performRegularExpenseUpdate(operation, data, remoteDataSource);
            }
          } else {
            // Update regular de campos del gasto
            await _performRegularExpenseUpdate(operation, data, remoteDataSource);
          }
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando gasto en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          await remoteDataSource.deleteExpense(operation.entityId);
          AppLogger.i('Gasto eliminado en servidor', tag: 'SYNC');
          break;
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Gasto ya existe en servidor - marcando como completado',
          tag: 'SYNC',
        );
        _notifyAlreadyOnServer(operation, e);
        return;
      }
      rethrow;
    }
  }

  /// Realiza un update regular de campos de gasto (no cambio de estado)
  Future<void> _performRegularExpenseUpdate(
    SyncOperation operation,
    Map<String, dynamic> data,
    ExpenseRemoteDataSource remoteDataSource,
  ) async {
    final updateRequest = UpdateExpenseRequestModel.fromParams(
      description: data['description'],
      amount: data['amount'] != null
          ? (data['amount'] as num).toDouble()
          : null,
      date: data['date'] != null ? DateTime.parse(data['date']) : null,
      categoryId: data['categoryId'],
      type: enumFromQueue(ExpenseType.values, data['type']),
      paymentMethod: enumFromQueue(PaymentMethod.values, data['paymentMethod']),
      vendor: data['vendor'],
      invoiceNumber: data['invoiceNumber'],
      reference: data['reference'],
      notes: data['notes'],
      attachments: data['attachments'] != null
          ? List<String>.from(data['attachments'])
          : null,
      tags: data['tags'] != null ? List<String>.from(data['tags']) : null,
      metadata: data['metadata'],
    );
    await remoteDataSource.updateExpense(
      operation.entityId,
      updateRequest,
    );
    AppLogger.i('Gasto actualizado en servidor', tag: 'SYNC');
  }

  /// Sincronizar operación de ExpenseCategory
  Future<void> _syncExpenseCategoryOperation(SyncOperation operation) async {
    try {
      final ExpenseRemoteDataSource remoteDataSource =
          Get.find<ExpenseRemoteDataSource>();
      final ExpenseLocalDataSource localDataSource =
          Get.find<ExpenseLocalDataSource>();
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d(
            'Creando categoría de gasto en servidor: ${data['name']}',
            tag: 'SYNC',
          );

          final request = CreateExpenseCategoryRequestModel.fromParams(
            name: data['name'],
            description: data['description'],
            color: data['color'],
            monthlyBudget: data['monthlyBudget'] != null
                ? (data['monthlyBudget'] as num).toDouble()
                : null,
            sortOrder: data['sortOrder'] != null
                ? (data['sortOrder'] as num).toInt()
                : null,
          );

          final createdCategory = await remoteDataSource.createExpenseCategory(request);
          AppLogger.i(
            'Categoría de gasto creada en servidor: ${createdCategory.id}',
            tag: 'SYNC',
          );

          // Actualizar cache local con ID real
          if (operation.entityId.startsWith('expense_category_offline_')) {
            try {
              // Eliminar la categoría temporal del cache
              await localDataSource.removeCachedExpenseCategory(operation.entityId);
              // Guardar con ID real
              await localDataSource.cacheExpenseCategory(createdCategory);

              // Actualizar referencias en operaciones pendientes de Expense que usen este categoryId temporal
              final pendingOps = await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityType == 'Expense' || op.entityType == 'expense') {
                  final opData = jsonDecode(op.payload);
                  if (opData['categoryId'] == operation.entityId) {
                    opData['categoryId'] = createdCategory.id;
                    await _isarDatabase.updateSyncOperationPayload(
                      op.id,
                      jsonEncode(opData),
                    );
                    AppLogger.d(
                      'Referencia de categoryId actualizada en Expense pendiente: ${op.entityId}',
                      tag: 'SYNC',
                    );
                  }
                }
              }

              // Actualizar categoryId en IsarExpenses que usen el ID temporal
              try {
                final isar = IsarDatabase.instance.database;
                final expensesWithTempCat = await isar.isarExpenses
                    .filter()
                    .categoryIdEqualTo(operation.entityId)
                    .findAll();

                if (expensesWithTempCat.isNotEmpty) {
                  await isar.writeTxn(() async {
                    for (final expense in expensesWithTempCat) {
                      expense.categoryId = createdCategory.id;
                      await isar.isarExpenses.put(expense);
                    }
                  });
                  AppLogger.d(
                    'Actualizados ${expensesWithTempCat.length} gastos con nuevo categoryId',
                    tag: 'SYNC',
                  );
                }
              } catch (e) {
                AppLogger.w('Error actualizando categoryId en ISAR expenses: $e', tag: 'SYNC');
              }

              // Eliminar operaciones UPDATE obsoletas
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                }
              }

              AppLogger.i(
                'Cache actualizado: ${operation.entityId} → ${createdCategory.id}',
                tag: 'SYNC',
              );
            } catch (e) {
              AppLogger.w('Error actualizando cache de categoría: $e', tag: 'SYNC');
            }
          }
          break;

        case SyncOperationType.update:
          AppLogger.d(
            'Actualizando categoría de gasto: ${operation.entityId}',
            tag: 'SYNC',
          );

          final request = CreateExpenseCategoryRequestModel.fromParams(
            name: data['name'] ?? '',
            description: data['description'],
            color: data['color'],
            monthlyBudget: data['monthlyBudget'] != null
                ? (data['monthlyBudget'] as num).toDouble()
                : null,
            sortOrder: data['sortOrder'] != null
                ? (data['sortOrder'] as num).toInt()
                : null,
          );

          final updatedCategory = await remoteDataSource.updateExpenseCategory(
            operation.entityId,
            request,
          );
          await localDataSource.cacheExpenseCategory(updatedCategory);
          AppLogger.i('Categoría de gasto actualizada en servidor', tag: 'SYNC');
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando categoría de gasto: ${operation.entityId}',
            tag: 'SYNC',
          );
          await remoteDataSource.deleteExpenseCategory(operation.entityId);
          AppLogger.i('Categoría de gasto eliminada en servidor', tag: 'SYNC');
          break;
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Categoría de gasto ya existe en servidor - marcando como completado',
          tag: 'SYNC',
        );
        _notifyAlreadyOnServer(operation, e);
        return;
      }
      rethrow;
    }
  }

  /// Sincronizar operación de BankAccount
  Future<void> _syncBankAccountOperation(SyncOperation operation) async {
    try {
      final BankAccountRemoteDataSource remoteDataSource =
          Get.find<BankAccountRemoteDataSource>();
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d(
            'Creando cuenta bancaria en servidor: ${data['name']}',
            tag: 'SYNC',
          );

          // ✅ FASE 1 - PROBLEMA 3: Leer datos frescos de ISAR para cuentas bancarias offline
          Map<String, dynamic> finalData = data;

          if (operation.entityId.startsWith('bankaccount_offline_')) {
            AppLogger.d(
              'Cuenta bancaria offline detectada - leyendo datos actuales de ISAR',
              tag: 'SYNC',
            );
            try {
              final offlineRepo = Get.find<BankAccountOfflineRepository>();
              final accountResult = await offlineRepo.getBankAccountById(
                operation.entityId,
              );

              accountResult.fold(
                (failure) {
                  AppLogger.w(
                    'Error obteniendo cuenta bancaria offline: ${failure.toString()} - usando datos del payload',
                    tag: 'SYNC',
                  );
                },
                (account) {
                  finalData = {
                    'name': account.name,
                    'type': account.type.name,
                    'bankName': account.bankName,
                    'accountNumber': account.accountNumber,
                    'holderName': account.holderName,
                    'icon': account.icon,
                    'isActive': account.isActive,
                    'isDefault': account.isDefault,
                    'sortOrder': account.sortOrder,
                    'description': account.description,
                  };
                  AppLogger.d(
                    'Datos actuales obtenidos de ISAR para cuenta bancaria: ${account.name}',
                    tag: 'SYNC',
                  );
                },
              );
            } catch (e) {
              AppLogger.w(
                'Error leyendo cuenta bancaria de ISAR: $e - usando datos del payload',
                tag: 'SYNC',
              );
            }
          }

          final request = CreateBankAccountRequest(
            name: finalData['name'],
            type: finalData['type'],
            bankName: finalData['bankName'],
            accountNumber: finalData['accountNumber'],
            holderName: finalData['holderName'],
            icon: finalData['icon'],
            isActive: finalData['isActive'] ?? true,
            isDefault: finalData['isDefault'] ?? false,
            sortOrder: finalData['sortOrder'] ?? 0,
            description: finalData['description'],
          );
          final createdBankAccount = await remoteDataSource.createBankAccount(request);
          AppLogger.i(
            'Cuenta bancaria creada en servidor con ID: ${createdBankAccount.id}',
            tag: 'SYNC',
          );
          // Cambios hechos sin conexión sobre esta cuenta (principal,
          // activar/desactivar) usan su id temporal: con esto llegan al real.
          if (operation.entityId != createdBankAccount.id) {
            await registerTempIdMapping(operation.entityId, createdBankAccount.id);
          }

          // ✅ Actualizar ISAR con el ID real del servidor
          if (operation.entityId.startsWith('bank_')) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarBankAccount = await isar.isarBankAccounts
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarBankAccount != null) {
                isarBankAccount.serverId = createdBankAccount.id;
                isarBankAccount.markAsSynced();
                await isar.writeTxn(() async {
                  await dropServerCopy(isar.isarBankAccounts, isarBankAccount.id, isarBankAccount.serverId);
                  await isar.isarBankAccounts.put(isarBankAccount);
                });
                AppLogger.i(
                  'ISAR cuenta bancaria actualizada: ${operation.entityId} → ${createdBankAccount.id}',
                  tag: 'SYNC',
                );
              }

              // Limpiar operaciones UPDATE obsoletas
              final pendingOps = await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                }
              }
            } catch (e) {
              AppLogger.w('Error actualizando cuenta bancaria en ISAR: $e', tag: 'SYNC');
            }
          }
          break;

        case SyncOperationType.update:
          AppLogger.d(
            'Actualizando cuenta bancaria en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          final updateRequest = UpdateBankAccountRequest(
            name: data['name'],
            type: data['type'],
            bankName: data['bankName'],
            accountNumber: data['accountNumber'],
            holderName: data['holderName'],
            icon: data['icon'],
            isActive: data['isActive'],
            isDefault: data['isDefault'],
            sortOrder: data['sortOrder'],
            description: data['description'],
          );
          String bankAccountId = operation.entityId;
          if (!RegExp(r'^[0-9a-fA-F]{8}-').hasMatch(bankAccountId)) {
            final mapped = await lookupTempIdMapping(bankAccountId);
            if (mapped == null || mapped.isEmpty) {
              throw Exception(
                'Cuenta $bankAccountId aún no sincronizada - reintentando después',
              );
            }
            bankAccountId = mapped;
          }
          await remoteDataSource.updateBankAccount(
            bankAccountId,
            updateRequest,
          );
          AppLogger.i('Cuenta bancaria actualizada en servidor', tag: 'SYNC');
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando cuenta bancaria en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          try {
            await remoteDataSource.deleteBankAccount(operation.entityId);
          } on ServerException catch (e) {
            if (!isDeleteRejection(e.statusCode)) rethrow;
            // El servidor no dejó eliminarlo: sigue existiendo, así que vuelve
            // a aparecer en este equipo.
            await _undoRejectedDelete('la cuenta bancaria', operation.entityId, e.message, (isar) async {
              final local = await isar.isarBankAccounts.filter().serverIdEqualTo(operation.entityId).findFirst();
              if (local == null) return;
              local.deletedAt = null;
              local.markAsSynced();
              await isar.writeTxn(() => isar.isarBankAccounts.put(local));
            });
            return;
          }
          AppLogger.i('Cuenta bancaria eliminada en servidor', tag: 'SYNC');
          break;
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Cuenta bancaria ya existe en servidor - marcando como completado',
          tag: 'SYNC',
        );
        _notifyAlreadyOnServer(operation, e);
        return;
      }
      rethrow;
    }
  }

  /// Sincronizar movement manual (depósito o retiro). El payload trae
  /// `bankAccountId`, `type` ('deposit'/'withdrawal'/...), `amount`,
  /// y opcionales `description`/`movementDate`.
  ///
  /// Solo soporta CREATE. Movements son inmutables — UPDATE/DELETE no
  /// aplican (correcciones se hacen vía nuevo movement con type=adjustment).
  Future<void> _syncBankAccountMovementOperation(SyncOperation operation) async {
    try {
      if (operation.operationType != SyncOperationType.create) {
        AppLogger.w(
          'BankAccountMovement solo soporta CREATE — operación ${operation.operationType.name} ignorada',
          tag: 'SYNC',
        );
        return;
      }

      final remoteDataSource = Get.find<BankAccountRemoteDataSource>();
      final data = jsonDecode(operation.payload);

      final bankAccountId = data['bankAccountId'] as String;
      final typeStr = data['type'] as String;
      final amount = (data['amount'] as num).toDouble();
      final description = data['description'] as String?;
      final movementDateStr = data['movementDate'] as String?;
      final movementDate =
          movementDateStr != null ? DateTime.parse(movementDateStr) : null;
      // Mapear el string del enum del backend al frontend.
      final type = BankAccountMovementType.fromString(typeStr);

      AppLogger.d(
        'Sincronizando movement: ${type.value} \$$amount → cuenta $bankAccountId',
        tag: 'SYNC',
      );

      final created = await remoteDataSource.createManualMovement(
        bankAccountId,
        type: type,
        amount: amount,
        description: description,
        movementDate: movementDate,
      );

      AppLogger.i(
        'Movement sincronizado con ID servidor: ${created.id}',
        tag: 'SYNC',
      );

      // Actualizar el movement local: cambiar serverId temp → real, marcar synced.
      try {
        final isar = IsarDatabase.instance.database;
        final localMovement = await isar.isarBankAccountMovements
            .filter()
            .serverIdEqualTo(operation.entityId)
            .findFirst();
        if (localMovement != null) {
          await isar.writeTxn(() async {
            localMovement.serverId = created.id;
            localMovement.balanceAfter = created.balanceAfter;
            localMovement.markAsSynced();
            await dropServerCopy(isar.isarBankAccountMovements, localMovement.id, localMovement.serverId);
            await isar.isarBankAccountMovements.put(localMovement);
          });
        }
      } catch (e) {
        AppLogger.w('Error actualizando movement local tras sync: $e', tag: 'SYNC');
      }

      // El server actualizó el saldo de la cuenta atómicamente. Refrescar
      // saldo en ISAR para que el dashboard / card / movements screen
      // muestre el valor correcto (puede diferir del estimado offline si
      // hubo race conditions con otro device).
      try {
        final fresh = await remoteDataSource.getBankAccountById(bankAccountId);
        final isar = IsarDatabase.instance.database;
        await isar.writeTxn(() async {
          final existing = await isar.isarBankAccounts
              .filter()
              .serverIdEqualTo(bankAccountId)
              .findFirst();
          if (existing != null) {
            existing.updateFromEntity(fresh.toEntity());
            await isar.isarBankAccounts.put(existing);
          }
        });
      } catch (e) {
        AppLogger.w('Error refrescando saldo de cuenta tras movement: $e', tag: 'SYNC');
      }
    } catch (e) {
      AppLogger.e('Error sincronizando movement: $e', tag: 'SYNC');
      rethrow;
    }
  }

  /// Sincronizar transferencia entre cuentas. El payload trae
  /// `fromAccountId`, `toAccountId`, `amount`, `tempOutId`, `tempInId`.
  /// El backend genera 2 movements atómicos.
  Future<void> _syncBankAccountTransferOperation(SyncOperation operation) async {
    try {
      if (operation.operationType != SyncOperationType.create) {
        AppLogger.w(
          'BankAccountTransfer solo soporta CREATE',
          tag: 'SYNC',
        );
        return;
      }

      final remoteDataSource = Get.find<BankAccountRemoteDataSource>();
      final data = jsonDecode(operation.payload);

      final fromAccountId = data['fromAccountId'] as String;
      final toAccountId = data['toAccountId'] as String;
      final amount = (data['amount'] as num).toDouble();
      final description = data['description'] as String?;
      final tempOutId = data['tempOutId'] as String?;
      final tempInId = data['tempInId'] as String?;
      final movementDateStr = data['movementDate'] as String?;
      final movementDate =
          movementDateStr != null ? DateTime.parse(movementDateStr) : null;

      AppLogger.d(
        'Sincronizando transferencia \$$amount: $fromAccountId → $toAccountId',
        tag: 'SYNC',
      );

      final movements = await remoteDataSource.transferBetweenAccounts(
        fromAccountId: fromAccountId,
        toAccountId: toAccountId,
        amount: amount,
        description: description,
        movementDate: movementDate,
      );

      // El server devuelve [outMovement, inMovement] (o vice versa según orden).
      // Las identificamos por type.
      String? serverOutId;
      String? serverInId;
      double? finalFromBalance;
      double? finalToBalance;
      for (final m in movements) {
        if (m.type == BankAccountMovementType.transferOut) {
          serverOutId = m.id;
          finalFromBalance = m.balanceAfter;
        } else if (m.type == BankAccountMovementType.transferIn) {
          serverInId = m.id;
          finalToBalance = m.balanceAfter;
        }
      }

      // Actualizar los 2 movements locales: cambiar tempIds → serverIds,
      // ajustar balance_after exacto del server, marcar synced.
      try {
        final isar = IsarDatabase.instance.database;
        await isar.writeTxn(() async {
          if (tempOutId != null && serverOutId != null) {
            final localOut = await isar.isarBankAccountMovements
                .filter()
                .serverIdEqualTo(tempOutId)
                .findFirst();
            if (localOut != null) {
              localOut.serverId = serverOutId;
              if (finalFromBalance != null) localOut.balanceAfter = finalFromBalance;
              if (serverInId != null) localOut.counterpartyMovementId = serverInId;
              localOut.markAsSynced();
              await dropServerCopy(isar.isarBankAccountMovements, localOut.id, localOut.serverId);
              await isar.isarBankAccountMovements.put(localOut);
            }
          }
          if (tempInId != null && serverInId != null) {
            final localIn = await isar.isarBankAccountMovements
                .filter()
                .serverIdEqualTo(tempInId)
                .findFirst();
            if (localIn != null) {
              localIn.serverId = serverInId;
              if (finalToBalance != null) localIn.balanceAfter = finalToBalance;
              if (serverOutId != null) localIn.counterpartyMovementId = serverOutId;
              localIn.markAsSynced();
              await dropServerCopy(isar.isarBankAccountMovements, localIn.id, localIn.serverId);
              await isar.isarBankAccountMovements.put(localIn);
            }
          }
        });
      } catch (e) {
        AppLogger.w('Error actualizando movements locales tras transfer: $e', tag: 'SYNC');
      }

      // Refrescar saldos de ambas cuentas desde el server.
      for (final accId in [fromAccountId, toAccountId]) {
        try {
          final fresh = await remoteDataSource.getBankAccountById(accId);
          final isar = IsarDatabase.instance.database;
          await isar.writeTxn(() async {
            final existing = await isar.isarBankAccounts
                .filter()
                .serverIdEqualTo(accId)
                .findFirst();
            if (existing != null) {
              existing.updateFromEntity(fresh.toEntity());
              await isar.isarBankAccounts.put(existing);
            }
          });
        } catch (e) {
          AppLogger.w('Error refrescando saldo cuenta $accId: $e', tag: 'SYNC');
        }
      }

      AppLogger.i('Transferencia sincronizada exitosamente', tag: 'SYNC');
    } catch (e) {
      AppLogger.e('Error sincronizando transferencia: $e', tag: 'SYNC');
      rethrow;
    }
  }

  /// Sincronizar operación de Invoice
  Future<void> _syncInvoiceOperation(SyncOperation operation) async {
    try {
      final InvoiceRemoteDataSource remoteDataSource;
      if (Get.isRegistered<InvoiceRemoteDataSource>()) {
        remoteDataSource = Get.find<InvoiceRemoteDataSource>();
      } else {
        remoteDataSource = InvoiceRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          // ✅ DEBUG: Verificar items en payload original
          final payloadItems = data['items'];
          AppLogger.d(
            'Creando factura en servidor: ${data['customerId']} - Items en payload: ${payloadItems is List ? payloadItems.length : "null/inválido"}',
            tag: 'SYNC',
          );

          // ✅ FASE 1 - PROBLEMA 3: Leer datos frescos de ISAR para facturas offline
          Map<String, dynamic> finalData = data;

          if (operation.entityId.startsWith('invoice_offline_')) {
            AppLogger.d(
              'Factura offline detectada - verificando datos de ISAR',
              tag: 'SYNC',
            );
            try {
              final offlineRepo = Get.find<InvoiceOfflineRepository>();
              final invoiceResult = await offlineRepo.getInvoiceById(
                operation.entityId,
              );

              invoiceResult.fold(
                (failure) {
                  AppLogger.w(
                    'Error obteniendo factura offline: ${failure.toString()} - usando datos del payload',
                    tag: 'SYNC',
                  );
                },
                (invoice) {
                  // ✅ CRÍTICO: Verificar si ISAR tiene items
                  // Si ISAR no tiene items, MANTENER los items del payload original
                  final hasItemsInIsar = invoice.items.isNotEmpty;
                  final hasItemsInPayload = data['items'] != null &&
                      (data['items'] as List).isNotEmpty;

                  AppLogger.d(
                    'Items en ISAR: ${invoice.items.length}, Items en payload: ${hasItemsInPayload ? (data['items'] as List).length : 0}',
                    tag: 'SYNC',
                  );

                  // Usar items de ISAR si existen, sino mantener del payload.
                  //
                  // Productos TEMPORALES: si el item tiene productId con
                  // prefijo `temp_` significa que es un producto no
                  // registrado (ej. "papas $5.000" sin catálogo). El
                  // backend espera `isTemporary: true` SIN `productId`
                  // (su validador rechaza productId no-UUID). Sin esta
                  // distinción, el sync retry mandaba `productId: temp_xxx`
                  // y backend respondía 400 → operación quedaba en failed
                  // → FullSync la borraba como huérfana → factura perdida.
                  // Ventas guardadas antes de que el equipo conservara la
                  // presentación (caja, paca...): se toma de los datos
                  // originales de la venta en la cola, o el servidor
                  // descontaría unidades sueltas en vez de cajas.
                  final payloadItems = data['items'] is List
                      ? (data['items'] as List).whereType<Map>().toList()
                      : const <Map>[];
                  String? payloadPresentationId(int index, String? productId) {
                    if (index >= payloadItems.length) return null;
                    final p = payloadItems[index];
                    if (p['productId'] != productId) return null;
                    return p['presentationId']?.toString();
                  }

                  var itemIndex = 0;
                  final itemsToUse = hasItemsInIsar
                      ? invoice.items.map((item) {
                          final index = itemIndex++;
                          final presentationId = item.presentationId ??
                              payloadPresentationId(index, item.productId);
                          final isTemp =
                              item.productId?.startsWith('temp_') ?? false;
                          return {
                            if (!isTemp && item.productId != null)
                              'productId': item.productId,
                            if (isTemp) 'isTemporary': true,
                            'description': item.description,
                            'quantity': item.quantity,
                            'unitPrice': item.unitPrice,
                            'unit': item.unit,
                            'discountPercentage': item.discountPercentage,
                            'discountAmount': item.discountAmount,
                            'notes': item.notes,
                            // Presentación de venta (Fase 3) — se omite si null
                            if (presentationId != null && !isTemp)
                              'presentationId': presentationId,
                          };
                        }).toList()
                      : data['items']; // Mantener items del payload original

                  // Actualizar finalData con datos de ISAR pero preservando items si es necesario
                  finalData = {
                    'customerId': invoice.customerId,
                    'number': invoice.number,
                    'date': invoice.date.toIso8601String(),
                    'dueDate': invoice.dueDate.toIso8601String(),
                    'paymentMethod': invoice.paymentMethod.value, // .value para snake_case (credit_card, bank_transfer)
                    'status': invoice.status.value, // .value para snake_case (partially_paid)
                    'taxPercentage': invoice.taxPercentage,
                    'discountPercentage': invoice.discountPercentage,
                    'discountAmount': invoice.discountAmount,
                    'notes': invoice.notes,
                    'terms': invoice.terms,
                    'metadata': invoice.metadata,
                    'bankAccountId': data['bankAccountId'], // Preservar del payload original
                    'items': itemsToUse,
                  };

                  AppLogger.d(
                    'Datos preparados para sincronización - factura: ${invoice.number}, items: ${(itemsToUse as List?)?.length ?? 0}',
                    tag: 'SYNC',
                  );
                },
              );
            } catch (e) {
              AppLogger.w(
                'Error leyendo factura de ISAR: $e - usando datos del payload',
                tag: 'SYNC',
              );
            }
          }

          // ✅ CRÍTICO: Resolver customerId temporal antes de enviar al servidor
          String resolvedCustomerId = finalData['customerId'] ?? '';

          // Venta sin internet a "Consumidor Final" sin tenerlo guardado en
          // el equipo: se cambia el marcador por el Consumidor Final real del
          // tenant (el servidor lo crea si falta). Si aún no se puede, se
          // reintenta en la próxima sincronización.
          if (FinalConsumerResolver.isPlaceholderId(resolvedCustomerId)) {
            final finalConsumer = await FinalConsumerResolver.resolve();
            if (finalConsumer == null) {
              throw Exception(
                'Consumidor Final aún no disponible - se reintentará',
              );
            }
            resolvedCustomerId = finalConsumer.id;
            try {
              final isar = IsarDatabase.instance.database;
              final isarInvoice = await isar.isarInvoices
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();
              if (isarInvoice != null &&
                  FinalConsumerResolver.isPlaceholderId(isarInvoice.customerId)) {
                isarInvoice.customerId = finalConsumer.id;
                await isar.writeTxn(() => isar.isarInvoices.put(isarInvoice));
              }
            } catch (_) {}
          }
          if (resolvedCustomerId.startsWith('customer_offline_') ||
              (resolvedCustomerId.startsWith('customer_') && !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(resolvedCustomerId))) {
            // El customerId es temporal - buscar si ya fue sincronizado
            try {
              final isar = IsarDatabase.instance.database;
              final isarCustomer = await isar.isarCustomers
                  .filter()
                  .serverIdEqualTo(resolvedCustomerId)
                  .findFirst();

              if (isarCustomer != null) {
                // Customer encontrado con temp serverId → verificar si hay sync pendiente
                final pendingCustomerOps = await _isarDatabase.getPendingSyncOperationsByType('Customer');
                final hasCustomerSync = pendingCustomerOps.any((op) {
                  try {
                    final opData = jsonDecode(op.payload);
                    final opId = opData['id'] ?? opData['tempId'] ?? '';
                    return opId == resolvedCustomerId || op.payload.contains(resolvedCustomerId);
                  } catch (_) {
                    return false;
                  }
                });

                if (hasCustomerSync) {
                  // Hay sync pendiente → esperar a que se resuelva
                  throw Exception(
                    'Customer $resolvedCustomerId aún no sincronizado - se reintentará',
                  );
                }

                // NO hay sync pendiente → buscar customer con mismo nombre pero UUID real
                final customerName = isarCustomer.fullName;
                if (customerName.isNotEmpty) {
                  // Buscar todos los customers con mismo firstName
                  final allCustomers = await isar.isarCustomers
                      .filter()
                      .firstNameEqualTo(isarCustomer.firstName)
                      .and()
                      .lastNameEqualTo(isarCustomer.lastName)
                      .findAll();
                  final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
                  final realCustomer = allCustomers.where((c) => c.serverId != null && uuidRegex.hasMatch(c.serverId!)).firstOrNull;

                  if (realCustomer != null) {
                    resolvedCustomerId = realCustomer.serverId!;
                    AppLogger.i(
                      'Customer temp ID resuelto por nombre "$customerName" → ${realCustomer.serverId}',
                      tag: 'SYNC',
                    );
                  } else {
                    // No hay sync pendiente ni customer real → error permanente.
                    // Usamos _PermanentValidationException para que el outer
                    // catch de _processOperation NO marque como completed.
                    AppLogger.e(
                      'Customer $resolvedCustomerId no tiene UUID real y no hay sync pendiente - marcando como fallido permanente',
                      tag: 'SYNC',
                    );
                    throw _PermanentValidationException(
                      entityType: 'Invoice',
                      entityId: operation.entityId,
                      statusCode: 0,
                      backendMessage:
                          'Cliente $resolvedCustomerId no se sincronizó al backend. La factura no se puede enviar hasta que el cliente sea creado correctamente.',
                    );
                  }
                } else {
                  AppLogger.e(
                    'Customer $resolvedCustomerId sin nombre - no se puede resolver',
                    tag: 'SYNC',
                  );
                  throw _PermanentValidationException(
                    entityType: 'Invoice',
                    entityId: operation.entityId,
                    statusCode: 0,
                    backendMessage:
                        'Cliente $resolvedCustomerId sin datos para resolución alternativa',
                  );
                }
              } else {
                // Customer no encontrado con temp ID → ya sincronizado y serverId cambió
                // El payload ya debería tener el UUID real (actualizado por Customer handler)
                AppLogger.w(
                  'Customer temp ID $resolvedCustomerId no encontrado en ISAR - puede haber sido actualizado en payload',
                  tag: 'SYNC',
                );
              }
            } catch (e) {
              if (e.toString().contains('aún no sincronizado')) rethrow;
              // Error permanente — propagar para que el outer catch lo marque
              // como failed (NO completed silenciosamente como hacía antes).
              if (e is _PermanentValidationException) rethrow;
              AppLogger.w('Error resolviendo customerId temporal: $e', tag: 'SYNC');
            }
          }
          finalData['customerId'] = resolvedCustomerId;

          // Parsear items. Cada ítem se arma igual venga de la base local o
          // del payload guardado en la cola:
          // - Producto NO registrado (id `temp_…`/`unregistered_…` o marcado
          //   isTemporary): va sin productId y con isTemporary. Antes, si los
          //   ítems salían del payload, se mandaba `temp_…` y el servidor
          //   rechazaba la venta ("el ID del producto debe ser un UUID").
          // - Producto creado sin conexión (`product_offline_…`): se traduce a
          //   su id real; si aún no subió, la venta espera y se reintenta.
          // - La presentación (paca, cartón…) viaja con el ítem: sin ella el
          //   servidor descontaba unidades sueltas en vez de presentaciones.
          final uuidPattern = RegExp(
              r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
          final resolvedItems = <Map<String, dynamic>>[];
          for (final raw in (finalData['items'] as List)) {
            final item = Map<String, dynamic>.from(raw as Map);
            var pid = item['productId']?.toString();
            final isTemp = item['isTemporary'] == true ||
                (pid != null &&
                    (pid.startsWith('temp_') || pid.startsWith('unregistered_')));
            if (isTemp) {
              item['productId'] = null;
              item['isTemporary'] = true;
              item['presentationId'] = null;
            } else if (pid != null && pid.isNotEmpty && !uuidPattern.hasMatch(pid)) {
              String? realId;
              try {
                final local = await IsarDatabase.instance.database.isarProducts
                    .filter()
                    .serverIdEqualTo(pid)
                    .findFirst();
                if (local != null && uuidPattern.hasMatch(local.serverId)) {
                  realId = local.serverId;
                }
              } catch (_) {}
              realId ??= await lookupTempIdMapping(pid);
              if (realId == null || !uuidPattern.hasMatch(realId)) {
                throw ConnectionException(
                  'La venta incluye un producto creado sin conexión que aún no subió ($pid); se reintenta cuando suba',
                );
              }
              item['productId'] = realId;
            }
            resolvedItems.add(item);
          }

          final items =
              resolvedItems
                  .map(
                    (item) => CreateInvoiceItemRequestModel(
                      productId: item['productId'] as String?,
                      isTemporary: item['isTemporary'] == true ? true : null,
                      presentationId: item['presentationId'] as String?,
                      description: item['description'],
                      quantity: (item['quantity'] as num).toDouble(),
                      unitPrice: (item['unitPrice'] as num).toDouble(),
                      unit: item['unit'] ?? 'und',
                      discountPercentage:
                          item['discountPercentage'] != null
                              ? (item['discountPercentage'] as num).toDouble()
                              : 0,
                      discountAmount:
                          item['discountAmount'] != null
                              ? (item['discountAmount'] as num).toDouble()
                              : 0,
                      notes: item['notes'],
                    ),
                  )
                  .toList();

          // ✅ No enviar número TEMP al servidor - dejar que el backend genere uno real
          final invoiceNumber = finalData['number'] as String?;
          final effectiveNumber = (invoiceNumber != null && invoiceNumber.startsWith('TEMP-'))
              ? null
              : invoiceNumber;

          // Determinar si se debe saltar la validación de stock
          bool skipStock = false;
          try {
            final prefsCtrl = Get.find<UserPreferencesController>();
            skipStock = !prefsCtrl.validateStockBeforeInvoice || prefsCtrl.allowOverselling;
          } catch (_) {}

          final request = CreateInvoiceRequestModel(
            customerId: finalData['customerId'],
            items: items,
            number: effectiveNumber,
            date: finalData['date'],
            dueDate: finalData['dueDate'],
            paymentMethod: finalData['paymentMethod'] ?? 'cash',
            status: finalData['status'],
            taxPercentage:
                finalData['taxPercentage'] != null
                    ? (finalData['taxPercentage'] as num).toDouble()
                    : 0,
            discountPercentage:
                finalData['discountPercentage'] != null
                    ? (finalData['discountPercentage'] as num).toDouble()
                    : 0,
            discountAmount:
                finalData['discountAmount'] != null
                    ? (finalData['discountAmount'] as num).toDouble()
                    : 0,
            notes: finalData['notes'],
            terms: finalData['terms'],
            // `soldAt`: hora real de la venta en este equipo. El servidor la
            // usa como fecha del pago (para que una venta hecha sin conexión
            // quede en su día y su turno de caja, no en la hora en que subió)
            // y para no rechazarla si la caja ya se cerró.
            metadata: _withOccurredAt(
              finalData['metadata'],
              'soldAt',
              operation.createdAt,
            ),
            bankAccountId: finalData['bankAccountId'],
            skipStockValidation: skipStock,
          );

          final createdInvoice = await remoteDataSource.createInvoice(request);
          AppLogger.i(
            'Factura creada en servidor con ID: ${createdInvoice.id}',
            tag: 'SYNC',
          );

          // ✅ Actualizar ISAR con el ID real del servidor
          if (operation.entityId.startsWith('inv_') ||
              operation.entityId.startsWith('invoice_offline_')) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarInvoice = await isar.isarInvoices
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarInvoice != null) {
                isarInvoice.serverId = createdInvoice.id;
                // ✅ Actualizar número de factura con el real del servidor
                if (createdInvoice.number.isNotEmpty &&
                    !createdInvoice.number.startsWith('TEMP-')) {
                  isarInvoice.number = createdInvoice.number;
                  AppLogger.d(
                    'Número de factura actualizado: ${isarInvoice.number} → ${createdInvoice.number}',
                    tag: 'SYNC',
                  );
                }
                isarInvoice.markAsSynced();
                await isar.writeTxn(() async {
                  await dropServerCopy(isar.isarInvoices, isarInvoice.id, isarInvoice.serverId);
                  await isar.isarInvoices.put(isarInvoice);
                });
                AppLogger.i(
                  'ISAR factura actualizada: ${operation.entityId} → ${createdInvoice.id} (num: ${createdInvoice.number})',
                  tag: 'SYNC',
                );
              }
              // Persistir temp→real: los pagos hechos sin conexión a esta
              // venta se encolaron con el id temporal y lo necesitan para
              // poder subirse después.
              if (operation.entityId != createdInvoice.id) {
                await registerTempIdMapping(operation.entityId, createdInvoice.id);
              }

              // Limpiar operaciones UPDATE obsoletas
              final pendingOps = await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                }
              }

              // ✅ CRÍTICO: Eliminar movimientos FIFO pendientes de esta factura.
              // El backend ya descuenta inventario FIFO automáticamente al crear la factura
              // (invoices.service.ts → applyBusinessLogicByStatus → registerSale).
              // Si dejamos las ops inventory_movement_fifo, se produce DOBLE DEDUCCIÓN.
              final tempInvoiceId = operation.entityId;
              int fifoDeleted = 0;
              for (final op in pendingOps) {
                if ((op.entityType == 'inventory_movement_fifo' ||
                     op.entityType == 'InventoryMovement' ||
                     op.entityType == 'inventory_movement') &&
                    op.operationType == SyncOperationType.create) {
                  try {
                    final movData = jsonDecode(op.payload);
                    final refId = movData['referenceId'] as String?;
                    final refType = movData['referenceType'] as String?;
                    if (refType == 'invoice' &&
                        (refId == tempInvoiceId || refId == createdInvoice.id)) {
                      await _isarDatabase.deleteSyncOperation(op.id);
                      fifoDeleted++;
                    }
                  } catch (_) {}
                }
              }
              if (fifoDeleted > 0) {
                AppLogger.i(
                  'Eliminadas $fifoDeleted ops FIFO de factura $tempInvoiceId (backend ya descontó inventario)',
                  tag: 'SYNC',
                );
              }

              // ✅ CRÍTICO: resetear isSynced=true en los productos descontados
              // por esta factura. Sin esto, el flag queda en false para siempre
              // y el siguiente PULL los protege (skip en _syncProducts) →
              // los productos NUNCA se actualizan con datos frescos del backend.
              //
              // CUIDADO: si hay OTRA factura offline pendiente para el mismo
              // producto, NO debemos liberar ese producto todavía — su stock
              // local aún refleja esa factura pendiente y el PULL lo picaría.
              try {
                final itemsPayload = finalData['items'];
                if (itemsPayload is List) {
                  // Productos de esta factura
                  final productIdsFromThisInvoice = <String>{};
                  for (final item in itemsPayload) {
                    if (item is Map && item['productId'] is String) {
                      final pid = item['productId'] as String;
                      if (pid.isNotEmpty && !pid.startsWith('product_offline_')) {
                        productIdsFromThisInvoice.add(pid);
                      }
                    }
                  }

                  if (productIdsFromThisInvoice.isNotEmpty) {
                    // Buscar otras ops de stock pendientes (excluyendo la actual)
                    // Solo las no completadas: cargar toda la semana de
                    // operaciones en cada venta subida frenaba el equipo.
                    final allOps = await isar.syncOperations
                        .filter()
                        .not()
                        .statusEqualTo(SyncStatus.completed)
                        .findAll();
                    final otherPendingStockOps = allOps.where((op) =>
                        op.entityId != operation.entityId &&
                        op.status != SyncStatus.completed &&
                        (op.entityType == 'Invoice' ||
                         op.entityType == 'CreditNote' ||
                         op.entityType == 'inventory_movement_fifo')).toList();

                    // Productos aún protegidos por otras facturas pendientes
                    final stillProtectedIds = <String>{};
                    for (final op in otherPendingStockOps) {
                      try {
                        final payload = jsonDecode(op.payload) as Map<String, dynamic>;
                        if (payload['items'] is List) {
                          for (final item in payload['items'] as List) {
                            if (item is Map && item['productId'] is String) {
                              stillProtectedIds.add(item['productId'] as String);
                            }
                          }
                        }
                        if (payload['productId'] is String) {
                          stillProtectedIds.add(payload['productId'] as String);
                        }
                      } catch (_) {}
                    }

                    // Solo liberar los que no están referenciados por otras ops
                    final productIdsToReset = productIdsFromThisInvoice
                        .difference(stillProtectedIds);

                    if (productIdsToReset.isNotEmpty) {
                      int resetCount = 0;
                      await isar.writeTxn(() async {
                        for (final pid in productIdsToReset) {
                          final p = await isar.isarProducts
                              .filter()
                              .serverIdEqualTo(pid)
                              .findFirst();
                          if (p != null && !p.isSynced) {
                            p.isSynced = true;
                            p.lastSyncAt = DateTime.now();
                            await isar.isarProducts.put(p);
                            resetCount++;
                          }
                        }
                      });
                      if (resetCount > 0) {
                        AppLogger.i(
                          'Reseteado isSynced=true en $resetCount productos (post-Invoice sync). '
                          'Mantenidos protegidos: ${stillProtectedIds.intersection(productIdsFromThisInvoice).length}',
                          tag: 'SYNC',
                        );
                      }
                    } else if (stillProtectedIds.intersection(productIdsFromThisInvoice).isNotEmpty) {
                      AppLogger.d(
                        'Productos de la factura se mantienen protegidos (otras facturas pendientes los referencian)',
                        tag: 'SYNC',
                      );
                    }
                  }
                }
              } catch (e) {
                AppLogger.w(
                  'Error reseteando isSynced en productos: $e (el sanador de FullSync lo corregirá)',
                  tag: 'SYNC',
                );
              }
            } catch (e) {
              AppLogger.w('Error actualizando factura en ISAR: $e', tag: 'SYNC');
            }
          }

          // ✅ Para facturas a crédito puro: crear CustomerCredit en el servidor
          // El crédito fue creado localmente en ISAR durante la creación offline,
          // pero el backend NO genera créditos automáticamente para este caso.
          final invoiceMetadata = finalData['metadata'];
          if (invoiceMetadata != null &&
              invoiceMetadata is Map &&
              invoiceMetadata['isPureCreditInvoice'] == true) {
            try {
              final CustomerCreditRemoteDataSource creditRemoteDs;
              if (Get.isRegistered<CustomerCreditRemoteDataSource>()) {
                creditRemoteDs = Get.find<CustomerCreditRemoteDataSource>();
              } else {
                creditRemoteDs = CustomerCreditRemoteDataSourceImpl(
                  dioClient: Get.find<DioClient>(),
                );
              }

              final creditDto = CreateCustomerCreditDto(
                customerId: createdInvoice.customerId,
                originalAmount: createdInvoice.total,
                dueDate: createdInvoice.dueDate.toIso8601String().split('T').first,
                description: 'Crédito por venta a crédito - Factura ${createdInvoice.number}',
                invoiceId: createdInvoice.id,
              );

              final serverCredit = await creditRemoteDs.createCredit(creditDto);
              AppLogger.i(
                'Crédito creado en servidor para factura a crédito: ${serverCredit.id}',
                tag: 'SYNC',
              );

              // Actualizar crédito local en ISAR con ID real del servidor
              try {
                final isar = IsarDatabase.instance.database;
                final localCredit = await isar.isarCustomerCredits
                    .filter()
                    .invoiceIdEqualTo(operation.entityId) // temp invoice ID
                    .findFirst();

                if (localCredit != null) {
                  localCredit.serverId = serverCredit.id;
                  localCredit.invoiceId = createdInvoice.id;
                  localCredit.invoiceNumber = createdInvoice.number;
                  localCredit.isSynced = true;
                  localCredit.lastSyncAt = DateTime.now();
                  await isar.writeTxn(() async {
                    await dropServerCopy(isar.isarCustomerCredits, localCredit.id, localCredit.serverId);
                    await isar.isarCustomerCredits.put(localCredit);
                  });
                  AppLogger.i(
                    'ISAR crédito actualizado: serverId=${serverCredit.id}, invoiceId=${createdInvoice.id}',
                    tag: 'SYNC',
                  );
                }
              } catch (isarError) {
                AppLogger.w(
                  'Error actualizando crédito en ISAR: $isarError',
                  tag: 'SYNC',
                );
              }
            } catch (creditError) {
              if (creditError is ServerException && creditError.statusCode == 409) {
                AppLogger.w(
                  'Crédito ya existe en servidor - ignorando',
                  tag: 'SYNC',
                );
                // El servidor ya creó el crédito junto con la factura. El
                // crédito local queda apuntando a la factura real para que,
                // al descargar el del servidor, se reemplace (y no aparezca
                // la deuda dos veces).
                try {
                  final isar = IsarDatabase.instance.database;
                  final localCredit = await isar.isarCustomerCredits
                      .filter()
                      .invoiceIdEqualTo(operation.entityId)
                      .findFirst();
                  if (localCredit != null) {
                    localCredit.invoiceId = createdInvoice.id;
                    localCredit.invoiceNumber = createdInvoice.number;
                    await isar.writeTxn(() async {
                      await isar.isarCustomerCredits.put(localCredit);
                    });
                  }
                } catch (e) {
                  AppLogger.w('Error actualizando invoiceId en crédito: $e', tag: 'SYNC');
                }
              } else {
                AppLogger.w(
                  'Error creando crédito para factura a crédito: $creditError',
                  tag: 'SYNC',
                );
              }
            }
          } else {
            // ✅ Para facturas con crédito por saldo restante (multiplePayments):
            // Actualizar invoiceId del crédito asociado con el UUID real
            try {
              final isar = IsarDatabase.instance.database;
              final localCredit = await isar.isarCustomerCredits
                  .filter()
                  .invoiceIdEqualTo(operation.entityId) // temp ID
                  .findFirst();
              if (localCredit != null) {
                localCredit.invoiceId = createdInvoice.id;
                localCredit.invoiceNumber = createdInvoice.number;
                await isar.writeTxn(() async {
                  await isar.isarCustomerCredits.put(localCredit);
                });
                AppLogger.d(
                  'Crédito asociado: invoiceId actualizado ${operation.entityId} → ${createdInvoice.id}',
                  tag: 'SYNC',
                );
              }
            } catch (e) {
              AppLogger.w('Error actualizando invoiceId en crédito: $e', tag: 'SYNC');
            }
          }
          break;

        case SyncOperationType.update:
          final invoiceAction = data['action'] as String?;

          if (invoiceAction == 'addMultiplePayments' ||
              invoiceAction == 'cancel' ||
              invoiceAction == 'confirm') {
            // Pagos con varios métodos / anulación hechos sin conexión.
            // Ambos son seguros de reintentar: cada pago lleva su clave de
            // idempotencia y anular una factura ya anulada no repite nada.
            final invoiceId = await _resolveSyncedInvoiceId(operation.entityId);

            InvoiceModel serverInvoice;
            if (invoiceAction == 'confirm') {
              try {
                serverInvoice = await remoteDataSource.confirmInvoice(invoiceId);
              } on ServerException catch (e) {
                // Ya no era borrador (otro equipo la confirmó): quedó hecho.
                if (e.statusCode == 400 &&
                    e.message.toLowerCase().contains('borrador')) {
                  serverInvoice = await remoteDataSource.getInvoiceById(invoiceId);
                } else {
                  rethrow;
                }
              }
            } else if (invoiceAction == 'cancel') {
              try {
                serverInvoice = await remoteDataSource.cancelInvoice(invoiceId);
              } on ServerException catch (e) {
                // El servidor NO la anuló por una regla de negocio (p. ej. en
                // otro equipo ya la pagaron). Errores de red/servidor se
                // reintentan solos.
                final code = e.statusCode ?? 0;
                final rejected = code >= 400 && code < 500 &&
                    code != 401 && code != 408 && code != 429;
                if (!rejected) rethrow;
                await _revertOfflineCancel(
                  remoteDataSource: remoteDataSource,
                  invoiceId: invoiceId,
                  localInvoiceId: operation.entityId,
                  data: data,
                  reason: e.message,
                );
                break;
              }
            } else {
              final paymentItems = [
                for (final p in (data['payments'] as List? ?? const []))
                  PaymentItemModel(
                    amount: (p['amount'] as num).toDouble(),
                    paymentMethod: p['paymentMethod'] ?? 'cash',
                    bankAccountId: p['bankAccountId'],
                    reference: p['reference'],
                    notes: p['notes'],
                    paymentCurrency: p['paymentCurrency'],
                    paymentCurrencyAmount: p['paymentCurrencyAmount'] != null
                        ? (p['paymentCurrencyAmount'] as num).toDouble()
                        : null,
                    exchangeRate: p['exchangeRate'] != null
                        ? (p['exchangeRate'] as num).toDouble()
                        : null,
                    idempotencyKey: p['idempotencyKey'] as String?,
                  ),
              ];
              final result = await remoteDataSource.addMultiplePayments(
                invoiceId,
                AddMultiplePaymentsRequestModel(
                  payments: paymentItems,
                  paymentDate: data['paymentDate'] as String?,
                  createCreditForRemaining:
                      data['createCreditForRemaining'] == true,
                  generalNotes: data['generalNotes'] as String?,
                ),
              );
              serverInvoice = result.invoice;
            }
            AppLogger.i(
              'Factura $invoiceId sincronizada ($invoiceAction): status=${serverInvoice.status.value}',
              tag: 'SYNC',
            );

            // Dejar la copia local igual a la del servidor.
            try {
              final isar = IsarDatabase.instance.database;
              final isarInv = await isar.isarInvoices
                      .filter()
                      .serverIdEqualTo(operation.entityId)
                      .findFirst() ??
                  await isar.isarInvoices
                      .filter()
                      .serverIdEqualTo(invoiceId)
                      .findFirst();
              if (isarInv != null) {
                isarInv.paidAmount = serverInvoice.paidAmount;
                isarInv.balanceDue = serverInvoice.balanceDue;
                isarInv.status = _mapInvoiceStatusToIsar(serverInvoice.status);
                isarInv.paymentsJson =
                    IsarInvoice.encodePayments(serverInvoice.payments);
                isarInv.isSynced = true;
                isarInv.lastSyncAt = DateTime.now();
                await isar.writeTxn(() async {
                  await isar.isarInvoices.put(isarInv);
                });
              }
            } catch (e) {
              AppLogger.w('Error actualizando factura en ISAR tras $invoiceAction: $e', tag: 'SYNC');
            }
          } else if (invoiceAction == 'addPayment') {
            // ✅ Sync de pago offline a factura
            AppLogger.d(
              'Sincronizando addPayment para factura: ${operation.entityId}',
              tag: 'SYNC',
            );

            // Resolver temp ID si es necesario
            String invoiceId = operation.entityId;
            if (invoiceId.startsWith('invoice_offline_') || invoiceId.startsWith('inv_')) {
              final isar = IsarDatabase.instance.database;
              final isarInv = await isar.isarInvoices
                  .filter()
                  .serverIdEqualTo(invoiceId)
                  .findFirst();
              if (isarInv != null &&
                  !isarInv.serverId.startsWith('invoice_offline_') &&
                  !isarInv.serverId.startsWith('inv_')) {
                invoiceId = isarInv.serverId;
                AppLogger.d(
                  'Temp invoice ID resuelto: ${operation.entityId} → $invoiceId',
                  tag: 'SYNC',
                );
              } else {
                // La venta ya subió y su registro local cambió al id real:
                // usar el mapeo temp→real guardado al crearla.
                final mappedInvoiceId = await lookupTempIdMapping(invoiceId);
                if (mappedInvoiceId != null && mappedInvoiceId.isNotEmpty) {
                  invoiceId = mappedInvoiceId;
                } else {
                  throw Exception(
                    'Invoice ${operation.entityId} aún no sincronizada - reintentando después',
                  );
                }
              }
            }

            final paymentRequest = AddPaymentRequestModel(
              amount: (data['amount'] as num).toDouble(),
              paymentMethod: data['paymentMethod'] ?? 'cash',
              bankAccountId: data['bankAccountId'],
              paymentDate: data['paymentDate'],
              reference: data['reference'],
              notes: data['notes'],
              paymentCurrency: data['paymentCurrency'],
              paymentCurrencyAmount: data['paymentCurrencyAmount'] != null
                  ? (data['paymentCurrencyAmount'] as num).toDouble()
                  : null,
              exchangeRate: data['exchangeRate'] != null
                  ? (data['exchangeRate'] as num).toDouble()
                  : null,
              idempotencyKey: data['idempotencyKey'] as String?,
            );

            final updatedInvoice = await remoteDataSource.addPayment(
              invoiceId,
              paymentRequest,
            );
            AppLogger.i(
              'Pago a factura sincronizado: $invoiceId → paidAmount=${updatedInvoice.paidAmount}',
              tag: 'SYNC',
            );

            // Actualizar ISAR con respuesta del servidor
            try {
              final isar = IsarDatabase.instance.database;
              final isarInv = await isar.isarInvoices
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();
              if (isarInv != null) {
                isarInv.paidAmount = updatedInvoice.paidAmount;
                isarInv.balanceDue = updatedInvoice.balanceDue;
                isarInv.status = _mapInvoiceStatusToIsar(updatedInvoice.status);
                isarInv.paymentsJson = IsarInvoice.encodePayments(updatedInvoice.payments);
                isarInv.isSynced = true;
                isarInv.lastSyncAt = DateTime.now();
                await isar.writeTxn(() async {
                  await isar.isarInvoices.put(isarInv);
                });
                AppLogger.d(
                  'ISAR factura actualizada tras sync payment: paidAmount=${updatedInvoice.paidAmount}',
                  tag: 'SYNC',
                );
              }
            } catch (e) {
              AppLogger.w('Error actualizando factura en ISAR tras sync payment: $e', tag: 'SYNC');
            }
          } else {
            // Lógica existente de UPDATE completo
            AppLogger.d(
              'Actualizando factura en servidor: ${operation.entityId}',
              tag: 'SYNC',
            );

            // Parsear items si existen
            List<CreateInvoiceItemRequestModel>? items;
            if (data['items'] != null) {
              items =
                  (data['items'] as List)
                      .map(
                        (item) => CreateInvoiceItemRequestModel(
                          productId: item['productId'],
                          description: item['description'],
                          quantity: (item['quantity'] as num).toDouble(),
                          unitPrice: (item['unitPrice'] as num).toDouble(),
                          unit: item['unit'] ?? 'und',
                          discountPercentage:
                              item['discountPercentage'] != null
                                  ? (item['discountPercentage'] as num).toDouble()
                                  : 0,
                          discountAmount:
                              item['discountAmount'] != null
                                  ? (item['discountAmount'] as num).toDouble()
                                  : 0,
                          notes: item['notes'],
                        ),
                      )
                      .toList();
            }

            final updateRequest = UpdateInvoiceRequestModel(
              number: data['number'],
              date: data['date'],
              dueDate: data['dueDate'],
              paymentMethod: data['paymentMethod'],
              status: data['status'],
              taxPercentage:
                  data['taxPercentage'] != null
                      ? (data['taxPercentage'] as num).toDouble()
                      : null,
              discountPercentage:
                  data['discountPercentage'] != null
                      ? (data['discountPercentage'] as num).toDouble()
                      : null,
              discountAmount:
                  data['discountAmount'] != null
                      ? (data['discountAmount'] as num).toDouble()
                      : null,
              notes: data['notes'],
              terms: data['terms'],
              metadata: data['metadata'],
              customerId: data['customerId'],
              items: items,
            );

            await remoteDataSource.updateInvoice(
              operation.entityId,
              updateRequest,
            );
            AppLogger.i('Factura actualizada en servidor', tag: 'SYNC');
          }
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando factura en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          final deleteId = await _resolveSyncedInvoiceId(operation.entityId);
          try {
            await remoteDataSource.deleteInvoice(deleteId);
          } on ServerException catch (e) {
            // Ya no existe en el servidor: no hay nada que eliminar.
            if (e.statusCode != 404) rethrow;
          }
          AppLogger.i('Factura eliminada en servidor', tag: 'SYNC');
          break;
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Factura ya existe en servidor - marcando como completado',
          tag: 'SYNC',
        );
        _notifyAlreadyOnServer(operation, e);
        return;
      }
      rethrow;
    }
  }

  /// Sincronizar operación de PurchaseOrder
  Future<void> _syncPurchaseOrderOperation(SyncOperation operation) async {
    try {
      final PurchaseOrderRemoteDataSource remoteDataSource;
      if (Get.isRegistered<PurchaseOrderRemoteDataSource>()) {
        remoteDataSource = Get.find<PurchaseOrderRemoteDataSource>();
      } else {
        remoteDataSource = PurchaseOrderRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d(
            'Creando orden de compra en servidor: ${data['supplierId']}',
            tag: 'SYNC',
          );

          // ✅ FASE 1 - PROBLEMA 3: Leer datos frescos de ISAR para órdenes de compra offline
          Map<String, dynamic> finalData = data;
          PurchaseOrderStatus? isarFinalStatus;
          String? isarWarehouseId;
          List<PurchaseOrderItem>? isarItems;

          if (operation.entityId.startsWith('po_offline_') || operation.entityId.startsWith('po_')) {
            AppLogger.d(
              'Orden de compra offline detectada - leyendo datos actuales de ISAR',
              tag: 'SYNC',
            );

            // Leer warehouseId inyectado por _cleanupDuplicateOperations
            isarWarehouseId = data['_receiveWarehouseId'] as String?;

            // Lectura directa de ISAR (más confiable que usar PurchaseOrderOfflineRepository)
            try {
              final isar = IsarDatabase.instance.database;
              final isarPO = await isar.isarPurchaseOrders
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarPO != null) {
                // Usar query directa (más confiable que IsarLinks)
                final directItems = await isar.isarPurchaseOrderItems
                    .filter()
                    .purchaseOrderServerIdEqualTo(operation.entityId)
                    .findAll();
                final order = isarPO.toEntityWithItems(directItems);
                finalData = {
                  'supplierId': order.supplierId,
                  'priority': order.priority.name,
                  'orderDate': order.orderDate?.toIso8601String(),
                  'expectedDeliveryDate':
                      order.expectedDeliveryDate?.toIso8601String(),
                  'currency': order.currency,
                  'notes': order.notes,
                  'internalNotes': order.internalNotes,
                  'deliveryAddress': order.deliveryAddress,
                  'contactPerson': order.contactPerson,
                  'contactPhone': order.contactPhone,
                  'contactEmail': order.contactEmail,
                  'attachments': order.attachments,
                  // Multi-moneda: incluir los 3 campos si la PO offline fue
                  // creada en moneda extranjera. Sin esto, el sync reconstruía
                  // el payload desde ISAR y los campos se perdían en camino
                  // al backend (se guardaban como NULL pese a seleccionar USD).
                  'purchaseCurrency': order.purchaseCurrency,
                  'purchaseCurrencyAmount': order.purchaseCurrencyAmount,
                  'exchangeRate': order.exchangeRate,
                  'items':
                      order.items
                          .map(
                            (item) => {
                              'productId': item.productId,
                              'productName': item.productName,
                              'quantity': item.quantity,
                              'unitCost': item.unitPrice,
                              'discountPercentage': item.discountPercentage,
                              'taxPercentage': item.taxPercentage,
                              'notes': item.notes,
                            },
                          )
                          .toList(),
                };
                isarFinalStatus = order.status;
                isarItems = order.items;
                AppLogger.i(
                  'Datos de ISAR obtenidos para PO offline: ${order.orderNumber} (status: ${order.status.name})',
                  tag: 'SYNC',
                );
              } else {
                AppLogger.w(
                  'PO offline no encontrada en ISAR por serverId=${operation.entityId} - usando fallback del payload',
                  tag: 'SYNC',
                );
              }
            } catch (e) {
              AppLogger.w(
                'Error leyendo PO de ISAR: $e - usando fallback del payload',
                tag: 'SYNC',
              );
            }

            // ✅ FALLBACK DEFINITIVO: Si ISAR no encontró la PO, usar _finalStatus inyectado por _cleanupDuplicateOperations
            if (isarFinalStatus == null && data['_finalStatus'] != null) {
              final statusStr = data['_finalStatus'] as String;
              try {
                isarFinalStatus = requiredEnumFromQueue(
                  PurchaseOrderStatus.values,
                  statusStr,
                  field: '_finalStatus',
                );
                AppLogger.i(
                  'Estado final obtenido del payload inyectado: $statusStr (${isarFinalStatus!.name})',
                  tag: 'SYNC',
                );
              } catch (e) {
                AppLogger.w('No se pudo parsear _finalStatus "$statusStr": $e', tag: 'SYNC');
              }
            }

            // ✅ FALLBACK: Si no hay receiveItems de ISAR, usar los inyectados por cleanup
            if (isarItems == null && data['_receiveItems'] != null) {
              try {
                final rawItems = data['_receiveItems'] as List;
                isarItems = rawItems.map((item) {
                  final m = item is Map<String, dynamic> ? item : Map<String, dynamic>.from(item as Map);
                  return PurchaseOrderItem(
                    id: m['id'] as String? ?? '',
                    productId: m['productId'] as String? ?? '',
                    productName: m['productName'] as String? ?? '',
                    unit: m['unit'] as String? ?? '',
                    quantity: (m['quantity'] as num?)?.toInt() ?? 0,
                    unitPrice: (m['unitPrice'] as num?)?.toDouble() ?? 0,
                    discountPercentage: (m['discountPercentage'] as num?)?.toDouble() ?? 0,
                    discountAmount: (m['discountAmount'] as num?)?.toDouble() ?? 0,
                    subtotal: (m['subtotal'] as num?)?.toDouble() ?? 0,
                    taxPercentage: (m['taxPercentage'] as num?)?.toDouble() ?? 0,
                    taxAmount: (m['taxAmount'] as num?)?.toDouble() ?? 0,
                    totalAmount: (m['totalAmount'] as num?)?.toDouble() ?? 0,
                    receivedQuantity: (m['receivedQuantity'] as num?)?.toInt() ?? (m['quantity'] as num?)?.toInt() ?? 0,
                    notes: m['notes'] as String?,
                    createdAt: DateTime.now(),
                    updatedAt: DateTime.now(),
                  );
                }).toList();
                AppLogger.d('Items de recepción obtenidos del payload inyectado: ${isarItems!.length} items', tag: 'SYNC');
              } catch (e) {
                AppLogger.w('Error parseando _receiveItems del payload: $e', tag: 'SYNC');
              }
            }
          }

          // ✅ Validar supplierId antes de enviar (DRY: patrón Invoice CREATE con customerId)
          String resolvedSupplierId = finalData['supplierId'] ?? '';
          final supplierUuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
          if (resolvedSupplierId.startsWith('supplier_offline_') ||
              (resolvedSupplierId.startsWith('supplier_') && !supplierUuidRegex.hasMatch(resolvedSupplierId))) {
            // El supplierId es temporal — buscar si ya fue sincronizado
            try {
              final isar = IsarDatabase.instance.database;

              // Verificar si hay sync pendiente de este Supplier
              final pendingSupplierOps = await _isarDatabase.getPendingSyncOperationsByType('Supplier');
              final hasSupplierSync = pendingSupplierOps.any((op) =>
                op.entityId == resolvedSupplierId &&
                op.operationType == SyncOperationType.create);

              if (hasSupplierSync) {
                // Supplier aún no sincronizado — reintentar después
                AppLogger.w(
                  'PO tiene supplierId temporal: $resolvedSupplierId - Supplier aún pendiente de sync',
                  tag: 'SYNC',
                );
                throw ServerException('Supplier pendiente de sincronización');
              }

              // No hay sync pendiente → buscar supplier con mismo nombre pero UUID real
              final isarSupplier = await isar.isarSuppliers
                  .filter()
                  .serverIdEqualTo(resolvedSupplierId)
                  .findFirst();
              if (isarSupplier != null) {
                // Encontrado por tempId → buscar otro con UUID real por nombre
                final allSuppliers = await isar.isarSuppliers
                    .filter()
                    .nameEqualTo(isarSupplier.name)
                    .findAll();
                final realSupplier = allSuppliers.where(
                  (s) => s.serverId != null && supplierUuidRegex.hasMatch(s.serverId!),
                ).firstOrNull;
                if (realSupplier != null) {
                  resolvedSupplierId = realSupplier.serverId!;
                  AppLogger.i(
                    'supplierId resuelto por nombre "${isarSupplier.name}": ${finalData['supplierId']} → $resolvedSupplierId',
                    tag: 'SYNC',
                  );
                } else {
                  throw ServerException('Supplier no encontrado con UUID real');
                }
              } else {
                throw ServerException('Supplier $resolvedSupplierId no encontrado en ISAR');
              }
            } catch (e) {
              if (e is ServerException) rethrow;
              AppLogger.w('Error resolviendo supplierId temporal: $e', tag: 'SYNC');
              throw ServerException('Supplier pendiente de sincronización');
            }
          }
          finalData['supplierId'] = resolvedSupplierId;

          // ✅ Resolver productIds temporales (product_offline_*) antes de enviar
          if (finalData['items'] != null) {
            final isar = IsarDatabase.instance.database;
            for (final item in (finalData['items'] as List)) {
              final pid = item['productId'] as String?;
              if (pid != null && pid.startsWith('product_offline_')) {
                final isarProduct = await isar.isarProducts
                    .filter()
                    .serverIdEqualTo(pid)
                    .findFirst();
                if (isarProduct != null && !isarProduct.serverId.startsWith('product_offline_')) {
                  AppLogger.i(
                    'PO CREATE: productId resuelto via ISAR $pid → ${isarProduct.serverId}',
                    tag: 'SYNC',
                  );
                  item['productId'] = isarProduct.serverId;
                } else {
                  final mappedId = await lookupTempIdMapping(pid);
                  if (mappedId != null) {
                    AppLogger.i(
                      'PO CREATE: productId resuelto via mapeo $pid → $mappedId',
                      tag: 'SYNC',
                    );
                    item['productId'] = mappedId;
                  } else {
                    // 3. Last resort: buscar nombre vía IsarPurchaseOrderItem → luego producto por nombre
                    String? productName = item['productName'] as String?;
                    if (productName == null || productName.isEmpty) {
                      final poItem = await isar.isarPurchaseOrderItems
                          .filter()
                          .productIdEqualTo(pid)
                          .findFirst();
                      productName = poItem?.productName;
                    }
                    if (productName != null && productName.isNotEmpty) {
                      final productByName = await isar.isarProducts
                          .filter()
                          .nameEqualTo(productName)
                          .findFirst();
                      if (productByName != null &&
                          !productByName.serverId.startsWith('product_offline_')) {
                        AppLogger.i(
                          'PO CREATE: productId resuelto via nombre "$productName" $pid → ${productByName.serverId}',
                          tag: 'SYNC',
                        );
                        item['productId'] = productByName.serverId;
                        await registerTempIdMapping(pid, productByName.serverId);
                      } else {
                        AppLogger.w(
                          'PO CREATE: productId temporal no resuelto: $pid — producto "$productName" no encontrado',
                          tag: 'SYNC',
                        );
                      }
                    } else {
                      AppLogger.w(
                        'PO CREATE: productId temporal no resuelto: $pid — sin nombre para búsqueda',
                        tag: 'SYNC',
                      );
                    }
                  }
                }
              }
            }
          }

          // Parsear items
          final itemParams =
              (finalData['items'] as List)
                  .map(
                    (item) => CreatePurchaseOrderItemParams(
                      productId: item['productId'],
                      lineNumber: item['lineNumber'],
                      quantity:
                          item['quantity'] is int
                              ? item['quantity']
                              : (item['quantity'] as num).toInt(),
                      unitPrice:
                          (item['unitCost'] as num? ?? item['unitPrice'] as num)
                              .toDouble(),
                      discountPercentage:
                          item['discountPercentage'] != null
                              ? (item['discountPercentage'] as num).toDouble()
                              : 0,
                      taxPercentage:
                          item['taxPercentage'] != null
                              ? (item['taxPercentage'] as num).toDouble()
                              : 0,
                      notes: item['notes'],
                    ),
                  )
                  .toList();

          final createParams = CreatePurchaseOrderParams(
            supplierId: finalData['supplierId'],
            priority:
                finalData['priority'] != null
                    ? PurchaseOrderPriority.values.firstWhere(
                      (e) => e.name == finalData['priority'],
                      orElse: () => PurchaseOrderPriority.medium,
                    )
                    : PurchaseOrderPriority.medium,
            orderDate:
                finalData['orderDate'] != null
                    ? DateTime.parse(finalData['orderDate'])
                    : DateTime.now(),
            expectedDeliveryDate: DateTime.parse(
              finalData['expectedDeliveryDate'],
            ),
            currency: finalData['currency'] ?? 'COP',
            items: itemParams,
            notes: finalData['notes'],
            internalNotes: finalData['internalNotes'],
            deliveryAddress: finalData['deliveryAddress'],
            contactPerson: finalData['contactPerson'],
            contactPhone: finalData['contactPhone'],
            contactEmail: finalData['contactEmail'],
            attachments:
                finalData['attachments'] != null
                    ? List<String>.from(finalData['attachments'])
                    : [],
            // Multi-moneda: propagar al backend si la compra offline se
            // registró con moneda foránea.
            purchaseCurrency: finalData['purchaseCurrency'] as String?,
            purchaseCurrencyAmount:
                (finalData['purchaseCurrencyAmount'] as num?)?.toDouble(),
            exchangeRate: (finalData['exchangeRate'] as num?)?.toDouble(),
          );

          final createdPO = await remoteDataSource.createPurchaseOrder(createParams);
          AppLogger.i(
            'Orden de compra creada en servidor con ID: ${createdPO.id}',
            tag: 'SYNC',
          );

          // ✅ Actualizar ISAR con el ID real del servidor
          if (operation.entityId.startsWith('po_')) {
            // Paso 1: Actualizar ISAR PO con el ID real
            try {
              final isar = IsarDatabase.instance.database;
              final isarPO = await isar.isarPurchaseOrders
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarPO != null) {
                final oldTempPOId = operation.entityId;
                isarPO.serverId = createdPO.id;
                isarPO.markAsSynced();
                await isar.writeTxn(() async {
                  await dropServerCopy(isar.isarPurchaseOrders, isarPO.id, isarPO.serverId);
                  await isar.isarPurchaseOrders.put(isarPO);

                  // Reemplazar items locales (IDs temporales) con items del servidor (IDs reales)
                  final serverPOEntity = createdPO.toEntity();
                  if (serverPOEntity.items.isNotEmpty) {
                    // Solo borrar items locales si tenemos items del servidor para reemplazarlos
                    final oldItems = await isar.isarPurchaseOrderItems
                        .filter()
                        .purchaseOrderServerIdEqualTo(oldTempPOId)
                        .findAll();
                    if (oldItems.isNotEmpty) {
                      await isar.isarPurchaseOrderItems
                          .deleteAll(oldItems.map((i) => i.id).toList());
                    }

                    final newIsarItems = serverPOEntity.items.map((item) {
                      final isarItem = IsarPurchaseOrderItem.fromEntity(item);
                      isarItem.purchaseOrderServerId = createdPO.id;
                      return isarItem;
                    }).toList();
                    await isar.isarPurchaseOrderItems.putAll(newIsarItems);
                    AppLogger.d(
                      '${newIsarItems.length} PO items reemplazados con IDs del servidor (PO ${createdPO.id})',
                      tag: 'SYNC',
                    );
                  } else {
                    // Servidor no devolvió items: solo actualizar purchaseOrderServerId
                    final localItems = await isar.isarPurchaseOrderItems
                        .filter()
                        .purchaseOrderServerIdEqualTo(oldTempPOId)
                        .findAll();
                    if (localItems.isNotEmpty) {
                      for (final item in localItems) {
                        item.purchaseOrderServerId = createdPO.id;
                      }
                      await isar.isarPurchaseOrderItems.putAll(localItems);
                      AppLogger.w(
                        'Servidor no devolvió items - ${localItems.length} items locales actualizados con FK ${createdPO.id}',
                        tag: 'SYNC',
                      );
                    }
                  }
                });
                AppLogger.i(
                  'ISAR orden de compra actualizada: ${operation.entityId} → ${createdPO.id}',
                  tag: 'SYNC',
                );
              }
            } catch (e) {
              AppLogger.w('Error actualizando PO en ISAR: $e', tag: 'SYNC');
            }

            // Paso 2: Actualizar referenceIds en InventoryMovement y limpiar ops UPDATE residuales
            // (en bloque separado para que se ejecute aunque el paso 1 falle)
            try {
              final pendingOps = await _isarDatabase.getPendingSyncOperations();

              // Extraer warehouseId de operación receive pendiente (fallback si no fue inyectado por cleanup)
              if (isarWarehouseId == null) {
                for (final op in pendingOps) {
                  if (op.entityId == operation.entityId &&
                      op.operationType == SyncOperationType.update &&
                      !_isMoneyActionUpdate(op)) {
                    try {
                      final opData = jsonDecode(op.payload);
                      if (opData['action'] == 'receive' && opData['warehouseId'] != null) {
                        isarWarehouseId = opData['warehouseId'] as String;
                        AppLogger.d(
                          'warehouseId extraído de operación receive pendiente: $isarWarehouseId',
                          tag: 'SYNC',
                        );
                      }
                    } catch (_) {}
                  }
                }
              }

              // Actualizar referenceId en operaciones de InventoryMovement pendientes
              // que referencian el ID temporal de esta PO
              final oldTempId = operation.entityId;
              final newRealId = createdPO.id;
              for (final op in pendingOps) {
                if ((op.entityType == 'InventoryMovement' || op.entityType == 'inventory_movement') &&
                    op.operationType == SyncOperationType.create) {
                  try {
                    final opData = jsonDecode(op.payload);
                    if (opData['referenceId'] == oldTempId && opData['referenceType'] == 'purchase_order') {
                      opData['referenceId'] = newRealId;
                      await _isarDatabase.updateSyncOperationPayload(op.id, jsonEncode(opData));
                      AppLogger.i(
                        'referenceId actualizado en InventoryMovement op ${op.entityId}: $oldTempId → $newRealId',
                        tag: 'SYNC',
                      );
                    }
                  } catch (e) {
                    AppLogger.w('Error actualizando referenceId en op ${op.entityId}: $e', tag: 'SYNC');
                  }
                }
              }

              // Limpiar operaciones UPDATE residuales de PO (ya procesadas por cleanup, pero por seguridad)
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                }
              }
            } catch (e) {
              AppLogger.w('Error en post-procesamiento de sync PO: $e', tag: 'SYNC');
            }
          }

          // ✅ Aplicar transiciones de estado si la PO offline avanzó más allá de draft
          if (isarFinalStatus != null && isarFinalStatus != PurchaseOrderStatus.draft) {
            final realId = createdPO.id;
            AppLogger.d(
              'PO offline tiene estado final: ${isarFinalStatus!.name} - aplicando transiciones al servidor',
              tag: 'SYNC',
            );

            try {
              // El backend requiere transiciones secuenciales:
              // draft → pending (automático al crear) → approved → sent → received
              final statusOrder = [
                PurchaseOrderStatus.pending,
                PurchaseOrderStatus.approved,
                PurchaseOrderStatus.sent,
                PurchaseOrderStatus.received,
              ];

              final targetIndex = statusOrder.indexOf(isarFinalStatus!);

              // Aprobar si necesario (pending → approved)
              if (targetIndex >= 1) {
                // approved o más allá
                await remoteDataSource.approvePurchaseOrder(realId, null);
                AppLogger.i('PO $realId aprobada en servidor (transición offline)', tag: 'SYNC');
              }

              // Enviar si necesario (approved → sent)
              if (targetIndex >= 2) {
                // sent o más allá
                await remoteDataSource.sendPurchaseOrder(realId, null);
                AppLogger.i('PO $realId enviada en servidor (transición offline)', tag: 'SYNC');
              }

              // Recibir si necesario (sent → received) - ESTO ALIMENTA EL INVENTARIO
              if (targetIndex >= 3) {
                // received
                // Obtener PO actualizada del servidor para tener los itemIds reales
                final serverPO = await remoteDataSource.getPurchaseOrderById(realId);
                final serverItems = serverPO.items ?? [];

                final lotData = lotDataForServerLines(
                  serverProductIds: [
                    for (final serverItem in serverItems)
                      serverItem.productId ?? '',
                  ],
                  localLines: [
                    for (final local in (isarItems ?? const <PurchaseOrderItem>[]))
                      LocalOrderLine(id: local.id, productId: local.productId),
                  ],
                  queuedItems: data['_receiveItems'] as List?,
                );
                var lotIndex = 0;

                // Construir items para recepción con IDs del servidor
                final receiveItems = serverItems.map((serverItem) {
                  // Buscar la cantidad correspondiente en los items de ISAR
                  final isarItem = (isarItems ?? []).firstWhere(
                    (i) => i.productId == serverItem.productId,
                    orElse: () => PurchaseOrderItem(
                      id: '', productId: serverItem.productId ?? '', productName: '',
                      unit: '', quantity: double.tryParse(serverItem.quantity ?? '0')?.toInt() ?? 0,
                      unitPrice: 0, discountPercentage: 0, discountAmount: 0,
                      subtotal: 0, taxPercentage: 0, taxAmount: 0, totalAmount: 0,
                      createdAt: DateTime.now(), updatedAt: DateTime.now(),
                    ),
                  );

                  // Lote, vencimiento e INVIMA escritos al recibir sin
                  // internet: se buscan por producto en la recepción
                  // encolada (los ids de línea cambiaron al subir).
                  final lot = lotData[lotIndex++];
                  return ReceivePurchaseOrderItemParams(
                    itemId: serverItem.id ?? '',
                    receivedQuantity: (isarItem.receivedQuantity ?? 0) > 0
                        ? isarItem.receivedQuantity!
                        : isarItem.quantity,
                    notes: isarItem.notes,
                    supplierLotNumber: lot.supplierLotNumber,
                    expirationDate: lot.expirationDate,
                    sanitaryRegistry: lot.sanitaryRegistry,
                  );
                }).toList();

                final queuedInvoice =
                    queuedSupplierInvoice(data['_receiveHeader']);
                await remoteDataSource.receivePurchaseOrder(
                  ReceivePurchaseOrderParams(
                    id: realId,
                    items: receiveItems,
                    receivedDate: DateTime.now(),
                    notes: finalData['notes'] as String?,
                    warehouseId: isarWarehouseId,
                    supplierInvoiceNumber: queuedInvoice.number,
                    supplierInvoiceDate: queuedInvoice.date,
                  ),
                );
                AppLogger.i('PO $realId recibida en servidor (transición offline) - inventario actualizado por backend', tag: 'SYNC');

                // ✅ CRÍTICO: El backend receive ya creó batches+movimientos de inventario.
                // Debemos ELIMINAR las InventoryMovement ops pendientes de esta PO
                // para evitar duplicación de inventario.
                try {
                  final allPendingOps = await _isarDatabase.getPendingSyncOperations();
                  int deletedMovements = 0;
                  for (final movOp in allPendingOps) {
                    if ((movOp.entityType == 'InventoryMovement' || movOp.entityType == 'inventory_movement') &&
                        movOp.operationType == SyncOperationType.create) {
                      try {
                        final movData = jsonDecode(movOp.payload);
                        final refId = movData['referenceId'] as String?;
                        final refType = movData['referenceType'] as String?;
                        // Eliminar si referencia esta PO (por ID real o temp)
                        if (refType == 'purchase_order' &&
                            (refId == realId || refId == operation.entityId)) {
                          await _isarDatabase.deleteSyncOperation(movOp.id);
                          deletedMovements++;
                          AppLogger.d(
                            'InventoryMovement op eliminada (backend receive ya la creó): ${movOp.entityId}',
                            tag: 'SYNC',
                          );
                        }
                      } catch (_) {}
                    }
                  }
                  if (deletedMovements > 0) {
                    AppLogger.i(
                      '$deletedMovements InventoryMovement ops eliminadas (ya creadas por backend receive)',
                      tag: 'SYNC',
                    );
                  }
                } catch (e) {
                  AppLogger.w('Error limpiando InventoryMovement ops duplicadas: $e', tag: 'SYNC');
                }
              }
            } catch (e) {
              AppLogger.w(
                'Error aplicando transiciones de estado offline para PO: $e',
                tag: 'SYNC',
              );
            }
          }
          break;

        case SyncOperationType.update:
          AppLogger.d(
            'Actualizando orden de compra en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );

          // Verificar si es una acción de cambio de estado
          final action = data['action'] as String?;

          if (action != null) {
            // Operación de cambio de estado específica
            AppLogger.d(
              'Procesando acción de estado PO: $action para ${operation.entityId}',
              tag: 'SYNC',
            );
            switch (action) {
              case 'approve':
                await remoteDataSource.approvePurchaseOrder(
                  operation.entityId,
                  data['notes'] as String?,
                );
                AppLogger.i('Orden de compra aprobada en servidor', tag: 'SYNC');
                break;
              case 'reject':
                // El servidor no tiene "rechazar" (ni la ruta /reject):
                // versiones viejas lo encolaban. Se descarta.
                AppLogger.w('Rechazar orden no existe en el servidor: se descarta', tag: 'SYNC');
                break;
              case 'send':
                await remoteDataSource.sendPurchaseOrder(
                  operation.entityId,
                  data['notes'] as String?,
                );
                AppLogger.i('Orden de compra enviada en servidor', tag: 'SYNC');
                break;
              case 'receive':
                // Con lote, vencimiento, INVIMA y factura del proveedor
                // (antes se perdían al reenviar).
                await remoteDataSource.receivePurchaseOrder(
                  receiveParamsFromQueue(operation.entityId, data),
                );
                AppLogger.i('Orden de compra recibida en servidor', tag: 'SYNC');

                // ✅ CRÍTICO: El backend receive ya creó batches+movimientos.
                // Eliminar InventoryMovement ops pendientes de esta PO para evitar duplicación.
                try {
                  final allPendingOps = await _isarDatabase.getPendingSyncOperations();
                  int deletedMovements = 0;
                  for (final movOp in allPendingOps) {
                    if ((movOp.entityType == 'InventoryMovement' || movOp.entityType == 'inventory_movement') &&
                        movOp.operationType == SyncOperationType.create) {
                      try {
                        final movData = jsonDecode(movOp.payload);
                        final refId = movData['referenceId'] as String?;
                        final refType = movData['referenceType'] as String?;
                        if (refType == 'purchase_order' &&
                            (refId == operation.entityId)) {
                          await _isarDatabase.deleteSyncOperation(movOp.id);
                          deletedMovements++;
                        }
                      } catch (_) {}
                    }
                  }
                  if (deletedMovements > 0) {
                    AppLogger.i(
                      '$deletedMovements InventoryMovement ops eliminadas (ya creadas por backend receive) para PO UPDATE',
                      tag: 'SYNC',
                    );
                  }
                } catch (e) {
                  AppLogger.w('Error limpiando InventoryMovement ops en UPDATE receive: $e', tag: 'SYNC');
                }
                break;
              case 'cancel':
                await remoteDataSource.cancelPurchaseOrder(
                  operation.entityId,
                  data['reason'] as String? ?? '',
                );
                AppLogger.i('Orden de compra cancelada en servidor', tag: 'SYNC');
                break;
              default:
                // Una acción que no sabemos enviar NO puede darse por
                // hecha: queda en la cola como "requiere atención".
                throw _PermanentValidationException(
                  entityType: 'PurchaseOrder',
                  entityId: operation.entityId,
                  statusCode: 0,
                  backendMessage:
                      'Acción de orden de compra "$action" no reconocida por esta versión de la app. No se envió.',
                );
            }
          } else {
            // Actualización normal de campos

            // ✅ Resolver productIds temporales (product_offline_*) antes de enviar
            if (data['items'] != null) {
              final isar = IsarDatabase.instance.database;
              for (final item in (data['items'] as List)) {
                final pid = item['productId'] as String?;
                if (pid != null && pid.startsWith('product_offline_')) {
                  // 1. Buscar por serverId en ISAR (funciona si producto aún no sincronizado)
                  final isarProduct = await isar.isarProducts
                      .filter()
                      .serverIdEqualTo(pid)
                      .findFirst();
                  if (isarProduct != null && !isarProduct.serverId.startsWith('product_offline_')) {
                    AppLogger.i(
                      'PO UPDATE: productId resuelto via ISAR $pid → ${isarProduct.serverId}',
                      tag: 'SYNC',
                    );
                    item['productId'] = isarProduct.serverId;
                  } else {
                    // 2. Fallback: buscar en mapeo persistido (producto ya sincronizado en sesión anterior)
                    final mappedId = await lookupTempIdMapping(pid);
                    if (mappedId != null) {
                      AppLogger.i(
                        'PO UPDATE: productId resuelto via mapeo $pid → $mappedId',
                        tag: 'SYNC',
                      );
                      item['productId'] = mappedId;
                    } else {
                      // 3. Last resort: buscar nombre vía IsarPurchaseOrderItem → luego producto por nombre
                      String? productName = item['productName'] as String?;
                      if (productName == null || productName.isEmpty) {
                        // El payload no tiene productName, buscarlo en IsarPurchaseOrderItem
                        final poItem = await isar.isarPurchaseOrderItems
                            .filter()
                            .productIdEqualTo(pid)
                            .findFirst();
                        productName = poItem?.productName;
                      }
                      if (productName != null && productName.isNotEmpty) {
                        final productByName = await isar.isarProducts
                            .filter()
                            .nameEqualTo(productName)
                            .findFirst();
                        if (productByName != null &&
                            !productByName.serverId.startsWith('product_offline_')) {
                          AppLogger.i(
                            'PO UPDATE: productId resuelto via nombre "$productName" $pid → ${productByName.serverId}',
                            tag: 'SYNC',
                          );
                          item['productId'] = productByName.serverId;
                          await registerTempIdMapping(pid, productByName.serverId);
                        } else {
                          AppLogger.w(
                            'PO UPDATE: productId temporal no resuelto: $pid — producto "$productName" no encontrado',
                            tag: 'SYNC',
                          );
                        }
                      } else {
                        AppLogger.w(
                          'PO UPDATE: productId temporal no resuelto: $pid — sin nombre para búsqueda',
                          tag: 'SYNC',
                        );
                      }
                    }
                  }
                }
              }
            }

            List<UpdatePurchaseOrderItemParams>? updateItemParams;
            if (data['items'] != null) {
              updateItemParams =
                  (data['items'] as List)
                      .map(
                        (item) => UpdatePurchaseOrderItemParams(
                          id: item['id'],
                          productId: item['productId'],
                          quantity:
                              item['quantity'] is int
                                  ? item['quantity']
                                  : (item['quantity'] as num).toInt(),
                          receivedQuantity:
                              item['receivedQuantity'] is int
                                  ? item['receivedQuantity']
                                  : (item['receivedQuantity'] as num?)?.toInt(),
                          unitPrice:
                              (item['unitCost'] as num? ??
                                      item['unitPrice'] as num)
                                  .toDouble(),
                          discountPercentage:
                              item['discountPercentage'] != null
                                  ? (item['discountPercentage'] as num).toDouble()
                                  : 0,
                          taxPercentage:
                              item['taxPercentage'] != null
                                  ? (item['taxPercentage'] as num).toDouble()
                                  : 0,
                          notes: item['notes'],
                        ),
                      )
                      .toList();
            }

            final updateParams = UpdatePurchaseOrderParams(
              id: operation.entityId,
              supplierId: data['supplierId'],
              status:
                  enumFromQueue(PurchaseOrderStatus.values, data['status']),
              priority:
                  enumFromQueue(PurchaseOrderPriority.values, data['priority']),
              orderDate:
                  data['orderDate'] != null
                      ? DateTime.parse(data['orderDate'])
                      : null,
              expectedDeliveryDate:
                  data['expectedDeliveryDate'] != null
                      ? DateTime.parse(data['expectedDeliveryDate'])
                      : null,
              deliveredDate:
                  data['deliveredDate'] != null
                      ? DateTime.parse(data['deliveredDate'])
                      : null,
              currency: data['currency'],
              items: updateItemParams,
              notes: data['notes'],
              internalNotes: data['internalNotes'],
              deliveryAddress: data['deliveryAddress'],
              contactPerson: data['contactPerson'],
              contactPhone: data['contactPhone'],
              contactEmail: data['contactEmail'],
              attachments:
                  data['attachments'] != null
                      ? List<String>.from(data['attachments'])
                      : null,
              // Multi-moneda (propagación al UPDATE online).
              purchaseCurrency: data['purchaseCurrency'] as String?,
              purchaseCurrencyAmount:
                  (data['purchaseCurrencyAmount'] as num?)?.toDouble(),
              exchangeRate: (data['exchangeRate'] as num?)?.toDouble(),
            );

            // Diagnóstico: imprimir payload antes de enviar
            AppLogger.d('PO UPDATE → id=${updateParams.id}, items=${updateParams.items?.length ?? 0}', tag: 'SYNC');
            if (updateParams.items != null) {
              for (int i = 0; i < updateParams.items!.length; i++) {
                final it = updateParams.items![i];
                AppLogger.d('  Item[$i]: id=${it.id}, productId=${it.productId}, qty=${it.quantity}, unitPrice=${it.unitPrice}', tag: 'SYNC');
              }
            }

            final updatedPO = await remoteDataSource.updatePurchaseOrder(updateParams);
            AppLogger.i('Orden de compra actualizada en servidor', tag: 'SYNC');

            // ✅ Marcar PO como sincronizada en ISAR y actualizar items con IDs del servidor
            try {
              final isar = IsarDatabase.instance.database;
              final isarPO = await isar.isarPurchaseOrders
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();
              if (isarPO != null) {
                isarPO.markAsSynced();
                await isar.writeTxn(() async {
                  await isar.isarPurchaseOrders.put(isarPO);

                  // Actualizar items en ISAR con IDs asignados por el servidor
                  // (evita duplicación si el usuario edita la PO otra vez offline)
                  final serverPOEntity = updatedPO.toEntity();
                  if (serverPOEntity.items.isNotEmpty) {
                    // Eliminar items locales (pueden tener IDs temporales)
                    final oldItems = await isar.isarPurchaseOrderItems
                        .filter()
                        .purchaseOrderServerIdEqualTo(operation.entityId)
                        .findAll();
                    if (oldItems.isNotEmpty) {
                      await isar.isarPurchaseOrderItems
                          .deleteAll(oldItems.map((i) => i.id).toList());
                    }

                    // Insertar items del servidor con IDs reales
                    final newIsarItems = serverPOEntity.items.map((item) {
                      final isarItem = IsarPurchaseOrderItem.fromEntity(item);
                      isarItem.purchaseOrderServerId = operation.entityId;
                      return isarItem;
                    }).toList();
                    await isar.isarPurchaseOrderItems.putAll(newIsarItems);
                    AppLogger.d(
                      '${newIsarItems.length} items ISAR actualizados con IDs del servidor para PO ${operation.entityId}',
                      tag: 'SYNC',
                    );
                  }
                });
                AppLogger.d(
                  'PO ${operation.entityId} marcada como sincronizada en ISAR',
                  tag: 'SYNC',
                );
              }
            } catch (e) {
              AppLogger.w('Error marcando PO como sincronizada: $e', tag: 'SYNC');
            }
          }
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando orden de compra en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          try {
            await remoteDataSource.deletePurchaseOrder(operation.entityId);
          } on ServerException catch (e) {
            // Servidor viejo sin la ruta DELETE: la orden sigue viva allá.
            // Se restaura en el equipo y se descarta la operación con aviso
            // (antes quedaba "requiere atención" para siempre).
            if (isMissingDeleteRoute(e.statusCode, e.message)) {
              await _restoreDeletedPurchaseOrder(operation.entityId);
              _notifyPurchaseOrderDeleteNotSupported();
              return;
            }
            rethrow;
          }
          AppLogger.i('Orden de compra eliminada en servidor', tag: 'SYNC');
          break;
      }
    } catch (e) {
      // 409 = "ya existe" solo al CREAR. Al editar o eliminar es un rechazo
      // (p. ej. "solo se eliminan borradores"): se conserva y se avisa.
      if (e is ServerException &&
          e.statusCode == 409 &&
          operation.operationType == SyncOperationType.create) {
        AppLogger.w(
          'Orden de compra ya existe en servidor - marcando como completado',
          tag: 'SYNC',
        );
        _notifyAlreadyOnServer(operation, e);
        return;
      }
      rethrow;
    }
  }

  /// Sincronizar operación de InventoryMovement
  Future<void> _syncInventoryMovementOperation(SyncOperation operation) async {
    try {
      final InventoryRemoteDataSource remoteDataSource;
      if (Get.isRegistered<InventoryRemoteDataSource>()) {
        remoteDataSource = Get.find<InventoryRemoteDataSource>();
      } else {
        remoteDataSource = InventoryRemoteDataSourceImpl(
          dio: Get.find<DioClient>().dio,
        );
      }
      final data = jsonDecode(operation.payload);

      // ✅ Resolver referenceId temporal → ID real del servidor
      // Esto es necesario cuando la PO se sincronizó en un ciclo anterior
      // y el referenceId no fue actualizado en el payload de este movimiento
      final refId = data['referenceId'] as String?;
      final refType = data['referenceType'] as String?;
      if (refId != null &&
          refType == 'purchase_order' &&
          (refId.startsWith('po_offline_') || refId.startsWith('po_'))) {
        try {
          final isar = IsarDatabase.instance.database;
          // Intentar encontrar la PO por su temp ID en ISAR
          final isarPO = await isar.isarPurchaseOrders
              .filter()
              .serverIdEqualTo(refId)
              .findFirst();

          if (isarPO != null) {
            // PO encontrada con el temp ID - aún no sincronizada
            // Los movimientos deberían esperar a que la PO se sincronice primero
            AppLogger.w(
              'InventoryMovement referencia PO con ID temporal: $refId (PO aún no sincronizada)',
              tag: 'SYNC',
            );
          } else {
            // PO no encontrada con temp ID → ya fue sincronizada y su serverId cambió al real
            // Enviar sin referenceId para evitar error 500 del backend
            AppLogger.w(
              'PO con temp ID $refId ya fue sincronizada. Eliminando referenceId temporal del movimiento.',
              tag: 'SYNC',
            );
            data['referenceId'] = null;
            // Actualizar el payload en la operación para que no falle en reintentos
            try {
              await _isarDatabase.updateSyncOperationPayload(
                operation.id,
                jsonEncode(data),
              );
            } catch (_) {}
          }
        } catch (e) {
          AppLogger.w('Error resolviendo referenceId temporal: $e', tag: 'SYNC');
          // En caso de error, quitar el referenceId temporal para evitar 500
          data['referenceId'] = null;
        }
      }

      switch (operation.operationType) {
        case SyncOperationType.create:
          // FIFO: usar endpoint específico /process-outbound-fifo
          if (operation.entityType == 'inventory_movement_fifo') {
            AppLogger.d(
              'Procesando movimiento FIFO en servidor: ${data['productId']}',
              tag: 'SYNC',
            );
            final fifoRequest = {
              'productId': data['productId'],
              'quantity': data['quantity'] is int
                  ? data['quantity']
                  : (data['quantity'] as num).toInt(),
              'reason': data['reason'],
              'warehouseId': data['warehouseId'],
              'referenceId': data['referenceId'],
              'referenceType': data['referenceType'],
              'notes': data['notes'],
              'movementDate': data['movementDate'],
            };
            final createdFifo = await remoteDataSource.processOutboundMovementFifo(fifoRequest);
            AppLogger.i(
              'Movimiento FIFO procesado en servidor con ID: ${createdFifo.id}',
              tag: 'SYNC',
            );

            // ✅ Actualizar ISAR con el ID real del servidor
            if (operation.entityId.startsWith('movement_')) {
              try {
                final isar = IsarDatabase.instance.database;
                final isarMovement = await isar.isarInventoryMovements
                    .filter()
                    .serverIdEqualTo(operation.entityId)
                    .findFirst();

                if (isarMovement != null) {
                  isarMovement.serverId = createdFifo.id;
                  isarMovement.markAsSynced();
                  await isar.writeTxn(() async {
                    await dropServerCopy(isar.isarInventoryMovements, isarMovement.id, isarMovement.serverId);
                    await isar.isarInventoryMovements.put(isarMovement);
                  });
                  AppLogger.i(
                    'ISAR movimiento FIFO actualizado: ${operation.entityId} → ${createdFifo.id}',
                    tag: 'SYNC',
                  );
                }
              } catch (e) {
                AppLogger.w('Error actualizando movimiento FIFO en ISAR: $e', tag: 'SYNC');
              }
            }
          } else {
            // Movimiento regular
            // ✅ Convertir type de frontend enum (.name) a backend value si es necesario
            // Operaciones encoladas antes del fix guardaban 'inbound'/'outbound' en vez de 'purchase'/'sale'
            String movementType = data['type'] as String? ?? 'purchase';
            const typeMapping = {
              'inbound': 'purchase',
              'outbound': 'sale',
              'transferIn': 'transfer_in',
              'transferOut': 'transfer_out',
            };
            if (typeMapping.containsKey(movementType)) {
              AppLogger.d(
                'Convirtiendo type de movimiento: $movementType → ${typeMapping[movementType]}',
                tag: 'SYNC',
              );
              movementType = typeMapping[movementType]!;
            }

            AppLogger.d(
              'Creando movimiento de inventario en servidor: ${data['productId']} (type: $movementType)',
              tag: 'SYNC',
            );
            final request = CreateInventoryMovementRequest(
              productId: data['productId'],
              type: movementType,
              reason: data['reason'],
              quantity:
                  data['quantity'] is int
                      ? data['quantity']
                      : (data['quantity'] as num).toInt(),
              unitCost: (data['unitCost'] as num).toDouble(),
              lotNumber: data['lotNumber'],
              expiryDate:
                  data['expiryDate'] != null
                      ? DateTime.parse(data['expiryDate'])
                      : null,
              warehouseId: data['warehouseId'],
              referenceId: data['referenceId'],
              referenceType: data['referenceType'],
              notes: data['notes'],
              movementDate:
                  data['movementDate'] != null
                      ? DateTime.parse(data['movementDate'])
                      : null,
            );
            final InventoryMovementModel createdMovement;
            try {
              createdMovement = await remoteDataSource.createMovement(request);
            } catch (e) {
              // Movimiento manual (de cualquier tipo) rechazado con 403: quien
              // lo hizo no es administrador (decisión del dueño 2026-11-27).
              // Igual que un ajuste de stock: se revierte en el equipo, se
              // avisa una vez y no se reintenta. Un 403 por suscripción
              // vencida no entra aquí (sigue en la cola).
              if (classifyInventoryStockFailure(e, isTransfer: false) ==
                  InventoryStockFailure.adminOnly) {
                await _discardLocalInventoryOp(operation.entityId);
                await _refreshProductStockFromServer(data['productId'] as String);
                final reason = e.toString().replaceFirst('Exception: ', '');
                AppLogger.w('Movimiento manual rechazado por el servidor (403): $reason', tag: 'SYNC');
                _logEventSafe(
                  severity: SyncEventSeverity.error,
                  eventType: SyncEventType.pushOperation,
                  operation: operation.operationType.name,
                  entityType: operation.entityType,
                  entityId: operation.entityId,
                  message: kAdjustRejectedAdminOnlyMessage,
                  details: reason,
                  retryCount: operation.retryCount,
                );
                _noticeAdminOnlyAdjustRejected();
                return;
              }
              rethrow;
            }
            AppLogger.i(
              'Movimiento de inventario creado en servidor con ID: ${createdMovement.id}',
              tag: 'SYNC',
            );

            // ✅ Actualizar ISAR con el ID real del servidor
            if (operation.entityId.startsWith('movement_')) {
              try {
                final isar = IsarDatabase.instance.database;
                final isarMovement = await isar.isarInventoryMovements
                    .filter()
                    .serverIdEqualTo(operation.entityId)
                    .findFirst();

                if (isarMovement != null) {
                  isarMovement.serverId = createdMovement.id;
                  isarMovement.markAsSynced();
                  await isar.writeTxn(() async {
                    await dropServerCopy(isar.isarInventoryMovements, isarMovement.id, isarMovement.serverId);
                    await isar.isarInventoryMovements.put(isarMovement);
                  });
                  AppLogger.i(
                    'ISAR movimiento actualizado: ${operation.entityId} → ${createdMovement.id}',
                    tag: 'SYNC',
                  );
                }
              } catch (e) {
                AppLogger.w('Error actualizando movimiento en ISAR: $e', tag: 'SYNC');
              }
            }
          }

          // Limpiar operaciones UPDATE obsoletas para movimientos
          if (operation.entityId.startsWith('movement_')) {
            try {
              final pendingOps = await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                }
              }
            } catch (e) {
              AppLogger.w('Error limpiando ops obsoletas de movimiento: $e', tag: 'SYNC');
            }
          }
          break;

        case SyncOperationType.update:
          AppLogger.d(
            'Actualizando movimiento de inventario en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          final updateRequest = UpdateInventoryMovementRequest(
            type: data['type'],
            reason: data['reason'],
            quantity:
                data['quantity'] != null
                    ? (data['quantity'] is int
                        ? data['quantity']
                        : (data['quantity'] as num).toInt())
                    : null,
            unitCost:
                data['unitCost'] != null
                    ? (data['unitCost'] as num).toDouble()
                    : null,
            lotNumber: data['lotNumber'],
            expiryDate:
                data['expiryDate'] != null
                    ? DateTime.parse(data['expiryDate'])
                    : null,
            warehouseId: data['warehouseId'],
            referenceId: data['referenceId'],
            referenceType: data['referenceType'],
            notes: data['notes'],
            movementDate:
                data['movementDate'] != null
                    ? DateTime.parse(data['movementDate'])
                    : null,
          );
          await remoteDataSource.updateMovement(
            operation.entityId,
            updateRequest,
          );
          AppLogger.i(
            'Movimiento de inventario actualizado en servidor',
            tag: 'SYNC',
          );
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando movimiento de inventario en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          await remoteDataSource.deleteMovement(operation.entityId);
          AppLogger.i(
            'Movimiento de inventario eliminado en servidor',
            tag: 'SYNC',
          );
          break;
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Movimiento de inventario ya existe en servidor - marcando como completado',
          tag: 'SYNC',
        );
        _notifyAlreadyOnServer(operation, e);
        return;
      }
      rethrow;
    }
  }

  /// Sincronizar operación de CreditNote
  Future<void> _syncCreditNoteOperation(SyncOperation operation) async {
    try {
      final CreditNoteRemoteDataSource remoteDataSource;
      if (Get.isRegistered<CreditNoteRemoteDataSource>()) {
        remoteDataSource = Get.find<CreditNoteRemoteDataSource>();
      } else {
        remoteDataSource = CreditNoteRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d(
            'Creando nota de crédito en servidor: ${data['invoiceId']}',
            tag: 'SYNC',
          );

          // ✅ FASE 1 - PROBLEMA 3: Leer datos frescos de ISAR para notas de crédito offline
          Map<String, dynamic> finalData = data;

          if (operation.entityId.startsWith('creditnote_offline_') ||
              operation.entityId.startsWith('cn_offline_')) {
            AppLogger.d(
              'Nota de crédito offline detectada - leyendo datos actuales de ISAR',
              tag: 'SYNC',
            );
            try {
              final offlineRepo = Get.find<CreditNoteOfflineRepository>();
              final creditNoteResult = await offlineRepo.getCreditNoteById(
                operation.entityId,
              );

              creditNoteResult.fold(
                (failure) {
                  AppLogger.w(
                    'Error obteniendo nota de crédito offline: ${failure.toString()} - usando datos del payload',
                    tag: 'SYNC',
                  );
                },
                (creditNote) {
                  finalData = {
                    'invoiceId': creditNote.invoiceId,
                    'type': creditNote.type.value,
                    'reason': creditNote.reason.value,
                    'reasonDescription': creditNote.reasonDescription,
                    'restoreInventory': creditNote.restoreInventory,
                    'notes': creditNote.notes,
                    'terms': creditNote.terms,
                    'items':
                        creditNote.items
                            .map(
                              (item) => {
                                'invoiceItemId': item.invoiceItemId,
                                'productId': item.productId,
                                'quantity': item.quantity,
                                'unitPrice': item.unitPrice,
                                'description': item.description,
                                'notes': item.notes,
                              },
                            )
                            .toList(),
                  };
                  AppLogger.d(
                    'Datos actuales obtenidos de ISAR para nota de crédito: ${creditNote.number}',
                    tag: 'SYNC',
                  );
                },
              );
            } catch (e) {
              AppLogger.w(
                'Error leyendo nota de crédito de ISAR: $e - usando datos del payload',
                tag: 'SYNC',
              );
            }
          }

          // Nota sobre una venta hecha sin conexión: la factura y sus líneas
          // tienen ids del equipo. Se pasan a los del servidor (si la venta
          // aún no sube, se reintenta después).
          final creditInvoiceId = await _resolveSyncedInvoiceId(
            finalData['invoiceId'] as String,
          );
          finalData = {...finalData, 'invoiceId': creditInvoiceId};
          final rawItems = (finalData['items'] as List).cast<Map>();
          final uuidRe = RegExp(
            r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
          );
          final needsItemIds = rawItems.any((i) =>
              i['invoiceItemId'] != null &&
              !uuidRe.hasMatch(i['invoiceItemId'].toString()));
          final Map<String, String> itemIdMap = {};
          if (needsItemIds) {
            final InvoiceRemoteDataSource invoiceRemote =
                Get.isRegistered<InvoiceRemoteDataSource>()
                    ? Get.find<InvoiceRemoteDataSource>()
                    : InvoiceRemoteDataSourceImpl(dioClient: Get.find<DioClient>());
            final serverInvoice = await invoiceRemote.getInvoiceById(creditInvoiceId);
            final localInvoice = await IsarDatabase.instance.database.isarInvoices
                .filter()
                .serverIdEqualTo(creditInvoiceId)
                .findFirst();
            final localItems = localInvoice?.toEntity().items ?? const [];
            final used = <String>{};
            for (var i = 0; i < localItems.length; i++) {
              final local = localItems[i];
              // Misma posición y producto; si no, el primer libre del producto.
              var match = i < serverInvoice.items.length &&
                      serverInvoice.items[i].productId == local.productId &&
                      !used.contains(serverInvoice.items[i].id)
                  ? serverInvoice.items[i]
                  : null;
              match ??= serverInvoice.items
                  .where((s) => s.productId == local.productId && !used.contains(s.id))
                  .firstOrNull;
              if (match != null) {
                used.add(match.id);
                itemIdMap[local.id] = match.id;
              }
            }
          }

          // Parsear items
          final items =
              rawItems
                  .map(
                    (item) => CreateCreditNoteItemRequestModel(
                      invoiceItemId: itemIdMap[item['invoiceItemId']] ?? item['invoiceItemId'],
                      quantity: (item['quantity'] as num).toDouble(),
                      unitPrice: (item['unitPrice'] as num).toDouble(),
                      description: item['description'] ?? '',
                      notes: item['notes'],
                    ),
                  )
                  .toList();

          final request = CreateCreditNoteRequestModel(
            invoiceId: finalData['invoiceId'],
            type: finalData['type'],
            reason: finalData['reason'],
            reasonDescription: finalData['reasonDescription'],
            items: items,
            restoreInventory: finalData['restoreInventory'] ?? true,
            notes: finalData['notes'],
            terms: finalData['terms'],
          );

          final createdCreditNote = await remoteDataSource.createCreditNote(request);
          AppLogger.i(
            'Nota de crédito creada en servidor con ID: ${createdCreditNote.id}',
            tag: 'SYNC',
          );
          // Confirmar/anular hechos sin conexión sobre esta nota usan su id
          // temporal: con este mapeo encuentran el real.
          if (operation.entityId != createdCreditNote.id) {
            await registerTempIdMapping(operation.entityId, createdCreditNote.id);
          }

          // ✅ AUTO-CONFIRMAR si restoreInventory=true (mismo comportamiento
          // que el repository online — el backend crea en DRAFT y solo
          // restaura inventario + ajusta balance al confirmar). Sin esto,
          // las notas hechas offline quedaban en DRAFT permanente en backend.
          final shouldAutoConfirm = (finalData['restoreInventory'] ?? true) == true;
          if (shouldAutoConfirm) {
            try {
              await remoteDataSource.confirmCreditNote(createdCreditNote.id);
              AppLogger.i(
                'Nota ${createdCreditNote.number} auto-confirmada en servidor',
                tag: 'SYNC',
              );
            } catch (e) {
              AppLogger.w(
                'No se pudo auto-confirmar nota offline: $e (queda DRAFT en backend)',
                tag: 'SYNC',
              );
            }
          }

          // ✅ Actualizar ISAR con el ID real del servidor
          if (operation.entityId.startsWith('creditnote_offline_') ||
              operation.entityId.startsWith('cn_offline_')) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarCN = await isar.isarCreditNotes
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarCN != null) {
                isarCN.serverId = createdCreditNote.id;
                isarCN.markAsSynced();
                await isar.writeTxn(() async {
                  await dropServerCopy(isar.isarCreditNotes, isarCN.id, isarCN.serverId);
                  await isar.isarCreditNotes.put(isarCN);
                });
                AppLogger.i(
                  'ISAR nota de crédito actualizada: ${operation.entityId} → ${createdCreditNote.id}',
                  tag: 'SYNC',
                );
              }

              // Limpiar operaciones UPDATE obsoletas
              final pendingOps = await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                }
              }

              // NOTA: el reset de isSynced=true en productos NO se hace aquí
              // porque el backend crea la nota en estado DRAFT y solo restaura
              // inventario en el endpoint /confirm. El reset se hace en el
              // repository al confirmar (ver credit_note_repository_impl.dart
              // confirmCreditNote()), donde sí estamos seguros de que backend
              // ya tiene el inventario actualizado.
            } catch (e) {
              AppLogger.w('Error actualizando nota de crédito en ISAR: $e', tag: 'SYNC');
            }
          }
          break;

        case SyncOperationType.update:
          // Id real (la nota pudo crearse sin conexión).
          String creditNoteId = operation.entityId;
          if (!RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-').hasMatch(creditNoteId)) {
            final mapped = await lookupTempIdMapping(creditNoteId);
            if (mapped == null || mapped.isEmpty) {
              throw Exception(
                'Nota de crédito $creditNoteId aún no sincronizada - reintentando después',
              );
            }
            creditNoteId = mapped;
          }

          final creditNoteAction = data['action'] as String?;
          if (creditNoteAction == 'confirm' || creditNoteAction == 'cancel') {
            try {
              if (creditNoteAction == 'confirm') {
                await remoteDataSource.confirmCreditNote(creditNoteId);
              } else {
                await remoteDataSource.cancelCreditNote(creditNoteId);
              }
            } on ServerException catch (e) {
              // Ya no está en borrador (p. ej. el servidor la confirmó al
              // crearla): no hay nada más que hacer.
              final msg = e.message.toLowerCase();
              if (e.statusCode == 400 &&
                  (msg.contains('draft') || msg.contains('borrador'))) {
                AppLogger.i(
                  'Nota $creditNoteId ya no estaba en borrador — $creditNoteAction ya aplicado',
                  tag: 'SYNC',
                );
                break;
              }
              rethrow;
            }
            AppLogger.i('Nota de crédito $creditNoteId: $creditNoteAction sincronizado', tag: 'SYNC');
            break;
          }

          AppLogger.d(
            'Actualizando nota de crédito en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          final updateRequest = UpdateCreditNoteRequestModel(
            reason: data['reason'],
            reasonDescription: data['reasonDescription'],
            restoreInventory: data['restoreInventory'],
            notes: data['notes'],
            terms: data['terms'],
          );
          await remoteDataSource.updateCreditNote(
            creditNoteId,
            updateRequest,
          );
          AppLogger.i('Nota de crédito actualizada en servidor', tag: 'SYNC');
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando nota de crédito en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          await remoteDataSource.deleteCreditNote(operation.entityId);
          AppLogger.i('Nota de crédito eliminada en servidor', tag: 'SYNC');
          break;
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Nota de crédito ya existe en servidor - marcando como completado',
          tag: 'SYNC',
        );
        _notifyAlreadyOnServer(operation, e);
        return;
      }
      rethrow;
    }
  }

  /// Sincronizar operación de CustomerCredit
  Future<void> _syncCustomerCreditOperation(SyncOperation operation) async {
    try {
      final CustomerCreditRemoteDataSource remoteDataSource;
      if (Get.isRegistered<CustomerCreditRemoteDataSource>()) {
        remoteDataSource = Get.find<CustomerCreditRemoteDataSource>();
      } else {
        remoteDataSource = CustomerCreditRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d(
            'Creando crédito de cliente en servidor: ${data['customerId']}',
            tag: 'SYNC',
          );

          // ✅ FASE 1 - PROBLEMA 3: Leer datos frescos de ISAR para créditos de cliente offline
          Map<String, dynamic> finalData = data;

          if (operation.entityId.startsWith('customercredit_offline_')) {
            AppLogger.d(
              'Crédito de cliente offline detectado - leyendo datos actuales de ISAR',
              tag: 'SYNC',
            );
            try {
              final offlineRepo = Get.find<CustomerCreditOfflineRepository>();
              final creditResult = await offlineRepo.getCreditById(
                operation.entityId,
              );

              creditResult.fold(
                (failure) {
                  AppLogger.w(
                    'Error obteniendo crédito de cliente offline: ${failure.toString()} - usando datos del payload',
                    tag: 'SYNC',
                  );
                },
                (credit) {
                  finalData = {
                    'customerId': credit.customerId,
                    'originalAmount': credit.originalAmount,
                    'dueDate': credit.dueDate?.toIso8601String(),
                    'description': credit.description,
                    'notes': credit.notes,
                    'invoiceId': credit.invoiceId,
                  };
                  AppLogger.d(
                    'Datos actuales obtenidos de ISAR para crédito de cliente: ${credit.id}',
                    tag: 'SYNC',
                  );
                },
              );
            } catch (e) {
              AppLogger.w(
                'Error leyendo crédito de cliente de ISAR: $e - usando datos del payload',
                tag: 'SYNC',
              );
            }
          }

          final request = CreateCustomerCreditDto(
            customerId: finalData['customerId'],
            originalAmount: (finalData['originalAmount'] as num).toDouble(),
            dueDate: finalData['dueDate'],
            description: finalData['description'],
            notes: finalData['notes'],
            invoiceId: finalData['invoiceId'],
            useClientBalance: finalData['useClientBalance'],
            skipAutoBalance: finalData['skipAutoBalance'],
          );
          final createdCredit = await remoteDataSource.createCredit(request);
          AppLogger.i(
            'Crédito de cliente creado en servidor con ID: ${createdCredit.id}',
            tag: 'SYNC',
          );

          // Persistir temp→real: los abonos/movimientos hechos sin conexión
          // a este crédito se encolaron con el id temporal.
          if (operation.entityId != createdCredit.id) {
            await registerTempIdMapping(operation.entityId, createdCredit.id);
          }

          // ✅ Actualizar ISAR con el ID real del servidor
          if (operation.entityId.startsWith('customercredit_offline_')) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarCredit = await isar.isarCustomerCredits
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarCredit != null) {
                isarCredit.serverId = createdCredit.id;
                isarCredit.isSynced = true;
                isarCredit.lastSyncAt = DateTime.now();
                await isar.writeTxn(() async {
                  await dropServerCopy(isar.isarCustomerCredits, isarCredit.id, isarCredit.serverId);
                  await isar.isarCustomerCredits.put(isarCredit);
                });
                AppLogger.i(
                  'ISAR crédito de cliente actualizado: ${operation.entityId} → ${createdCredit.id}',
                  tag: 'SYNC',
                );
              }
            } catch (e) {
              AppLogger.w('Error actualizando crédito en ISAR: $e', tag: 'SYNC');
            }
          }
          break;

        case SyncOperationType.update:
          final action = data['action'] as String?;

          // Resolver el id real del crédito (si se creó sin conexión).
          String creditId = operation.entityId;
          if (creditId.startsWith('customercredit_offline_') ||
              creditId.startsWith('credit_offline_')) {
            String? realCreditId;
            final isarForId = IsarDatabase.instance.database;
            final isarTempCredit = await isarForId.isarCustomerCredits
                .filter()
                .serverIdEqualTo(creditId)
                .findFirst();
            if (isarTempCredit != null &&
                !isarTempCredit.serverId.startsWith('customercredit_offline_') &&
                !isarTempCredit.serverId.startsWith('credit_offline_')) {
              realCreditId = isarTempCredit.serverId;
            }
            // El crédito ya subió y su registro local cambió al id real:
            // usar el mapeo temp→real guardado al crearlo.
            realCreditId ??= await lookupTempIdMapping(creditId);
            if (realCreditId == null || realCreditId.isEmpty) {
              throw Exception(
                'Credit ${operation.entityId} aún no sincronizado - reintentando después',
              );
            }
            AppLogger.d(
              'Temp credit ID resuelto: ${operation.entityId} → $realCreditId',
              tag: 'SYNC',
            );
            creditId = realCreditId;
          }

          // Clave estable del movimiento: la guardada al encolar o, para
          // operaciones antiguas sin clave, una derivada del id y la fecha
          // de creación de la operación (igual en cada reintento).
          final String opIdempotencyKey =
              (data['idempotencyKey'] as String?)?.isNotEmpty == true
                  ? data['idempotencyKey'] as String
                  : 'syncop_${operation.id}_${operation.createdAt.microsecondsSinceEpoch}';

          CustomerCreditModel? updatedCredit;
          switch (action) {
            case 'addPayment':
              updatedCredit = await remoteDataSource.addPayment(
                creditId,
                AddCreditPaymentDto(
                  amount: (data['amount'] as num).toDouble(),
                  paymentMethod: data['paymentMethod'] ?? 'cash',
                  paymentDate: data['paymentDate'],
                  reference: data['reference'],
                  notes: data['notes'],
                  bankAccountId: data['bankAccountId'],
                  idempotencyKey: opIdempotencyKey,
                ),
              );
              break;
            case 'addAmount':
              updatedCredit = await remoteDataSource.addAmountToCredit(
                creditId,
                AddAmountToCreditDto(
                  amount: (data['amount'] as num).toDouble(),
                  description: (data['description'] as String?) ?? 'Aumento de deuda',
                  idempotencyKey: opIdempotencyKey,
                ),
              );
              break;
            case 'applyBalance':
              updatedCredit = await remoteDataSource.applyBalanceToCredit(
                creditId,
                ApplyBalanceToCreditDto(
                  amount: data['amount'] != null
                      ? (data['amount'] as num).toDouble()
                      : null,
                  idempotencyKey: opIdempotencyKey,
                ),
              );
              break;
            case 'cancel':
              updatedCredit = await remoteDataSource.cancelCredit(creditId);
              break;
            default:
              // Una acción que no sabemos enviar NO puede darse por hecha:
              // queda en la cola como "requiere atención".
              throw _PermanentValidationException(
                entityType: 'CustomerCredit',
                entityId: operation.entityId,
                statusCode: 0,
                backendMessage:
                    'Movimiento de crédito "$action" no reconocido por esta versión de la app. No se envió.',
              );
          }

          AppLogger.i(
            'Movimiento de crédito "$action" sincronizado: $creditId',
            tag: 'SYNC',
          );

          // Actualizar ISAR con la respuesta del servidor, salvo que el
          // crédito tenga MÁS movimientos en cola (se actualizará con el
          // último, para no retroceder el saldo que ve el usuario).
          try {
            final isar = IsarDatabase.instance.database;
            final List<SyncOperation> stillQueued = List<SyncOperation>.from(
              await _isarDatabase.getPendingSyncOperations() as Iterable,
            );
            final hasMoreQueued = stillQueued.any((op) =>
                op.id != operation.id && op.entityId == operation.entityId);
            IsarCustomerCredit? isarCredit = await isar.isarCustomerCredits
                .filter()
                .serverIdEqualTo(creditId)
                .findFirst();
            isarCredit ??= await isar.isarCustomerCredits
                .filter()
                .serverIdEqualTo(operation.entityId)
                .findFirst();
            if (isarCredit != null && !hasMoreQueued) {
              final syncedCredit = isarCredit;
              syncedCredit.originalAmount = updatedCredit.originalAmount;
              syncedCredit.paidAmount = updatedCredit.paidAmount;
              syncedCredit.balanceDue = updatedCredit.balanceDue;
              syncedCredit.status = _mapCreditStatusForSync(updatedCredit.status);
              syncedCredit.isSynced = true;
              syncedCredit.lastSyncAt = DateTime.now();
              await isar.writeTxn(() async {
                await isar.isarCustomerCredits.put(syncedCredit);
              });
            }
          } catch (e) {
            AppLogger.w('Error actualizando crédito en ISAR tras sync: $e', tag: 'SYNC');
          }
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando crédito de cliente en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          await remoteDataSource.deleteCredit(operation.entityId);
          AppLogger.i('Crédito de cliente eliminado en servidor', tag: 'SYNC');
          break;
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Crédito de cliente ya existe en servidor - marcando como completado',
          tag: 'SYNC',
        );
        _notifyAlreadyOnServer(operation, e);
        return;
      }
      rethrow;
    }
  }

  /// Sincronizar operación de ClientBalance (deposit, use, refund, adjust)
  Future<void> _syncClientBalanceOperation(SyncOperation operation) async {
    try {
      final CustomerCreditRemoteDataSource remoteDataSource;
      if (Get.isRegistered<CustomerCreditRemoteDataSource>()) {
        remoteDataSource = Get.find<CustomerCreditRemoteDataSource>();
      } else {
        remoteDataSource = CustomerCreditRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }
      final data = jsonDecode(operation.payload);
      final action = data['action'] as String? ?? 'use';

      AppLogger.d(
        'Sincronizando ClientBalance [$action]: cliente=${data['clientId']}',
        tag: 'SYNC',
      );

      switch (action) {
        case 'deposit':
          await remoteDataSource.depositBalance(DepositBalanceDto(
            customerId: data['customerId'] ?? data['clientId'],
            amount: (data['amount'] as num).toDouble(),
            description: data['description'] ?? '',
            relatedCreditId: data['relatedCreditId'],
          ));
          break;
        case 'use':
          await remoteDataSource.useBalance(UseBalanceDto(
            clientId: data['clientId'],
            amount: (data['amount'] as num).toDouble(),
            description: data['description'] ?? '',
            relatedCreditId: data['relatedCreditId'],
          ));
          break;
        case 'refund':
          await remoteDataSource.refundBalance(RefundBalanceDto(
            clientId: data['clientId'],
            amount: (data['amount'] as num).toDouble(),
            description: data['description'] ?? '',
            paymentMethod: data['paymentMethod'] ?? 'cash',
          ));
          break;
        case 'adjust':
          await remoteDataSource.adjustBalance(AdjustBalanceDto(
            clientId: data['clientId'],
            amount: (data['amount'] as num).toDouble(),
            description: data['description'] ?? '',
          ));
          break;
        default:
          AppLogger.w(
            'Acción de ClientBalance no reconocida: $action',
            tag: 'SYNC',
          );
          throw Exception('Acción de ClientBalance no soportada: $action');
      }

      AppLogger.i(
        'ClientBalance [$action] sincronizado exitosamente',
        tag: 'SYNC',
      );
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Operación de ClientBalance ya procesada en servidor - marcando como completada',
          tag: 'SYNC',
        );
        _notifyAlreadyOnServer(operation, e);
        return;
      }
      rethrow;
    }
  }

  // ==================== CAJA REGISTRADORA ====================

  /// Apertura o cierre de caja hecho sin conexión. El servidor lo registra con
  /// el id y la hora reales del equipo, y una repetición no duplica nada.
  Future<void> _syncCashRegisterOperation(SyncOperation operation) async {
    final data = Map<String, dynamic>.from(jsonDecode(operation.payload) as Map);
    final remote = Get.isRegistered<CashRegisterRemoteDataSource>()
        ? Get.find<CashRegisterRemoteDataSource>()
        : CashRegisterRemoteDataSourceImpl(dioClient: Get.find<DioClient>());
    final action = data['action'];

    if (action == 'open') {
      await remote.open(
        openingAmount: (data['openingAmount'] as num).toDouble(),
        openingNotes: data['openingNotes'] as String?,
        id: data['id'] as String,
        openedAt: DateTime.tryParse(data['openedAt']?.toString() ?? ''),
      );
    } else if (action == 'close') {
      // El cuadre se calcula en el servidor al cerrar: primero deben subir
      // las ventas, abonos y gastos registrados antes del cierre, o quedarían
      // fuera del turno. Mientras tanto, el cierre espera (no se pierde).
      final waiting = await _moneyOperationsBefore(operation);
      if (waiting > 0) {
        throw ConnectionException(
          'El cierre de caja espera a que suban $waiting movimientos del turno',
        );
      }
      await remote.close(
        id: data['id'] as String,
        closingActualAmount: (data['closingActualAmount'] as num).toDouble(),
        closingNotes: data['closingNotes'] as String?,
        closedAt: DateTime.tryParse(data['closedAt']?.toString() ?? ''),
      );
    } else {
      throw Exception('Acción de caja no soportada: $action');
    }

    // Refrescar la caja en pantalla cuando la operación ya salió de la cola.
    Future.delayed(const Duration(seconds: 2), () {
      if (Get.isRegistered<CashRegisterController>()) {
        Get.find<CashRegisterController>().loadCurrent(silent: true);
      }
    });
  }

  /// Ventas, abonos y gastos encolados antes que [operation] que aún no
  /// suben. No cuenta los rechazados por el servidor ("requieren atención"):
  /// esos no van a entrar al cuadre y no deben trabar el cierre.
  Future<int> _moneyOperationsBefore(SyncOperation operation) async {
    const moneyTypes = {
      'Invoice', 'invoice', 'CustomerCredit', 'customer_credit',
      'Expense', 'expense', 'ClientBalance', 'client_balance',
      'CreditNote', 'credit_note',
    };
    final pending = await _isarDatabase.getPendingSyncOperations();
    return pending
        .where((op) =>
            moneyTypes.contains(op.entityType) &&
            op.id < operation.id &&
            op.organizationId == operation.organizationId &&
            op.retryCount < SyncConfig.maxRetries)
        .length;
  }

  // ==================== CONFLICT RESOLUTION ====================

  /// Maneja un conflicto 409 de forma centralizada usando el ConflictResolutionService
  Future<bool> _handleConflict409({
    required String entityType,
    required String entityId,
    required Map<String, dynamic> localData,
    required Future<Map<String, dynamic>> Function() fetchServerData,
    required Future<void> Function(Map<String, dynamic> resolvedData)
    applyResolution,
  }) async {
    try {
      final conflictService = Get.find<ConflictResolutionService>();

      // Obtener datos del servidor
      final serverData = await fetchServerData();

      // Resolver el conflicto
      final result = conflictService.resolveConflict(
        entityType: entityType,
        localData: localData,
        serverData: serverData,
      );

      if (!result.resolved || result.mergedData == null) {
        AppLogger.w(
          'Conflicto no resuelto para $entityType:$entityId: ${result.error}',
          tag: 'CONFLICT',
        );
        return false;
      }

      // Aplicar la resolución
      await applyResolution(result.mergedData!);

      // Log del conflicto
      conflictService.logConflict(
        entityType: entityType,
        entityId: entityId,
        localData: localData,
        serverData: serverData,
        result: result,
      );

      AppLogger.i(
        'Conflicto resuelto automáticamente para $entityType:$entityId',
        tag: 'CONFLICT',
      );
      return true;
    } catch (e) {
      AppLogger.e('Error manejando conflicto 409: $e', tag: 'CONFLICT');
      return false;
    }
  }

  // ==================== ORGANIZATION SYNC ====================

  /// Sincronizar operación de organización
  Future<void> _syncOrganizationOperation(SyncOperation operation) async {
    try {
      final OrganizationRemoteDataSource remoteDataSource;
      if (Get.isRegistered<OrganizationRemoteDataSource>()) {
        remoteDataSource = Get.find<OrganizationRemoteDataSource>();
      } else {
        remoteDataSource = OrganizationRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.update:
          if (operation.entityType == 'organization_profit_margin') {
            // Actualizar solo margen de ganancia
            AppLogger.d(
              'Sincronizando margen de ganancia: ${data['defaultProfitMarginPercentage']}%',
              tag: 'SYNC',
            );
            final marginPercentage =
                (data['defaultProfitMarginPercentage'] as num).toDouble();
            await remoteDataSource.updateProfitMargin(marginPercentage);
            AppLogger.i(
              'Margen de ganancia sincronizado: $marginPercentage%',
              tag: 'SYNC',
            );
          } else {
            // Actualizar organización completa
            AppLogger.d(
              'Sincronizando actualización de organización: ${operation.entityId}',
              tag: 'SYNC',
            );
            await remoteDataSource.updateCurrentOrganization(data);
            AppLogger.i('Organización actualizada en servidor', tag: 'SYNC');
          }

          // Marcar como sincronizado en ISAR
          try {
            final offlineRepo = Get.find<OrganizationOfflineRepository>();
            await offlineRepo.markOrganizationAsSynced(operation.entityId);
          } catch (e) {
            AppLogger.w(
              'Error marcando organización como sincronizada: $e',
              tag: 'SYNC',
            );
          }
          break;

        case SyncOperationType.create:
          AppLogger.w(
            'CREATE no está soportado para Organization - solo UPDATE',
            tag: 'SYNC',
          );
          break;

        case SyncOperationType.delete:
          AppLogger.w(
            'DELETE no está soportado para Organization',
            tag: 'SYNC',
          );
          break;
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Conflicto al sincronizar organización - servidor tiene versión más reciente',
          tag: 'SYNC',
        );
        // En caso de conflicto, sincronizar datos del servidor a local
        try {
          final OrganizationRemoteDataSource conflictRemoteDs;
          if (Get.isRegistered<OrganizationRemoteDataSource>()) {
            conflictRemoteDs = Get.find<OrganizationRemoteDataSource>();
          } else {
            conflictRemoteDs = OrganizationRemoteDataSourceImpl(
              dioClient: Get.find<DioClient>(),
            );
          }
          final offlineRepo = Get.find<OrganizationOfflineRepository>();
          final serverOrg = await conflictRemoteDs.getCurrentOrganization();
          await offlineRepo.cacheOrganization(serverOrg);
          AppLogger.i(
            'Organización sincronizada desde servidor después de conflicto',
            tag: 'SYNC',
          );
        } catch (syncError) {
          AppLogger.w(
            'Error sincronizando desde servidor: $syncError',
            tag: 'SYNC',
          );
        }
        return;
      }
      rethrow;
    }
  }

  // ==================== USER PROFILE SYNC ====================

  /// Sincronizar operación de perfil de usuario
  Future<void> _syncUserProfileOperation(SyncOperation operation) async {
    try {
      final AuthRemoteDataSource remoteDataSource;
      if (Get.isRegistered<AuthRemoteDataSource>()) {
        remoteDataSource = Get.find<AuthRemoteDataSource>();
      } else {
        remoteDataSource = AuthRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }
      final AuthLocalDataSource localDataSource;
      if (Get.isRegistered<AuthLocalDataSource>()) {
        localDataSource = Get.find<AuthLocalDataSource>();
      } else {
        localDataSource = AuthLocalDataSourceImpl(
          storageService: Get.find<SecureStorageService>(),
        );
      }
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.update:
          AppLogger.d(
            'Sincronizando actualización de perfil de usuario: ${operation.entityId}',
            tag: 'SYNC',
          );

          // Crear request model desde los datos del payload
          final request = UpdateProfileRequestModel(
            firstName: data['firstName'] as String?,
            lastName: data['lastName'] as String?,
            phone: data['phone'] as String?,
            avatar: data['avatar'] as String?,
          );

          // Solo sincronizar si hay datos para actualizar
          if (request.hasUpdates) {
            // Enviar al servidor
            final updatedUser = await remoteDataSource.updateProfile(request);
            AppLogger.i(
              'Perfil de usuario sincronizado: ${updatedUser.email}',
              tag: 'SYNC',
            );

            // Actualizar datos locales con la respuesta del servidor
            try {
              await localDataSource.saveUser(updatedUser);
              AppLogger.d(
                'Datos de usuario actualizados localmente después de sync',
                tag: 'SYNC',
              );
            } catch (e) {
              AppLogger.w(
                'Error actualizando usuario local después de sync: $e',
                tag: 'SYNC',
              );
            }
          } else {
            AppLogger.w(
              'No hay datos para actualizar en perfil de usuario',
              tag: 'SYNC',
            );
          }
          break;

        case SyncOperationType.create:
          AppLogger.w(
            'CREATE no está soportado para user_profile - solo UPDATE',
            tag: 'SYNC',
          );
          break;

        case SyncOperationType.delete:
          AppLogger.w(
            'DELETE no está soportado para user_profile',
            tag: 'SYNC',
          );
          break;
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Conflicto al sincronizar perfil - servidor tiene versión más reciente',
          tag: 'SYNC',
        );
        // En caso de conflicto, obtener datos frescos del servidor
        try {
          final AuthRemoteDataSource conflictRemoteDs;
          if (Get.isRegistered<AuthRemoteDataSource>()) {
            conflictRemoteDs = Get.find<AuthRemoteDataSource>();
          } else {
            conflictRemoteDs = AuthRemoteDataSourceImpl(
              dioClient: Get.find<DioClient>(),
            );
          }
          final AuthLocalDataSource conflictLocalDs;
          if (Get.isRegistered<AuthLocalDataSource>()) {
            conflictLocalDs = Get.find<AuthLocalDataSource>();
          } else {
            conflictLocalDs = AuthLocalDataSourceImpl(
              storageService: Get.find<SecureStorageService>(),
            );
          }
          final serverProfile = await conflictRemoteDs.getProfile();
          await conflictLocalDs.saveUser(serverProfile.user);
          AppLogger.i(
            'Perfil sincronizado desde servidor después de conflicto',
            tag: 'SYNC',
          );
        } catch (syncError) {
          AppLogger.w(
            'Error sincronizando perfil desde servidor: $syncError',
            tag: 'SYNC',
          );
        }
        return;
      }
      rethrow;
    }
  }

  // ==================== NOTIFICATION SYNC ====================

  /// Verificar si es una notificación dinámica (generada por el dashboard)
  /// Las notificaciones dinámicas tienen prefijos como: stock_, invoice_, payment_, etc.
  bool _isDynamicNotification(String id) {
    final dynamicPrefixes = [
      'stock_',
      'invoice_',
      'payment_',
      'customer_',
      'system_',
      'report_',
      'backup_',
      'security_',
    ];
    return dynamicPrefixes.any((prefix) => id.startsWith(prefix));
  }

  /// Sincronizar operación de notificación
  Future<void> _syncNotificationOperation(SyncOperation operation) async {
    try {
      // Las notificaciones dinámicas (stock_*, invoice_*, etc.) no existen en el backend
      // Se manejan solo localmente y no requieren sincronización
      if (_isDynamicNotification(operation.entityId)) {
        AppLogger.i(
          'Notificación dinámica detectada - operación solo local: ${operation.entityId}',
          tag: 'SYNC',
        );
        // Para notificaciones dinámicas, solo actualizar el cache local si es necesario
        if (Get.isRegistered<NotificationLocalDataSource>()) {
          try {
            final localDataSource = Get.find<NotificationLocalDataSource>();
            final data = jsonDecode(operation.payload);
            final cachedNotification = await localDataSource
                .getCachedNotification(operation.entityId);
            if (cachedNotification != null && data['isRead'] != null) {
              final updated = cachedNotification.copyWith(
                isRead: data['isRead'] as bool,
              );
              await localDataSource.cacheNotification(updated);
              AppLogger.d(
                'Notificación dinámica actualizada localmente',
                tag: 'SYNC',
              );
            }
          } catch (e) {
            AppLogger.w(
              'Error actualizando notificación dinámica localmente: $e',
              tag: 'SYNC',
            );
          }
        }
        return; // No sincronizar con el servidor
      }

      // Para notificaciones normales, asegurar que los datasources existan.
      // Antes, si no se había abierto la pantalla Notificaciones, la
      // operación se daba por subida sin enviarla (el "leído" se perdía).
      ensureNotificationDataLayer();
      if (!Get.isRegistered<NotificationRemoteDataSource>()) {
        throw Exception(
          'Capa de avisos no disponible aún - se reintentará',
        );
      }

      final NotificationRemoteDataSource remoteDataSource =
          Get.find<NotificationRemoteDataSource>();
      final NotificationLocalDataSource localDataSource =
          Get.find<NotificationLocalDataSource>();
      final data = jsonDecode(operation.payload);

      switch (operation.operationType) {
        case SyncOperationType.update:
          AppLogger.d(
            'Sincronizando actualización de notificación: ${operation.entityId}',
            tag: 'SYNC',
          );

          // Verificar si es operación de marcar como leída
          final isRead = data['isRead'] as bool?;
          if (isRead == true) {
            // Marcar como leída en el servidor
            final updatedNotification = await remoteDataSource.markAsRead(
              operation.entityId,
            );
            AppLogger.i(
              'Notificación marcada como leída en servidor: ${operation.entityId}',
              tag: 'SYNC',
            );

            // Actualizar cache local con la respuesta del servidor
            try {
              await localDataSource.cacheNotification(updatedNotification);
              AppLogger.d(
                'Cache local de notificación actualizado después de sync',
                tag: 'SYNC',
              );
            } catch (e) {
              AppLogger.w(
                'Error actualizando cache de notificación después de sync: $e',
                tag: 'SYNC',
              );
            }
          } else if (isRead == false) {
            // Marcar como no leída en el servidor
            final updatedNotification = await remoteDataSource.markAsUnread(
              operation.entityId,
            );
            AppLogger.i(
              'Notificación marcada como no leída en servidor: ${operation.entityId}',
              tag: 'SYNC',
            );

            // Actualizar cache local
            try {
              await localDataSource.cacheNotification(updatedNotification);
              AppLogger.d(
                'Cache local de notificación actualizado después de sync',
                tag: 'SYNC',
              );
            } catch (e) {
              AppLogger.w(
                'Error actualizando cache de notificación después de sync: $e',
                tag: 'SYNC',
              );
            }
          } else {
            AppLogger.w(
              'Operación UPDATE de notificación sin datos válidos',
              tag: 'SYNC',
            );
          }
          break;

        case SyncOperationType.create:
          AppLogger.w(
            'CREATE no está soportado para notification en sync_service',
            tag: 'SYNC',
          );
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Sincronizando eliminación de notificación: ${operation.entityId}',
            tag: 'SYNC',
          );
          // Eliminar notificación en el servidor
          await remoteDataSource.deleteNotification(operation.entityId);
          AppLogger.i(
            'Notificación eliminada en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );

          // Eliminar del cache local
          try {
            await localDataSource.removeCachedNotification(operation.entityId);
            AppLogger.d('Notificación eliminada del cache local', tag: 'SYNC');
          } catch (e) {
            AppLogger.w(
              'Error eliminando notificación del cache local: $e',
              tag: 'SYNC',
            );
          }
          break;
      }
    } catch (e) {
      if (e is ServerException) {
        if (e.statusCode == 404) {
          // La notificación no existe en el servidor (ya fue eliminada o nunca existió)
          AppLogger.w(
            'Notificación no encontrada en servidor (404), limpiando operación',
            tag: 'SYNC',
          );
          // Limpiar del cache local si existe
          try {
            if (Get.isRegistered<NotificationLocalDataSource>()) {
              final localDs = Get.find<NotificationLocalDataSource>();
              await localDs.removeCachedNotification(operation.entityId);
            }
          } catch (_) {}
          return; // No propagar el error, la operación ya no es relevante
        }
        if (e.statusCode == 409) {
          AppLogger.w(
            'Conflicto al sincronizar notificación - servidor tiene versión más reciente',
            tag: 'SYNC',
          );
          // En caso de conflicto, obtener datos frescos del servidor
          try {
            if (!Get.isRegistered<NotificationRemoteDataSource>()) return;
            final remoteDataSource = Get.find<NotificationRemoteDataSource>();
            final localDataSource = Get.find<NotificationLocalDataSource>();
            final serverNotification = await remoteDataSource
                .getNotificationById(operation.entityId);
            await localDataSource.cacheNotification(serverNotification);
            AppLogger.i(
              'Notificación sincronizada desde servidor después de conflicto',
              tag: 'SYNC',
            );
          } catch (syncError) {
            AppLogger.w(
              'Error sincronizando notificación desde servidor: $syncError',
              tag: 'SYNC',
            );
          }
          return; // No propagar el error de conflicto
        }
      }
      rethrow;
    }
  }

  // ==================== USER PREFERENCES SYNC ====================

  /// Sincronizar operación de preferencias de usuario
  Future<void> _syncUserPreferencesOperation(SyncOperation operation) async {
    try {
      final UserPreferencesRemoteDataSource remoteDataSource;
      if (Get.isRegistered<UserPreferencesRemoteDataSource>()) {
        remoteDataSource = Get.find<UserPreferencesRemoteDataSource>();
      } else {
        remoteDataSource = UserPreferencesRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }
      final UserPreferencesLocalDataSource localDataSource;
      if (Get.isRegistered<UserPreferencesLocalDataSource>()) {
        localDataSource = Get.find<UserPreferencesLocalDataSource>();
      } else {
        localDataSource = UserPreferencesLocalDataSourceImpl();
      }
      final data = jsonDecode(operation.payload) as Map<String, dynamic>;

      switch (operation.operationType) {
        case SyncOperationType.update:
          AppLogger.d(
            'Sincronizando actualización de preferencias de usuario: ${operation.entityId}',
            tag: 'SYNC',
          );

          // Enviar preferencias al servidor
          final updatedPreferences = await remoteDataSource
              .updateUserPreferences(data);
          AppLogger.i(
            'Preferencias de usuario sincronizadas exitosamente',
            tag: 'SYNC',
          );

          // Actualizar cache local con la respuesta del servidor
          // UserPreferencesModel extends UserPreferences, so it can be used directly
          try {
            await localDataSource.cacheUserPreferences(updatedPreferences);

            // Marcar como sincronizado
            await localDataSource.markAsSynced(operation.entityId);
            AppLogger.d(
              'Cache local de preferencias actualizado después de sync',
              tag: 'SYNC',
            );
          } catch (e) {
            AppLogger.w(
              'Error actualizando cache de preferencias después de sync: $e',
              tag: 'SYNC',
            );
          }
          break;

        case SyncOperationType.create:
          AppLogger.w(
            'CREATE no está soportado para user_preferences - solo UPDATE',
            tag: 'SYNC',
          );
          break;

        case SyncOperationType.delete:
          AppLogger.w(
            'DELETE no está soportado para user_preferences',
            tag: 'SYNC',
          );
          break;
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Conflicto al sincronizar preferencias - servidor tiene versión más reciente',
          tag: 'SYNC',
        );
        // En caso de conflicto, obtener datos frescos del servidor
        try {
          final UserPreferencesRemoteDataSource conflictRemoteDs;
          if (Get.isRegistered<UserPreferencesRemoteDataSource>()) {
            conflictRemoteDs = Get.find<UserPreferencesRemoteDataSource>();
          } else {
            conflictRemoteDs = UserPreferencesRemoteDataSourceImpl(
              dioClient: Get.find<DioClient>(),
            );
          }
          final UserPreferencesLocalDataSource conflictLocalDs;
          if (Get.isRegistered<UserPreferencesLocalDataSource>()) {
            conflictLocalDs = Get.find<UserPreferencesLocalDataSource>();
          } else {
            conflictLocalDs = UserPreferencesLocalDataSourceImpl();
          }
          final serverPreferences = await conflictRemoteDs.getUserPreferences();

          // UserPreferencesModel extends UserPreferences, so it can be used directly
          await conflictLocalDs.cacheUserPreferences(serverPreferences);
          AppLogger.i(
            'Preferencias sincronizadas desde servidor después de conflicto',
            tag: 'SYNC',
          );
        } catch (syncError) {
          AppLogger.w(
            'Error sincronizando preferencias desde servidor: $syncError',
            tag: 'SYNC',
          );
        }
        return; // No propagar el error de conflicto
      }
      rethrow;
    }
  }

  /// Mapear InvoiceStatus a IsarInvoiceStatus para actualizaciones tras sync
  IsarInvoiceStatus _mapInvoiceStatusToIsar(InvoiceStatus status) {
    switch (status) {
      case InvoiceStatus.draft:
        return IsarInvoiceStatus.draft;
      case InvoiceStatus.pending:
        return IsarInvoiceStatus.pending;
      case InvoiceStatus.paid:
        return IsarInvoiceStatus.paid;
      case InvoiceStatus.overdue:
        return IsarInvoiceStatus.overdue;
      case InvoiceStatus.cancelled:
        return IsarInvoiceStatus.cancelled;
      case InvoiceStatus.partiallyPaid:
        return IsarInvoiceStatus.partiallyPaid;
      case InvoiceStatus.credited:
        return IsarInvoiceStatus.credited;
      case InvoiceStatus.partiallyCredited:
        return IsarInvoiceStatus.partiallyCredited;
    }
  }

  /// Mapear CreditStatus (entity) a IsarCreditStatus para actualizaciones tras sync
  IsarCreditStatus _mapCreditStatusForSync(CreditStatus status) {
    switch (status) {
      case CreditStatus.pending:
        return IsarCreditStatus.pending;
      case CreditStatus.partiallyPaid:
        return IsarCreditStatus.partiallyPaid;
      case CreditStatus.paid:
        return IsarCreditStatus.paid;
      case CreditStatus.cancelled:
        return IsarCreditStatus.cancelled;
      case CreditStatus.overdue:
        return IsarCreditStatus.overdue;
    }
  }

  /// Sincronizar operación de PrinterSettings
  Future<void> _syncPrinterSettingsOperation(SyncOperation operation) async {
    try {
      PrinterSettingsRemoteDataSource remoteDataSource;
      if (Get.isRegistered<PrinterSettingsRemoteDataSource>()) {
        remoteDataSource = Get.find<PrinterSettingsRemoteDataSource>();
      } else {
        remoteDataSource = PrinterSettingsRemoteDataSourceImpl(
          dioClient: Get.find<DioClient>(),
        );
      }
      final data = jsonDecode(operation.payload);

      // Limpiar campos que el backend no acepta
      data.remove('isActive');

      switch (operation.operationType) {
        case SyncOperationType.create:
          AppLogger.d(
            'Creando impresora en servidor: ${data['name']}',
            tag: 'SYNC',
          );

          final createdPrinter = await remoteDataSource.createPrinterSetting(data);
          AppLogger.i(
            'Impresora creada en servidor con ID: ${createdPrinter.id}',
            tag: 'SYNC',
          );

          // Actualizar ISAR con el ID real del servidor
          final _uuidPattern = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
          if (!_uuidPattern.hasMatch(operation.entityId)) {
            try {
              final isar = IsarDatabase.instance.database;
              final isarPrinter = await isar.printerSettingsModels
                  .filter()
                  .serverIdEqualTo(operation.entityId)
                  .findFirst();

              if (isarPrinter != null) {
                isarPrinter.serverId = createdPrinter.id;
                isarPrinter.markAsSynced();
                await isar.writeTxn(() async {
                  await dropServerCopy(isar.printerSettingsModels, isarPrinter.id, isarPrinter.serverId);
                  await isar.printerSettingsModels.put(isarPrinter);
                });
                AppLogger.i(
                  'ISAR impresora actualizada: ${operation.entityId} -> ${createdPrinter.id}',
                  tag: 'SYNC',
                );
              }

              // Limpiar operaciones UPDATE obsoletas
              final pendingOps = await _isarDatabase.getPendingSyncOperations();
              for (final op in pendingOps) {
                if (op.entityId == operation.entityId &&
                    op.operationType == SyncOperationType.update &&
                    !_isMoneyActionUpdate(op)) {
                  await _isarDatabase.deleteSyncOperation(op.id);
                }
              }
            } catch (e) {
              AppLogger.w('Error actualizando impresora en ISAR: $e', tag: 'SYNC');
            }
          }
          break;

        case SyncOperationType.update:
          AppLogger.d(
            'Actualizando impresora en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          await remoteDataSource.updatePrinterSetting(operation.entityId, data);
          AppLogger.i('Impresora actualizada en servidor', tag: 'SYNC');
          break;

        case SyncOperationType.delete:
          AppLogger.d(
            'Eliminando impresora en servidor: ${operation.entityId}',
            tag: 'SYNC',
          );
          await remoteDataSource.deletePrinterSetting(operation.entityId);
          AppLogger.i('Impresora eliminada en servidor', tag: 'SYNC');
          break;
      }
    } catch (e) {
      if (e is ServerException && e.statusCode == 409) {
        AppLogger.w(
          'Impresora ya existe en servidor - marcando como completado',
          tag: 'SYNC',
        );
        _notifyAlreadyOnServer(operation, e);
        return;
      }
      rethrow;
    }
  }

  /// Normaliza un teléfono al formato colombiano +57XXXXXXXXXX
  String? _normalizeColombianPhone(String? phone) {
    if (phone == null || phone.trim().isEmpty) return null;
    final cleaned = phone.trim().replaceAll(RegExp(r'[\s\-\(\)\+]'), '');
    if (cleaned.isEmpty) return null;
    if (!RegExp(r'^\d+$').hasMatch(cleaned)) return phone.trim();
    if (cleaned.startsWith('57') && cleaned.length == 12) {
      return '+$cleaned';
    }
    if (cleaned.length == 10) {
      return '+57$cleaned';
    }
    return phone.trim();
  }

  /// Persiste un evento del log de diagnóstico de manera tolerante a fallas.
  /// Si el `SyncEventLogService` no está registrado o algo falla al escribir,
  /// el flujo de sync continúa sin alterarse. NUNCA propaga excepciones.
  void _logEventSafe({
    required SyncEventSeverity severity,
    required SyncEventType eventType,
    required String operation,
    required String entityType,
    required String entityId,
    required String message,
    String? details,
    int retryCount = 0,
  }) {
    try {
      if (!Get.isRegistered<SyncEventLogService>()) return;
      // Disparar y olvidar — no esperamos a que termine para no bloquear sync.
      Get.find<SyncEventLogService>().log(
        severity: severity,
        eventType: eventType,
        operation: operation,
        entityType: entityType,
        entityId: entityId,
        message: message,
        details: details,
        retryCount: retryCount,
      );
    } catch (_) {/* tolerante a fallas */}
  }
}

/// Excepción levantada por handlers cuando el backend rechaza datos por
/// errores de validación permanentes (HTTP 400/422). NO debe reintentarse
/// automáticamente — el dato es incorrecto y necesita corrección manual.
///
/// El outer catch del `_processOperation` la detecta para:
///   1. Marcar la op como `failed` (no `completed` — datos NO se descartan).
///   2. Setear `retryCount = maxRetries` para suprimir reintentos automáticos.
///   3. Persistir un log de error para que el usuario lo vea en Diagnóstico.
/// Agrega a la metadata de un registro la hora real en que ocurrió en el
/// equipo (UTC). Respeta un valor ya presente.
Map<String, dynamic> _withOccurredAt(
  dynamic metadata,
  String key,
  DateTime occurredAt,
) {
  final result = metadata is Map
      ? Map<String, dynamic>.from(metadata)
      : <String, dynamic>{};
  result.putIfAbsent(key, () => occurredAt.toUtc().toIso8601String());
  return result;
}

class _PermanentValidationException implements Exception {
  final String entityType;
  final String entityId;
  final int statusCode;
  final String backendMessage;

  _PermanentValidationException({
    required this.entityType,
    required this.entityId,
    required this.statusCode,
    required this.backendMessage,
  });

  @override
  String toString() =>
      'PermanentValidationError [$entityType:$entityId] '
      'HTTP $statusCode: $backendMessage';
}
