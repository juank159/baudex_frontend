// ignore_for_file: must_call_super
// Farmacia, "Dar de baja" de un lote vencido: el ajuste descuenta de ESE
// lote (no del que entró primero), en el equipo y en el cuerpo que va al
// servidor, con y sin internet. El ajuste normal queda exactamente igual.
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:baudex_desktop/app/core/errors/exceptions.dart';
import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/services/tenant_datetime_service.dart';
import 'package:baudex_desktop/app/data/local/enums/isar_enums.dart';
import 'package:baudex_desktop/app/data/local/isar_database.dart';
import 'package:baudex_desktop/app/data/local/sync_failure_policy.dart';
import 'package:baudex_desktop/app/data/local/sync_queue.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/auth/domain/entities/user.dart';
import 'package:baudex_desktop/features/inventory/data/datasources/inventory_remote_datasource.dart';
import 'package:baudex_desktop/features/inventory/data/inventory_adjustment_payload.dart';
import 'package:baudex_desktop/features/inventory/data/models/inventory_movement_model.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch_movement.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_movement.dart';
import 'package:baudex_desktop/features/inventory/data/repositories/inventory_offline_repository.dart';
import 'package:baudex_desktop/features/inventory/domain/entities/inventory_balance.dart';
import 'package:baudex_desktop/features/inventory/domain/entities/inventory_movement.dart';
import 'package:baudex_desktop/features/inventory/domain/entities/warehouse.dart';
import 'package:baudex_desktop/features/inventory/domain/rules/pharmacy_expiry_rows.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/create_stock_adjustment_usecase.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/get_inventory_balance_by_product_usecase.dart';
import 'package:baudex_desktop/features/inventory/domain/usecases/get_warehouses_usecase.dart';
import 'package:baudex_desktop/features/inventory/presentation/controllers/inventory_adjustments_controller.dart';
import 'package:baudex_desktop/features/inventory/presentation/pharmacy_write_off.dart';
import 'package:baudex_desktop/features/inventory/presentation/screens/inventory_adjustments_screen.dart';
import 'package:baudex_desktop/features/inventory/presentation/widgets/adjust_admin_only_notice.dart';
import 'package:baudex_desktop/features/products/data/datasources/product_remote_datasource.dart';
import 'package:baudex_desktop/features/products/data/models/isar/isar_product.dart';
import 'package:baudex_desktop/features/products/data/models/product_model.dart';
import 'package:baudex_desktop/features/products/domain/entities/product.dart';
import 'package:baudex_desktop/features/products/domain/usecases/search_products_usecase.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';
import 'package:timezone/data/latest.dart' as tzdata;

import '../../../helpers/session_role.dart';
import '../pharmacy/pharmacy_profile_helper.dart';

const _good = '11111111-1111-4111-8111-111111111111';
const _expired = '22222222-2222-4222-8222-222222222222';

class _Create extends Mock implements CreateStockAdjustmentUseCase {}

class _Balance extends Mock implements GetInventoryBalanceByProductUseCase {}

class _Search extends Mock implements SearchProductsUseCase {}

class _Warehouses extends Mock implements GetWarehousesUseCase {}

class _FakeSearchParams extends Fake implements SearchProductsParams {}

class _Movement extends Mock implements InventoryMovement {}

class _UiSync extends GetxService with Mock implements SyncService {
  @override
  Future<void> onInit() async {}
  @override
  bool get isOnline => true;
  @override
  int get permanentlyFailedCount => 0;
  @override
  SyncState get syncState => SyncState.idle;
  @override
  int get pendingOperationsCount => 0;
  @override
  DateTime? get lastSyncTime => DateTime(2026, 12, 4, 9);
}

class _QueueSync extends SyncService {
  _QueueSync() : super(null);
  final ops = <({String entityType, String entityId, Map<String, dynamic> data})>[];

  @override
  Future<void> onInit() async {}

  @override
  Future<void> addOperationForCurrentUser({
    required String entityType,
    required String entityId,
    required SyncOperationType operationType,
    required Map<String, dynamic> data,
    int priority = 0,
  }) async {
    ops.add((entityType: entityType, entityId: entityId, data: data));
  }
}

class _Db implements IsarDatabase {
  _Db(this.database);
  @override
  final Isar database;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MovementModel extends Mock implements InventoryMovementModel {}

/// Servidor de mentira: guarda los cuerpos y responde bien o con [error].
class _Remote extends Mock implements InventoryRemoteDataSource {
  Object? error;
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<InventoryMovementModel> createStockAdjustment(
    Map<String, dynamic> request,
  ) async {
    bodies.add(request);
    if (error != null) throw error!;
    return _MovementModel();
  }

  @override
  Future<List<Map<String, dynamic>>> getBatches({
    String? productId,
    String? warehouseId,
    String? status,
    String? search,
    bool? activeOnly,
    bool? expiredOnly,
    bool? nearExpiryOnly,
    String? sortBy,
    String? sortOrder,
    int page = 1,
    int limit = 20,
  }) async =>
      throw Exception('sin lotes del servidor');
}

class _ServerProduct extends Mock implements ProductModel {
  @override
  double get stock => 15;
}

class _ProductRemote extends Mock implements ProductRemoteDataSource {
  @override
  Future<ProductModel> getProductById(String id) async => _ServerProduct();
}

PharmacyExpiryRow _row({String batchId = _expired, double units = 5}) =>
    PharmacyExpiryRow(
      batchId: batchId,
      productId: 'med',
      productName: 'Acetaminofén 500 mg',
      sku: 'SKU-med',
      supplierLotNumber: 'L-VENC',
      batchNumber: 'BATCH-2',
      expirationDate: DateTime(2026, 11, 30),
      status: 'active',
      originalQuantity: 5,
      currentQuantity: units,
      entryDate: DateTime(2026, 2, 1),
      warehouseId: 'w1',
    );

void main() {
  setUpAll(() async {
    tzdata.initializeTimeZones();
    registerFallbackValue(_FakeSearchParams());
    registerFallbackValue(<String, dynamic>{});
    final lib = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/'
        'isar_flutter_libs-3.1.0+1/macos/libisar.dylib';
    await Isar.initializeIsarCore(libraries: {Abi.current(): lib});
  });

  // ──────────────────── REGLA PURA ────────────────────
  group('regla de la baja de un lote', () {
    test('"Dar de baja" entrega el lote, su vencimiento y sus unidades', () {
      final lot = BatchWriteOff.fromArguments(pharmacyWriteOffArguments(_row()))!;
      expect(lot.batchId, _expired);
      expect(lot.lotLabel, 'L-VENC');
      expect(lot.expirationDate, DateTime(2026, 11, 30));
      expect(lot.units, 5);
      expect(lot.note(), 'Baja de lote vencido L-VENC (vencía 30/11/2026)');
      expect(lot.note('  se rompió la caja '),
          'Baja de lote vencido L-VENC (vencía 30/11/2026). se rompió la caja');
    });

    test('no deja pasar de las unidades del lote', () {
      final lot = BatchWriteOff.fromArguments(pharmacyWriteOffArguments(_row()))!;
      expect(lot.amountError(5), isNull);
      expect(lot.amountError(6), 'El lote L-VENC solo tiene 5 unidades.');
      // Aunque el producto tenga 15, el tope es el lote.
      final plan = StockAdjustmentPlan(
        current: 15,
        mode: StockAdjustMode.subtract,
        amount: 6,
        writeOff: lot,
      );
      expect(plan.error, 'El lote L-VENC solo tiene 5 unidades.');
      expect(plan.isReady, isFalse);
      expect(
        StockAdjustmentPlan(
          current: 15, mode: StockAdjustMode.subtract, amount: 5, writeOff: lot,
        ).buttonText,
        'Dar de baja 5 unidades',
      );
    });

    test('sin lote en los argumentos no hay baja (todos los demás accesos)', () {
      expect(BatchWriteOff.fromArguments(const {}), isNull);
      expect(
        BatchWriteOff.fromArguments(const {kAdjustPreselectProductId: 'med'}),
        isNull,
      );
    });

    test('un lote que no ha subido (id temporal) no se da de baja por lote', () {
      expect(isServerBatchId(_expired), isTrue);
      expect(isServerBatchId('batch_offline_adjustment_offline_17'), isFalse);
      expect(isServerBatchId('OFFLINE-1764'), isFalse);
    });

    test('cuerpo del ajuste NORMAL: idéntico al de antes, sin batchId', () {
      final request = {
        'productId': 'med',
        'adjustmentQuantity': -5,
        'warehouseId': 'w1',
        'notes': null,
        'movementDate': '2026-12-04T10:00:00.000',
        'unitCost': 0.0,
        'reason': 'adjustment',
        'idempotencyKey': 'k1',
      };
      expect(jsonEncode(relativeAdjustmentPayload(request)), jsonEncode({
        'productId': 'med',
        'adjustmentQuantity': -5,
        'warehouseId': 'w1',
        'movementDate': '2026-12-04T10:00:00.000',
        'unitCost': 0.0,
        'idempotencyKey': 'k1',
      }));
    });

    test('batchId solo pasa en un ajuste negativo', () {
      Map<String, dynamic> body(int qty, Object? batchId) =>
          relativeAdjustmentPayload({
            'productId': 'med',
            'adjustmentQuantity': qty,
            'batchId': batchId,
          });
      expect(body(-5, _expired)['batchId'], _expired);
      expect(body(5, _expired).containsKey('batchId'), isFalse);
      expect(body(-5, null).containsKey('batchId'), isFalse);
      expect(body(-5, '').containsKey('batchId'), isFalse);
    });

    test('motivo del rechazo, dicho para la persona', () {
      expect(
        writeOffRejectionReason(
            'Exception: Error 400: El lote L-VENC solo tiene 3 unidades'),
        'El lote L-VENC solo tiene 3 unidades',
      );
      expect(
        writeOffRejectionReason(
            'Solicitud incorrecta: El lote L-404 solo tiene 3 unidades'),
        'El lote L-404 solo tiene 3 unidades',
      );
      expect(
        writeOffRejectionReason('Exception: Error 404: Lote no encontrado'),
        contains('ya no tiene ese lote'),
      );
      expect(
        writeOffFailureMessage('Error al crear ajuste de stock: '
            'Solicitud incorrecta: El lote L-VENC solo tiene 3 unidades'),
        'El lote L-VENC solo tiene 3 unidades',
      );
    });
  });

  // ──────────────────── EQUIPO (ISAR) Y COLA ────────────────────
  group('en el equipo y en la cola', () {
    late Isar isar;
    late InventoryOfflineRepository repo;
    late _QueueSync queue;
    late _Remote remote;

    IsarInventoryBatch batch(String id, String lot, int qty, DateTime entry,
            {DateTime? expires}) =>
        IsarInventoryBatch.create(
          serverId: id,
          productId: 'med',
          productName: 'Acetaminofén 500 mg',
          productSku: 'SKU-med',
          batchNumber: 'BATCH-$lot',
          originalQuantity: qty,
          currentQuantity: qty,
          consumedQuantity: 0,
          unitCost: 100,
          totalCost: qty * 100,
          entryDate: entry,
          status: IsarInventoryBatchStatus.active,
          warehouseId: 'w1',
          createdAt: entry,
          updatedAt: entry,
          isSynced: true,
        )
          ..supplierLotNumber = lot
          ..expiryDate = expires;

    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('isar_write_off');
      isar = await Isar.open([
        IsarProductSchema,
        IsarInventoryBatchSchema,
        IsarInventoryMovementSchema,
        IsarInventoryBatchMovementSchema,
      ], directory: dir.path);
      IsarDatabase.debugSetDatabase(isar);
      Get.testMode = true;
      queue = _QueueSync();
      Get.put<SyncService>(queue);
      remote = _Remote();
      Get.put<InventoryRemoteDataSource>(remote);
      Get.put<ProductRemoteDataSource>(_ProductRemote());
      repo = InventoryOfflineRepository(database: _Db(isar));
      await isar.writeTxn(() async {
        await isar.isarProducts.put(IsarProduct.create(
          serverId: 'med', name: 'Acetaminofén 500 mg', sku: 'SKU-med',
          type: IsarProductType.product, status: IsarProductStatus.active,
          stock: 15, minStock: 0, categoryId: 'c',
          createdAt: DateTime(2026), updatedAt: DateTime(2026), isSynced: true,
          taxCategory: IsarTaxCategory.noGravado, taxRate: 0, isTaxable: false,
          hasRetention: false));
        await isar.isarInventoryBatchs.putAll([
          // El bueno entró PRIMERO; el vencido, después.
          batch(_good, 'L-BUENO', 10, DateTime(2026, 1, 1),
              expires: DateTime(2028, 1, 31)),
          batch(_expired, 'L-VENC', 5, DateTime(2026, 2, 1),
              expires: DateTime(2026, 11, 30)),
        ]);
      });
    });

    tearDown(() async {
      Get.reset();
      await isar.close(deleteFromDisk: true);
      IsarDatabase.debugSetDatabase(null);
    });

    Future<IsarInventoryBatch> lot(String id) async =>
        (await isar.isarInventoryBatchs.filter().serverIdEqualTo(id).findFirst())!;
    Future<double> stock() async =>
        (await isar.isarProducts.filter().serverIdEqualTo('med').findFirst())!
            .stock;

    Map<String, dynamic> writeOffRequest(int units) => {
          'productId': 'med',
          'adjustmentQuantity': -units,
          'warehouseId': 'w1',
          'notes': 'Baja de lote vencido L-VENC (vencía 30/11/2026)',
          'movementDate': '2026-12-04T10:00:00.000',
          'unitCost': 0.0,
          'batchId': _expired,
        };

    SyncOperation queued() {
      final op = queue.ops.last;
      return SyncOperation.create(
        entityType: op.entityType,
        entityId: op.entityId,
        operationType: SyncOperationType.create,
        payload: jsonEncode(op.data),
        organizationId: 'org-1',
      );
    }

    test('sin internet: dar de baja 5 deja el bueno intacto y el vencido en 0',
        () async {
      final result = await repo.createStockAdjustment(writeOffRequest(5));

      expect(result.isRight(), isTrue);
      expect((await lot(_good)).currentQuantity, 10, reason: 'el bueno no se toca');
      final expired = await lot(_expired);
      expect(expired.currentQuantity, 0);
      expect(expired.status, IsarInventoryBatchStatus.depleted);
      expect(await stock(), 10);

      // La operación en cola conserva el lote y la nota.
      final data = queue.ops.single.data;
      expect(queue.ops.single.entityType, 'InventoryAdjustment');
      expect(data['batchId'], _expired);
      expect(data['adjustmentQuantity'], -5);
      expect(data['notes'], 'Baja de lote vencido L-VENC (vencía 30/11/2026)');
    });

    test('al volver internet sube UNA vez con el batchId', () async {
      await repo.createStockAdjustment(writeOffRequest(5));
      final sync = SyncService(null)
        ..debugOnInventoryRejectedNotice = (t, m) => fail('no debe avisar: $t');

      await sync.debugSyncInventoryStockOperation(queued());

      expect(remote.bodies, hasLength(1));
      final body = remote.bodies.single;
      expect(body['batchId'], _expired);
      expect(body['adjustmentQuantity'], -5);
      expect(body['productId'], 'med');
      expect(body['idempotencyKey'], startsWith('adjustment_offline_'));
      expect(body.keys.toSet(), {
        'productId', 'adjustmentQuantity', 'warehouseId', 'notes',
        'movementDate', 'unitCost', 'idempotencyKey', 'batchId',
      });
      // El lote sigue en 0 y el bueno intacto.
      expect((await lot(_expired)).currentQuantity, 0);
      expect((await lot(_good)).currentQuantity, 10);
    });

    test('más unidades de las que tiene el lote: no se aplica ni se encola',
        () async {
      final result = await repo.createStockAdjustment(writeOffRequest(6));

      expect(result.isLeft(), isTrue);
      expect(result.fold((f) => f.message, (_) => ''),
          'El lote L-VENC solo tiene 5 unidades');
      expect((await lot(_expired)).currentQuantity, 5);
      expect((await lot(_good)).currentQuantity, 10);
      expect(await stock(), 15);
      expect(queue.ops, isEmpty);
    });

    test('baja parcial: sale solo de ese lote', () async {
      await repo.createStockAdjustment(writeOffRequest(2));
      final expired = await lot(_expired);
      expect(expired.currentQuantity, 3);
      expect(expired.status, IsarInventoryBatchStatus.active);
      expect((await lot(_good)).currentQuantity, 10);
    });

    test('el servidor rechaza por cantidad (400): el lote vuelve a como estaba '
        'y se avisa claro', () async {
      await repo.createStockAdjustment(writeOffRequest(5));
      expect((await lot(_expired)).currentQuantity, 0);
      remote.error =
          Exception('Error 400: El lote L-VENC solo tiene 3 unidades');
      final notices = <String>[];
      final sync = SyncService(null)
        ..debugOnInventoryRejectedNotice = (t, m) => notices.add('$t|$m');

      // Termina sin lanzar: no se reintenta.
      await sync.debugSyncInventoryStockOperation(queued());

      final expired = await lot(_expired);
      expect(expired.currentQuantity, 5);
      expect(expired.status, IsarInventoryBatchStatus.active);
      expect((await lot(_good)).currentQuantity, 10);
      expect(await stock(), 15);
      expect(
        await isar.isarInventoryMovements.count(),
        0,
        reason: 'el movimiento temporal se quita',
      );
      expect(notices, hasLength(1));
      expect(notices.single, startsWith('La baja del lote NO se aplicó|'));
      expect(notices.single, contains('El lote L-VENC solo tiene 3 unidades'));
      expect(notices.single, isNot(contains('Solicitud incorrecta')));
      expect(notices.single, isNot(contains('Error 400')));
    });

    test('el servidor no tiene el lote (404): se revierte y se avisa', () async {
      await repo.createStockAdjustment(writeOffRequest(5));
      remote.error =
          const ServerException('No encontrado: Lote no encontrado', statusCode: 404);
      final notices = <String>[];
      final sync = SyncService(null)
        ..debugOnInventoryRejectedNotice = (t, m) => notices.add(m);

      await sync.debugSyncInventoryStockOperation(queued());

      expect((await lot(_expired)).currentQuantity, 5);
      expect(await stock(), 15);
      expect(notices.single, contains('ya no tiene ese lote'));
    });

    test('sin red al subir: se conserva en la cola y en el equipo', () async {
      await repo.createStockAdjustment(writeOffRequest(5));
      remote.error = const ConnectionException('Sin conexión');
      final sync = SyncService(null)
        ..debugOnInventoryRejectedNotice = (t, m) => fail('no debe avisar');

      await expectLater(
        sync.debugSyncInventoryStockOperation(queued()),
        throwsA(isA<ConnectionException>()),
      );
      expect((await lot(_expired)).currentQuantity, 0);
    });

    test('ajuste NORMAL (sin lote): por orden de entrada y sin batchId, como '
        'antes', () async {
      final result = await repo.createStockAdjustment({
        'productId': 'med', 'adjustmentQuantity': -5, 'warehouseId': 'w1',
        'notes': 'Conteo físico', 'movementDate': '2026-12-04T10:00:00.000',
        'unitCost': 0.0, 'idempotencyKey': 'k-normal',
      });
      expect(result.isRight(), isTrue);
      expect((await lot(_good)).currentQuantity, 5, reason: 'entró primero');
      expect((await lot(_expired)).currentQuantity, 5);
      expect(jsonEncode(queue.ops.single.data), jsonEncode({
        'productId': 'med', 'adjustmentQuantity': -5, 'warehouseId': 'w1',
        'notes': 'Conteo físico', 'movementDate': '2026-12-04T10:00:00.000',
        'unitCost': 0.0, 'idempotencyKey': 'k-normal',
      }));

      await SyncService(null).debugSyncInventoryStockOperation(queued());
      expect(jsonEncode(remote.bodies.single), jsonEncode(queue.ops.single.data));
    });

    test('con internet (el servidor ya lo aplicó) y sin poder leer sus lotes: '
        'el equipo descuenta de ese lote', () async {
      await repo.reflectServerAdjustments(
        'med',
        [(quantity: -5, warehouseId: 'w1')],
        batchId: _expired,
      );
      expect((await lot(_expired)).currentQuantity, 0);
      expect((await lot(_expired)).status, IsarInventoryBatchStatus.depleted);
      expect((await lot(_good)).currentQuantity, 10);
      expect(await stock(), 10);
    });
  });

  // ──────────────────── CONTROLADOR Y PANTALLA ────────────────────
  group('pantalla de ajuste abierta desde "Dar de baja"', () {
    const warehouse = Warehouse(
      id: 'w1', name: 'Bodega Principal', code: 'B1',
      isActive: true, isMainWarehouse: true,
    );
    final product = Product(
      id: 'med',
      name: 'Acetaminofén 500 mg',
      sku: 'SKU-med',
      type: ProductType.product,
      status: ProductStatus.active,
      stock: 15,
      minStock: 0,
      unit: 'und',
      categoryId: 'c',
      createdById: 'u',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    final args = pharmacyWriteOffArguments(_row());

    late _Create create;
    late List<Map<String, dynamic>> sent;

    setUp(() {
      Get.testMode = true;
      Get.put(TenantDateTimeService());
      Get.put<SyncService>(_UiSync());
      sent = [];
    });
    tearDown(Get.reset);

    InventoryAdjustmentsController build({Failure? failure}) {
      final warehouses = _Warehouses();
      when(() => warehouses()).thenAnswer((_) async => const Right([warehouse]));
      final balance = _Balance();
      when(() => balance(any(), warehouseId: any(named: 'warehouseId')))
          .thenAnswer((_) async => Right(InventoryBalance(
                productId: 'med',
                productName: 'Acetaminofén 500 mg',
                productSku: 'SKU-med',
                categoryName: 'Medicamentos',
                totalQuantity: 15,
                reservedQuantity: 0,
                minStock: 0,
                averageCost: 100,
                totalValue: 1500,
                isLowStock: false,
                isOutOfStock: false,
                warehouseId: 'w1',
                lastUpdated: DateTime(2026, 12, 4),
              )));
      final search = _Search();
      when(() => search(any()))
          .thenAnswer((_) async => Right<Failure, List<Product>>([product]));
      create = _Create();
      when(() => create(any())).thenAnswer((invocation) async {
        sent.add(Map<String, dynamic>.from(
            invocation.positionalArguments.first as Map));
        if (failure != null) return Left(failure);
        return Right(_Movement());
      });
      return Get.put(InventoryAdjustmentsController(
        createStockAdjustmentUseCase: create,
        getInventoryBalanceByProductUseCase: balance,
        searchProductsUseCase: search,
        getWarehousesUseCase: warehouses,
      ));
    }

    Future<InventoryAdjustmentsController> open(
      WidgetTester tester, {
      Map<String, String>? arguments,
      Size size = const Size(1280, 900),
      Failure? failure,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = build(failure: failure);
      await tester.pumpWidget(const GetMaterialApp(
        debugShowCheckedModeBanner: false,
        home: InventoryAdjustmentsScreen(),
      ));
      await tester.pump();
      if (arguments != null) await c.applyPreselection(arguments);
      await tester.pump(const Duration(milliseconds: 400));
      return c;
    }

    bool submitEnabled(WidgetTester tester) => tester
        .widget<ButtonStyleButton>(find.byKey(const ValueKey('adjust-submit')))
        .enabled;

    testWidgets('farmacia + administrador: muestra el lote, solo resta, propone '
        'las unidades del lote y el cuerpo lleva batchId y la nota',
        (tester) async {
      useBusinessProfile('pharmacy');
      putSessionRole(UserRole.admin);
      final c = await open(tester, arguments: args);

      expect(find.byKey(const ValueKey('adjust-write-off-lot')), findsOneWidget);
      expect(find.text('Vas a dar de baja este lote vencido'), findsOneWidget);
      expect(find.textContaining('L-VENC', findRichText: true), findsWidgets);
      expect(find.textContaining('30/11/2026', findRichText: true), findsWidgets);
      expect(find.textContaining('5 unidades', findRichText: true), findsWidgets);
      // Solo se resta: no hay opciones de sumar ni de cantidad exacta.
      expect(find.byKey(const ValueKey('adjust-mode-add')), findsNothing);
      expect(find.byKey(const ValueKey('adjust-mode-exact')), findsNothing);
      expect(c.mode.value, StockAdjustMode.subtract);
      c.setMode(StockAdjustMode.add);
      expect(c.mode.value, StockAdjustMode.subtract);
      expect(c.amount.value, 5);
      expect(c.plan.buttonText, 'Dar de baja 5 unidades');
      expect(submitEnabled(tester), isTrue);
      expect(tester.takeException(), isNull);

      await c.createAdjustment();
      await tester.pump(const Duration(seconds: 6));

      expect(sent, hasLength(1));
      expect(sent.single['batchId'], _expired);
      expect(sent.single['adjustmentQuantity'], -5);
      expect(sent.single['productId'], 'med');
      expect(sent.single['warehouseId'], 'w1');
      expect(sent.single['notes'],
          'Baja de lote vencido L-VENC (vencía 30/11/2026)');
    });

    testWidgets('más unidades que el lote: error a la vista y botón apagado',
        (tester) async {
      useBusinessProfile('pharmacy');
      putSessionRole(UserRole.admin);
      final c = await open(tester, arguments: args);

      await tester.enterText(find.byKey(const ValueKey('adjust-amount')), '6');
      await tester.pump();

      expect(find.text('El lote L-VENC solo tiene 5 unidades.'), findsOneWidget);
      expect(c.isFormValid, isFalse);
      expect(submitEnabled(tester), isFalse);
      await c.createAdjustment();
      await tester.pump(const Duration(seconds: 6));
      expect(sent, isEmpty);
    });

    testWidgets('el servidor rechaza con internet: mensaje claro, nada cambia',
        (tester) async {
      useBusinessProfile('pharmacy');
      putSessionRole(UserRole.admin);
      final c = await open(
        tester,
        arguments: args,
        failure: const ServerFailure('Error al crear ajuste de stock: '
            'Solicitud incorrecta: El lote L-VENC solo tiene 3 unidades'),
      );

      await c.createAdjustment();
      await tester.pump();

      expect(find.text('No se dio de baja el lote'), findsOneWidget);
      expect(find.text('El lote L-VENC solo tiene 3 unidades'), findsOneWidget);
      expect(c.writeOff.value, isNotNull, reason: 'el formulario sigue abierto');
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets('elegir otro producto a mano vuelve al ajuste normal',
        (tester) async {
      useBusinessProfile('pharmacy');
      putSessionRole(UserRole.admin);
      final c = await open(tester, arguments: args);
      expect(c.activeWriteOff, isNotNull);

      await c.selectProduct(product);
      await tester.pump(const Duration(milliseconds: 400));

      expect(c.activeWriteOff, isNull);
      expect(find.byKey(const ValueKey('adjust-write-off-lot')), findsNothing);
      expect(find.byKey(const ValueKey('adjust-mode-add')), findsOneWidget);
    });

    testWidgets('quien no es administrador ve el aviso de siempre',
        (tester) async {
      useBusinessProfile('pharmacy');
      putSessionRole(UserRole.user);
      final c = await open(tester, arguments: args);

      expect(find.byType(AdjustAdminOnlyNotice), findsOneWidget);
      expect(find.byKey(const ValueKey('adjust-write-off-lot')), findsNothing);
      expect(c.writeOff.value, isNull);
      expect(c.selectedProductId.value, isEmpty);
      await c.createAdjustment();
      await tester.pump(const Duration(seconds: 6));
      expect(sent, isEmpty);
    });

    testWidgets('negocio general: aunque lleguen los argumentos, no hay baja de '
        'lote ni batchId', (tester) async {
      useBusinessProfile('general');
      putSessionRole(UserRole.admin);
      final c = await open(tester, arguments: args);

      expect(c.activeWriteOff, isNull);
      expect(find.byKey(const ValueKey('adjust-write-off-lot')), findsNothing);
      expect(find.byKey(const ValueKey('adjust-mode-add')), findsOneWidget);
      expect(c.mode.value, isNull);
    });

    testWidgets('ajuste por el camino normal: el cuerpo es exactamente el de '
        'siempre', (tester) async {
      for (final profile in ['general', 'pharmacy']) {
        Get.reset();
        Get.testMode = true;
        Get.put(TenantDateTimeService());
        Get.put<SyncService>(_UiSync());
        sent = [];
        useBusinessProfile(profile);
        putSessionRole(UserRole.admin);
        final c = await open(tester);
        await c.selectProduct(product);
        await tester.pump(const Duration(milliseconds: 400));
        c.setMode(StockAdjustMode.subtract);
        c.setReasonFromPredefined('Productos vencidos');
        c.amountController.text = '5';
        c.notesController.text = 'Conteo físico';
        await tester.pump();

        expect(find.byKey(const ValueKey('adjust-write-off-lot')), findsNothing);
        expect(c.plan.buttonText, 'Restar 5 unidades');
        await c.createAdjustment();
        await tester.pump(const Duration(seconds: 6));

        final body = sent.single;
        final date = body.remove('movementDate');
        expect(DateTime.tryParse('$date'), isNotNull);
        expect(jsonEncode(body), jsonEncode({
          'productId': 'med',
          'adjustmentQuantity': -5,
          'warehouseId': 'w1',
          'notes': 'Conteo físico',
          'unitCost': 100.0,
        }), reason: 'perfil $profile');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('lote sin sincronizar: "Dar de baja" avisa y no abre el ajuste',
        (tester) async {
      useBusinessProfile('pharmacy');
      putSessionRole(UserRole.admin);
      await tester.pumpWidget(const GetMaterialApp(home: Scaffold()));

      openPharmacyWriteOff(_row(batchId: 'batch_offline_adjustment_offline_1'));
      await tester.pump();

      expect(find.text('Lote sin sincronizar'), findsOneWidget);
      expect(find.byType(InventoryAdjustmentsScreen), findsNothing);
      await tester.pump(const Duration(seconds: 8));
    });
  });
}
