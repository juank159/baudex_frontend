// Producto en farmacia: registro INVIMA y "maneja vencimiento" viajan al
// servidor y a la cola SOLO si el negocio es farmacia.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:baudex_desktop/app/core/network/network_info.dart';
import 'package:baudex_desktop/app/data/local/enums/isar_enums.dart';
import 'package:baudex_desktop/app/data/local/isar_database.dart';
import 'package:baudex_desktop/app/data/local/sync_queue.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/products/data/datasources/product_local_datasource_isar.dart';
import 'package:baudex_desktop/features/products/data/datasources/product_remote_datasource.dart';
import 'package:baudex_desktop/features/products/data/models/create_product_request_model.dart';
import 'package:baudex_desktop/features/products/data/models/isar/isar_product.dart';
import 'package:baudex_desktop/features/products/data/models/product_model.dart';
import 'package:baudex_desktop/features/products/data/models/update_product_request_model.dart';
import 'package:baudex_desktop/features/products/data/repositories/product_repository_impl.dart';
import 'package:baudex_desktop/features/products/data/sync/queued_product_request.dart';
import 'package:baudex_desktop/features/products/presentation/widgets/pharmacy_product_fields.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';

import '../pharmacy/pharmacy_profile_helper.dart';

class _Db implements IIsarDatabase {
  _Db(this.database);
  @override
  final Isar database;
}

class _Remote extends Mock implements ProductRemoteDataSource {}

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
  setUpAll(() async {
    final lib = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/'
        'isar_flutter_libs-3.1.0+1/macos/libisar.dylib';
    await Isar.initializeIsarCore(libraries: {Abi.current(): lib});
  });
  setUp(() => Get.testMode = true);
  tearDown(Get.reset);

  CreateProductRequestModel create() => CreateProductRequestModel.fromParams(
        name: 'Acetaminofén 500 mg',
        sku: 'ACE-500',
        categoryId: 'cat-1',
        hasExpirationTracking: true,
        sanitaryRegistry: 'INVIMA 2019M-0012345',
      );

  testWidgets('formulario sin servicio de perfil o en negocio general: los '
      'campos no existen (y no rompen la pantalla)', (tester) async {
    Widget host() => MaterialApp(
          home: Scaffold(
            body: PharmacyProductFields(
              tracksExpiry: false.obs,
              sanitaryRegistryController: TextEditingController(),
            ),
          ),
        );
    await tester.pumpWidget(host());
    expect(tester.takeException(), isNull);
    expect(find.text('Registro INVIMA'), findsNothing);

    useBusinessProfile('general');
    await tester.pumpWidget(KeyedSubtree(key: UniqueKey(), child: host()));
    expect(find.text('Registro INVIMA'), findsNothing);

    useBusinessProfile('pharmacy');
    await tester.pumpWidget(KeyedSubtree(key: UniqueKey(), child: host()));
    expect(find.text('Registro INVIMA'), findsOneWidget);
    expect(find.text('Este producto tiene fecha de vencimiento'),
        findsOneWidget);
  });

  test('farmacia: POST y PATCH llevan los dos campos', () {
    useBusinessProfile('pharmacy');
    final json = create().toJson();
    expect(json['hasExpirationTracking'], true);
    expect(json['sanitaryRegistry'], 'INVIMA 2019M-0012345');

    const update = UpdateProductRequestModel(
        hasExpirationTracking: false, sanitaryRegistry: '');
    expect(update.toJson(),
        {'hasExpirationTracking': false, 'sanitaryRegistry': ''});
    expect(update.hasUpdates, isTrue);
  });

  for (final profile in <String?>['sin servicio', 'general', null]) {
    test('negocio general (${profile ?? 'servidor anterior'}): no se envían, '
        'aunque el producto los tenga', () {
      if (profile != 'sin servicio') useBusinessProfile(profile);
      final json = create().toJson();
      expect(json.containsKey('hasExpirationTracking'), isFalse);
      expect(json.containsKey('sanitaryRegistry'), isFalse);
      expect(json.keys, ['name', 'sku', 'categoryId']);

      const update = UpdateProductRequestModel(
          hasExpirationTracking: true, sanitaryRegistry: 'X');
      expect(update.toJson(), isEmpty);
      expect(update.hasUpdates, isFalse);
    });
  }

  test('la descarga trae los campos en todos los productos; se guardan pero '
      'en general no salen de vuelta', () {
    final model = ProductModel.fromJson({
      'id': 'p1',
      'name': 'Gaseosa',
      'sku': 'GAS',
      'type': 'product',
      'status': 'active',
      'stock': 5,
      'minStock': 0,
      'categoryId': 'c',
      'createdById': 'u',
      'createdAt': '2026-01-01T00:00:00.000Z',
      'updatedAt': '2026-01-01T00:00:00.000Z',
      'hasExpirationTracking': false,
      'sanitaryRegistry': null,
    });
    final isar = IsarProduct.fromModel(model);
    expect(isar.hasExpirationTracking, false);
    expect(isar.sanitaryRegistry, isNull);
    expect(isar.toEntity().hasExpirationTracking, false);
    // Servidor anterior: no llegan.
    final old = ProductModel.fromJson({
      'id': 'p1',
      'name': 'Gaseosa',
      'sku': 'GAS',
      'type': 'product',
      'status': 'active',
      'stock': 5,
      'minStock': 0,
      'categoryId': 'c',
      'createdById': 'u',
      'createdAt': '2026-01-01T00:00:00.000Z',
      'updatedAt': '2026-01-01T00:00:00.000Z',
    });
    expect(old.hasExpirationTracking, isNull);
    expect(IsarProduct.fromModel(old).hasExpirationTracking, isNull);
  });

  test('farmacia sin internet: queda en Isar y en la cola, y el reenvío los '
      'conserva; si el perfil se apaga, el reenvío los quita', () async {
    useBusinessProfile('pharmacy');
    final dir = await Directory.systemTemp.createTemp('isar_farmacia_prod');
    final isar = await Isar.open([IsarProductSchema], directory: dir.path);
    addTearDown(() async {
      await isar.close(deleteFromDisk: true);
      if (dir.existsSync()) await dir.delete(recursive: true);
    });
    final network = _Network();
    when(() => network.isConnected).thenAnswer((_) async => false);
    final sync = _Sync();
    Get.put<SyncService>(sync);
    final db = _Db(isar);
    final repo = ProductRepositoryImpl(
      remoteDataSource: _Remote(),
      localDataSource: ProductLocalDataSourceIsar(db),
      networkInfo: network,
      database: db,
    );
    await isar.writeTxn(() => isar.isarProducts.put(IsarProduct.create(
          serverId: 'prod-1',
          name: 'Amoxicilina',
          sku: 'AMO',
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

    final result = await repo.updateProduct(
      id: 'prod-1',
      hasExpirationTracking: true,
      sanitaryRegistry: 'INVIMA 2020M-555',
    );
    expect(result.isRight(), isTrue, reason: '$result');
    final local = await isar.isarProducts.getByServerId('prod-1');
    expect(local!.hasExpirationTracking, true);
    expect(local.sanitaryRegistry, 'INVIMA 2020M-555');
    expect(local.isSynced, isFalse);

    expect(sync.queued, hasLength(1));
    expect(sync.queued.single['hasExpirationTracking'], true);
    expect(sync.queued.single['sanitaryRegistry'], 'INVIMA 2020M-555');

    final stored =
        jsonDecode(jsonEncode(sync.queued.single)) as Map<String, dynamic>;
    final resent = updateProductRequestFromQueue(stored).toJson();
    expect(resent['hasExpirationTracking'], true);
    expect(resent['sanitaryRegistry'], 'INVIMA 2020M-555');

    useBusinessProfile('general');
    final stripped = updateProductRequestFromQueue(stored).toJson();
    expect(stripped.containsKey('hasExpirationTracking'), isFalse);
    expect(stripped.containsKey('sanitaryRegistry'), isFalse);
  });
}
