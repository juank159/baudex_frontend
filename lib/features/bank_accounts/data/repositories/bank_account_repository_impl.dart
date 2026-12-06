// lib/features/bank_accounts/data/repositories/bank_account_repository_impl.dart
import 'package:dartz/dartz.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';
import '../../../../app/core/errors/failures.dart';
import '../../../../app/core/errors/exceptions.dart';
import '../../../../app/core/errors/server_rejection.dart';
import '../../../../app/core/network/network_info.dart';
import '../../../../app/data/local/isar_database.dart';
import '../../../../app/data/local/sync_service.dart';
import '../../../../app/data/local/sync_queue.dart';
import '../../../../app/data/local/enums/isar_enums.dart';
import '../models/isar/isar_bank_account.dart';
import '../models/isar/isar_bank_account_movement.dart';
import '../../domain/entities/bank_account.dart';
import '../../domain/entities/bank_account_movement.dart';
import '../../domain/entities/bank_account_transaction.dart';
import '../../domain/repositories/bank_account_repository.dart';
import '../datasources/bank_account_remote_datasource.dart';
import '../models/bank_account_model.dart';
import '../models/bank_account_transaction_model.dart';
import '../../../../app/data/local/local_first.dart';
import 'bank_account_offline_repository.dart';
import '../../../../app/data/local/isar_rekey.dart';

/// Implementación del repositorio de cuentas bancarias
class BankAccountRepositoryImpl implements BankAccountRepository {
  final BankAccountRemoteDataSource remoteDataSource;
  final NetworkInfo networkInfo;

  BankAccountRepositoryImpl({
    required this.remoteDataSource,
    required this.networkInfo,
  });

  // ==================== LECTURA LOCAL-FIRST ====================

  BankAccountOfflineRepository get _localBankAccounts =>
      Get.isRegistered<BankAccountOfflineRepository>() ? Get.find<BankAccountOfflineRepository>() : BankAccountOfflineRepository();

  Future<bool> _bankAccountsReady() => localCollectionReady(
      (IsarDatabase.instance.database as Isar).isarBankAccounts);

  @override
  Future<Either<Failure, List<BankAccount>>> getBankAccounts({
    BankAccountType? type,
    bool? isActive,
    bool includeInactive = false,
  }) async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<List<BankAccount>>(
      hasLocalData: () => _bankAccountsReady(),
      read: () => _localBankAccounts.getBankAccounts(type: type, isActive: isActive, includeInactive: includeInactive),
    );
    if (local != null) return local;

    if (await networkInfo.isConnected) {
      // ============ MODO ONLINE: Obtener del servidor y actualizar ISAR ============
      try {
        final accounts = await remoteDataSource.getBankAccounts(
          type: type?.value,
          isActive: isActive,
          includeInactive: includeInactive,
        );

        // ✅ Actualizar ISAR con los datos del servidor (upsert por serverId)
        try {
          final isar = IsarDatabase.instance.database;

          await isar.writeTxn(() async {
            for (final model in accounts) {
              final entity = model.toEntity();
              // Buscar registro existente por serverId
              final existing = await isar.isarBankAccounts
                  .filter()
                  .serverIdEqualTo(entity.id)
                  .findFirst();

              if (existing != null) {
                // Actualizar el registro existente manteniendo el id interno
                existing.updateFromEntity(entity);
                await isar.isarBankAccounts.put(existing);
              } else {
                // Crear nuevo registro
                final newAccount = IsarBankAccount.fromEntity(entity);
                await isar.isarBankAccounts.put(newAccount);
              }
            }
          });
        } catch (e) {
        }

        return Right(accounts.map((m) => m.toEntity()).toList());
      } on ServerException catch (e) {
        return _getBankAccountsFromIsar(type, isActive, includeInactive);
      } catch (e) {
        return _getBankAccountsFromIsar(type, isActive, includeInactive);
      }
    } else {
      // ============ MODO OFFLINE: Leer de ISAR ============
      return _getBankAccountsFromIsar(type, isActive, includeInactive);
    }
  }

  /// Helper: Obtener cuentas bancarias desde ISAR
  Future<Either<Failure, List<BankAccount>>> _getBankAccountsFromIsar(
    BankAccountType? type,
    bool? isActive,
    bool includeInactive,
  ) async {
    try {
      final isar = IsarDatabase.instance.database;

      var query = isar.isarBankAccounts.filter().deletedAtIsNull();

      if (type != null) {
        query = query.and().typeEqualTo(_mapBankAccountType(type));
      }

      if (isActive != null && !includeInactive) {
        query = query.and().isActiveEqualTo(isActive);
      }

      final isarAccounts = await query.sortBySortOrder().findAll();
      final accounts = isarAccounts.map((a) => a.toEntity()).toList();

      return Right(accounts);
    } catch (e) {
      return Left(CacheFailure('Error leyendo cuentas desde cache: $e'));
    }
  }

  @override
  Future<Either<Failure, List<BankAccount>>> getActiveBankAccounts() async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<List<BankAccount>>(
      hasLocalData: () => _bankAccountsReady(),
      read: () => _localBankAccounts.getActiveBankAccounts(),
    );
    if (local != null) return local;

    // Delegar a getBankAccounts con isActive=true
    return getBankAccounts(isActive: true, includeInactive: false);
  }

  @override
  Future<Either<Failure, BankAccount>> getBankAccountById(String id) async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<BankAccount>(
      hasLocalData: () => _bankAccountsReady(),
      read: () => _localBankAccounts.getBankAccountById(id),
    );
    if (local != null) return local;

    if (await networkInfo.isConnected) {
      // ============ MODO ONLINE: Obtener del servidor y actualizar ISAR ============
      try {
        final account = await remoteDataSource.getBankAccountById(id);

        // ✅ Actualizar ISAR con los datos del servidor
        try {
          final isar = IsarDatabase.instance.database;
          final isarAccount = IsarBankAccount.fromEntity(account.toEntity());

          await isar.writeTxn(() async {
            await isar.isarBankAccounts.putByServerId(isarAccount);
          });
        } catch (e) {
        }

        return Right(account.toEntity());
      } on ServerException catch (e) {
        // Fallback a ISAR si el servidor falla
        return _getBankAccountByIdFromIsar(id);
      } catch (e) {
        return Left(UnknownFailure('Error inesperado: $e'));
      }
    } else {
      // ============ MODO OFFLINE: Leer de ISAR ============
      return _getBankAccountByIdFromIsar(id);
    }
  }

  /// Helper: Obtener cuenta bancaria por ID desde ISAR
  Future<Either<Failure, BankAccount>> _getBankAccountByIdFromIsar(
    String id,
  ) async {
    try {
      final isar = IsarDatabase.instance.database;

      final isarAccount = await isar.isarBankAccounts
          .filter()
          .serverIdEqualTo(id)
          .and()
          .deletedAtIsNull()
          .findFirst();

      if (isarAccount == null) {
        return Left(CacheFailure('Cuenta bancaria no encontrada: $id'));
      }

      return Right(isarAccount.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error leyendo cuenta desde cache: $e'));
    }
  }

  @override
  Future<Either<Failure, BankAccount?>> getDefaultBankAccount() async {
    // local-first: lo del equipo al instante; el servidor actualiza en segundo plano.
    final local = await readLocalFirst<BankAccount?>(
      hasLocalData: () => _bankAccountsReady(),
      read: () => _localBankAccounts.getDefaultBankAccount(),
      accept: (account) => account != null,
    );
    if (local != null) return local;

    if (await networkInfo.isConnected) {
      try {
        final account = await remoteDataSource.getDefaultBankAccount();

        // ✅ Actualizar ISAR con la cuenta por defecto
        if (account != null) {
          try {
            final isar = IsarDatabase.instance.database;
            final isarAccount = IsarBankAccount.fromEntity(account.toEntity());
            await isar.writeTxn(() async {
              await isar.isarBankAccounts.putByServerId(isarAccount);
            });
          } catch (e) {
          }
        }

        return Right(account?.toEntity());
      } on ServerException catch (e) {
        // Fallback: buscar en ISAR la cuenta por defecto
        return _getDefaultFromIsar();
      } catch (e) {
        return Left(UnknownFailure('Error inesperado: $e'));
      }
    } else {
      // Modo offline: buscar en ISAR
      return _getDefaultFromIsar();
    }
  }

  /// Helper: Obtener cuenta por defecto desde ISAR
  Future<Either<Failure, BankAccount?>> _getDefaultFromIsar() async {
    try {
      final isar = IsarDatabase.instance.database;
      final defaultAccount = await isar.isarBankAccounts
          .filter()
          .isDefaultEqualTo(true)
          .and()
          .deletedAtIsNull()
          .findFirst();

      return Right(defaultAccount?.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error buscando cuenta por defecto: $e'));
    }
  }

  @override
  Future<Either<Failure, BankAccount>> createBankAccount({
    required String name,
    required BankAccountType type,
    String? bankName,
    String? accountNumber,
    String? holderName,
    String? icon,
    bool isActive = true,
    bool isDefault = false,
    int sortOrder = 0,
    String? description,
  }) async {
    if (await networkInfo.isConnected) {
      // ============ MODO ONLINE: Crear en servidor y actualizar ISAR ============
      try {
        final request = CreateBankAccountRequest(
          name: name,
          type: type.value,
          bankName: bankName,
          accountNumber: accountNumber,
          holderName: holderName,
          icon: icon,
          isActive: isActive,
          isDefault: isDefault,
          sortOrder: sortOrder,
          description: description,
        );
        final account = await remoteDataSource.createBankAccount(request);

        // ✅ Guardar en ISAR después de crear en servidor
        try {
          final isar = IsarDatabase.instance.database;
          final isarAccount = IsarBankAccount.fromEntity(account.toEntity());
          await isar.writeTxn(() async {
            await isar.isarBankAccounts.putByServerId(isarAccount);
          });
        } catch (e) {
        }

        return Right(account.toEntity());
      } on ServerException catch (e) {
        // Errores de negocio (400, 409, 422) NO deben crear offline
        final code = e.statusCode ?? 0;
        if (code == 409 || code == 400 || code == 422) {
          return Left(ServerFailure(e.message));
        }
        return _createBankAccountOffline(
          name: name,
          type: type,
          bankName: bankName,
          accountNumber: accountNumber,
          holderName: holderName,
          icon: icon,
          isActive: isActive,
          isDefault: isDefault,
          sortOrder: sortOrder,
          description: description,
        );
      } on ConnectionException catch (e) {
        return _createBankAccountOffline(
          name: name,
          type: type,
          bankName: bankName,
          accountNumber: accountNumber,
          holderName: holderName,
          icon: icon,
          isActive: isActive,
          isDefault: isDefault,
          sortOrder: sortOrder,
          description: description,
        );
      } catch (e, stackTrace) {
        return _createBankAccountOffline(
          name: name,
          type: type,
          bankName: bankName,
          accountNumber: accountNumber,
          holderName: holderName,
          icon: icon,
          isActive: isActive,
          isDefault: isDefault,
          sortOrder: sortOrder,
          description: description,
        );
      }
    } else {
      // ============ MODO OFFLINE: Crear directamente offline ============
      return _createBankAccountOffline(
        name: name,
        type: type,
        bankName: bankName,
        accountNumber: accountNumber,
        holderName: holderName,
        icon: icon,
        isActive: isActive,
        isDefault: isDefault,
        sortOrder: sortOrder,
        description: description,
      );
    }
  }

  @override
  Future<Either<Failure, BankAccount>> updateBankAccount({
    required String id,
    String? name,
    BankAccountType? type,
    String? bankName,
    String? accountNumber,
    String? holderName,
    String? icon,
    bool? isActive,
    bool? isDefault,
    int? sortOrder,
    String? description,
  }) async {
    if (!await networkInfo.isConnected) {
      // ============ MODO OFFLINE: Actualizar ISAR + Queue ============
      return _updateBankAccountOffline(
        id: id,
        name: name,
        type: type,
        bankName: bankName,
        accountNumber: accountNumber,
        holderName: holderName,
        icon: icon,
        isActive: isActive,
        isDefault: isDefault,
        sortOrder: sortOrder,
        description: description,
      );
    }

    // ============ MODO ONLINE: Actualizar en servidor + ISAR ============
    try {
      final request = UpdateBankAccountRequest(
        name: name,
        type: type?.value,
        bankName: bankName,
        accountNumber: accountNumber,
        holderName: holderName,
        icon: icon,
        isActive: isActive,
        isDefault: isDefault,
        sortOrder: sortOrder,
        description: description,
      );
      final account = await remoteDataSource.updateBankAccount(id, request);

      // ✅ Actualizar en ISAR después de actualizar en servidor.
      // putByServerId reemplaza la cuenta guardada: con `put` de un objeto
      // nuevo chocaba con el índice único de serverId, el error se tragaba
      // y la lista (que lee del equipo) seguía mostrando los datos viejos.
      try {
        final isar = IsarDatabase.instance.database;
        final isarAccount = IsarBankAccount.fromEntity(account.toEntity());
        await isar.writeTxn(() async {
          await isar.isarBankAccounts.putByServerId(isarAccount);
        });
      } catch (e) {
      }

      return Right(account.toEntity());
    } on ServerException catch (e) {
      return _updateBankAccountOffline(
        id: id,
        name: name,
        type: type,
        bankName: bankName,
        accountNumber: accountNumber,
        holderName: holderName,
        icon: icon,
        isActive: isActive,
        isDefault: isDefault,
        sortOrder: sortOrder,
        description: description,
      );
    } catch (e) {
      return _updateBankAccountOffline(
        id: id,
        name: name,
        type: type,
        bankName: bankName,
        accountNumber: accountNumber,
        holderName: holderName,
        icon: icon,
        isActive: isActive,
        isDefault: isDefault,
        sortOrder: sortOrder,
        description: description,
      );
    }
  }

  Future<Either<Failure, BankAccount>> _updateBankAccountOffline({
    required String id,
    String? name,
    BankAccountType? type,
    String? bankName,
    String? accountNumber,
    String? holderName,
    String? icon,
    bool? isActive,
    bool? isDefault,
    int? sortOrder,
    String? description,
  }) async {
    try {
      final isar = IsarDatabase.instance.database;

      // ✅ PASO 1: Actualizar en ISAR
      final isarAccount = await isar.isarBankAccounts
          .filter()
          .serverIdEqualTo(id)
          .findFirst();

      if (isarAccount == null) {
        return Left(CacheFailure('Cuenta bancaria no encontrada en ISAR: $id'));
      }

      // Actualizar campos
      if (name != null) isarAccount.name = name;
      if (type != null) isarAccount.type = _mapBankAccountType(type);
      if (bankName != null) isarAccount.bankName = bankName;
      if (accountNumber != null) isarAccount.accountNumber = accountNumber;
      if (holderName != null) isarAccount.holderName = holderName;
      if (icon != null) isarAccount.icon = icon;
      if (isActive != null) isarAccount.isActive = isActive;
      if (isDefault != null) isarAccount.isDefault = isDefault;
      if (sortOrder != null) isarAccount.sortOrder = sortOrder;
      if (description != null) isarAccount.description = description;

      isarAccount.markAsUnsynced();

      await isar.writeTxn(() async {
        await isar.isarBankAccounts.put(isarAccount);
      });

      // ✅ PASO 2: Agregar a la cola de sincronización
      final syncService = Get.find<SyncService>();
      await syncService.addOperationForCurrentUser(
        entityType: 'BankAccount',
        entityId: id,
        operationType: SyncOperationType.update,
        data: {
          if (name != null) 'name': name,
          if (type != null) 'type': type.value,
          if (bankName != null) 'bankName': bankName,
          if (accountNumber != null) 'accountNumber': accountNumber,
          if (holderName != null) 'holderName': holderName,
          if (icon != null) 'icon': icon,
          if (isActive != null) 'isActive': isActive,
          if (isDefault != null) 'isDefault': isDefault,
          if (sortOrder != null) 'sortOrder': sortOrder,
          if (description != null) 'description': description,
        },
      );

      return Right(isarAccount.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error actualizando cuenta offline: $e'));
    }
  }

  @override
  Future<Either<Failure, void>> deleteBankAccount(String id) async {
    if (await networkInfo.isConnected) {
      try {
        await remoteDataSource.deleteBankAccount(id);

        // Soft delete en ISAR después de eliminar en servidor
        try {
          final isar = IsarDatabase.instance.database;
          final isarAccount = await isar.isarBankAccounts
              .filter()
              .serverIdEqualTo(id)
              .findFirst();

          if (isarAccount != null) {
            isarAccount.softDelete();
            await isar.writeTxn(() async {
              await isar.isarBankAccounts.put(isarAccount);
            });
          }
        } catch (e) {
        }

        return const Right(null);
      } on ServerException catch (e) {
        // El servidor se negó a eliminarlo (p. ej. tiene movimientos): no se
        // elimina en este equipo ni se deja en la cola; se muestra el motivo.
        if (isDeleteRejection(e.statusCode)) {
          return Left(BusinessRuleFailure(e.message));
        }
        return _deleteBankAccountOffline(id);
      } catch (e) {
        return _deleteBankAccountOffline(id);
      }
    } else {
      // Sin conexión, marcar para eliminación offline y sincronizar después
      return _deleteBankAccountOffline(id);
    }
  }

  Future<Either<Failure, void>> _deleteBankAccountOffline(String id) async {
    try {
      // Soft delete en ISAR
      final isar = IsarDatabase.instance.database;
      final isarAccount = await isar.isarBankAccounts
          .filter()
          .serverIdEqualTo(id)
          .findFirst();

      if (isarAccount != null) {
        isarAccount.softDelete();
        await isar.writeTxn(() async {
          await isar.isarBankAccounts.put(isarAccount);
        });
      }

      // Agregar a la cola de sincronización
      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'BankAccount',
          entityId: id,
          operationType: SyncOperationType.delete,
          data: {'id': id},
          priority: 1,
        );
      } catch (e) {
      }

      return const Right(null);
    } catch (e) {
      return Left(CacheFailure('Error al eliminar cuenta bancaria offline: $e'));
    }
  }

  @override
  Future<Either<Failure, BankAccount>> setDefaultBankAccount(String id) async {
    if (!await networkInfo.isConnected) {
      return _updateFlagsOffline(id, isDefault: true);
    }

    try {
      final account = await remoteDataSource.setDefaultBankAccount(id);

      // ✅ Actualizar en ISAR después de cambiar en servidor
      try {
        final isar = IsarDatabase.instance.database;
        final isarAccount = IsarBankAccount.fromEntity(account.toEntity());
        await isar.writeTxn(() async {
          await isar.isarBankAccounts.putByServerId(isarAccount);
        });
      } catch (e) {
      }

      return Right(account.toEntity());
    } on ServerException catch (e) {
      return Left(ServerFailure(e.message));
    } catch (e) {
      return Left(UnknownFailure('Error inesperado: $e'));
    }
  }

  @override
  Future<Either<Failure, BankAccount>> toggleBankAccountActive(
    String id,
  ) async {
    if (!await networkInfo.isConnected) {
      return _updateFlagsOffline(id, toggleActive: true);
    }

    try {
      final account = await remoteDataSource.toggleBankAccountActive(id);

      // ✅ Actualizar en ISAR después de toggle en servidor
      try {
        final isar = IsarDatabase.instance.database;
        final isarAccount = IsarBankAccount.fromEntity(account.toEntity());
        await isar.writeTxn(() async {
          await isar.isarBankAccounts.putByServerId(isarAccount);
        });
      } catch (e) {
      }

      return Right(account.toEntity());
    } on ServerException catch (e) {
      return Left(ServerFailure(e.message));
    } catch (e) {
      return Left(UnknownFailure('Error inesperado: $e'));
    }
  }

  /// Cuenta principal / activar-desactivar sin conexión. Se encola como una
  /// actualización con el valor FINAL (no "cambiar"), así reintentarla da el
  /// mismo resultado; el servidor desmarca las demás al marcar la principal.
  Future<Either<Failure, BankAccount>> _updateFlagsOffline(
    String id, {
    bool isDefault = false,
    bool toggleActive = false,
  }) async {
    try {
      final isar = IsarDatabase.instance.database;
      final account =
          await isar.isarBankAccounts.filter().serverIdEqualTo(id).findFirst();
      if (account == null) {
        return Left(CacheFailure('Cuenta no encontrada en el equipo'));
      }
      final newActive = toggleActive ? !account.isActive : account.isActive;
      final data = <String, dynamic>{
        if (isDefault) 'isDefault': true,
        if (toggleActive) 'isActive': newActive,
      };

      try {
        await Get.find<SyncService>().addOperationForCurrentUser(
          entityType: 'BankAccount',
          entityId: id,
          operationType: SyncOperationType.update,
          data: data,
        );
      } catch (e) {
        return Left(CacheFailure(
          'No se pudo guardar el cambio para sincronizar. No se aplicó: $e',
        ));
      }

      await isar.writeTxn(() async {
        if (isDefault) {
          final others = await isar.isarBankAccounts
              .filter()
              .isDefaultEqualTo(true)
              .findAll();
          for (final other in others) {
            if (other.serverId == id) continue;
            other.isDefault = false;
            await isar.isarBankAccounts.put(other);
          }
          account.isDefault = true;
        }
        if (toggleActive) account.isActive = newActive;
        account.updatedAt = DateTime.now();
        account.isSynced = false;
        await isar.isarBankAccounts.put(account);
      });
      return Right(account.toEntity());
    } catch (e) {
      return Left(CacheFailure('Error al actualizar la cuenta sin conexión: $e'));
    }
  }

  @override
  Future<Either<Failure, BankAccountTransactionsResponse>>
      getBankAccountTransactions(
    String accountId, {
    String? startDate,
    String? endDate,
    int? page,
    int? limit,
    String? search,
  }) async {
    if (!await networkInfo.isConnected) {
      return Left(NetworkFailure('Sin conexión a internet'));
    }

    try {
      final response = await remoteDataSource.getBankAccountTransactions(
        accountId,
        startDate: startDate,
        endDate: endDate,
        page: page,
        limit: limit,
        search: search,
      );

      // Extraer los datos si vienen envueltos en { success: true, data: {...} }
      final data = response is Map<String, dynamic> &&
              response.containsKey('data')
          ? response['data']
          : response;

      final transactionsResponse =
          BankAccountTransactionsResponseModel.fromJson(data);
      return Right(transactionsResponse);
    } on ServerException catch (e) {
      return Left(ServerFailure(e.message));
    } catch (e) {
      return Left(UnknownFailure('Error inesperado: $e'));
    }
  }

  @override
  Future<Either<Failure, BankAccountMovementsPage>> listMovements(
    String accountId, {
    DateTime? startDate,
    DateTime? endDate,
    int page = 1,
    int limit = 50,
  }) async {
    // ============ MODO ONLINE ============
    if (await networkInfo.isConnected) {
      try {
        final result = await remoteDataSource.listMovements(
          accountId,
          startDate: startDate,
          endDate: endDate,
          page: page,
          limit: limit,
        );

        // Cachear en ISAR (upsert por serverId) para acceso offline.
        try {
          final isar = IsarDatabase.instance.database;
          await isar.writeTxn(() async {
            for (final m in result.items) {
              final existing = await isar.isarBankAccountMovements
                  .filter()
                  .serverIdEqualTo(m.id)
                  .findFirst();
              final fresh = IsarBankAccountMovement.fromEntity(m);
              if (existing != null) {
                fresh.id = existing.id;
              }
              await isar.isarBankAccountMovements.put(fresh);
            }
          });
        } catch (e) {
        }

        return Right(BankAccountMovementsPage(
          // BankAccountMovementModel extiende BankAccountMovement, asignación directa
          items: List<BankAccountMovement>.from(result.items),
          total: result.total,
          page: result.page,
          limit: result.limit,
        ));
      } on ServerException catch (e) {
        return _listMovementsFromIsar(accountId, startDate, endDate, page, limit);
      } catch (e) {
        return _listMovementsFromIsar(accountId, startDate, endDate, page, limit);
      }
    }

    // ============ MODO OFFLINE ============
    return _listMovementsFromIsar(accountId, startDate, endDate, page, limit);
  }

  Future<Either<Failure, BankAccountMovementsPage>> _listMovementsFromIsar(
    String accountId,
    DateTime? startDate,
    DateTime? endDate,
    int page,
    int limit,
  ) async {
    try {
      final isar = IsarDatabase.instance.database;
      var qb = isar.isarBankAccountMovements
          .filter()
          .bankAccountIdEqualTo(accountId)
          .deletedAtIsNull();
      if (startDate != null) {
        qb = qb.movementDateGreaterThan(startDate, include: true);
      }
      if (endDate != null) {
        qb = qb.movementDateLessThan(endDate, include: true);
      }

      final total = await qb.count();
      final items = await qb
          .sortByMovementDateDesc()
          .thenByCreatedAtDesc()
          .offset((page - 1) * limit)
          .limit(limit)
          .findAll();

      return Right(BankAccountMovementsPage(
        items: items.map((e) => e.toEntity()).toList(),
        total: total,
        page: page,
        limit: limit,
      ));
    } catch (e) {
      return Left(CacheFailure('Error leyendo movements desde ISAR: $e'));
    }
  }

  // ==================== OFFLINE CREATE METHOD ====================

  /// Crea una cuenta bancaria en modo offline cuando no hay conexión
  ///
  /// Genera un ID temporal, guarda en ISAR,
  /// y agrega la operación a la cola de sincronización
  Future<Either<Failure, BankAccount>> _createBankAccountOffline({
    required String name,
    required BankAccountType type,
    String? bankName,
    String? accountNumber,
    String? holderName,
    String? icon,
    bool isActive = true,
    bool isDefault = false,
    int sortOrder = 0,
    String? description,
  }) async {
    try {
      // Generar un ID temporal único para la cuenta offline
      final now = DateTime.now();
      final tempId = 'bank_account_offline_${now.millisecondsSinceEpoch}_${name.hashCode}';

      // Obtener organizationId del usuario actual
      String organizationId = 'offline_org';
      String? createdById;
      try {
        final authController = Get.find<dynamic>();
        if (authController.currentUser != null) {
          organizationId = authController.currentUser.organizationId ?? 'offline_org';
          createdById = authController.currentUser.id;
        }
      } catch (e) {
      }

      // Calcular sortOrder si no se proporciona
      int calculatedSortOrder = sortOrder;
      if (sortOrder == 0) {
        try {
          final isar = IsarDatabase.instance.database;
          final count = await isar.isarBankAccounts
              .filter()
              .deletedAtIsNull()
              .count();
          calculatedSortOrder = count + 1;
        } catch (e) {
          calculatedSortOrder = 1;
        }
      }

      // Si es la primera cuenta, puede ser default automáticamente
      bool shouldBeDefault = isDefault;
      if (!isDefault) {
        try {
          final isar = IsarDatabase.instance.database;
          final existingDefault = await isar.isarBankAccounts
              .filter()
              .isDefaultEqualTo(true)
              .and()
              .deletedAtIsNull()
              .findFirst();

          // Si no hay cuenta por defecto, esta será la default
          if (existingDefault == null) {
            shouldBeDefault = true;
          }
        } catch (e) {
        }
      }

      // Crear IsarBankAccount con ID temporal
      final isarAccount = IsarBankAccount.create(
        serverId: tempId,
        name: name,
        type: _mapBankAccountType(type),
        bankName: bankName,
        accountNumber: accountNumber,
        holderName: holderName,
        icon: icon,
        description: description,
        isActive: isActive,
        isDefault: shouldBeDefault,
        sortOrder: calculatedSortOrder,
        metadataJson: null,
        organizationId: organizationId,
        createdById: createdById,
        updatedById: null,
        createdAt: now,
        updatedAt: now,
        deletedAt: null,
        isSynced: false,
        lastSyncAt: null,
      );

      // Guardar en ISAR
      final isar = IsarDatabase.instance.database;
      await isar.writeTxn(() async {
        await isar.isarBankAccounts.put(isarAccount);
      });

      // Convertir a entidad domain
      final bankAccount = isarAccount.toEntity();

      // Agregar a la cola de sincronización
      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'bank_account',
          entityId: tempId,
          operationType: SyncOperationType.create,
          data: {
            'name': name,
            'type': type.value,
            if (bankName != null) 'bankName': bankName,
            if (accountNumber != null) 'accountNumber': accountNumber,
            if (holderName != null) 'holderName': holderName,
            if (icon != null) 'icon': icon,
            'isActive': isActive,
            'isDefault': shouldBeDefault,
            'sortOrder': calculatedSortOrder,
            if (description != null) 'description': description,
          },
          priority: 1, // Alta prioridad para creación
        );
      } catch (e) {
      }

      return Right(bankAccount);
    } catch (e) {
      return Left(CacheFailure('Error al crear cuenta bancaria offline: $e'));
    }
  }

  // ==================== SYNC OPERATIONS ====================

  /// Sincronizar cuentas bancarias creadas offline con el servidor
  Future<Either<Failure, List<BankAccount>>> syncOfflineBankAccounts() async {
    if (!await networkInfo.isConnected) {
      return Left(NetworkFailure('No hay conexión a internet'));
    }

    try {

      // Obtener cuentas bancarias no sincronizadas desde ISAR
      final isar = IsarDatabase.instance.database;
      final unsyncedAccounts = await isar.isarBankAccounts
          .filter()
          .isSyncedEqualTo(false)
          .and()
          .deletedAtIsNull()
          .findAll();

      if (unsyncedAccounts.isEmpty) {
        return const Right([]);
      }

      final syncedAccounts = <BankAccount>[];

      for (final isarAccount in unsyncedAccounts) {
        try {
          // Determinar si es CREATE o UPDATE basándose en el serverId
          final isCreate = isarAccount.serverId.startsWith('bank_account_offline_');

          if (isCreate) {
            // CREATE: Enviar al servidor y actualizar con ID real

            final request = CreateBankAccountRequest(
              name: isarAccount.name,
              type: _reverseMapBankAccountType(isarAccount.type),
              bankName: isarAccount.bankName,
              accountNumber: isarAccount.accountNumber,
              holderName: isarAccount.holderName,
              icon: isarAccount.icon,
              isActive: isarAccount.isActive,
              isDefault: isarAccount.isDefault,
              sortOrder: isarAccount.sortOrder,
              description: isarAccount.description,
            );

            final created = await remoteDataSource.createBankAccount(request);

            // Actualizar ISAR con el ID real del servidor
            isarAccount.serverId = created.id;
            isarAccount.markAsSynced();

            await isar.writeTxn(() async {
              await dropServerCopy(isar.isarBankAccounts, isarAccount.id, isarAccount.serverId);
              await isar.isarBankAccounts.put(isarAccount);
            });

            syncedAccounts.add(created.toEntity());
          } else {
            // UPDATE: Enviar actualización al servidor

            final request = UpdateBankAccountRequest(
              name: isarAccount.name,
              type: _reverseMapBankAccountType(isarAccount.type),
              bankName: isarAccount.bankName,
              accountNumber: isarAccount.accountNumber,
              holderName: isarAccount.holderName,
              icon: isarAccount.icon,
              isActive: isarAccount.isActive,
              isDefault: isarAccount.isDefault,
              sortOrder: isarAccount.sortOrder,
              description: isarAccount.description,
            );

            final updated = await remoteDataSource.updateBankAccount(
              isarAccount.serverId,
              request,
            );

            isarAccount.markAsSynced();

            await isar.writeTxn(() async {
              await isar.isarBankAccounts.put(isarAccount);
            });

            syncedAccounts.add(updated.toEntity());
          }
        } catch (e) {
          // Continuar con la siguiente
        }
      }

      return Right(syncedAccounts);
    } catch (e) {
      return Left(ServerFailure('Error al sincronizar cuentas bancarias offline: $e'));
    }
  }

  // ==================== HELPER METHODS ====================

  IsarBankAccountType _mapBankAccountType(BankAccountType type) {
    switch (type) {
      case BankAccountType.cash:
        return IsarBankAccountType.cash;
      case BankAccountType.savings:
        return IsarBankAccountType.savings;
      case BankAccountType.checking:
        return IsarBankAccountType.checking;
      case BankAccountType.digitalWallet:
        return IsarBankAccountType.digitalWallet;
      case BankAccountType.creditCard:
        return IsarBankAccountType.creditCard;
      case BankAccountType.debitCard:
        return IsarBankAccountType.debitCard;
      case BankAccountType.other:
        return IsarBankAccountType.other;
    }
  }

  // Reverse mapper (ISAR -> Domain)
  String _reverseMapBankAccountType(IsarBankAccountType type) {
    switch (type) {
      case IsarBankAccountType.cash:
        return BankAccountType.cash.value;
      case IsarBankAccountType.savings:
        return BankAccountType.savings.value;
      case IsarBankAccountType.checking:
        return BankAccountType.checking.value;
      case IsarBankAccountType.digitalWallet:
        return BankAccountType.digitalWallet.value;
      case IsarBankAccountType.creditCard:
        return BankAccountType.creditCard.value;
      case IsarBankAccountType.debitCard:
        return BankAccountType.debitCard.value;
      case IsarBankAccountType.other:
        return BankAccountType.other.value;
    }
  }

  // ==================== MOVEMENTS WRITE ====================

  @override
  Future<Either<Failure, BankAccountMovement>> depositManual({
    required String bankAccountId,
    required double amount,
    String? description,
    DateTime? movementDate,
  }) async {
    return _createManualMovement(
      bankAccountId: bankAccountId,
      type: BankAccountMovementType.deposit,
      amount: amount,
      description: description,
      movementDate: movementDate,
    );
  }

  @override
  Future<Either<Failure, BankAccountMovement>> withdrawManual({
    required String bankAccountId,
    required double amount,
    String? description,
    DateTime? movementDate,
  }) async {
    return _createManualMovement(
      bankAccountId: bankAccountId,
      type: BankAccountMovementType.withdrawal,
      amount: amount,
      description: description,
      movementDate: movementDate,
    );
  }

  Future<Either<Failure, BankAccountMovement>> _createManualMovement({
    required String bankAccountId,
    required BankAccountMovementType type,
    required double amount,
    String? description,
    DateTime? movementDate,
  }) async {
    if (amount <= 0) {
      return Left(ValidationFailure(['El monto debe ser mayor a cero']));
    }

    // Try online first.
    if (await networkInfo.isConnected) {
      try {
        final result = await remoteDataSource.createManualMovement(
          bankAccountId,
          type: type,
          amount: amount,
          description: description,
          movementDate: movementDate,
        );

        // Persistir en ISAR como sincronizado.
        await _persistMovementInIsar(result, isSynced: true);

        // Refrescar saldo en ISAR (server lo actualizó atómicamente).
        await _refreshAccountBalance(bankAccountId);

        return Right(result);
      } on ServerException catch (e) {
        // Fallback offline si el server falló.
        return _createMovementOffline(
          bankAccountId: bankAccountId,
          type: type,
          amount: amount,
          description: description,
          movementDate: movementDate,
        );
      } catch (e) {
        return _createMovementOffline(
          bankAccountId: bankAccountId,
          type: type,
          amount: amount,
          description: description,
          movementDate: movementDate,
        );
      }
    }

    // Sin red: solo offline.
    return _createMovementOffline(
      bankAccountId: bankAccountId,
      type: type,
      amount: amount,
      description: description,
      movementDate: movementDate,
    );
  }

  Future<Either<Failure, BankAccountMovement>> _createMovementOffline({
    required String bankAccountId,
    required BankAccountMovementType type,
    required double amount,
    String? description,
    DateTime? movementDate,
  }) async {
    try {
      final isar = IsarDatabase.instance.database;

      // Leer saldo actual y calcular nuevo saldo localmente.
      final account = await isar.isarBankAccounts
          .filter()
          .serverIdEqualTo(bankAccountId)
          .findFirst();
      if (account == null) {
        return Left(CacheFailure('Cuenta bancaria no encontrada en local'));
      }

      // Validar overdraft local para retiros.
      final isOutflow = !type.isInflow;
      if (isOutflow && account.currentBalance < amount) {
        return Left(ValidationFailure([
          'Saldo insuficiente. Saldo actual: \$${account.currentBalance.toStringAsFixed(2)}',
        ]));
      }
      final newBalance =
          isOutflow ? account.currentBalance - amount : account.currentBalance + amount;

      final now = DateTime.now();
      final tempId =
          'bank_movement_offline_${now.millisecondsSinceEpoch}_${bankAccountId.hashCode}';
      final orgId = account.organizationId;

      final movement = BankAccountMovement(
        id: tempId,
        bankAccountId: bankAccountId,
        type: type,
        amount: amount,
        balanceAfter: newBalance,
        movementDate: movementDate ?? now,
        description: description,
        organizationId: orgId,
        createdAt: now,
        updatedAt: now,
      );

      // Persistir movement + actualizar saldo en cuenta (atómico en ISAR).
      await isar.writeTxn(() async {
        final isarMovement = IsarBankAccountMovement.fromEntity(movement);
        isarMovement.isSynced = false;
        await isar.isarBankAccountMovements.put(isarMovement);
        account.currentBalance = newBalance;
        account.markAsUnsynced();
        await isar.isarBankAccounts.put(account);
      });

      // Encolar sync op.
      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'BankAccountMovement',
          entityId: tempId,
          operationType: SyncOperationType.create,
          data: {
            'bankAccountId': bankAccountId,
            'type': type.value,
            'amount': amount,
            if (description != null) 'description': description,
            if (movementDate != null)
              'movementDate': movementDate.toIso8601String(),
          },
        );
      } catch (e) {
      }

      return Right(movement);
    } catch (e) {
      return Left(CacheFailure('Error creando movimiento offline: $e'));
    }
  }

  Future<void> _persistMovementInIsar(
    BankAccountMovement m, {
    required bool isSynced,
  }) async {
    try {
      final isar = IsarDatabase.instance.database;
      await isar.writeTxn(() async {
        final existing = await isar.isarBankAccountMovements
            .filter()
            .serverIdEqualTo(m.id)
            .findFirst();
        final fresh = IsarBankAccountMovement.fromEntity(m);
        fresh.isSynced = isSynced;
        if (existing != null) fresh.id = existing.id;
        await isar.isarBankAccountMovements.put(fresh);
      });
    } catch (e) {
    }
  }

  /// Refresca el saldo de una cuenta en ISAR consultando al server.
  /// Útil tras un movement online: el server ya actualizó el saldo, hay
  /// que reflejarlo en cache local.
  Future<void> _refreshAccountBalance(String bankAccountId) async {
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
    }
  }

  @override
  Future<Either<Failure, List<BankAccountMovement>>> transferBetweenAccounts({
    required String fromAccountId,
    required String toAccountId,
    required double amount,
    String? description,
    DateTime? movementDate,
  }) async {
    if (amount <= 0) {
      return Left(ValidationFailure(['El monto debe ser mayor a cero']));
    }
    if (fromAccountId == toAccountId) {
      return Left(ValidationFailure(['No se puede transferir a la misma cuenta']));
    }

    if (await networkInfo.isConnected) {
      try {
        final result = await remoteDataSource.transferBetweenAccounts(
          fromAccountId: fromAccountId,
          toAccountId: toAccountId,
          amount: amount,
          description: description,
          movementDate: movementDate,
        );
        // Persist los 2 movements + refrescar ambos saldos.
        for (final m in result) {
          await _persistMovementInIsar(m, isSynced: true);
        }
        await _refreshAccountBalance(fromAccountId);
        await _refreshAccountBalance(toAccountId);
        return Right(List<BankAccountMovement>.from(result));
      } on ServerException catch (e) {
        return _createTransferOffline(
          fromAccountId: fromAccountId,
          toAccountId: toAccountId,
          amount: amount,
          description: description,
          movementDate: movementDate,
        );
      } catch (e) {
        return _createTransferOffline(
          fromAccountId: fromAccountId,
          toAccountId: toAccountId,
          amount: amount,
          description: description,
          movementDate: movementDate,
        );
      }
    }

    return _createTransferOffline(
      fromAccountId: fromAccountId,
      toAccountId: toAccountId,
      amount: amount,
      description: description,
      movementDate: movementDate,
    );
  }

  Future<Either<Failure, List<BankAccountMovement>>> _createTransferOffline({
    required String fromAccountId,
    required String toAccountId,
    required double amount,
    String? description,
    DateTime? movementDate,
  }) async {
    try {
      final isar = IsarDatabase.instance.database;
      final fromAccount = await isar.isarBankAccounts
          .filter()
          .serverIdEqualTo(fromAccountId)
          .findFirst();
      final toAccount = await isar.isarBankAccounts
          .filter()
          .serverIdEqualTo(toAccountId)
          .findFirst();
      if (fromAccount == null || toAccount == null) {
        return Left(CacheFailure('Cuenta origen o destino no encontrada'));
      }
      if (fromAccount.currentBalance < amount) {
        return Left(ValidationFailure([
          'Saldo insuficiente en "${fromAccount.name}". '
              'Saldo: \$${fromAccount.currentBalance.toStringAsFixed(2)}',
        ]));
      }

      final now = DateTime.now();
      final tempOutId =
          'bank_movement_offline_out_${now.millisecondsSinceEpoch}_${fromAccountId.hashCode}';
      final tempInId =
          'bank_movement_offline_in_${now.millisecondsSinceEpoch}_${toAccountId.hashCode}';
      final orgId = fromAccount.organizationId;

      final newFromBalance = fromAccount.currentBalance - amount;
      final newToBalance = toAccount.currentBalance + amount;

      final outMovement = BankAccountMovement(
        id: tempOutId,
        bankAccountId: fromAccountId,
        type: BankAccountMovementType.transferOut,
        amount: amount,
        balanceAfter: newFromBalance,
        movementDate: movementDate ?? now,
        description: description ?? 'Transferencia entre cuentas (salida)',
        counterpartyAccountId: toAccountId,
        counterpartyMovementId: tempInId,
        organizationId: orgId,
        createdAt: now,
        updatedAt: now,
      );
      final inMovement = BankAccountMovement(
        id: tempInId,
        bankAccountId: toAccountId,
        type: BankAccountMovementType.transferIn,
        amount: amount,
        balanceAfter: newToBalance,
        movementDate: movementDate ?? now,
        description: description ?? 'Transferencia entre cuentas (entrada)',
        counterpartyAccountId: fromAccountId,
        counterpartyMovementId: tempOutId,
        organizationId: orgId,
        createdAt: now,
        updatedAt: now,
      );

      await isar.writeTxn(() async {
        await isar.isarBankAccountMovements
            .put(IsarBankAccountMovement.fromEntity(outMovement)..isSynced = false);
        await isar.isarBankAccountMovements
            .put(IsarBankAccountMovement.fromEntity(inMovement)..isSynced = false);
        fromAccount.currentBalance = newFromBalance;
        fromAccount.markAsUnsynced();
        await isar.isarBankAccounts.put(fromAccount);
        toAccount.currentBalance = newToBalance;
        toAccount.markAsUnsynced();
        await isar.isarBankAccounts.put(toAccount);
      });

      // Una sola sync op compuesta — el handler del backend recibe ambos
      // accountIds y dispara `transferBetweenAccounts`.
      try {
        final syncService = Get.find<SyncService>();
        await syncService.addOperationForCurrentUser(
          entityType: 'BankAccountTransfer',
          entityId: tempOutId,
          operationType: SyncOperationType.create,
          data: {
            'fromAccountId': fromAccountId,
            'toAccountId': toAccountId,
            'amount': amount,
            if (description != null) 'description': description,
            if (movementDate != null)
              'movementDate': movementDate.toIso8601String(),
            'tempOutId': tempOutId,
            'tempInId': tempInId,
          },
        );
      } catch (e) {
      }

      return Right([outMovement, inMovement]);
    } catch (e) {
      return Left(CacheFailure('Error creando transferencia offline: $e'));
    }
  }
}
