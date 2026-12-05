// lib/features/inventory/data/repositories/inventory_offline_repository.dart
import '../../../../app/core/services/business_profile_service.dart';
import '../pharmacy_lots.dart';
import 'package:baudex_desktop/app/data/local/enums/isar_enums.dart';
import 'package:dartz/dartz.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';
import '../../../../app/core/errors/failures.dart';
import '../../../../app/core/models/pagination_meta.dart';
import '../../../../app/core/models/paginated_result.dart' as core;
import '../../../../app/data/local/isar_database.dart';
import '../../../../app/data/local/sync_service.dart';
import '../../../../app/data/local/sync_queue.dart';
import '../../domain/entities/inventory_movement.dart';
import '../../domain/entities/inventory_balance.dart';
import '../../domain/entities/inventory_batch.dart';
import '../../domain/entities/inventory_stats.dart';
import '../../domain/entities/warehouse.dart';
import '../../domain/entities/warehouse_with_stats.dart';
import '../../domain/entities/kardex_report.dart';
import '../../domain/repositories/inventory_repository.dart';
import '../inventory_adjustment_payload.dart';
import '../models/inventory_batch_model.dart';
import '../models/isar/isar_inventory_movement.dart';
import '../models/isar/isar_inventory_batch.dart';
import '../models/isar/isar_inventory_batch_movement.dart';
import '../../../products/data/models/isar/isar_product.dart';
import '../../../products/domain/services/low_stock_rule.dart';

/// Implementación offline del repositorio de inventario usando ISAR
///
/// NOTA: Esta es una implementación básica que cubre las operaciones principales
/// de movimientos de inventario. Algunas operaciones avanzadas (FIFO, Kardex, etc.)
/// retornan valores por defecto o errores hasta que se implementen completamente.
class InventoryOfflineRepository implements InventoryRepository {
  final IsarDatabase _database;

  InventoryOfflineRepository({IsarDatabase? database})
      : _database = database ?? IsarDatabase.instance;

  Isar get _isar => _database.database;

  // ==================== MOVEMENTS ====================

  @override
  Future<Either<Failure, core.PaginatedResult<InventoryMovement>>> getMovements(
    InventoryMovementQueryParams params,
  ) async {
    try {
      var query = _isar.isarInventoryMovements.filter().deletedAtIsNull();

      // Apply search filter
      if (params.search != null && params.search!.isNotEmpty) {
        query = query.and().group((q) => q
            .productNameContains(params.search!, caseSensitive: false)
            .or()
            .productSkuContains(params.search!, caseSensitive: false));
      }

      // Apply productId filter
      if (params.productId != null) {
        query = query.and().productIdEqualTo(params.productId!);
      }

      // Apply type filter
      if (params.type != null) {
        final isarType = _mapMovementType(params.type!);
        query = query.and().typeEqualTo(isarType);
      }

      // Apply status filter
      if (params.status != null) {
        final isarStatus = _mapMovementStatus(params.status!);
        query = query.and().statusEqualTo(isarStatus);
      }

      // Apply reason filter
      if (params.reason != null) {
        final isarReason = _mapMovementReason(params.reason!);
        query = query.and().reasonEqualTo(isarReason);
      }

      // Apply warehouseId filter
      if (params.warehouseId != null) {
        query = query.and().warehouseIdEqualTo(params.warehouseId!);
      }

      // Apply date filters (inclusivos, como el servidor)
      if (params.startDate != null) {
        query = query.and().movementDateGreaterThan(params.startDate!, include: true);
      }

      if (params.endDate != null) {
        query = query.and().movementDateLessThan(params.endDate!, include: true);
      }

      // Orden y página dentro de la base: solo se cargan los movimientos de
      // la página (antes se cargaban todos y se ordenaban en memoria).
      final totalItems = await query.count();
      final offset = (params.page - 1) * params.limit;
      final desc = '${params.sortOrder}'.toLowerCase() != 'asc';
      final List<IsarInventoryMovement> paginatedMovements;
      if (params.sortBy == 'createdAt') {
        paginatedMovements = desc
            ? await query.sortByCreatedAtDesc().offset(offset).limit(params.limit).findAll()
            : await query.sortByCreatedAt().offset(offset).limit(params.limit).findAll();
      } else if (params.sortBy == 'movementDate') {
        paginatedMovements = desc
            ? await query.sortByMovementDateDesc().offset(offset).limit(params.limit).findAll()
            : await query.sortByMovementDate().offset(offset).limit(params.limit).findAll();
      } else {
        paginatedMovements =
            await query.sortByMovementDateDesc().offset(offset).limit(params.limit).findAll();
      }

      // Convert to domain entities
      final movements = paginatedMovements.map((isar) => isar.toEntity()).toList();

      // Create pagination meta
      final totalPages = (totalItems / params.limit).ceil();
      final meta = PaginationMeta(
        page: params.page,
        limit: params.limit,
        totalItems: totalItems,
        totalPages: totalPages,
        hasNextPage: params.page < totalPages,
        hasPreviousPage: params.page > 1,
      );

      // Create paginated result
      final result = core.PaginatedResult(
        data: movements,
        meta: meta,
      );

      return Right(result);
    } catch (e) {
      return Left(CacheFailure('Error loading movements: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, InventoryMovement>> getMovementById(String id) async {
    try {
      final isarMovement = await _isar.isarInventoryMovements
          .filter()
          .serverIdEqualTo(id)
          .and()
          .deletedAtIsNull()
          .findFirst();

      if (isarMovement == null) {
        return Left(CacheFailure('Movement not found'));
      }

      return Right(isarMovement.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error loading movement: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, InventoryMovement>> createMovement(
    CreateInventoryMovementParams params,
  ) async {
    try {
      final now = DateTime.now();
      final serverId = 'movement_${now.millisecondsSinceEpoch}_${params.productId.hashCode}';

      // Get product name and SKU from products collection
      final product = await _isar.isarProducts
          .filter()
          .serverIdEqualTo(params.productId)
          .findFirst();

      final isarMovement = IsarInventoryMovement.create(
        serverId: serverId,
        productId: params.productId,
        productName: product?.name ?? 'Unknown Product',
        productSku: product?.sku ?? 'N/A',
        type: _mapMovementType(params.type),
        status: IsarInventoryMovementStatus.pending,
        reason: _mapMovementReason(params.reason),
        quantity: params.quantity,
        unitCost: params.unitCost,
        totalCost: params.quantity * params.unitCost,
        unitPrice: null,
        totalPrice: null,
        lotNumber: params.lotNumber,
        expiryDate: params.expiryDate,
        warehouseId: params.warehouseId,
        warehouseName: null, // TODO: Get warehouse name
        referenceId: params.referenceId,
        referenceType: params.referenceType,
        notes: params.notes,
        userId: 'offline', // TODO: Get from auth context
        userName: null,
        metadataJson: null,
        movementDate: params.movementDate ?? now,
        createdAt: now,
        updatedAt: now,
        deletedAt: null,
        isSynced: false,
        lastSyncAt: null,
      );

      await _isar.writeTxn(() async {
        await _isar.isarInventoryMovements.put(isarMovement);
      });

      // Add to sync queue
      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'InventoryMovement',
          entityId: serverId,
          operationType: SyncOperationType.create,
          data: {
            'productId': params.productId,
            'type': params.type.name,
            'reason': params.reason.name,
            'quantity': params.quantity,
            'unitCost': params.unitCost,
            'warehouseId': params.warehouseId,
          },
        );
      } catch (e) {
      }

      return Right(isarMovement.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error creating movement: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, InventoryMovement>> updateMovement(
    UpdateInventoryMovementParams params,
  ) async {
    try {
      final isarMovement = await _isar.isarInventoryMovements
          .filter()
          .serverIdEqualTo(params.id)
          .findFirst();

      if (isarMovement == null) {
        return Left(CacheFailure('Movement not found'));
      }

      // Update fields
      if (params.type != null) isarMovement.type = _mapMovementType(params.type!);
      if (params.reason != null) isarMovement.reason = _mapMovementReason(params.reason!);
      if (params.quantity != null) {
        isarMovement.quantity = params.quantity!;
        isarMovement.totalCost = params.quantity! * isarMovement.unitCost;
      }
      if (params.unitCost != null) {
        isarMovement.unitCost = params.unitCost!;
        isarMovement.totalCost = isarMovement.quantity * params.unitCost!;
      }
      if (params.lotNumber != null) isarMovement.lotNumber = params.lotNumber;
      if (params.expiryDate != null) isarMovement.expiryDate = params.expiryDate;
      if (params.warehouseId != null) isarMovement.warehouseId = params.warehouseId;
      if (params.referenceId != null) isarMovement.referenceId = params.referenceId;
      if (params.referenceType != null) isarMovement.referenceType = params.referenceType;
      if (params.notes != null) isarMovement.notes = params.notes;
      if (params.movementDate != null) isarMovement.movementDate = params.movementDate!;

      isarMovement.markAsUnsynced();

      await _isar.writeTxn(() async {
        await _isar.isarInventoryMovements.put(isarMovement);
      });

      // Add to sync queue
      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'InventoryMovement',
          entityId: params.id,
          operationType: SyncOperationType.update,
          data: {'updated': true},
        );
      } catch (e) {
      }

      return Right(isarMovement.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error updating movement: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, void>> deleteMovement(String id) async {
    try {
      final isarMovement = await _isar.isarInventoryMovements
          .filter()
          .serverIdEqualTo(id)
          .findFirst();

      if (isarMovement == null) {
        return Left(CacheFailure('Movement not found'));
      }

      isarMovement.softDelete();

      await _isar.writeTxn(() async {
        await _isar.isarInventoryMovements.put(isarMovement);
      });

      // Add to sync queue
      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'InventoryMovement',
          entityId: id,
          operationType: SyncOperationType.delete,
          data: {'deleted': true},
        );
      } catch (e) {
      }

      return const Right(null);
    } catch (e) {
      return Left(CacheFailure('Error deleting movement: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, InventoryMovement>> confirmMovement(String id) async {
    try {
      final isarMovement = await _isar.isarInventoryMovements
          .filter()
          .serverIdEqualTo(id)
          .findFirst();

      if (isarMovement == null) {
        return Left(CacheFailure('Movement not found'));
      }

      isarMovement.status = IsarInventoryMovementStatus.confirmed;
      isarMovement.markAsUnsynced();

      await _isar.writeTxn(() async {
        await _isar.isarInventoryMovements.put(isarMovement);
      });

      return Right(isarMovement.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error confirming movement: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, InventoryMovement>> cancelMovement(String id) async {
    try {
      final isarMovement = await _isar.isarInventoryMovements
          .filter()
          .serverIdEqualTo(id)
          .findFirst();

      if (isarMovement == null) {
        return Left(CacheFailure('Movement not found'));
      }

      isarMovement.status = IsarInventoryMovementStatus.cancelled;
      isarMovement.markAsUnsynced();

      await _isar.writeTxn(() async {
        await _isar.isarInventoryMovements.put(isarMovement);
      });

      return Right(isarMovement.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error cancelling movement: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, List<InventoryMovement>>> searchMovements(
    SearchInventoryMovementsParams params,
  ) async {
    try {
      var query = _isar.isarInventoryMovements
          .filter()
          .deletedAtIsNull()
          .and()
          .group((q) => q
              .productNameContains(params.searchTerm, caseSensitive: false)
              .or()
              .productSkuContains(params.searchTerm, caseSensitive: false));

      if (params.type != null) {
        final isarType = _mapMovementType(params.type!);
        query = query.and().typeEqualTo(isarType);
      }

      if (params.warehouseId != null) {
        query = query.and().warehouseIdEqualTo(params.warehouseId!);
      }

      final isarMovements = await query.limit(params.limit).findAll();
      final movements = isarMovements.map((isar) => isar.toEntity()).toList();

      return Right(movements);
    } catch (e) {
      return Left(CacheFailure('Error searching movements: ${e.toString()}'));
    }
  }

  // ==================== BALANCES ====================

  /// Calcular balance de inventario para un producto basado en sus lotes
  Future<InventoryBalance?> _calculateProductBalance(
    String productId, {
    String? warehouseId,
  }) async {
    final product = await _isar.isarProducts
        .filter()
        .serverIdEqualTo(productId)
        .findFirst();
    if (product == null) return null;
    final batches = await _batchesFor([productId], warehouseId: warehouseId);
    final unconfirmed = batches.isEmpty &&
        product.stock > 0 &&
        (warehouseId == null || !await _hasAnyBatch(productId));
    return _balanceFrom(product, batches,
        warehouseId: warehouseId, stockUnconfirmed: unconfirmed);
  }

  /// Saldo del equipo para ACTUAR sobre un almacén (ajustar o trasladar).
  ///
  /// A diferencia de [getBalanceByProduct], no afirma una cifra que el
  /// equipo no puede asegurar. Las versiones anteriores a la 1.0.14
  /// guardaron los lotes SIN almacén, y solo se reparan cuando termina la
  /// re-descarga que sigue a una actualización; mientras tanto, filtrar por
  /// almacén daba 0 con el producto lleno. Aquí:
  /// - lotes sin almacén y UN solo almacén en el negocio
  ///   ([onlyWarehouseId] == [warehouseId]): son de ese almacén, se cuentan;
  /// - lotes sin almacén y varios almacenes (o no se sabe cuántos): saldo
  ///   sin confirmar;
  /// - el producto dice tener más unidades que la suma de sus lotes (faltan
  ///   lotes por descargar): saldo sin confirmar.
  ///
  /// [hasUnsyncedChanges]: el equipo tiene cambios de este producto que el
  /// servidor aún no conoce (su cifra va por delante de la del servidor).
  Future<
      Either<Failure,
          ({InventoryBalance balance, bool hasUnsyncedChanges})>>
      getLocalBalanceForStockAction(
    String productId, {
    String? warehouseId,
    String? onlyWarehouseId,
  }) async {
    try {
      final product = await _isar.isarProducts
          .filter()
          .serverIdEqualTo(productId)
          .findFirst();
      if (product == null) return Left(CacheFailure('Producto no encontrado'));
      final all = await _batchesFor([productId]);
      final hasUnsyncedChanges =
          !product.isSynced || all.any((b) => !b.isSynced);
      if (warehouseId == null || warehouseId.isEmpty) {
        final balance = await _calculateProductBalance(productId);
        return Right((balance: balance!, hasUnsyncedChanges: hasUnsyncedChanges));
      }

      bool orphan(IsarInventoryBatch b) =>
          b.warehouseId == null || b.warehouseId!.isEmpty;
      final inWarehouse = all.where((b) => b.warehouseId == warehouseId).toList();
      final orphansWithStock =
          all.where((b) => orphan(b) && b.currentQuantity > 0).toList();
      final singleWarehouse = onlyWarehouseId == warehouseId;
      final total = all.fold<int>(0, (sum, b) => sum + b.currentQuantity);
      final missingLots = product.stock.round() > total;

      final unconfirmed =
          missingLots || (orphansWithStock.isNotEmpty && !singleWarehouse);
      final counted = [
        ...inWarehouse,
        if (singleWarehouse) ...all.where(orphan),
      ];
      return Right((
        balance: _balanceFrom(product, counted,
            warehouseId: warehouseId, stockUnconfirmed: unconfirmed),
        hasUnsyncedChanges: hasUnsyncedChanges,
      ));
    } catch (e) {
      return Left(CacheFailure('Error loading product balance: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, InventoryBalance>> getBalanceForStockAction(
    String productId, {
    String? warehouseId,
    bool serverOnlyIfDoubtful = false,
  }) async =>
      (await getLocalBalanceForStockAction(productId, warehouseId: warehouseId))
          .map((r) => r.balance);

  /// ¿El equipo tiene algún lote (de cualquier almacén) de este producto?
  Future<bool> _hasAnyBatch(String productId) async =>
      await _isar.isarInventoryBatchs
          .filter()
          .deletedAtIsNull()
          .and()
          .productIdEqualTo(productId)
          .count() >
      0;

  /// Lotes (no borrados) de los productos indicados, en UNA consulta.
  /// Con `productIds == null` trae los de todos los productos.
  Future<List<IsarInventoryBatch>> _batchesFor(
    List<String>? productIds, {
    String? warehouseId,
  }) async {
    if (productIds != null && productIds.isEmpty) return const [];
    var query = _isar.isarInventoryBatchs.filter().deletedAtIsNull();
    if (warehouseId != null) {
      query = query.and().warehouseIdEqualTo(warehouseId);
    }
    if (productIds != null) {
      query = query.and().anyOf(productIds, (q, String id) => q.productIdEqualTo(id));
    }
    return query.findAll();
  }

  /// Saldo de un producto a partir de sus lotes (sin consultar la base).
  InventoryBalance _balanceFrom(
    IsarProduct product,
    List<IsarInventoryBatch> batches, {
    String? warehouseId,
    bool stockUnconfirmed = false,
  }) {
    final productId = product.serverId;
    // Calcular totales
    int totalQuantity = 0;
    int availableQuantity = 0;
    int expiredQuantity = 0;
    int nearExpiryQuantity = 0;
    double totalValue = 0;
    double totalCost = 0;
    final now = DateTime.now();
    final nearExpiryThreshold = now.add(const Duration(days: 30));

    final fifoLots = <InventoryLot>[];

    for (final batch in batches) {
      totalQuantity += batch.currentQuantity;
      totalCost += batch.currentQuantity * batch.unitCost;

      // Verificar estado del lote
      if (batch.status == IsarInventoryBatchStatus.active) {
        if (batch.expiryDate != null && batch.expiryDate!.isBefore(now)) {
          expiredQuantity += batch.currentQuantity;
        } else if (batch.expiryDate != null && batch.expiryDate!.isBefore(nearExpiryThreshold)) {
          nearExpiryQuantity += batch.currentQuantity;
          availableQuantity += batch.currentQuantity;
        } else {
          availableQuantity += batch.currentQuantity;
        }
      } else if (batch.status == IsarInventoryBatchStatus.expired) {
        expiredQuantity += batch.currentQuantity;
      }

      // Agregar lote a lista FIFO si tiene stock
      if (batch.currentQuantity > 0 && batch.status == IsarInventoryBatchStatus.active) {
        fifoLots.add(InventoryLot(
          lotNumber: batch.batchNumber,
          quantity: batch.currentQuantity,
          unitCost: batch.unitCost,
          entryDate: batch.entryDate,
          expiryDate: batch.expiryDate,
        ));
      }
    }

    // Ordenar lotes FIFO por fecha de entrada
    fifoLots.sort((a, b) => a.entryDate.compareTo(b.entryDate));

    // Calcular costo promedio
    final averageCost = totalQuantity > 0 ? totalCost / totalQuantity : 0.0;
    totalValue = totalCost;

    // Producto con stock pero sin ningún lote en el equipo (recién creado: el
    // lote lo crea el servidor y aún no se descarga). No se afirma 0: se
    // muestra el stock del producto y se marca como sin confirmar.
    if (stockUnconfirmed) {
      totalQuantity = product.stock.round();
      availableQuantity = totalQuantity;
    }

    // Obtener stock mínimo del producto
    final minStock = (product.minStock ?? 0).toInt();

    return InventoryBalance(
      productId: productId,
      productName: product.name,
      productSku: product.sku,
      categoryName: '', // Se podría obtener de la categoría
      totalQuantity: totalQuantity,
      minStock: minStock,
      averageCost: averageCost,
      totalValue: totalValue,
      // Regla única de stock bajo (incluye agotados).
      isLowStock: isLowStockByRule(
        isActive: product.isActive,
        isProductType: product.type == IsarProductType.product,
        stock: totalQuantity.toDouble(),
        minStock: product.minStock,
      ),
      isOutOfStock: totalQuantity <= 0,
      warehouseId: warehouseId,
      fifoLots: fifoLots,
      availableQuantity: availableQuantity,
      reservedQuantity: 0,
      expiredQuantity: expiredQuantity,
      nearExpiryQuantity: nearExpiryQuantity,
      lastUpdated: DateTime.now(),
      isStockUnconfirmed: stockUnconfirmed,
    );
  }

  @override
  Future<Either<Failure, core.PaginatedResult<InventoryBalance>>> getBalances(
    InventoryBalanceQueryParams params,
  ) async {
    try {
      var productQuery = _isar.isarProducts
          .filter()
          .deletedAtIsNull()
          .and()
          .not()
          .serverIdEqualTo('STATS_CACHE');

      if (params.search != null && params.search!.isNotEmpty) {
        productQuery = productQuery.and().group((q) => q
            .nameContains(params.search!, caseSensitive: false)
            .or()
            .skuContains(params.search!, caseSensitive: false));
      }

      if (params.categoryId != null) {
        productQuery = productQuery.and().categoryIdEqualTo(params.categoryId!);
      }

      final desc = '${params.sortOrder}'.toLowerCase() == 'desc';
      final offset = (params.page - 1) * params.limit;
      final needsAll = params.lowStock == true ||
          params.outOfStock == true ||
          params.nearExpiry == true ||
          params.expired == true ||
          params.sortBy == 'totalQuantity' ||
          params.sortBy == 'totalValue';

      final List<InventoryBalance> pageItems;
      final int totalItems;

      if (!needsAll) {
        // Caso normal: la base ordena por nombre y trae solo la página;
        // se leen únicamente los lotes de esos productos (2 consultas).
        totalItems = await productQuery.count();
        final products = desc
            ? await productQuery.sortByNameDesc().offset(offset).limit(params.limit).findAll()
            : await productQuery.sortByName().offset(offset).limit(params.limit).findAll();
        final batches = await _batchesFor(
          products.map((p) => p.serverId).toList(),
          warehouseId: params.warehouseId,
        );
        final byProduct = <String, List<IsarInventoryBatch>>{};
        for (final b in batches) {
          (byProduct[b.productId] ??= []).add(b);
        }
        pageItems = [
          for (final p in products)
            _balanceFrom(p, byProduct[p.serverId] ?? const [],
                warehouseId: params.warehouseId),
        ];
      } else {
        // Filtros por saldo u orden por cantidad/valor: productos y lotes se
        // leen UNA vez y se agrupan (antes: una consulta por producto).
        final products = await productQuery.findAll();
        final batches = await _batchesFor(null, warehouseId: params.warehouseId);
        final byProduct = <String, List<IsarInventoryBatch>>{};
        for (final b in batches) {
          (byProduct[b.productId] ??= []).add(b);
        }
        // Productos con stock y sin ningún lote en el equipo: saldo sin
        // confirmar (se usa el stock del producto, no 0), igual que en el
        // saldo individual. Así el filtro "Stock bajo" no los da por agotados.
        final Set<String> withAnyLot;
        if (params.warehouseId == null) {
          withAnyLot = byProduct.keys.toSet();
        } else {
          withAnyLot = (await _batchesFor(null)).map((b) => b.productId).toSet();
        }
        final balances = <InventoryBalance>[];
        for (final product in products) {
          final balance = _balanceFrom(product, byProduct[product.serverId] ?? const [],
              warehouseId: params.warehouseId,
              stockUnconfirmed: product.stock > 0 &&
                  !withAnyLot.contains(product.serverId));
          if (params.lowStock == true && !balance.isLowStock) continue;
          if (params.outOfStock == true && !balance.isOutOfStock) continue;
          if (params.nearExpiry == true && balance.nearExpiryQuantity <= 0) continue;
          if (params.expired == true && balance.expiredQuantity <= 0) continue;
          balances.add(balance);
        }
        int cmp(Comparable a, Comparable b) => desc ? b.compareTo(a) : a.compareTo(b);
        if (params.sortBy == 'totalQuantity') {
          balances.sort((a, b) => cmp(a.totalQuantity, b.totalQuantity));
        } else if (params.sortBy == 'totalValue') {
          balances.sort((a, b) => cmp(a.totalValue, b.totalValue));
        } else {
          balances.sort((a, b) => cmp(a.productName, b.productName));
        }
        totalItems = balances.length;
        pageItems = balances.skip(offset).take(params.limit).toList();
      }

      final totalPages = (totalItems / params.limit).ceil();
      final meta = PaginationMeta(
        page: params.page,
        limit: params.limit,
        totalItems: totalItems,
        totalPages: totalPages,
        hasNextPage: params.page < totalPages,
        hasPreviousPage: params.page > 1,
      );

      return Right(core.PaginatedResult(data: pageItems, meta: meta));
    } catch (e) {
      return Left(CacheFailure('Error loading balances offline: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, InventoryBalance>> getBalanceByProduct(
    String productId, {
    String? warehouseId,
  }) async {
    try {
      final balance = await _calculateProductBalance(productId, warehouseId: warehouseId);

      if (balance == null) {
        return Left(CacheFailure('Producto no encontrado'));
      }

      return Right(balance);
    } catch (e) {
      return Left(CacheFailure('Error loading product balance: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, List<InventoryBalance>>> getBalancesByProducts(
    List<String> productIds, {
    String? warehouseId,
  }) async {
    try {
      // Productos y lotes en dos consultas (antes, dos por producto).
      final products = productIds.isEmpty
          ? <IsarProduct>[]
          : await _isar.isarProducts
              .filter()
              .anyOf(productIds, (q, String id) => q.serverIdEqualTo(id))
              .findAll();
      final batches = await _batchesFor(productIds, warehouseId: warehouseId);
      final byProduct = <String, List<IsarInventoryBatch>>{};
      for (final b in batches) {
        (byProduct[b.productId] ??= []).add(b);
      }
      final byId = {for (final p in products) p.serverId: p};
      // Productos con stock y sin lotes en este almacén: ¿tienen lotes en
      // otro (saldo 0 real) o en ninguno (saldo sin confirmar)?
      final withoutLots = [
        for (final p in products)
          if (byProduct[p.serverId] == null && p.stock > 0) p.serverId,
      ];
      final withLotsElsewhere = warehouseId == null
          ? const <String>{}
          : (await _batchesFor(withoutLots)).map((b) => b.productId).toSet();
      final balances = <InventoryBalance>[
        for (final id in productIds)
          if (byId[id] != null)
            _balanceFrom(byId[id]!, byProduct[id] ?? const [],
                warehouseId: warehouseId,
                stockUnconfirmed: withoutLots.contains(id) &&
                    !withLotsElsewhere.contains(id)),
      ];

      return Right(balances);
    } catch (e) {
      return Left(CacheFailure('Error loading products balances: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, List<InventoryBalance>>> getLowStockProducts({
    String? warehouseId,
  }) async {
    try {
      final result = await getBalances(InventoryBalanceQueryParams(
        warehouseId: warehouseId,
        lowStock: true,
        limit: 1000,
      ));

      return result.fold(
        (failure) => Left(failure),
        (paginated) => Right(paginated.data),
      );
    } catch (e) {
      return Left(CacheFailure('Error loading low stock products: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, List<InventoryBalance>>> getOutOfStockProducts({
    String? warehouseId,
  }) async {
    try {
      final result = await getBalances(InventoryBalanceQueryParams(
        warehouseId: warehouseId,
        outOfStock: true,
        limit: 1000,
      ));

      return result.fold(
        (failure) => Left(failure),
        (paginated) => Right(paginated.data),
      );
    } catch (e) {
      return Left(CacheFailure('Error loading out of stock products: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, List<InventoryBalance>>> getExpiredProducts({
    String? warehouseId,
  }) async {
    try {
      final result = await getBalances(InventoryBalanceQueryParams(
        warehouseId: warehouseId,
        expired: true,
        limit: 1000,
      ));

      return result.fold(
        (failure) => Left(failure),
        (paginated) => Right(paginated.data),
      );
    } catch (e) {
      return Left(CacheFailure('Error loading expired products: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, List<InventoryBalance>>> getNearExpiryProducts({
    String? warehouseId,
    int? daysThreshold,
  }) async {
    try {
      final result = await getBalances(InventoryBalanceQueryParams(
        warehouseId: warehouseId,
        nearExpiry: true,
        limit: 1000,
      ));

      return result.fold(
        (failure) => Left(failure),
        (paginated) => Right(paginated.data),
      );
    } catch (e) {
      return Left(CacheFailure('Error loading near expiry products: ${e.toString()}'));
    }
  }

  // ==================== FIFO OPERATIONS ====================

  @override
  Future<Either<Failure, List<FifoConsumption>>> calculateFifoConsumption(
    String productId,
    int quantity, {
    String? warehouseId,
  }) =>
      _fifoConsumption(
        productId,
        quantity,
        warehouseId: warehouseId,
        // Solo farmacia: se consume primero lo que vence antes y nunca un
        // lote vencido. En cualquier otro negocio, el orden de siempre.
        pharmacySale: BusinessProfileService.isPharmacy,
      );

  /// [pharmacySale]: orden de farmacia (vence primero → sale primero, sin
  /// vencidos). Con `false`, por fecha de entrada, como siempre: es lo que
  /// usan todos los negocios generales y, en farmacia, las salidas que no
  /// son venta (una baja de vencidos debe poder consumir el lote vencido).
  Future<Either<Failure, List<FifoConsumption>>> _fifoConsumption(
    String productId,
    int quantity, {
    String? warehouseId,
    required bool pharmacySale,
  }) async {
    try {
      // Obtener lotes activos ordenados por fecha de entrada (FIFO - más antiguo primero)
      var query = _isar.isarInventoryBatchs
          .filter()
          .deletedAtIsNull()
          .and()
          .productIdEqualTo(productId)
          .and()
          .statusEqualTo(IsarInventoryBatchStatus.active)
          .and()
          .currentQuantityGreaterThan(0);

      if (warehouseId != null) {
        query = query.and().warehouseIdEqualTo(warehouseId);
      }

      // Ordenar por fecha de entrada (más antiguo primero para FIFO)
      var batches = await query.findAll();
      if (pharmacySale) {
        batches =
            pharmacyConsumptionOrder(batches, BusinessProfileService.today());
      } else {
        batches.sort((a, b) => a.entryDate.compareTo(b.entryDate));
      }

      // Calcular consumo FIFO
      final consumptions = <FifoConsumption>[];
      var remainingQuantity = quantity;

      for (final batch in batches) {
        if (remainingQuantity <= 0) break;

        // Cantidad a consumir de este lote
        final toConsume = remainingQuantity > batch.currentQuantity
            ? batch.currentQuantity
            : remainingQuantity;

        // Crear registro de consumo
        final lot = InventoryLot(
          lotNumber: batch.batchNumber,
          quantity: batch.currentQuantity,
          unitCost: batch.unitCost,
          entryDate: batch.entryDate,
          expiryDate: batch.expiryDate,
        );

        consumptions.add(FifoConsumption(
          lot: lot,
          quantityConsumed: toConsume,
          unitCost: batch.unitCost,
          totalCost: toConsume * batch.unitCost,
        ));

        remainingQuantity -= toConsume;
      }

      // Verificar si hay stock suficiente
      if (remainingQuantity > 0) {
        return Left(ValidationFailure([
          'Stock insuficiente. Faltan $remainingQuantity unidades para completar la operación FIFO.',
        ]));
      }

      return Right(consumptions);
    } catch (e) {
      return Left(CacheFailure('Error calculando consumo FIFO: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, InventoryMovement>> processOutboundMovementFifo(
    ProcessFifoMovementParams params,
  ) async {
    try {
      // 1. Calcular qué lotes se van a consumir
      final consumptionResult = await _fifoConsumption(
        params.productId,
        params.quantity,
        warehouseId: params.warehouseId,
        pharmacySale: BusinessProfileService.isPharmacy &&
            params.reason == InventoryMovementReason.sale,
      );

      return consumptionResult.fold(
        (failure) => Left(failure),
        (consumptions) async {
          final now = DateTime.now();
          final movementId = 'mov_fifo_${now.millisecondsSinceEpoch}_${params.productId.hashCode}';

          // Obtener información del producto
          final product = await _isar.isarProducts
              .filter()
              .serverIdEqualTo(params.productId)
              .findFirst();

          // Calcular costo total ponderado
          double totalCost = 0;
          for (final consumption in consumptions) {
            totalCost += consumption.totalCost;
          }
          final weightedUnitCost = params.quantity > 0 ? totalCost / params.quantity : 0.0;

          // 2. Crear el movimiento principal
          final isarMovement = IsarInventoryMovement.create(
            serverId: movementId,
            productId: params.productId,
            productName: product?.name ?? 'Unknown Product',
            productSku: product?.sku ?? 'N/A',
            type: IsarInventoryMovementType.outbound,
            status: IsarInventoryMovementStatus.confirmed,
            reason: _mapMovementReason(params.reason),
            quantity: params.quantity,
            unitCost: weightedUnitCost,
            totalCost: totalCost,
            unitPrice: null,
            totalPrice: null,
            lotNumber: null,
            expiryDate: null,
            warehouseId: params.warehouseId,
            warehouseName: null,
            referenceId: params.referenceId,
            referenceType: params.referenceType,
            notes: params.notes ?? 'Movimiento FIFO offline',
            userId: 'offline',
            userName: null,
            metadataJson: null,
            movementDate: params.movementDate ?? now,
            createdAt: now,
            updatedAt: now,
            deletedAt: null,
            isSynced: false,
            lastSyncAt: null,
          );

          // 3. Actualizar lotes y crear movimientos de lote
          final batchMovements = <IsarInventoryBatchMovement>[];
          final updatedBatches = <IsarInventoryBatch>[];

          for (final consumption in consumptions) {
            // Buscar el lote correspondiente
            final batch = await _isar.isarInventoryBatchs
                .filter()
                .deletedAtIsNull()
                .and()
                .productIdEqualTo(params.productId)
                .and()
                .batchNumberEqualTo(consumption.lot.lotNumber)
                .findFirst();

            if (batch != null) {
              // Actualizar cantidad del lote
              batch.consume(consumption.quantityConsumed, modifiedBy: 'offline_fifo');
              updatedBatches.add(batch);

              // Crear movimiento de lote
              final batchMovementId = 'bm_${now.millisecondsSinceEpoch}_${batch.serverId.hashCode}';
              final batchMovement = IsarInventoryBatchMovement.create(
                serverId: batchMovementId,
                batchId: batch.serverId,
                movementId: movementId,
                quantity: consumption.quantityConsumed,
                unitCost: consumption.unitCost,
                totalCost: consumption.totalCost,
                movementType: 'outbound',
                movementDate: params.movementDate ?? now,
                referenceId: params.referenceId,
                referenceType: params.referenceType,
                notes: 'Consumo FIFO: ${consumption.quantityConsumed} unidades del lote ${batch.batchNumber}',
                createdAt: now,
                updatedAt: now,
                isSynced: false,
              );
              batchMovements.add(batchMovement);
            }
          }

          // 4. Guardar todo en una transacción
          await _isar.writeTxn(() async {
            await _isar.isarInventoryMovements.put(isarMovement);
            await _isar.isarInventoryBatchs.putAll(updatedBatches);
            await _isar.isarInventoryBatchMovements.putAll(batchMovements);
          });

          // 5. Agregar a cola de sincronización
          try {
            final syncService = Get.find<SyncService>();

            // Agregar movimiento principal
            await syncService.addOperationForCurrentUser(
              entityType: 'inventory_movement_fifo',
              entityId: movementId,
              operationType: SyncOperationType.create,
              data: {
                'productId': params.productId,
                'type': 'outbound',
                'reason': params.reason.name,
                'quantity': params.quantity,
                'unitCost': weightedUnitCost,
                'totalCost': totalCost,
                'warehouseId': params.warehouseId,
                'referenceId': params.referenceId,
                'referenceType': params.referenceType,
                'notes': params.notes,
                'movementDate': params.movementDate?.toIso8601String() ?? now.toIso8601String(),
              },
            );
          } catch (e) {
          }

          return Right(isarMovement.toEntity());
        },
      );
    } catch (e) {
      return Left(CacheFailure('Error procesando movimiento FIFO: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, List<InventoryMovement>>> processBulkOutboundMovementFifo(
    List<ProcessFifoMovementParams> movementsList,
  ) async {
    try {
      final results = <InventoryMovement>[];

      for (final params in movementsList) {
        final result = await processOutboundMovementFifo(params);

        final movement = result.fold(
          (failure) => throw Exception(failure.message),
          (movement) => movement,
        );

        results.add(movement);
      }

      return Right(results);
    } catch (e) {
      return Left(CacheFailure('Error procesando movimientos FIFO en lote: ${e.toString()}'));
    }
  }

  // ==================== ADJUSTMENTS ====================

  /// Ajuste de inventario sin conexión, con las mismas reglas del servidor
  /// (`POST /inventory/adjustments/relative`):
  /// - negativo: no puede dejar el stock en negativo; descuenta lotes PEPS;
  /// - positivo: requiere costo unitario; entra como un lote nuevo.
  /// Se encola PRIMERO (si no se puede, no se toca nada) con una clave única
  /// para que el servidor nunca lo aplique dos veces.
  @override
  Future<Either<Failure, InventoryMovement>> createStockAdjustment(
    Map<String, dynamic> request,
  ) async {
    try {
      final productId = request['productId']?.toString() ?? '';
      final qty = (request['adjustmentQuantity'] as num?)?.round() ?? 0;
      final warehouseId = request['warehouseId']?.toString();
      final unitCost = (request['unitCost'] as num?)?.toDouble() ?? 0;
      if (productId.isEmpty) return Left(ServerFailure('Producto requerido'));
      if (qty == 0) {
        return Left(ServerFailure('La cantidad del ajuste no puede ser cero'));
      }
      if (qty > 0 && unitCost <= 0) {
        return Left(ServerFailure(
          'El costo unitario es obligatorio para ajustes que aumentan el inventario',
        ));
      }

      final product = await _isar.isarProducts
          .filter()
          .serverIdEqualTo(productId)
          .findFirst();
      if (product == null) {
        return Left(CacheFailure('Producto no encontrado en el equipo'));
      }
      if (qty < 0 && product.stock + qty < 0) {
        return Left(ServerFailure(
          'El ajuste dejaría el stock en negativo. Stock actual: '
          '${product.stock.toStringAsFixed(0)}, ajuste: $qty',
        ));
      }
      // Igual que el servidor: lo que se descuenta sale del almacén elegido,
      // no del total del producto.
      if (qty < 0 && warehouseId != null) {
        final available = await _availableInWarehouse(productId, warehouseId);
        if (available != null && available + qty < 0) {
          return Left(ServerFailure(
            'Stock insuficiente en el almacén elegido: hay $available, '
            'el ajuste descuenta ${-qty}',
          ));
        }
      }

      // Baja de un lote vencido (farmacia): sale de ESE lote, no del que
      // entró primero, y no puede pasar de lo que el lote tiene.
      final batchId = adjustmentBatchId({...request, 'adjustmentQuantity': qty});
      if (batchId != null) {
        final lot = await _isar.isarInventoryBatchs
            .filter()
            .serverIdEqualTo(batchId)
            .and()
            .deletedAtIsNull()
            .findFirst();
        if (lot == null || lot.productId != productId) {
          return Left(CacheFailure('El lote no está en este equipo'));
        }
        if (-qty > lot.currentQuantity) {
          final n = lot.currentQuantity;
          return Left(ServerFailure(
            'El lote ${lot.supplierLotNumber ?? lot.batchNumber} solo tiene '
            '$n ${n == 1 ? 'unidad' : 'unidades'}',
          ));
        }
      }

      final now = DateTime.now();
      // La clave puede venir del intento con internet: misma clave = el
      // servidor no lo aplica dos veces.
      final key = request['idempotencyKey']?.toString() ??
          'adjustment_offline_${now.microsecondsSinceEpoch}_${productId.hashCode}';
      try {
        await Get.find<SyncService>().addOperationForCurrentUser(
          entityType: 'InventoryAdjustment',
          entityId: key,
          operationType: SyncOperationType.create,
          // Solo los campos que acepta el servidor: uno de más (p. ej.
          // `reason`) y responde 400 al sincronizar.
          data: relativeAdjustmentPayload(
            {...request, 'adjustmentQuantity': qty, 'idempotencyKey': key},
          ),
        );
      } catch (e) {
        return Left(CacheFailure(
          'No se pudo guardar el ajuste para sincronizar. No se aplicó: $e',
        ));
      }

      final movement = await _applyLocalStockChange(
        movementId: key,
        productId: productId,
        product: product,
        quantity: qty,
        unitCost: unitCost,
        warehouseId: warehouseId,
        type: IsarInventoryMovementType.adjustment,
        notes: request['notes']?.toString() ?? 'Ajuste de inventario sin conexión',
        now: now,
        batchId: batchId,
      );
      return Right(movement.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error al crear el ajuste sin conexión: $e'));
    }
  }

  @override
  Future<Either<Failure, List<InventoryMovement>>> createBulkStockAdjustments(
    List<CreateStockAdjustmentParams> adjustmentsList, {
    List<String>? idempotencyKeys,
  }) async {
    final movements = <InventoryMovement>[];
    for (var i = 0; i < adjustmentsList.length; i++) {
      final params = adjustmentsList[i];
      final result = await createStockAdjustment({
        if (idempotencyKeys != null && i < idempotencyKeys.length)
          'idempotencyKey': idempotencyKeys[i],
        'productId': params.productId,
        'adjustmentQuantity': params.adjustmentQuantity,
        'warehouseId': params.warehouseId,
        'notes': params.notes,
        'movementDate': params.movementDate?.toIso8601String(),
        'unitCost': params.unitCost ?? 0.0,
      });
      final failure = result.fold((f) => f, (m) {
        movements.add(m);
        return null;
      });
      if (failure != null) {
        // Los anteriores ya quedaron guardados y en cola: se informa cuál falló.
        return Left(ServerFailure(
          '${movements.length} ajuste(s) aplicados; falló el producto '
          '${params.productId}: ${failure.message}',
        ));
      }
    }
    return Right(movements);
  }

  /// Unidades que el equipo ve en un almacén para descontar (mismos lotes que
  /// usa [_applyLocalStockChange]). `null` = el equipo no tiene ningún lote
  /// del producto y no puede opinar (decide el servidor al sincronizar).
  Future<int?> _availableInWarehouse(String productId, String warehouseId) async {
    final batches = await _batchesFor([productId]);
    if (batches.isEmpty) return null;
    return batches
        .where((b) => b.warehouseId == null || b.warehouseId == warehouseId)
        .fold<int>(0, (sum, b) => sum + b.currentQuantity);
  }

  /// Ajustes que el servidor YA aplicó (hechos con internet): el equipo debe
  /// mostrar el stock nuevo sin esperar la próxima descarga; si no, la
  /// pantalla sigue en la cifra vieja y deja repetir el mismo ajuste.
  ///
  /// Nada de lo que se escribe aquí queda "pendiente" ni con id temporal, así
  /// que la descarga lo pisa por `serverId` y no puede contarse doble:
  /// - [serverBatches] (lotes del producto recién leídos del servidor): se
  ///   guardan tal cual si el equipo no tiene cambios de ese producto sin subir;
  /// - si no se pudieron leer, o hay ventas sin subir sobre esos lotes: el
  ///   descuento se aplica a los lotes locales en el mismo orden del servidor
  ///   (y de un aumento solo se agregan los lotes del servidor que falten);
  /// - `product.stock`: el del servidor ([serverStock]) si el producto no
  ///   tiene cambios sin subir; si no, se le suma la diferencia.
  Future<void> reflectServerAdjustments(
    String productId,
    List<({int quantity, String? warehouseId})> adjustments, {
    /// Baja de un lote vencido: el servidor descontó de ESE lote.
    String? batchId,
    List<Map<String, dynamic>>? serverBatches,
    double? serverStock,
  }) async {
    final product = await _isar.isarProducts
        .filter()
        .serverIdEqualTo(productId)
        .findFirst();
    final local = await _batchesFor([productId]);
    final hasLocalChanges = local.any((b) => !b.isSynced);
    final fromServer = serverBatches == null
        ? null
        : [
            for (final json in serverBatches)
              IsarInventoryBatch.fromEntity(
                  InventoryBatchModel.fromJson(json).toEntity()),
          ];

    final toPut = <IsarInventoryBatch>[];
    if (fromServer != null && !hasLocalChanges) {
      toPut.addAll(fromServer);
    } else {
      for (final adjustment in adjustments) {
        if (adjustment.quantity >= 0) continue;
        final candidates = local
            .where((b) =>
                b.currentQuantity > 0 &&
                // Baja de un lote: el servidor descontó de ese lote.
                (batchId != null
                    ? b.serverId == batchId
                    : (adjustment.warehouseId == null ||
                        b.warehouseId == null ||
                        b.warehouseId == adjustment.warehouseId)))
            .toList()
          ..sort((a, b) {
            final byEntry = a.entryDate.compareTo(b.entryDate);
            return byEntry != 0 ? byEntry : a.createdAt.compareTo(b.createdAt);
          });
        var remaining = -adjustment.quantity;
        for (final batch in candidates) {
          if (remaining <= 0) break;
          final take =
              remaining > batch.currentQuantity ? batch.currentQuantity : remaining;
          // Sin `consume()`: ese marca el lote como pendiente de subir, y
          // este cambio ya está en el servidor.
          batch.currentQuantity -= take;
          batch.consumedQuantity += take;
          if (batch.currentQuantity == 0) {
            batch.status = IsarInventoryBatchStatus.depleted;
          }
          if (!toPut.contains(batch)) toPut.add(batch);
          remaining -= take;
        }
      }
      if (fromServer != null) {
        final known = local.map((b) => b.serverId).toSet();
        toPut.addAll(fromServer.where((b) => !known.contains(b.serverId)));
      }
    }

    if (product != null) {
      if (serverStock != null && product.isSynced) {
        product.stock = serverStock;
      } else {
        final delta = adjustments.fold<int>(0, (sum, a) => sum + a.quantity);
        final next = product.stock + delta;
        product.stock = next < 0 ? 0 : next;
      }
    }

    await _isar.writeTxn(() async {
      if (toPut.isNotEmpty) {
        await _isar.isarInventoryBatchs.putAllByServerId(toPut);
      }
      if (product != null) await _isar.isarProducts.put(product);
    });
  }

  /// Aplica en el equipo un cambio de stock (ajuste o una pata de traslado):
  /// negativo descuenta lotes del más antiguo al más nuevo; positivo crea un
  /// lote temporal (se reemplaza por el del servidor al sincronizar).
  Future<IsarInventoryMovement> _applyLocalStockChange({
    required String movementId,
    required String productId,
    required IsarProduct product,
    required int quantity,
    required double unitCost,
    required String? warehouseId,
    required IsarInventoryMovementType type,
    required String notes,
    required DateTime now,
    bool changesProductStock = true,
    String? batchId,
  }) async {
    final updatedBatches = <IsarInventoryBatch>[];
    var movementUnitCost = unitCost;
    if (quantity < 0) {
      final batches = await _isar.isarInventoryBatchs
          .filter()
          .deletedAtIsNull()
          .and()
          .productIdEqualTo(productId)
          .findAll();
      final inWarehouse = batches
          .where((b) =>
              b.currentQuantity > 0 &&
              (warehouseId == null || b.warehouseId == null || b.warehouseId == warehouseId))
          .toList()
        ..sort((a, b) => a.entryDate.compareTo(b.entryDate));
      // Baja de un lote: solo ese lote, aunque haya otros más antiguos.
      final toConsume = batchId == null
          ? inWarehouse
          : batches
              .where((b) => b.serverId == batchId && b.currentQuantity > 0)
              .toList();
      var remaining = -quantity;
      double cost = 0;
      for (final batch in toConsume) {
        if (remaining <= 0) break;
        final take = remaining > batch.currentQuantity ? batch.currentQuantity : remaining;
        batch.consume(take, modifiedBy: 'offline_adjustment');
        cost += take * batch.unitCost;
        updatedBatches.add(batch);
        remaining -= take;
      }
      final consumed = -quantity - remaining;
      if (consumed > 0) movementUnitCost = cost / consumed;
    } else {
      updatedBatches.add(IsarInventoryBatch.create(
        serverId: 'batch_offline_$movementId',
        productId: productId,
        productName: product.name,
        productSku: product.sku,
        batchNumber: 'OFFLINE-${now.millisecondsSinceEpoch}',
        originalQuantity: quantity,
        currentQuantity: quantity,
        consumedQuantity: 0,
        unitCost: unitCost,
        totalCost: quantity * unitCost,
        entryDate: now,
        status: IsarInventoryBatchStatus.active,
        warehouseId: warehouseId,
        createdAt: now,
        updatedAt: now,
        isSynced: false,
      ));
    }

    final movement = IsarInventoryMovement.create(
      serverId: movementId,
      productId: productId,
      productName: product.name,
      productSku: product.sku,
      type: type,
      status: IsarInventoryMovementStatus.confirmed,
      reason: IsarInventoryMovementReason.adjustment,
      // El ajuste es el único tipo que suma o resta: conserva su signo
      // (igual que el que manda el servidor). Los traslados van sin signo.
      quantity: type == IsarInventoryMovementType.adjustment
          ? quantity
          : quantity.abs(),
      unitCost: movementUnitCost,
      totalCost: quantity.abs() * movementUnitCost,
      unitPrice: null,
      totalPrice: null,
      lotNumber: null,
      expiryDate: null,
      warehouseId: warehouseId,
      warehouseName: null,
      referenceId: null,
      referenceType: null,
      notes: notes,
      userId: 'offline',
      userName: null,
      metadataJson: null,
      movementDate: now,
      createdAt: now,
      updatedAt: now,
      deletedAt: null,
      isSynced: false,
      lastSyncAt: null,
    );

    if (changesProductStock) {
      final newStock = product.stock + quantity;
      product.stock = newStock < 0 ? 0 : newStock.toDouble();
    }
    // Protegido de la descarga hasta que el servidor aplique la operación.
    product.markAsUnsynced();

    await _isar.writeTxn(() async {
      await _isar.isarInventoryBatchs.putAll(updatedBatches);
      await _isar.isarInventoryMovements.put(movement);
      await _isar.isarProducts.put(product);
    });
    return movement;
  }

  // ==================== TRANSFERS ====================

  /// Traslado entre almacenes sin conexión. El servidor lo aplica de una vez
  /// al crearlo (un producto por operación), así que aquí también: sale de
  /// los lotes del origen y entra como lote del destino; el stock total del
  /// producto no cambia. Una operación en cola por producto, con clave única.
  @override
  Future<Either<Failure, InventoryMovement>> createTransfer(
    CreateInventoryTransferParams params, {
    List<String>? idempotencyKeys,
  }) async {
    try {
      if (params.fromWarehouseId == params.toWarehouseId) {
        return Left(ServerFailure('El almacén de origen y destino deben ser diferentes'));
      }
      if (params.items.isEmpty) {
        return Left(ServerFailure('Agregue al menos un producto al traslado'));
      }

      // Validar TODO antes de mover nada.
      final products = <String, IsarProduct>{};
      for (final item in params.items) {
        if (item.quantity <= 0) {
          return Left(ServerFailure('La cantidad a trasladar debe ser mayor a cero'));
        }
        final product = await _isar.isarProducts
            .filter()
            .serverIdEqualTo(item.productId)
            .findFirst();
        if (product == null) {
          return Left(CacheFailure('Producto no encontrado en el equipo'));
        }
        final available = (await _isar.isarInventoryBatchs
                .filter()
                .deletedAtIsNull()
                .and()
                .productIdEqualTo(item.productId)
                .and()
                .warehouseIdEqualTo(params.fromWarehouseId)
                .findAll())
            .fold<int>(0, (sum, b) => sum + b.currentQuantity);
        if (available < item.quantity) {
          return Left(ServerFailure(
            'Stock insuficiente de ${product.name} en el almacén de origen: '
            'hay $available, se intenta trasladar ${item.quantity}',
          ));
        }
        products[item.productId] = product;
      }

      InventoryMovement? first;
      for (var i = 0; i < params.items.length; i++) {
        final item = params.items[i];
        final product = products[item.productId]!;
        final now = DateTime.now();
        final key = (idempotencyKeys != null && i < idempotencyKeys.length)
            ? idempotencyKeys[i]
            : 'transfer_offline_${now.microsecondsSinceEpoch}_${i}_${item.productId.hashCode}';
        try {
          await Get.find<SyncService>().addOperationForCurrentUser(
            entityType: 'InventoryTransfer',
            entityId: key,
            operationType: SyncOperationType.create,
            data: {
              'productId': item.productId,
              'quantity': item.quantity,
              'fromWarehouseId': params.fromWarehouseId,
              'toWarehouseId': params.toWarehouseId,
              'notes': item.notes ?? params.notes,
              'idempotencyKey': key,
            },
          );
        } catch (e) {
          return Left(CacheFailure(
            'No se pudo guardar el traslado para sincronizar '
            '(${i} de ${params.items.length} productos guardados): $e',
          ));
        }

        final out = await _applyLocalStockChange(
          movementId: '${key}_out',
          productId: item.productId,
          product: product,
          quantity: -item.quantity,
          unitCost: 0,
          warehouseId: params.fromWarehouseId,
          type: IsarInventoryMovementType.transferOut,
          notes: params.notes ?? 'Traslado entre almacenes (sin conexión)',
          now: now,
          changesProductStock: false,
        );
        await _applyLocalStockChange(
          movementId: '${key}_in',
          productId: item.productId,
          product: product,
          quantity: item.quantity,
          unitCost: out.unitCost,
          warehouseId: params.toWarehouseId,
          type: IsarInventoryMovementType.transferIn,
          notes: params.notes ?? 'Traslado entre almacenes (sin conexión)',
          now: now,
          changesProductStock: false,
        );
        first ??= out.toEntity();
      }
      return Right(first!);
    } catch (e) {
      return Left(CacheFailure('Error al crear el traslado sin conexión: $e'));
    }
  }

  /// El servidor aplica los traslados al crearlos: no existen traslados
  /// pendientes de confirmar.
  @override
  Future<Either<Failure, InventoryMovement>> confirmTransfer(String transferId) async {
    return Left(ServerFailure(
      'Los traslados se aplican al crearlos; no requieren confirmación.',
    ));
  }

  // ==================== STATS ====================

  @override
  Future<Either<Failure, InventoryStats>> getInventoryStats(
    InventoryStatsParams params,
  ) async {
    try {
      // Contar productos únicos con lotes
      var batchQuery = _isar.isarInventoryBatchs.filter().deletedAtIsNull();

      if (params.warehouseId != null) {
        batchQuery = batchQuery.and().warehouseIdEqualTo(params.warehouseId!);
      }

      final batches = await batchQuery.findAll();
      final uniqueProductIds = batches.map((b) => b.productId).toSet();
      final totalProducts = uniqueProductIds.length;
      final totalBatches = batches.length;

      // Calcular valor total del inventario
      double totalValue = 0;
      int lowStockCount = 0;
      int expiredCount = 0;
      final now = DateTime.now();

      for (final batch in batches) {
        totalValue += batch.currentQuantity * batch.unitCost;

        if (batch.status == IsarInventoryBatchStatus.expired ||
            (batch.expiryDate != null && batch.expiryDate!.isBefore(now))) {
          expiredCount++;
        }
      }

      // Contar productos con stock bajo: stock por producto en una pasada y
      // mínimos de todos los productos en una consulta (antes: una consulta
      // por producto y un recorrido de todos los lotes por cada uno).
      final stockByProduct = <String, int>{};
      for (final batch in batches) {
        stockByProduct[batch.productId] =
            (stockByProduct[batch.productId] ?? 0) + batch.currentQuantity;
      }
      // Solo las columnas necesarias (mismo orden en todas las listas).
      // Regla única: activo, tipo producto, mínimo > 0 y stock <= mínimo
      // (los agotados cuentan). Sin lotes en el equipo se usa el stock del
      // producto.
      final productFilter = _isar.isarProducts.filter().deletedAtIsNull();
      final productIds = await productFilter.serverIdProperty().findAll();
      final minStocks = await productFilter.minStockProperty().findAll();
      final statuses = await productFilter.statusProperty().findAll();
      final types = await productFilter.typeProperty().findAll();
      final stocks = await productFilter.stockProperty().findAll();
      final n = [
        productIds.length,
        minStocks.length,
        statuses.length,
        types.length,
        stocks.length,
      ].reduce((a, b) => a < b ? a : b);
      for (var i = 0; i < n; i++) {
        final totalStock =
            stockByProduct[productIds[i]]?.toDouble() ?? stocks[i];
        if (isLowStockByRule(
          isActive: statuses[i] == IsarProductStatus.active,
          isProductType: types[i] == IsarProductType.product,
          stock: totalStock,
          minStock: minStocks[i],
        )) {
          lowStockCount++;
        }
      }

      // Obtener movimientos
      var movementQuery = _isar.isarInventoryMovements.filter().deletedAtIsNull();

      if (params.warehouseId != null) {
        movementQuery = movementQuery.and().warehouseIdEqualTo(params.warehouseId!);
      }

      if (params.startDate != null) {
        movementQuery = movementQuery.and().movementDateGreaterThan(params.startDate!);
      }

      if (params.endDate != null) {
        movementQuery = movementQuery.and().movementDateLessThan(params.endDate!);
      }

      // Conteos dentro de la base (antes se cargaban todos los movimientos).
      final totalMovements = await movementQuery.count();
      Future<int> countType(IsarInventoryMovementType type) =>
          movementQuery.and().typeEqualTo(type).count();
      final inboundCount = await countType(IsarInventoryMovementType.inbound);
      final outboundCount = await countType(IsarInventoryMovementType.outbound);
      final adjustmentCount = await countType(IsarInventoryMovementType.adjustment);
      final transferCount = await countType(IsarInventoryMovementType.transfer) +
          await countType(IsarInventoryMovementType.transferIn) +
          await countType(IsarInventoryMovementType.transferOut);

      // Movimientos de hoy
      final startOfDay = DateTime(now.year, now.month, now.day);
      final movementsToday =
          await movementQuery.and().movementDateGreaterThan(startOfDay).count();

      return Right(InventoryStats(
        totalProducts: totalProducts,
        totalBatches: totalBatches,
        totalMovements: totalMovements,
        totalValue: totalValue,
        movementsByType: {
          'inbound': inboundCount,
          'outbound': outboundCount,
          'adjustment': adjustmentCount,
          'transfer': transferCount,
          'today': movementsToday,
          'lowStock': lowStockCount,
          'expired': expiredCount,
        },
      ));
    } catch (e) {
      return Left(CacheFailure('Error loading inventory stats offline: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, Map<String, double>>> getInventoryValuation({
    String? warehouseId,
    DateTime? asOfDate,
  }) async {
    try {
      var batchQuery = _isar.isarInventoryBatchs.filter().deletedAtIsNull();

      if (warehouseId != null) {
        batchQuery = batchQuery.and().warehouseIdEqualTo(warehouseId);
      }

      // Si hay fecha, filtrar por lotes creados antes de esa fecha
      if (asOfDate != null) {
        batchQuery = batchQuery.and().entryDateLessThan(asOfDate);
      }

      final batches = await batchQuery.findAll();

      // Agrupar valoración por producto
      final valuationByProduct = <String, double>{};
      double totalValuation = 0;

      for (final batch in batches) {
        final value = batch.currentQuantity * batch.unitCost;
        valuationByProduct[batch.productId] =
            (valuationByProduct[batch.productId] ?? 0) + value;
        totalValuation += value;
      }

      // Calcular por categorías si es posible
      final valuationByCategory = <String, double>{};
      // Categoría de cada producto en una sola consulta (antes, una por producto).
      final productFilter = _isar.isarProducts.filter().deletedAtIsNull();
      final ids = await productFilter.serverIdProperty().findAll();
      final categories = await productFilter.categoryIdProperty().findAll();
      final categoryByProduct = <String, String>{
        for (var i = 0; i < ids.length && i < categories.length; i++)
          ids[i]: categories[i],
      };
      for (final productId in valuationByProduct.keys) {
        final categoryId = categoryByProduct[productId];

        if (categoryId != null) {
          valuationByCategory[categoryId] =
              (valuationByCategory[categoryId] ?? 0) +
                  valuationByProduct[productId]!;
        }
      }

      return Right({
        'totalValue': totalValuation,
        'productCount': valuationByProduct.length.toDouble(),
        'batchCount': batches.length.toDouble(),
        ...valuationByCategory,
      });
    } catch (e) {
      return Left(CacheFailure('Error calculating inventory valuation offline: ${e.toString()}'));
    }
  }

  // ==================== BATCHES ====================

  @override
  Future<Either<Failure, core.PaginatedResult<InventoryBatch>>> getBatches(
    InventoryBatchQueryParams params,
  ) async {
    try {
      // Importar IsarInventoryBatch
      var query = _isar.isarInventoryBatchs.filter().deletedAtIsNull();

      // Apply search filter
      if (params.search != null && params.search!.isNotEmpty) {
        query = query.and().group((q) => q
            .batchNumberContains(params.search!, caseSensitive: false)
            .or()
            .productNameContains(params.search!, caseSensitive: false)
            .or()
            .productSkuContains(params.search!, caseSensitive: false));
      }

      // Apply productId filter
      if (params.productId != null) {
        query = query.and().productIdEqualTo(params.productId!);
      }

      // Apply warehouseId filter
      if (params.warehouseId != null) {
        query = query.and().warehouseIdEqualTo(params.warehouseId!);
      }

      // Apply status filter
      if (params.status != null) {
        final isarStatus = _mapBatchStatus(params.status!);
        query = query.and().statusEqualTo(isarStatus);
      }

      // Vencimiento, orden y página se resuelven dentro de la base: solo se
      // cargan los lotes de la página (antes se cargaban todos, miles).
      final now = DateTime.now();
      if (params.nearExpiryOnly == true) {
        query = query
            .and()
            .expiryDateIsNotNull()
            .and()
            .expiryDateBetween(now, now.add(const Duration(days: 30)),
                includeLower: false, includeUpper: false);
      }
      if (params.expiredOnly == true) {
        query = query.and().expiryDateIsNotNull().and().expiryDateLessThan(now);
      }

      final totalItems = await query.count();
      final offset = (params.page - 1) * params.limit;
      final desc = '${params.sortOrder}'.toLowerCase() == 'desc';
      final List<IsarInventoryBatch> paginatedBatches;

      if (params.sortBy == 'expiryDate') {
        // Los lotes sin vencimiento van al final, como antes.
        final withExpiry = query.and().expiryDateIsNotNull();
        final withExpiryCount = await withExpiry.count();
        final first = offset < withExpiryCount
            ? (desc
                ? await withExpiry.sortByExpiryDateDesc().offset(offset).limit(params.limit).findAll()
                : await withExpiry.sortByExpiryDate().offset(offset).limit(params.limit).findAll())
            : <IsarInventoryBatch>[];
        final remaining = params.limit - first.length;
        final rest = remaining > 0
            ? await query
                .and()
                .expiryDateIsNull()
                .sortByCreatedAtDesc()
                .offset((offset - withExpiryCount).clamp(0, totalItems))
                .limit(remaining)
                .findAll()
            : <IsarInventoryBatch>[];
        paginatedBatches = [...first, ...rest];
      } else if (params.sortBy == 'entryDate') {
        paginatedBatches = desc
            ? await query.sortByEntryDateDesc().offset(offset).limit(params.limit).findAll()
            : await query.sortByEntryDate().offset(offset).limit(params.limit).findAll();
      } else {
        // Por defecto, los más nuevos primero.
        paginatedBatches =
            await query.sortByCreatedAtDesc().offset(offset).limit(params.limit).findAll();
      }

      // Convert to domain entities
      final batches = paginatedBatches.map((isar) => isar.toEntity()).toList();

      // Create pagination meta
      final totalPages = (totalItems / params.limit).ceil();
      final meta = PaginationMeta(
        page: params.page,
        limit: params.limit,
        totalItems: totalItems,
        totalPages: totalPages,
        hasNextPage: params.page < totalPages,
        hasPreviousPage: params.page > 1,
      );

      // Create paginated result
      final result = core.PaginatedResult(
        data: batches,
        meta: meta,
      );

      return Right(result);
    } catch (e) {
      return Left(CacheFailure('Error loading batches: ${e.toString()}'));
    }
  }

  @override
  Future<Either<Failure, InventoryBatch>> getBatchById(String id) async {
    try {
      final isarBatch = await _isar.isarInventoryBatchs
          .filter()
          .serverIdEqualTo(id)
          .and()
          .deletedAtIsNull()
          .findFirst();

      if (isarBatch == null) {
        return Left(CacheFailure('Batch not found'));
      }

      return Right(isarBatch.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error loading batch: ${e.toString()}'));
    }
  }

  /// Get expired batches
  Future<Either<Failure, List<InventoryBatch>>> getExpiredBatches({
    String? warehouseId,
  }) async {
    try {
      final now = DateTime.now();
      var query = _isar.isarInventoryBatchs
          .filter()
          .deletedAtIsNull()
          .and()
          .expiryDateIsNotNull()
          .and()
          .expiryDateLessThan(now);

      if (warehouseId != null) {
        query = query.and().warehouseIdEqualTo(warehouseId);
      }

      final isarBatches = await query.findAll();
      final batches = isarBatches.map((isar) => isar.toEntity()).toList();

      return Right(batches);
    } catch (e) {
      return Left(CacheFailure('Error loading expired batches: ${e.toString()}'));
    }
  }

  /// Get near expiry batches
  Future<Either<Failure, List<InventoryBatch>>> getNearExpiryBatches({
    String? warehouseId,
    int daysThreshold = 30,
  }) async {
    try {
      final now = DateTime.now();
      final threshold = now.add(Duration(days: daysThreshold));

      var query = _isar.isarInventoryBatchs
          .filter()
          .deletedAtIsNull()
          .and()
          .expiryDateIsNotNull()
          .and()
          .expiryDateGreaterThan(now)
          .and()
          .expiryDateLessThan(threshold);

      if (warehouseId != null) {
        query = query.and().warehouseIdEqualTo(warehouseId);
      }

      final isarBatches = await query.findAll();
      final batches = isarBatches.map((isar) => isar.toEntity()).toList();

      return Right(batches);
    } catch (e) {
      return Left(CacheFailure('Error loading near expiry batches: ${e.toString()}'));
    }
  }

  /// Get batches by product
  Future<Either<Failure, List<InventoryBatch>>> getBatchesByProduct(
    String productId, {
    String? warehouseId,
  }) async {
    try {
      var query = _isar.isarInventoryBatchs
          .filter()
          .deletedAtIsNull()
          .and()
          .productIdEqualTo(productId);

      if (warehouseId != null) {
        query = query.and().warehouseIdEqualTo(warehouseId);
      }

      final isarBatches = await query.findAll();
      final batches = isarBatches.map((isar) => isar.toEntity()).toList();

      return Right(batches);
    } catch (e) {
      return Left(CacheFailure('Error loading batches by product: ${e.toString()}'));
    }
  }

  // ==================== REPORTS ====================

  @override
  Future<Either<Failure, KardexReport>> getKardexReport(
    KardexReportParams params,
  ) async {
    return Left(ServerFailure('Kardex reports not supported offline'));
  }

  @override
  Future<Either<Failure, List<Map<String, dynamic>>>> getInventoryAging({
    String? warehouseId,
  }) async {
    return Left(ServerFailure('Aging reports not supported offline'));
  }

  // ==================== WAREHOUSES ====================

  @override
  Future<Either<Failure, List<Warehouse>>> getWarehouses() async {
    return Left(ServerFailure('Warehouse operations not supported offline'));
  }

  @override
  Future<Either<Failure, Warehouse>> createWarehouse(CreateWarehouseParams params) async {
    return Left(ServerFailure('Warehouse operations not supported offline'));
  }

  @override
  Future<Either<Failure, Warehouse>> updateWarehouse(String id, UpdateWarehouseParams params) async {
    return Left(ServerFailure('Warehouse operations not supported offline'));
  }

  @override
  Future<Either<Failure, bool>> deleteWarehouse(String id) async {
    return Left(ServerFailure('Warehouse operations not supported offline'));
  }

  @override
  Future<Either<Failure, Warehouse>> getWarehouseById(String id) async {
    return Left(ServerFailure('Warehouse operations not supported offline'));
  }

  @override
  Future<Either<Failure, bool>> checkWarehouseCodeExists(String code, {String? excludeId}) async {
    return Left(ServerFailure('Warehouse operations not supported offline'));
  }

  @override
  Future<Either<Failure, bool>> checkWarehouseHasMovements(String warehouseId) async {
    return Left(ServerFailure('Warehouse operations not supported offline'));
  }

  @override
  Future<Either<Failure, core.PaginatedResult<InventoryMovement>>> getWarehouseMovements(
    String warehouseId,
    InventoryMovementQueryParams params,
  ) async {
    return Left(ServerFailure('Warehouse operations not supported offline'));
  }

  @override
  Future<Either<Failure, int>> getActiveWarehousesCount() async {
    return Left(ServerFailure('Warehouse operations not supported offline'));
  }

  @override
  Future<Either<Failure, WarehouseStats>> getWarehouseStats(String warehouseId) async {
    return Left(ServerFailure('Warehouse operations not supported offline'));
  }

  // ==================== SYNC OPERATIONS ====================

  Future<Either<Failure, List<InventoryMovement>>> getUnsyncedMovements() async {
    try {
      final isarMovements = await _isar.isarInventoryMovements
          .filter()
          .isSyncedEqualTo(false)
          .findAll();

      final movements = isarMovements.map((isar) => isar.toEntity()).toList();
      return Right(movements);
    } catch (e) {
      return Left(CacheFailure('Error loading unsynced movements: ${e.toString()}'));
    }
  }

  Future<Either<Failure, void>> markMovementsAsSynced(List<String> movementIds) async {
    try {
      await _isar.writeTxn(() async {
        for (final id in movementIds) {
          final isarMovement = await _isar.isarInventoryMovements
              .filter()
              .serverIdEqualTo(id)
              .findFirst();

          if (isarMovement != null) {
            isarMovement.markAsSynced();
            await _isar.isarInventoryMovements.put(isarMovement);
          }
        }
      });

      return const Right(null);
    } catch (e) {
      return Left(CacheFailure('Error marking movements as synced: ${e.toString()}'));
    }
  }

  Future<Either<Failure, void>> bulkInsertMovements(List<InventoryMovement> movements) async {
    try {
      final isarMovements = movements
          .map((movement) => IsarInventoryMovement.fromEntity(movement))
          .toList();

      await _isar.writeTxn(() async {
        await _isar.isarInventoryMovements.putAll(isarMovements);
      });

      return const Right(null);
    } catch (e) {
      return Left(CacheFailure('Error bulk inserting movements: ${e.toString()}'));
    }
  }

  /// Get unsynced batches
  Future<Either<Failure, List<InventoryBatch>>> getUnsyncedBatches() async {
    try {
      final isarBatches = await _isar.isarInventoryBatchs
          .filter()
          .isSyncedEqualTo(false)
          .findAll();

      final batches = isarBatches.map((isar) => isar.toEntity()).toList();
      return Right(batches);
    } catch (e) {
      return Left(CacheFailure('Error loading unsynced batches: ${e.toString()}'));
    }
  }

  /// Mark batches as synced
  Future<Either<Failure, void>> markBatchesAsSynced(List<String> batchIds) async {
    try {
      await _isar.writeTxn(() async {
        for (final id in batchIds) {
          final isarBatch = await _isar.isarInventoryBatchs
              .filter()
              .serverIdEqualTo(id)
              .findFirst();

          if (isarBatch != null) {
            isarBatch.markAsSynced();
            await _isar.isarInventoryBatchs.put(isarBatch);
          }
        }
      });

      return const Right(null);
    } catch (e) {
      return Left(CacheFailure('Error marking batches as synced: ${e.toString()}'));
    }
  }

  /// Bulk insert batches
  Future<Either<Failure, void>> bulkInsertBatches(List<InventoryBatch> batches) async {
    try {
      final isarBatches = batches
          .map((batch) => IsarInventoryBatch.fromEntity(batch))
          .toList();

      await _isar.writeTxn(() async {
        await _isar.isarInventoryBatchs.putAll(isarBatches);
      });

      return const Right(null);
    } catch (e) {
      return Left(CacheFailure('Error bulk inserting batches: ${e.toString()}'));
    }
  }

  /// Get unsynced batch movements
  Future<Either<Failure, List<BatchMovement>>> getUnsyncedBatchMovements() async {
    try {
      final isarMovements = await _isar.isarInventoryBatchMovements
          .filter()
          .isSyncedEqualTo(false)
          .findAll();

      final movements = isarMovements.map((isar) => isar.toEntity()).toList();
      return Right(movements);
    } catch (e) {
      return Left(CacheFailure('Error loading unsynced batch movements: ${e.toString()}'));
    }
  }

  /// Mark batch movements as synced
  Future<Either<Failure, void>> markBatchMovementsAsSynced(List<String> movementIds) async {
    try {
      await _isar.writeTxn(() async {
        for (final id in movementIds) {
          final isarMovement = await _isar.isarInventoryBatchMovements
              .filter()
              .serverIdEqualTo(id)
              .findFirst();

          if (isarMovement != null) {
            isarMovement.markAsSynced();
            await _isar.isarInventoryBatchMovements.put(isarMovement);
          }
        }
      });

      return const Right(null);
    } catch (e) {
      return Left(CacheFailure('Error marking batch movements as synced: ${e.toString()}'));
    }
  }

  // ==================== HELPER METHODS ====================

  IsarInventoryMovementType _mapMovementType(InventoryMovementType type) {
    switch (type) {
      case InventoryMovementType.inbound:
        return IsarInventoryMovementType.inbound;
      case InventoryMovementType.outbound:
        return IsarInventoryMovementType.outbound;
      case InventoryMovementType.adjustment:
        return IsarInventoryMovementType.adjustment;
      case InventoryMovementType.transfer:
        return IsarInventoryMovementType.transfer;
      case InventoryMovementType.transferIn:
        return IsarInventoryMovementType.transferIn;
      case InventoryMovementType.transferOut:
        return IsarInventoryMovementType.transferOut;
    }
  }

  IsarInventoryMovementStatus _mapMovementStatus(InventoryMovementStatus status) {
    switch (status) {
      case InventoryMovementStatus.pending:
        return IsarInventoryMovementStatus.pending;
      case InventoryMovementStatus.confirmed:
        return IsarInventoryMovementStatus.confirmed;
      case InventoryMovementStatus.cancelled:
        return IsarInventoryMovementStatus.cancelled;
    }
  }

  IsarInventoryMovementReason _mapMovementReason(InventoryMovementReason reason) {
    switch (reason) {
      case InventoryMovementReason.purchase:
        return IsarInventoryMovementReason.purchase;
      case InventoryMovementReason.sale:
        return IsarInventoryMovementReason.sale;
      case InventoryMovementReason.adjustment:
        return IsarInventoryMovementReason.adjustment;
      case InventoryMovementReason.damage:
        return IsarInventoryMovementReason.damage;
      case InventoryMovementReason.loss:
        return IsarInventoryMovementReason.loss;
      case InventoryMovementReason.transfer:
        return IsarInventoryMovementReason.transfer;
      case InventoryMovementReason.return_:
        return IsarInventoryMovementReason.returnGoods;
      case InventoryMovementReason.expiration:
        return IsarInventoryMovementReason.expiration;
    }
  }

  IsarInventoryBatchStatus _mapBatchStatus(InventoryBatchStatus status) {
    switch (status) {
      case InventoryBatchStatus.active:
        return IsarInventoryBatchStatus.active;
      case InventoryBatchStatus.depleted:
        return IsarInventoryBatchStatus.depleted;
      case InventoryBatchStatus.expired:
        return IsarInventoryBatchStatus.expired;
      case InventoryBatchStatus.blocked:
        return IsarInventoryBatchStatus.blocked;
    }
  }
}
