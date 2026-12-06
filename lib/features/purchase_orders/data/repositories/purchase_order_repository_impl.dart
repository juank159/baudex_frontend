// lib/features/purchase_orders/data/repositories/purchase_order_repository_impl.dart
import 'package:dartz/dartz.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';
import '../../../../app/core/errors/exceptions.dart';
import '../../../../app/core/errors/failures.dart';
import '../../../../app/core/errors/server_rejection.dart';
import '../../../../app/core/models/paginated_result.dart';
import '../../../../app/core/network/network_info.dart';
import '../../../../app/core/services/business_profile_service.dart';
import '../../../inventory/domain/rules/batch_expiry_rules.dart';
import '../../../../app/data/local/sync_service.dart';
import '../../../../app/data/local/sync_queue.dart';
import '../../../../app/data/local/enums/isar_enums.dart';
import '../../../../app/data/local/isar_database.dart';
import '../models/isar/isar_purchase_order.dart';
import '../models/isar/isar_purchase_order_item.dart';
import '../../domain/entities/purchase_order.dart';
import '../../domain/repositories/purchase_order_repository.dart';
import '../../domain/services/purchase_order_receipt_rules.dart';
import '../datasources/purchase_order_local_datasource.dart';
import '../datasources/purchase_order_remote_datasource.dart';
import '../models/purchase_order_model.dart';
import '../../../../app/data/local/local_first.dart';
import 'purchase_order_offline_repository.dart';

class PurchaseOrderRepositoryImpl implements PurchaseOrderRepository {
  final PurchaseOrderRemoteDataSource remoteDataSource;
  final PurchaseOrderLocalDataSource localDataSource;
  final NetworkInfo networkInfo;

  const PurchaseOrderRepositoryImpl({
    required this.remoteDataSource,
    required this.localDataSource,
    required this.networkInfo,
  });

  // ==================== LECTURA LOCAL-FIRST ====================

  PurchaseOrderOfflineRepository get _localPurchaseOrders =>
      Get.isRegistered<PurchaseOrderOfflineRepository>() ? Get.find<PurchaseOrderOfflineRepository>() : PurchaseOrderOfflineRepository();

  Future<bool> _purchaseOrdersReady() => localCollectionReady(
      (IsarDatabase.instance.database as Isar).isarPurchaseOrders);

  @override
  Future<Either<Failure, PaginatedResult<PurchaseOrder>>> getPurchaseOrders(
    PurchaseOrderQueryParams params,
  ) async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<PaginatedResult<PurchaseOrder>>(
      hasLocalData: () => _purchaseOrdersReady(),
      read: () => _localPurchaseOrders.getPurchaseOrders(params),
    );
    if (local != null) return local;

    if (await networkInfo.isConnected) {
      try {
        final remotePurchaseOrders = await remoteDataSource.getPurchaseOrders(params);

        // Cachear en ISAR (respetando POs con cambios locales no sincronizados)
        try {
          await localDataSource.cachePurchaseOrders(remotePurchaseOrders.data);
        } catch (e) {
        }

        // Convertir datos del servidor a entities
        var resultData = remotePurchaseOrders.data.map((model) => model.toEntity()).toList();

        // Reemplazar POs que tienen cambios locales pendientes con la versión local
        resultData = await _mergeWithLocalChanges(resultData);

        return Right(
          PaginatedResult<PurchaseOrder>(
            data: resultData,
            meta: remotePurchaseOrders.meta,
          ),
        );
      } on ServerException catch (_) {
        return _getPurchaseOrdersFromCache(params);
      } catch (_) {
        return _getPurchaseOrdersFromCache(params);
      }
    } else {
      return _getPurchaseOrdersFromCache(params);
    }
  }

  /// Reemplaza POs del servidor con versiones locales si tienen cambios no sincronizados
  Future<List<PurchaseOrder>> _mergeWithLocalChanges(List<PurchaseOrder> serverOrders) async {
    try {
      final isar = IsarDatabase.instance.database;
      // Buscar POs con cambios locales (isSynced = false)
      final unsyncedPOs = await isar.isarPurchaseOrders
          .filter()
          .isSyncedEqualTo(false)
          .findAll();

      if (unsyncedPOs.isEmpty) {
        return serverOrders;
      }

      // Cargar items para cada PO no sincronizada (query directa, NO IsarLinks)
      final unsyncedMap = <String, PurchaseOrder>{};
      for (final isarPO in unsyncedPOs) {
        final directItems = await isar.isarPurchaseOrderItems
            .filter()
            .purchaseOrderServerIdEqualTo(isarPO.serverId)
            .findAll();
        unsyncedMap[isarPO.serverId] = isarPO.toEntityWithItems(directItems);
      }

      // Reemplazar en la lista
      var replaced = 0;
      final merged = serverOrders.map((serverOrder) {
        final localOrder = unsyncedMap[serverOrder.id];
        if (localOrder != null) {
          replaced++;
          return localOrder;
        }
        return serverOrder;
      }).toList();

      if (replaced > 0) {
      }

      return merged;
    } catch (e) {
      return serverOrders;
    }
  }

  Future<Either<Failure, PaginatedResult<PurchaseOrder>>> _getPurchaseOrdersFromCache(
    PurchaseOrderQueryParams params,
  ) async {
    try {
      final cachedPurchaseOrders = await localDataSource.filterCachedPurchaseOrders(params);

      // Simular paginación offline
      final startIndex = (params.page - 1) * params.limit;
      final paginatedData = cachedPurchaseOrders.skip(startIndex).take(params.limit).toList();

      return Right(
        PaginatedResult<PurchaseOrder>(
          data: paginatedData.map((model) => model.toEntity()).toList(),
          meta: null,
        ),
      );
    } catch (_) {
      return Right(
        PaginatedResult<PurchaseOrder>(
          data: <PurchaseOrder>[],
          meta: null,
        ),
      );
    }
  }

  @override
  Future<Either<Failure, PurchaseOrder>> getPurchaseOrderById(String id) async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<PurchaseOrder>(
      hasLocalData: () => _purchaseOrdersReady(),
      read: () => _localPurchaseOrders.getPurchaseOrderById(id),
    );
    if (local != null) return local;

    // Cache-first: si el cache tiene items completos, retornar inmediatamente
    final cacheResult = await _getPurchaseOrderByIdFromCache(id);
    final cachedOrder = cacheResult.fold((_) => null, (order) => order);

    // Usar cache SOLO si tiene items (el listado guarda sin items)
    if (cachedOrder != null && cachedOrder.items.isNotEmpty) {
      return Right(cachedOrder);
    }

    // Sin cache completo → intentar servidor
    if (await networkInfo.isConnected) {
      try {
        final remotePurchaseOrder = await remoteDataSource.getPurchaseOrderById(id);
        try {
          await localDataSource.cachePurchaseOrder(remotePurchaseOrder);
        } catch (e) {
        }
        return Right(remotePurchaseOrder.toEntity());
      } catch (_) {
        // Si el servidor falla, retornar cache aunque sea sin items
        if (cachedOrder != null) return Right(cachedOrder);
        return Left(CacheFailure('Orden de compra no encontrada'));
      }
    } else {
      // Sin conexión, retornar lo que tengamos en cache
      if (cachedOrder != null) return Right(cachedOrder);
      return Left(CacheFailure('Orden de compra no encontrada'));
    }
  }

  Future<Either<Failure, PurchaseOrder>> _getPurchaseOrderByIdFromCache(String id) async {
    try {
      final cachedPurchaseOrder = await localDataSource.getCachedPurchaseOrderById(id);
      if (cachedPurchaseOrder != null) {
        return Right(cachedPurchaseOrder.toEntity());
      }
    } catch (_) {}
    return Left(CacheFailure('Orden de compra no encontrada en cache'));
  }

  @override
  Future<Either<Failure, List<PurchaseOrder>>> searchPurchaseOrders(
    SearchPurchaseOrdersParams params,
  ) async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<List<PurchaseOrder>>(
      hasLocalData: () => _purchaseOrdersReady(),
      read: () => _localPurchaseOrders.searchPurchaseOrders(params),
    );
    if (local != null) return local;

    if (await networkInfo.isConnected) {
      try {
        final remotePurchaseOrders = await remoteDataSource.searchPurchaseOrders(params);
        return Right(remotePurchaseOrders.map((model) => model.toEntity()).toList());
      } catch (e) {
        return _searchPurchaseOrdersFromCache(params);
      }
    } else {
      return _searchPurchaseOrdersFromCache(params);
    }
  }

  Future<Either<Failure, List<PurchaseOrder>>> _searchPurchaseOrdersFromCache(
    SearchPurchaseOrdersParams params,
  ) async {
    try {
      final cachedPurchaseOrders = await localDataSource.searchCachedPurchaseOrders(
        params.searchTerm,
      );
      if (cachedPurchaseOrders.isNotEmpty) {
      }
      return Right(cachedPurchaseOrders.map((model) => model.toEntity()).toList());
    } catch (_) {
      return const Right(<PurchaseOrder>[]);
    }
  }

  @override
  Future<Either<Failure, PurchaseOrderStats>> getPurchaseOrderStats() async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<PurchaseOrderStats>(
      hasLocalData: () => _purchaseOrdersReady(),
      read: () => _localPurchaseOrders.getPurchaseOrderStats(),
    );
    if (local != null) return local;

    if (await networkInfo.isConnected) {
      try {
        final remoteStats = await remoteDataSource.getPurchaseOrderStats();

        // Guardar estadísticas en cache
        await localDataSource.cacheStats(remoteStats);

        return Right(remoteStats.toEntity());
      } catch (e) {
        return _getPurchaseOrderStatsFromCache();
      }
    } else {
      return _getPurchaseOrderStatsFromCache();
    }
  }

  Future<Either<Failure, PurchaseOrderStats>> _getPurchaseOrderStatsFromCache() async {
    try {
      final cachedStats = await localDataSource.getCachedStats();

      if (cachedStats != null) {
        return Right(cachedStats.toEntity());
      }
    } catch (_) {}

    // Calcular stats dinámicamente desde los POs en ISAR/cache
    try {
      final cachedOrders = await localDataSource.getCachedPurchaseOrders();
      if (cachedOrders.isNotEmpty) {
        final orders = cachedOrders.map((m) => m.toEntity()).toList();
        final now = DateTime.now();

        int pending = 0, approved = 0, sent = 0, partiallyReceived = 0, received = 0, cancelled = 0, overdue = 0;
        double totalValue = 0, totalPendingValue = 0, totalReceivedValue = 0;
        final ordersBySupplier = <String, int>{};
        final valueBySupplier = <String, double>{};
        final ordersByMonth = <String, int>{};

        for (final order in orders) {
          totalValue += order.totalAmount;

          // Conteo por status
          final status = order.status.toString().split('.').last.toLowerCase();
          switch (status) {
            case 'pending': case 'draft':
              pending++;
              totalPendingValue += order.totalAmount;
            case 'approved':
              approved++;
              totalPendingValue += order.totalAmount;
            case 'sent':
              sent++;
              totalPendingValue += order.totalAmount;
            case 'partially_received': case 'partiallyreceived':
              partiallyReceived++;
            case 'received':
              received++;
              totalReceivedValue += order.totalAmount;
            case 'cancelled':
              cancelled++;
          }

          // Overdue check
          if (order.expectedDeliveryDate != null &&
              order.expectedDeliveryDate!.isBefore(now) &&
              status != 'received' && status != 'cancelled') {
            overdue++;
          }

          // Agrupar por proveedor
          final supplierName = order.supplierName ?? 'Sin proveedor';
          ordersBySupplier[supplierName] = (ordersBySupplier[supplierName] ?? 0) + 1;
          valueBySupplier[supplierName] = (valueBySupplier[supplierName] ?? 0) + order.totalAmount;

          // Agrupar por mes
          if (order.orderDate != null) {
            final monthKey = '${order.orderDate!.year}-${order.orderDate!.month.toString().padLeft(2, '0')}';
            ordersByMonth[monthKey] = (ordersByMonth[monthKey] ?? 0) + 1;
          }
        }

        final total = orders.length;
        final cancellationRate = total > 0 ? (cancelled / total * 100) : 0.0;
        final avgValue = total > 0 ? totalValue / total : 0.0;

        // Top orders by value
        final sortedByValue = List<PurchaseOrder>.from(orders)
          ..sort((a, b) => b.totalAmount.compareTo(a.totalAmount));

        return Right(PurchaseOrderStats(
          totalPurchaseOrders: total,
          pendingOrders: pending,
          approvedOrders: approved,
          sentOrders: sent,
          partiallyReceivedOrders: partiallyReceived,
          receivedOrders: received,
          cancelledOrders: cancelled,
          overdueOrders: overdue,
          totalValue: totalValue,
          cancellationRate: cancellationRate,
          averageOrderValue: avgValue,
          totalPending: totalPendingValue,
          totalReceived: totalReceivedValue,
          ordersBySupplier: ordersBySupplier,
          valueBySupplier: valueBySupplier,
          ordersByMonth: ordersByMonth,
          topOrdersByValue: sortedByValue.take(5).toList(),
          recentActivity: [],
          orders: orders,
        ));
      }
    } catch (e) {
    }

    return const Right(PurchaseOrderStats(
      totalPurchaseOrders: 0,
      pendingOrders: 0,
      approvedOrders: 0,
      sentOrders: 0,
      partiallyReceivedOrders: 0,
      receivedOrders: 0,
      cancelledOrders: 0,
      overdueOrders: 0,
      totalValue: 0,
      cancellationRate: 0,
      averageOrderValue: 0,
      totalPending: 0,
      totalReceived: 0,
      ordersBySupplier: {},
      valueBySupplier: {},
      ordersByMonth: {},
      topOrdersByValue: [],
      recentActivity: [],
    ));
  }

  @override
  Future<Either<Failure, PurchaseOrder>> createPurchaseOrder(
    CreatePurchaseOrderParams params,
  ) async {
    // Siempre offline-first: guardar localmente y retornar inmediatamente.
    // El SyncService se encarga de enviar al servidor en background.
    return _createPurchaseOrderOffline(params);
  }

  @override
  Future<Either<Failure, PurchaseOrder>> updatePurchaseOrder(
    UpdatePurchaseOrderParams params,
  ) async {
    // Siempre offline-first: guardar localmente y retornar inmediatamente.
    // El SyncService se encarga de enviar al servidor en background.
    return _updatePurchaseOrderOffline(params);
  }

  @override
  Future<Either<Failure, void>> deletePurchaseOrder(String id) async {
    // Creada sin internet y aún sin subir: solo existe en el equipo.
    if (id.startsWith('po_offline_') || !await networkInfo.isConnected) {
      return _deletePurchaseOrderOffline(id);
    }
    // Con internet: primero el servidor, y del equipo solo si él la borró.
    // Antes se borraba del equipo y se encolaba; contra un servidor sin la
    // ruta DELETE quedaba "requiere atención" para siempre y la orden seguía
    // viva allá.
    try {
      await remoteDataSource.deletePurchaseOrder(id);
      await _markDeletedLocally(id);
      return const Right(null);
    } on ServerException catch (e) {
      if (isMissingDeleteRoute(e.statusCode, e.message)) {
        return const Left(BusinessRuleFailure(purchaseOrderDeleteNeedsServerUpdate));
      }
      if (e.statusCode == 404) {
        // Ya no existe en el servidor: queda confirmada.
        await _markDeletedLocally(id);
        return const Right(null);
      }
      if (isServerRejection(e.statusCode)) {
        // 409 (no es borrador), 403 (sin permiso), 422…: se muestra el motivo.
        return Left(BusinessRuleFailure(reasonForUser(e.message,
            fallback: 'El servidor no permitió eliminar la orden.')));
      }
      return _deletePurchaseOrderOffline(id);
    } catch (_) {
      // Sin respuesta (red caída a mitad): se encola como sin internet.
      return _deletePurchaseOrderOffline(id);
    }
  }

  /// La orden queda eliminada en el equipo (borrado suave: se puede
  /// restaurar si el servidor no la acepta al sincronizar).
  Future<void> _markDeletedLocally(String id, {bool synced = true}) async {
    try {
      await localDataSource.removeCachedPurchaseOrder(id);
    } catch (_) {}
    try {
      final isar = IsarDatabase.instance.database;
      final po = await isar.isarPurchaseOrders
          .filter()
          .serverIdEqualTo(id)
          .findFirst();
      if (po != null) {
        po.deletedAt = DateTime.now();
        if (synced) {
          po.markAsSynced();
        } else {
          po.markAsUnsynced();
        }
        await isar.writeTxn(() => isar.isarPurchaseOrders.put(po));
      }
    } catch (_) {}
  }

  /// Rechazo del servidor por regla de negocio (400-499, salvo 408/429 que
  /// son de espera): reintentarlo no cambia nada.
  static bool _isRejection(ServerException e) {
    final code = e.statusCode;
    return code != null && code >= 400 && code < 500 && code != 408 && code != 429;
  }

  @override
  Future<Either<Failure, PurchaseOrder>> approvePurchaseOrder(
    String id,
    String? approvalNotes,
  ) async {
    if (await networkInfo.isConnected) {
      try {
        final approvedPurchaseOrder = await remoteDataSource.approvePurchaseOrder(id, approvalNotes);
        await localDataSource.cachePurchaseOrder(approvedPurchaseOrder);
        return Right(approvedPurchaseOrder.toEntity());
      } on ServerException catch (e) {
        // El servidor respondió y rechazó la acción (4xx): se muestra el
        // motivo. Guardarla como pendiente solo la haría fallar otra vez
        // (y en recepciones sumaba stock en el equipo que el servidor nunca
        // aceptó). Solo se encola si no hubo respuesta o el servidor falló.
        if (_isRejection(e)) return Left(ServerFailure(e.message));
        return _changeStatusOffline(id, 'approved', 'approve', notes: approvalNotes);
      } catch (e) {
        return _changeStatusOffline(id, 'approved', 'approve', notes: approvalNotes);
      }
    } else {
      return _changeStatusOffline(id, 'approved', 'approve', notes: approvalNotes);
    }
  }

  @override
  Future<Either<Failure, PurchaseOrder>> rejectPurchaseOrder(
    String id,
    String rejectionReason,
  ) async {
    // El servidor no tiene el estado "rechazada" ni la ruta /reject: no se
    // intenta ni se encola. Para no seguir con una orden, se cancela.
    return const Left(BusinessRuleFailure(
        'Rechazar no está disponible: cancela la orden si no va a seguir.'));
  }

  @override
  Future<Either<Failure, PurchaseOrder>> sendPurchaseOrder(
    String id,
    String? sendNotes,
  ) async {
    if (await networkInfo.isConnected) {
      try {
        final sentPurchaseOrder = await remoteDataSource.sendPurchaseOrder(id, sendNotes);
        await localDataSource.cachePurchaseOrder(sentPurchaseOrder);
        return Right(sentPurchaseOrder.toEntity());
      } on ServerException catch (e) {
        // El servidor respondió y rechazó la acción (4xx): se muestra el
        // motivo. Guardarla como pendiente solo la haría fallar otra vez
        // (y en recepciones sumaba stock en el equipo que el servidor nunca
        // aceptó). Solo se encola si no hubo respuesta o el servidor falló.
        if (_isRejection(e)) return Left(ServerFailure(e.message));
        return _changeStatusOffline(id, 'sent', 'send', notes: sendNotes);
      } catch (e) {
        return _changeStatusOffline(id, 'sent', 'send', notes: sendNotes);
      }
    } else {
      return _changeStatusOffline(id, 'sent', 'send', notes: sendNotes);
    }
  }

  @override
  Future<Either<Failure, PurchaseOrder>> receivePurchaseOrder(
    ReceivePurchaseOrderParams params,
  ) async {
    if (await networkInfo.isConnected) {
      try {
        final receivedPurchaseOrder = await remoteDataSource.receivePurchaseOrder(params);
        await localDataSource.cachePurchaseOrder(receivedPurchaseOrder);
        return Right(receivedPurchaseOrder.toEntity());
      } on ServerException catch (e) {
        // El servidor respondió y rechazó la acción (4xx): se muestra el
        // motivo. Guardarla como pendiente solo la haría fallar otra vez
        // (y en recepciones sumaba stock en el equipo que el servidor nunca
        // aceptó). Solo se encola si no hubo respuesta o el servidor falló.
        if (_isRejection(e)) return Left(ServerFailure(e.message));
        return _receiveOffline(params);
      } catch (e) {
        return _receiveOffline(params);
      }
    } else {
      return _receiveOffline(params);
    }
  }

  @override
  Future<Either<Failure, PurchaseOrder>> cancelPurchaseOrder(
    String id,
    String cancellationReason,
  ) async {
    if (await networkInfo.isConnected) {
      try {
        final cancelledPurchaseOrder = await remoteDataSource.cancelPurchaseOrder(id, cancellationReason);
        await localDataSource.cachePurchaseOrder(cancelledPurchaseOrder);
        return Right(cancelledPurchaseOrder.toEntity());
      } on ServerException catch (e) {
        // El servidor respondió y rechazó la acción (4xx): se muestra el
        // motivo. Guardarla como pendiente solo la haría fallar otra vez
        // (y en recepciones sumaba stock en el equipo que el servidor nunca
        // aceptó). Solo se encola si no hubo respuesta o el servidor falló.
        if (_isRejection(e)) return Left(ServerFailure(e.message));
        return _changeStatusOffline(id, 'cancelled', 'cancel', reason: cancellationReason);
      } catch (e) {
        return _changeStatusOffline(id, 'cancelled', 'cancel', reason: cancellationReason);
      }
    } else {
      return _changeStatusOffline(id, 'cancelled', 'cancel', reason: cancellationReason);
    }
  }

  /// Cambiar status de una PO localmente y encolar para sync
  Future<Either<Failure, PurchaseOrder>> _changeStatusOffline(
    String id,
    String newStatus,
    String action, {
    String? notes,
    String? reason,
  }) async {
    try {
      // Obtener orden actual del cache
      final cachedOrder = await localDataSource.getCachedPurchaseOrderById(id);
      if (cachedOrder == null) {
        return Left(CacheFailure('Orden de compra no encontrada en cache local'));
      }

      // Actualizar status en el modelo
      final updatedJson = cachedOrder.toJson();
      updatedJson['status'] = newStatus;
      updatedJson['updatedAt'] = DateTime.now().toIso8601String();
      if (newStatus == 'approved') {
        updatedJson['approvedAt'] = DateTime.now().toIso8601String();
      }
      final updatedModel = PurchaseOrderModel.fromJson(updatedJson);

      // Guardar en cache (ISAR + SecureStorage)
      await localDataSource.cachePurchaseOrder(updatedModel);

      // Encolar operación para sincronización
      final syncData = <String, dynamic>{
        'action': action,
      };
      if (notes != null) syncData['notes'] = notes;
      if (reason != null) syncData['reason'] = reason;

      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'PurchaseOrder',
          entityId: id,
          operationType: SyncOperationType.update,
          data: syncData,
        );
      } catch (e) {
      }

      return Right(updatedModel.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error al cambiar estado offline: $e'));
    }
  }

  /// Lo que queda en la cola por una recepción hecha sin internet.
  ///
  /// En un negocio general es exactamente lo de siempre. Los campos de
  /// farmacia (INVIMA por línea, factura del proveedor) solo entran si el
  /// perfil está encendido y tienen valor.
  static Map<String, dynamic> receiveSyncData(
    ReceivePurchaseOrderParams params,
  ) {
    final pharmacy = BusinessProfileService.isPharmacy;
    return <String, dynamic>{
      'action': 'receive',
      'items': params.items.map((item) {
        final map = item.toMap();
        if (!pharmacy) map.remove('sanitaryRegistry');
        return map;
      }).toList(),
      if (params.receivedDate != null) 'receivedDate': params.receivedDate!.toIso8601String(),
      if (params.notes != null) 'notes': params.notes,
      if (params.warehouseId != null) 'warehouseId': params.warehouseId,
      if (pharmacy && params.supplierInvoiceNumber != null)
        'supplierInvoiceNumber': params.supplierInvoiceNumber,
      if (pharmacy && params.supplierInvoiceDate != null)
        'supplierInvoiceDate': params.supplierInvoiceDate,
    };
  }

  /// Recibir PO offline (caso especial con items recibidos)
  Future<Either<Failure, PurchaseOrder>> _receiveOffline(
    ReceivePurchaseOrderParams params,
  ) async {
    try {
      final cachedOrder = await localDataSource.getCachedPurchaseOrderById(params.id);
      if (cachedOrder == null) {
        return Left(CacheFailure('Orden de compra no encontrada en cache local'));
      }

      // Actualizar status
      final updatedJson = cachedOrder.toJson();
      updatedJson['updatedAt'] = DateTime.now().toIso8601String();
      // El estado se decide abajo, según lo que quede por recibir: antes una
      // recepción parcial sin conexión dejaba la orden como "recibida".
      var allProcessed = true;

      // ✅ Actualizar receivedQuantity de cada item basado en params
      // Esto es CRÍTICO para que el UseCase pueda crear movimientos de inventario
      if (updatedJson['items'] != null) {
        final itemsList = updatedJson['items'] as List;
        // Convertir items a List<Map> si son PurchaseOrderItemModel
        final itemMaps = <Map<String, dynamic>>[];
        for (var i = 0; i < itemsList.length; i++) {
          Map<String, dynamic> itemJson;
          if (itemsList[i] is Map<String, dynamic>) {
            itemJson = itemsList[i] as Map<String, dynamic>;
          } else if (itemsList[i] is PurchaseOrderItemModel) {
            itemJson = (itemsList[i] as PurchaseOrderItemModel).toJson();
          } else {
            continue;
          }
          final itemId = itemJson['id'] as String?;
          final productId = itemJson['productId'] as String?;
          // Buscar el item correspondiente en los params de recepción
          final receiveParam = params.items.where(
            (p) => p.itemId == itemId || p.itemId == productId,
          ).firstOrNull;
          if (receiveParam != null) {
            // Las recepciones se acumulan sobre lo que ya llevaba la línea.
            itemJson['receivedQuantity'] = accumulateReceipt(
              parseQuantity(itemJson['receivedQuantity']),
              receiveParam.receivedQuantity,
            ).toString();
            itemJson['damagedQuantity'] = accumulateReceipt(
              parseQuantity(itemJson['damagedQuantity']),
              receiveParam.damagedQuantity,
            ).toString();
            itemJson['missingQuantity'] = accumulateReceipt(
              parseQuantity(itemJson['missingQuantity']),
              receiveParam.missingQuantity,
            ).toString();
          }
          // Una línea que no viene en esta recepción se queda como estaba.
          if (!isLineFullyProcessed(
            ordered: parseQuantity(itemJson['quantity']),
            received: parseQuantity(itemJson['receivedQuantity']),
            damaged: parseQuantity(itemJson['damagedQuantity']),
            missing: parseQuantity(itemJson['missingQuantity']),
          )) {
            allProcessed = false;
          }
          itemMaps.add(itemJson);
        }
        updatedJson['items'] = itemMaps;
      }

      // Farmacia: la factura del proveedor queda con la orden en el equipo
      // (el reporte de auditoría la lee de aquí, también sin internet).
      final pharmacy = BusinessProfileService.isPharmacy;
      if (pharmacy && params.supplierInvoiceNumber != null) {
        updatedJson['supplierInvoiceNumber'] = params.supplierInvoiceNumber;
      }
      if (pharmacy && params.supplierInvoiceDate != null) {
        updatedJson['supplierInvoiceDate'] = params.supplierInvoiceDate;
      }

      updatedJson['status'] = allProcessed ? 'received' : 'partially_received';
      if (allProcessed) {
        updatedJson['deliveredDate'] =
            (params.receivedDate ?? DateTime.now()).toIso8601String();
      }

      final updatedModel = PurchaseOrderModel.fromJson(updatedJson);

      await localDataSource.cachePurchaseOrder(updatedModel);

      // ✅ Actualizar items en ISAR también (para que sync_service lea datos frescos)
      try {
        final isar = Get.find<IsarDatabase>().database;
        final isarPO = await isar.isarPurchaseOrders
            .filter()
            .serverIdEqualTo(params.id)
            .findFirst();
        if (isarPO != null) {
          // Usar query directa (más confiable que IsarLinks)
          final directItems = await isar.isarPurchaseOrderItems
              .filter()
              .purchaseOrderServerIdEqualTo(params.id)
              .findAll();
          for (final isarItem in directItems) {
            final receiveParam = params.items.where(
              (p) => p.itemId == isarItem.itemId || p.itemId == isarItem.productId,
            ).firstOrNull;
            if (receiveParam != null) {
              isarItem.receivedQuantity = accumulateReceipt(
                  isarItem.receivedQuantity, receiveParam.receivedQuantity);
              isarItem.damagedQuantity = accumulateReceipt(
                  isarItem.damagedQuantity, receiveParam.damagedQuantity);
              isarItem.missingQuantity = accumulateReceipt(
                  isarItem.missingQuantity, receiveParam.missingQuantity);
            }
          }
          if (allProcessed) {
            isarPO.status = IsarPurchaseOrderStatus.received;
            isarPO.deliveredDate = params.receivedDate ?? DateTime.now();
          } else {
            isarPO.status = IsarPurchaseOrderStatus.partiallyReceived;
          }
          if (pharmacy && params.supplierInvoiceNumber != null) {
            isarPO.supplierInvoiceNumber = params.supplierInvoiceNumber;
          }
          if (pharmacy && params.supplierInvoiceDate != null) {
            isarPO.supplierInvoiceDate =
                parseCalendarDay(params.supplierInvoiceDate);
          }
          isarPO.updatedAt = DateTime.now();
          isarPO.markAsUnsynced();
          await isar.writeTxn(() async {
            if (directItems.isNotEmpty) {
              await isar.isarPurchaseOrderItems.putAll(directItems);
            }
            await isar.isarPurchaseOrders.put(isarPO);
          });
        }
      } catch (e) {
      }

      // Encolar operación para sincronización
      final syncData = receiveSyncData(params);

      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'PurchaseOrder',
          entityId: params.id,
          operationType: SyncOperationType.update,
          data: syncData,
        );
      } catch (e) {
      }

      return Right(updatedModel.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error al recibir orden offline: $e'));
    }
  }

  @override
  Future<Either<Failure, List<PurchaseOrder>>> getPurchaseOrdersBySupplier(String supplierId) async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<List<PurchaseOrder>>(
      hasLocalData: () => _purchaseOrdersReady(),
      read: () => _localPurchaseOrders.getPurchaseOrdersBySupplier(supplierId),
    );
    if (local != null) return local;

    if (await networkInfo.isConnected) {
      try {
        final remotePurchaseOrders = await remoteDataSource.getPurchaseOrdersBySupplier(supplierId);
        return Right(remotePurchaseOrders.map((model) => model.toEntity()).toList());
      } catch (e) {
        return _getPurchaseOrdersBySupplierFromCache(supplierId);
      }
    } else {
      return _getPurchaseOrdersBySupplierFromCache(supplierId);
    }
  }

  Future<Either<Failure, List<PurchaseOrder>>> _getPurchaseOrdersBySupplierFromCache(String supplierId) async {
    try {
      final cachedPurchaseOrders = await localDataSource.getPurchaseOrdersBySupplier(supplierId);
      return Right(cachedPurchaseOrders.map((model) => model.toEntity()).toList());
    } catch (_) {
      return const Right(<PurchaseOrder>[]);
    }
  }

  @override
  Future<Either<Failure, List<PurchaseOrder>>> getOverduePurchaseOrders() async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<List<PurchaseOrder>>(
      hasLocalData: () => _purchaseOrdersReady(),
      read: () => _localPurchaseOrders.getOverduePurchaseOrders(),
    );
    if (local != null) return local;

    if (await networkInfo.isConnected) {
      try {
        final remotePurchaseOrders = await remoteDataSource.getOverduePurchaseOrders();
        return Right(remotePurchaseOrders.map((model) => model.toEntity()).toList());
      } catch (e) {
        return _getOverduePurchaseOrdersFromCache();
      }
    } else {
      return _getOverduePurchaseOrdersFromCache();
    }
  }

  Future<Either<Failure, List<PurchaseOrder>>> _getOverduePurchaseOrdersFromCache() async {
    try {
      final cachedPurchaseOrders = await localDataSource.getOverduePurchaseOrders();
      return Right(cachedPurchaseOrders.map((model) => model.toEntity()).toList());
    } catch (_) {
      return const Right(<PurchaseOrder>[]);
    }
  }

  @override
  Future<Either<Failure, List<PurchaseOrder>>> getPendingApprovalPurchaseOrders() async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<List<PurchaseOrder>>(
      hasLocalData: () => _purchaseOrdersReady(),
      read: () => _localPurchaseOrders.getPendingApprovalPurchaseOrders(),
    );
    if (local != null) return local;

    if (await networkInfo.isConnected) {
      try {
        final remotePurchaseOrders = await remoteDataSource.getPendingApprovalPurchaseOrders();
        return Right(remotePurchaseOrders.map((model) => model.toEntity()).toList());
      } catch (_) {
        return _getPendingApprovalFromCache();
      }
    } else {
      return _getPendingApprovalFromCache();
    }
  }

  Future<Either<Failure, List<PurchaseOrder>>> _getPendingApprovalFromCache() async {
    try {
      final cachedPurchaseOrders = await localDataSource.getPendingApprovalPurchaseOrders();
      return Right(cachedPurchaseOrders.map((model) => model.toEntity()).toList());
    } catch (_) {
      return const Right(<PurchaseOrder>[]);
    }
  }

  @override
  Future<Either<Failure, List<PurchaseOrder>>> getRecentPurchaseOrders(int limit) async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<List<PurchaseOrder>>(
      hasLocalData: () => _purchaseOrdersReady(),
      read: () => _localPurchaseOrders.getRecentPurchaseOrders(limit),
    );
    if (local != null) return local;

    if (await networkInfo.isConnected) {
      try {
        final remotePurchaseOrders = await remoteDataSource.getRecentPurchaseOrders(limit);
        return Right(remotePurchaseOrders.map((model) => model.toEntity()).toList());
      } catch (_) {
        return _getRecentPurchaseOrdersFromCache();
      }
    } else {
      return _getRecentPurchaseOrdersFromCache();
    }
  }

  Future<Either<Failure, List<PurchaseOrder>>> _getRecentPurchaseOrdersFromCache() async {
    try {
      final cachedPurchaseOrders = await localDataSource.getRecentPurchaseOrders();
      return Right(cachedPurchaseOrders.map((model) => model.toEntity()).toList());
    } catch (_) {
      return const Right(<PurchaseOrder>[]);
    }
  }

  // TODO: Implementar métodos de reportes cuando estén disponibles en el backend
  @override
  Future<Either<Failure, Map<String, dynamic>>> getPurchaseOrderSummary(
    DateTime startDate,
    DateTime endDate,
  ) async {
    return Left(ServerFailure('Funcionalidad no implementada aún'));
  }

  @override
  Future<Either<Failure, List<Map<String, dynamic>>>> getPurchaseOrdersByStatus() async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<List<Map<String, dynamic>>>(
      hasLocalData: () => _purchaseOrdersReady(),
      read: () => _localPurchaseOrders.getPurchaseOrdersByStatus(),
    );
    if (local != null) return local;

    return Left(ServerFailure('Funcionalidad no implementada aún'));
  }

  @override
  Future<Either<Failure, List<Map<String, dynamic>>>> getPurchaseOrdersStatsbySupplier() async {
    return Left(ServerFailure('Funcionalidad no implementada aún'));
  }

  @override
  Future<Either<Failure, List<Map<String, dynamic>>>> getPurchaseOrdersByMonth(int year) async {
    return Left(ServerFailure('Funcionalidad no implementada aún'));
  }

  // ==================== OFFLINE OPERATIONS ====================

  /// Create purchase order offline (used as fallback when server fails or no connection)
  Future<Either<Failure, PurchaseOrder>> _createPurchaseOrderOffline(
    CreatePurchaseOrderParams params,
  ) async {
    try {
      final now = DateTime.now();
      final random = (now.microsecond * 1000 + DateTime.now().hashCode.abs() % 1000000).toString().padLeft(6, '0');
      final tempId = 'po_offline_${now.millisecondsSinceEpoch}_$random';

      // Calculate totals from items (params doesn't have subtotal, taxAmount, discountAmount, totalAmount)
      double subtotal = 0.0;
      double totalTaxAmount = 0.0;
      double totalDiscountAmount = 0.0;

      // Transform CreatePurchaseOrderItemParams to PurchaseOrderItem entities
      final List<PurchaseOrderItem> purchaseOrderItems = [];
      for (int idx = 0; idx < params.items.length; idx++) {
        final itemParam = params.items[idx];
        // Calculate item amounts
        final itemSubtotal = itemParam.quantity * itemParam.unitPrice;
        final itemDiscountAmount = itemSubtotal * (itemParam.discountPercentage / 100);
        final itemAfterDiscount = itemSubtotal - itemDiscountAmount;
        final itemTaxAmount = itemAfterDiscount * (itemParam.taxPercentage / 100);
        final itemTotal = itemAfterDiscount + itemTaxAmount;

        subtotal += itemAfterDiscount;
        totalTaxAmount += itemTaxAmount;
        totalDiscountAmount += itemDiscountAmount;

        purchaseOrderItems.add(PurchaseOrderItem(
          id: '${tempId}_item_$idx',
          productId: itemParam.productId,
          productName: itemParam.productName ?? '',
          productCode: null,
          productDescription: null,
          unit: '',
          quantity: itemParam.quantity,
          receivedQuantity: 0,
          damagedQuantity: 0,
          missingQuantity: 0,
          unitPrice: itemParam.unitPrice,
          discountPercentage: itemParam.discountPercentage,
          discountAmount: itemDiscountAmount,
          subtotal: itemAfterDiscount,
          taxPercentage: itemParam.taxPercentage,
          taxAmount: itemTaxAmount,
          totalAmount: itemTotal,
          notes: itemParam.notes,
          createdAt: now,
          updatedAt: now,
        ));
      }

      final totalAmount = subtotal + totalTaxAmount;

      // Create temporary purchase order entity
      final tempPurchaseOrder = PurchaseOrder(
        id: tempId,
        orderNumber: 'TEMP-${now.millisecondsSinceEpoch}',
        supplierId: params.supplierId,
        supplierName: params.supplierName,
        status: PurchaseOrderStatus.draft,
        priority: params.priority,
        orderDate: params.orderDate,
        expectedDeliveryDate: params.expectedDeliveryDate,
        deliveredDate: null,
        currency: params.currency,
        subtotal: subtotal,
        taxAmount: totalTaxAmount,
        discountAmount: totalDiscountAmount,
        totalAmount: totalAmount,
        items: purchaseOrderItems,
        notes: params.notes,
        internalNotes: params.internalNotes,
        deliveryAddress: params.deliveryAddress,
        contactPerson: params.contactPerson,
        contactPhone: params.contactPhone,
        contactEmail: params.contactEmail,
        attachments: params.attachments,
        createdAt: now,
        updatedAt: now,
        // Preservar multi-moneda en el cache local para que la UI y el sync
        // posterior no pierdan el contexto de la compra.
        purchaseCurrency: params.purchaseCurrency,
        purchaseCurrencyAmount: params.purchaseCurrencyAmount,
        exchangeRate: params.exchangeRate,
      );

      // Cache locally
      await localDataSource.cachePurchaseOrder(
        PurchaseOrderModel.fromEntity(tempPurchaseOrder),
      );

      // Mark as unsynced so FullSync doesn't overwrite while pending
      try {
        final isar = IsarDatabase.instance.database;
        final isarPO = await isar.isarPurchaseOrders
            .filter()
            .serverIdEqualTo(tempId)
            .findFirst();
        if (isarPO != null) {
          await isar.writeTxn(() async {
            isarPO.markAsUnsynced();
            await isar.isarPurchaseOrders.put(isarPO);
          });
        }
      } catch (_) {}

      // Add to sync queue
      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'PurchaseOrder',
          entityId: tempId,
          operationType: SyncOperationType.create,
          data: {
            'supplierId': params.supplierId,
            'priority': params.priority.name,
            'orderDate': params.orderDate.toIso8601String(),
            'expectedDeliveryDate': params.expectedDeliveryDate.toIso8601String(),
            'currency': params.currency,
            'notes': params.notes,
            'internalNotes': params.internalNotes,
            'deliveryAddress': params.deliveryAddress,
            'contactPerson': params.contactPerson,
            'contactPhone': params.contactPhone,
            'contactEmail': params.contactEmail,
            'attachments': params.attachments,
            'items': params.items.asMap().entries.map((entry) => {
              'productId': entry.value.productId,
              'lineNumber': entry.key + 1,
              'quantity': entry.value.quantity,
              'unitCost': entry.value.unitPrice,
              'discountPercentage': entry.value.discountPercentage,
              'taxPercentage': entry.value.taxPercentage,
              if (entry.value.notes != null) 'notes': entry.value.notes,
            }).toList(),
            // Multi-moneda: si el usuario compró en otra moneda, la info va
            // al sync para que el backend la persista al crearse el PO real.
            if (params.purchaseCurrency != null)
              'purchaseCurrency': params.purchaseCurrency,
            if (params.purchaseCurrencyAmount != null)
              'purchaseCurrencyAmount': params.purchaseCurrencyAmount,
            if (params.exchangeRate != null)
              'exchangeRate': params.exchangeRate,
          },
          priority: 1,
        );
      } catch (e) {
      }

      return Right(tempPurchaseOrder);
    } catch (e) {
      return Left(CacheFailure('Error al crear orden de compra offline: $e'));
    }
  }

  /// Update purchase order offline (used as fallback when server fails or no connection)
  Future<Either<Failure, PurchaseOrder>> _updatePurchaseOrderOffline(
    UpdatePurchaseOrderParams params,
  ) async {
    try {
      // Get cached purchase order
      final cachedPurchaseOrderModel = await localDataSource.getCachedPurchaseOrderById(params.id);
      if (cachedPurchaseOrderModel == null) {
        return Left(CacheFailure('Orden de compra no encontrada en cache: ${params.id}'));
      }
      final cachedPurchaseOrder = cachedPurchaseOrderModel.toEntity();

      // If items are being updated, recalculate totals
      List<PurchaseOrderItem>? updatedItems;
      double? newSubtotal;
      double? newTaxAmount;
      double? newDiscountAmount;
      double? newTotalAmount;

      if (params.items != null) {
        final now = DateTime.now();
        double subtotal = 0.0;
        double totalTaxAmount = 0.0;
        double totalDiscountAmount = 0.0;

        // Build lookup for existing item names from cached order
        final existingNames = <String, PurchaseOrderItem>{};
        for (final item in cachedPurchaseOrder.items) {
          existingNames[item.productId] = item;
        }

        updatedItems = params.items!.map((itemParam) {
          // Calculate item amounts
          final itemSubtotal = itemParam.quantity * itemParam.unitPrice;
          final itemDiscountAmount = itemSubtotal * (itemParam.discountPercentage / 100);
          final itemAfterDiscount = itemSubtotal - itemDiscountAmount;
          final itemTaxAmount = itemAfterDiscount * (itemParam.taxPercentage / 100);
          final itemTotal = itemAfterDiscount + itemTaxAmount;

          subtotal += itemAfterDiscount;
          totalTaxAmount += itemTaxAmount;
          totalDiscountAmount += itemDiscountAmount;

          // Generate temp ID for new items to avoid ISAR unique constraint on ''
          final itemId = (itemParam.id != null && itemParam.id!.isNotEmpty)
              ? itemParam.id!
              : 'item_offline_${DateTime.now().millisecondsSinceEpoch}_${itemParam.productId.hashCode.abs()}';
          // Preserve product name: from params, then cached item, then fallback
          final existingItem = existingNames[itemParam.productId];
          final productName = itemParam.productName ?? existingItem?.productName ?? '';
          final productCode = existingItem?.productCode;
          final productDescription = existingItem?.productDescription;
          return PurchaseOrderItem(
            id: itemId,
            productId: itemParam.productId,
            productName: productName,
            productCode: productCode,
            productDescription: productDescription,
            unit: existingItem?.unit ?? '',
            quantity: itemParam.quantity,
            receivedQuantity: itemParam.receivedQuantity,
            damagedQuantity: null,
            missingQuantity: null,
            unitPrice: itemParam.unitPrice,
            discountPercentage: itemParam.discountPercentage,
            discountAmount: itemDiscountAmount,
            subtotal: itemAfterDiscount,
            taxPercentage: itemParam.taxPercentage,
            taxAmount: itemTaxAmount,
            totalAmount: itemTotal,
            notes: itemParam.notes,
            createdAt: now,
            updatedAt: now,
          );
        }).toList();

        newSubtotal = subtotal;
        newTaxAmount = totalTaxAmount;
        newDiscountAmount = totalDiscountAmount;
        newTotalAmount = subtotal + totalTaxAmount;
      }

      // Create updated purchase order entity (params doesn't have orderNumber, supplierName, subtotal, taxAmount, discountAmount, totalAmount)
      final updatedPurchaseOrder = PurchaseOrder(
        id: params.id,
        orderNumber: cachedPurchaseOrder.orderNumber,  // params doesn't have this
        supplierId: params.supplierId ?? cachedPurchaseOrder.supplierId,
        supplierName: cachedPurchaseOrder.supplierName,  // params doesn't have this
        status: params.status ?? cachedPurchaseOrder.status,
        priority: params.priority ?? cachedPurchaseOrder.priority,
        orderDate: params.orderDate ?? cachedPurchaseOrder.orderDate,
        expectedDeliveryDate: params.expectedDeliveryDate ?? cachedPurchaseOrder.expectedDeliveryDate,
        deliveredDate: params.deliveredDate ?? cachedPurchaseOrder.deliveredDate,
        currency: params.currency ?? cachedPurchaseOrder.currency,
        subtotal: newSubtotal ?? cachedPurchaseOrder.subtotal,  // Recalculated from items
        taxAmount: newTaxAmount ?? cachedPurchaseOrder.taxAmount,
        discountAmount: newDiscountAmount ?? cachedPurchaseOrder.discountAmount,
        totalAmount: newTotalAmount ?? cachedPurchaseOrder.totalAmount,
        items: updatedItems ?? cachedPurchaseOrder.items,
        notes: params.notes ?? cachedPurchaseOrder.notes,
        internalNotes: params.internalNotes ?? cachedPurchaseOrder.internalNotes,
        deliveryAddress: params.deliveryAddress ?? cachedPurchaseOrder.deliveryAddress,
        contactPerson: params.contactPerson ?? cachedPurchaseOrder.contactPerson,
        contactPhone: params.contactPhone ?? cachedPurchaseOrder.contactPhone,
        contactEmail: params.contactEmail ?? cachedPurchaseOrder.contactEmail,
        attachments: params.attachments ?? cachedPurchaseOrder.attachments,
        createdBy: cachedPurchaseOrder.createdBy,
        approvedBy: cachedPurchaseOrder.approvedBy,
        approvedAt: cachedPurchaseOrder.approvedAt,
        createdAt: cachedPurchaseOrder.createdAt,
        updatedAt: DateTime.now(),
      );

      // Update cache
      await localDataSource.cachePurchaseOrder(
        PurchaseOrderModel.fromEntity(updatedPurchaseOrder),
      );

      // Marcar PO como no sincronizada para que _mergeWithLocalChanges() la preserve
      try {
        final isar = IsarDatabase.instance.database;
        final isarPO = await isar.isarPurchaseOrders
            .filter()
            .serverIdEqualTo(params.id)
            .findFirst();
        if (isarPO != null) {
          isarPO.markAsUnsynced();
          await isar.writeTxn(() async {
            await isar.isarPurchaseOrders.put(isarPO);
          });
        }
      } catch (e) {
      }

      // Add to sync queue
      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'PurchaseOrder',
          entityId: params.id,
          operationType: SyncOperationType.update,
          data: {
            if (params.supplierId != null) 'supplierId': params.supplierId,
            // Por PATCH el servidor solo acepta borrador → pendiente; aprobar,
            // enviar, recibir y cancelar van por sus propias rutas.
            if (params.status == PurchaseOrderStatus.pending) 'status': params.status!.name,
            if (params.priority != null) 'priority': params.priority!.name,
            if (params.orderDate != null) 'orderDate': params.orderDate!.toIso8601String(),
            if (params.expectedDeliveryDate != null) 'expectedDeliveryDate': params.expectedDeliveryDate!.toIso8601String(),
            if (params.deliveredDate != null) 'deliveredDate': params.deliveredDate!.toIso8601String(),
            if (params.currency != null) 'currency': params.currency,
            if (params.notes != null) 'notes': params.notes,
            if (params.internalNotes != null) 'internalNotes': params.internalNotes,
            if (params.deliveryAddress != null) 'deliveryAddress': params.deliveryAddress,
            if (params.contactPerson != null) 'contactPerson': params.contactPerson,
            if (params.contactPhone != null) 'contactPhone': params.contactPhone,
            if (params.contactEmail != null) 'contactEmail': params.contactEmail,
            if (params.attachments != null) 'attachments': params.attachments,
            if (params.items != null) 'items': params.items!.map((item) => {
              if (item.id != null && item.id!.isNotEmpty && !item.id!.startsWith('item_offline_')) 'id': item.id,
              'productId': item.productId,
              'quantity': item.quantity,
              if (item.receivedQuantity != null) 'receivedQuantity': item.receivedQuantity,
              'unitPrice': item.unitPrice,
              'discountPercentage': item.discountPercentage,
              'taxPercentage': item.taxPercentage,
              if (item.notes != null) 'notes': item.notes,
            }).toList(),
            // Multi-moneda: incluir los 3 campos si vienen en el UPDATE para
            // que el sync propague al servidor y no se pierda la trazabilidad
            // en moneda extranjera (p. ej. al actualizar la tasa del día).
            if (params.purchaseCurrency != null)
              'purchaseCurrency': params.purchaseCurrency,
            if (params.purchaseCurrencyAmount != null)
              'purchaseCurrencyAmount': params.purchaseCurrencyAmount,
            if (params.exchangeRate != null) 'exchangeRate': params.exchangeRate,
          },
          priority: 1,
        );
      } catch (e) {
      }

      return Right(updatedPurchaseOrder);
    } catch (e) {
      return Left(CacheFailure('Error al actualizar orden de compra offline: $e'));
    }
  }

  /// Delete purchase order offline (used as fallback when server fails or no connection)
  Future<Either<Failure, void>> _deletePurchaseOrderOffline(String id) async {
    try {
      // Borrado suave en el equipo (si el servidor no lo acepta al
      // sincronizar, la orden se restaura).
      await _markDeletedLocally(id, synced: false);

      // Add to sync queue
      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'PurchaseOrder',
          entityId: id,
          operationType: SyncOperationType.delete,
          data: {'id': id},
          priority: 1,
        );
      } catch (e) {
      }

      return const Right(null);
    } catch (e) {
      return Left(CacheFailure('Error al eliminar orden de compra offline: $e'));
    }
  }
}