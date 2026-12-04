// Negocios que NO son farmacia: lo que la app manda al servidor y lo que deja
// en la cola debe ser IDÉNTICO, byte a byte, a la versión 1.0.27.
//
// Los archivos de `test/fixtures/reference_1_0_27/` se generaron con el
// código del commit 74078e5 (1.0.27), antes de escribir nada de farmacia:
//
//   BAUDEX_WRITE_REFERENCE=1 flutter test test/unit/features/pharmacy/general_bodies_reference_test.dart
//
// Sin esa variable la prueba solo compara. No se regeneran: si esta prueba
// falla, un negocio general cambió de comportamiento.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:baudex_desktop/app/core/network/network_info.dart';
import 'package:baudex_desktop/app/core/services/business_profile_service.dart';
import 'package:baudex_desktop/app/data/local/enums/isar_enums.dart';
import 'package:baudex_desktop/app/data/local/isar_database.dart';
import 'package:baudex_desktop/app/data/local/sync_queue.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/products/data/datasources/product_local_datasource_isar.dart';
import 'package:baudex_desktop/features/products/data/datasources/product_remote_datasource.dart';
import 'package:baudex_desktop/features/products/data/models/create_product_request_model.dart';
import 'package:baudex_desktop/features/products/data/models/isar/isar_product.dart';
import 'package:baudex_desktop/features/products/data/models/update_product_request_model.dart';
import 'package:baudex_desktop/features/products/data/repositories/product_repository_impl.dart';
import 'package:baudex_desktop/features/products/data/sync/queued_product_request.dart';
import 'package:baudex_desktop/features/products/domain/entities/product.dart';
import 'package:baudex_desktop/features/products/domain/entities/product_price.dart';
import 'package:baudex_desktop/features/products/domain/entities/tax_enums.dart';
import 'package:baudex_desktop/features/products/domain/repositories/product_repository.dart';
import 'package:baudex_desktop/features/purchase_orders/data/datasources/purchase_order_local_datasource.dart';
import 'package:baudex_desktop/features/purchase_orders/data/datasources/purchase_order_remote_datasource.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/purchase_order_model.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/purchase_order_request_model.dart';
import 'package:baudex_desktop/features/purchase_orders/data/repositories/purchase_order_repository_impl.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/repositories/purchase_order_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';

import 'general_reference.dart';

class _Db implements IIsarDatabase {
  _Db(this.database);
  @override
  final Isar database;
}

/// Servicio de perfil sin base: solo aplica el valor indicado.
class _Profile extends BusinessProfileService {
  _Profile(String profile) : super(_NoIsar()) {
    apply(profile.isEmpty ? null : profile, null);
  }
}

class _NoIsar extends Mock implements Isar {}

class _PoRemote extends Mock implements PurchaseOrderRemoteDataSource {}

class _PoLocal extends Mock implements PurchaseOrderLocalDataSource {}

class _ProductRemote extends Mock implements ProductRemoteDataSource {}

class _Network extends Mock implements NetworkInfo {}

class _Sync extends GetxService with Mock implements SyncService {
  final queued = <Map<String, dynamic>>[];

  @override
  Future<void> onInit() async => super.onInit();

  @override
  Future<void> addOperationForCurrentUser({
    required String entityType,
    required String entityId,
    required SyncOperationType operationType,
    required Map<String, dynamic> data,
    int priority = 0,
  }) async {
    queued.add(data);
  }
}

void main() {
  // Sin el servicio de perfil registrado (como en cualquier prueba vieja)…
  group('sin servicio de perfil', () => _suite(registerProfile: null));
  // …con el servicio registrado y perfil general (servidor nuevo)…
  group('perfil general', () => _suite(registerProfile: 'general'));
  // …y con un servidor anterior, que no envía el perfil.
  group('servidor anterior', () => _suite(registerProfile: ''));

  test('las referencias no llevan ningún campo de farmacia', () {
    for (final file in Directory(referenceDir).listSync().whereType<File>()) {
      final text = file.readAsStringSync();
      for (final field in [
        'sanitaryRegistry',
        'supplierInvoiceNumber',
        'supplierInvoiceDate',
        'hasExpirationTracking',
        'businessProfile',
      ]) {
        expect(text.contains(field), isFalse, reason: '${file.path}: $field');
      }
    }
  });
}

void _suite({required String? registerProfile}) {
  late _Network network;
  late _Sync sync;

  setUpAll(() async {
    final lib = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/'
        'isar_flutter_libs-3.1.0+1/macos/libisar.dylib';
    await Isar.initializeIsarCore(libraries: {Abi.current(): lib});
    registerFallbackValue(PurchaseOrderModel.fromJson(referenceOrderJson()));
  });

  setUp(() {
    Get.testMode = true;
    network = _Network();
    when(() => network.isConnected).thenAnswer((_) async => false);
    sync = _Sync();
    Get.put<SyncService>(sync);
    if (registerProfile != null) {
      Get.put<BusinessProfileService>(_Profile(registerProfile));
    }
    expect(BusinessProfileService.isPharmacy, isFalse);
  });

  tearDown(Get.reset);

  group('recepción de compra', () {
    test('cuerpo de POST /purchase-orders/:id/receive', () {
      final bodies = [
        for (final params in referenceReceiveParams())
          ReceivePurchaseOrderRequestModel.fromParams(params).toJson(),
      ];
      expectSameAsReference('receive_online_body', bodies);
    });

    test('syncData de _receiveOffline (sin internet)', () async {
      final local = _PoLocal();
      when(() => local.getCachedPurchaseOrderById(any())).thenAnswer(
          (_) async => PurchaseOrderModel.fromJson(referenceOrderJson()));
      when(() => local.cachePurchaseOrder(any())).thenAnswer((_) async {});
      final repo = PurchaseOrderRepositoryImpl(
        remoteDataSource: _PoRemote(),
        localDataSource: local,
        networkInfo: network,
      );

      for (final params in referenceReceiveParams()) {
        final result = await repo.receivePurchaseOrder(params);
        expect(result.isRight(), isTrue, reason: '$result');
      }

      expect(sync.queued, hasLength(referenceReceiveParams().length));
      expectSameAsReference('receive_offline_sync_data', sync.queued);
    });

    test('reenvío de la cola: cuerpo que arma `case receive`', () {
      // Lo encolado pasa por JSON (así se guarda en Isar) antes de reenviarse.
      final bodies = [
        for (final params in referenceReceiveParams())
          ReceivePurchaseOrderRequestModel.fromParams(
            resendParams(
              'po-1',
              jsonDecode(jsonEncode(queuedReceiveData(params)))
                  as Map<String, dynamic>,
            ),
          ).toJson(),
      ];
      expectSameAsReference('receive_resend_body', bodies);
    });
  });

  group('producto', () {
    test('cuerpo de POST /products y PATCH /products/:id', () {
      final create = CreateProductRequestModel.fromParams(
        name: 'Acetaminofén 500 mg x 10',
        description: 'Caja x 10 tabletas',
        sku: 'ACE-500',
        barcode: '7702057123456',
        type: ProductType.product,
        status: ProductStatus.active,
        stock: 12,
        minStock: 3,
        unit: 'und',
        categoryId: 'cat-1',
        prices: referencePrices(),
        taxCategory: TaxCategory.noGravado,
        taxRate: 0,
        isTaxable: false,
        hasRetention: false,
      ).toJson();
      final update = UpdateProductRequestModel.fromParams(
        name: 'Acetaminofén 500 mg x 10',
        sku: 'ACE-500',
        barcode: '7702057123456',
        type: ProductType.product,
        status: ProductStatus.active,
        stock: 12,
        minStock: 3,
        categoryId: 'cat-1',
        taxCategory: TaxCategory.iva,
        taxRate: 19,
        isTaxable: true,
        hasRetention: false,
      ).toJson();
      expectSameAsReference('product_online_body', [create, update]);
    });

    test('syncData de producto creado y editado sin internet, y su reenvío',
        () async {
      final dir = await Directory.systemTemp.createTemp('isar_farmacia_ref');
      final isar = await Isar.open([IsarProductSchema], directory: dir.path);
      addTearDown(() async {
        await isar.close(deleteFromDisk: true);
        if (dir.existsSync()) await dir.delete(recursive: true);
      });
      final db = _Db(isar);
      final repo = ProductRepositoryImpl(
        remoteDataSource: _ProductRemote(),
        localDataSource: ProductLocalDataSourceIsar(db),
        networkInfo: network,
        database: db,
      );

      final created = await repo.createProduct(
        name: 'Acetaminofén 500 mg x 10',
        description: 'Caja x 10 tabletas',
        sku: 'ACE-500',
        barcode: '7702057123456',
        type: ProductType.product,
        status: ProductStatus.active,
        stock: 12,
        minStock: 3,
        unit: 'und',
        categoryId: 'cat-1',
        prices: referencePrices(),
        taxCategory: TaxCategory.noGravado,
        taxRate: 0,
        isTaxable: false,
        hasRetention: false,
      );
      expect(created.isRight(), isTrue, reason: '$created');

      // Edición de un producto que ya está en el servidor.
      await isar.writeTxn(() => isar.isarProducts.put(IsarProduct.create(
            serverId: 'prod-1',
            name: 'Gaseosa 400 ml',
            sku: 'GAS-400',
            type: IsarProductType.product,
            status: IsarProductStatus.active,
            stock: 5,
            minStock: 0,
            categoryId: 'cat-1',
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
            isSynced: true,
            taxCategory: IsarTaxCategory.noGravado,
            taxRate: 0,
            isTaxable: false,
            hasRetention: false,
          )));
      final updated = await repo.updateProduct(
        id: 'prod-1',
        name: 'Gaseosa 400 ml retornable',
        barcode: '7701234567890',
        stock: 5,
      );
      expect(updated.isRight(), isTrue, reason: '$updated');

      expect(sync.queued, hasLength(2));
      expectSameAsReference('product_offline_sync_data', sync.queued);

      // Lo que sube después: el request armado desde la cola.
      Map<String, dynamic> stored(int i) =>
          jsonDecode(jsonEncode(sync.queued[i])) as Map<String, dynamic>;
      expectSameAsReference('product_resend_body', [
        createProductRequestFromQueue(stored(0), categoryId: 'cat-1').toJson(),
        updateProductRequestFromQueue(stored(1), categoryId: 'cat-1').toJson(),
      ]);
    });
  });
}

List<CreateProductPriceParams> referencePrices() => const [
      CreateProductPriceParams(
        type: PriceType.price1,
        name: 'Precio al Público',
        amount: 4500,
        currency: 'COP',
      ),
      CreateProductPriceParams(
        type: PriceType.cost,
        name: 'Costo',
        amount: 3000,
        currency: 'COP',
      ),
    ];
