// QA ronda 3 (farmacia entrega 1, app 1.0.30 ↔ servidor farmacia-entrega1 8ebb69e).
// "Dar de baja" de un lote vencido de punta a punta con el código REAL de la
// app: repositorio sin internet + cola, subida de SyncService con el
// datasource remoto real (Dio) contra un servidor de PRUEBAS, bajada de lotes
// con el convertidor real a Isar y lector de Vencimientos.
//
//   BAUDEX_E2E_URL=http://127.0.0.1:3990/api \
//   BAUDEX_E2E_PLATFORM_KEY_FILE=archivo \
//   flutter test test/e2e_local/pharmacy_round3_app_server_e2e_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:baudex_desktop/app/data/local/enums/isar_enums.dart';
import 'package:baudex_desktop/app/data/local/full_sync_service.dart';
import 'package:baudex_desktop/app/data/local/sync_queue.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/inventory/data/datasources/inventory_remote_datasource.dart';
import 'package:baudex_desktop/features/inventory/data/inventory_adjustment_payload.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:baudex_desktop/features/inventory/data/pharmacy_expiry_reader.dart';
import 'package:baudex_desktop/features/inventory/data/pharmacy_lots.dart';
import 'package:baudex_desktop/features/inventory/data/repositories/inventory_offline_repository.dart';
import 'package:baudex_desktop/features/inventory/domain/rules/batch_expiry_rules.dart';
import 'package:baudex_desktop/features/invoices/data/models/create_invoice_request_model.dart';
import 'package:baudex_desktop/features/invoices/domain/repositories/invoice_repository.dart';
import 'package:baudex_desktop/features/products/data/datasources/product_remote_datasource.dart';
import 'package:baudex_desktop/features/products/data/models/create_product_request_model.dart';
import 'package:baudex_desktop/features/products/data/models/isar/isar_product.dart';
import 'package:baudex_desktop/features/products/data/models/product_model.dart';
import 'package:baudex_desktop/features/products/domain/entities/product_price.dart';
import 'package:baudex_desktop/features/products/domain/repositories/product_repository.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/purchase_order_request_model.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/repositories/purchase_order_repository.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_isar.dart';
import '../unit/features/pharmacy/pharmacy_profile_helper.dart';

final _env = Platform.environment;
final _base = _env['BAUDEX_E2E_URL'];
final _psql = (_env['BAUDEX_E2E_PSQL'] ?? 'docker exec inv-test-pg psql -U postgres -d baudex_sim').split(' ');

Future<String> _sql(String q) async {
  final r = await Process.run(_psql.first, [..._psql.skip(1), '-At', '-F', '|', '-c', q]);
  return (r.stdout as String).trim();
}

dynamic _unwrap(dynamic d) {
  while (d is Map && d.containsKey('data') &&
      d.keys.every((k) => const {'success', 'data', 'timestamp', 'message', 'meta'}.contains(k))) {
    d = d['data'];
  }
  return d;
}

DateTime _bogotaNow() => DateTime.now().toUtc().subtract(const Duration(hours: 5));
DateTime _today() { final n = _bogotaNow(); return DateTime(n.year, n.month, n.day); }
String _day(int n) {
  final now = _bogotaNow();
  return DateTime.utc(now.year, now.month, now.day).add(Duration(days: n)).toIso8601String().substring(0, 10);
}
String _noonUtc(int n) => DateTime.parse('${_day(n)}T17:00:00Z').toIso8601String();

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
  }) async =>
      ops.add((entityType: entityType, entityId: entityId, data: data));
}

class _ServerProduct extends Mock implements ProductModel {
  _ServerProduct(this.stock);
  @override
  final double stock;
}

/// Stock del producto, leído del servidor de pruebas.
class _ProductRemote extends Mock implements ProductRemoteDataSource {
  @override
  Future<ProductModel> getProductById(String id) async =>
      _ServerProduct(double.parse(await _sql("select stock from products where id='$id'")));
}

void main() {
  if (_base == null || !(_base!.startsWith('http://127.0.0.1') || _base!.startsWith('http://localhost'))) {
    test('omitida: falta BAUDEX_E2E_URL local', () {}, skip: true);
    return;
  }

  final run = DateTime.now().millisecondsSinceEpoch.toRadixString(16);
  final device = 'qa3-app-$run';
  late Dio dio; // sin excepciones (setup)
  late Dio appDio; // como la app: 4xx lanza
  late Dio otherDio; // otro negocio
  late String orgId, token;
  late Map cat, sup, cli;
  late Isar isar;
  late InventoryOfflineRepository repo;
  late _QueueSync queue;
  late InventoryRemoteDataSourceImpl remote;
  final notices = <String>[];
  final out = <String, dynamic>{'run': run};

  Future<(Dio, String, Map, Map, Map)> tenant(String tag) async {
    final email = 'qa3-$tag-$run@baudex.test';
    final dev = '$device-$tag';
    final anon = Dio(BaseOptions(baseUrl: _base!, validateStatus: (_) => true,
        headers: {'X-Device-Id': dev, 'User-Agent': 'Baudex (Desktop; macOS 14)'}));
    final reg = await anon.post('/auth/register', data: {
      'email': email, 'password': 'Prueba123!', 'firstName': 'QA', 'lastName': 'R3',
      'organizationName': 'QA Farm R3 $tag $run',
    });
    expect(reg.statusCode, anyOf(200, 201), reason: '${reg.data}');
    await _sql("update active_sessions set is_active=false where user_id=(select id from users where email='$email')");
    final login = await anon.post('/auth/login', data: {'email': email, 'password': 'Prueba123!'});
    final tk = _unwrap(login.data)['token'] as String;
    final org = await _sql("select organization_id from users where email='$email'");
    final d = Dio(BaseOptions(baseUrl: _base!, validateStatus: (_) => true, headers: {
      'Authorization': 'Bearer $tk', 'X-Device-Id': dev, 'User-Agent': 'Baudex (Desktop; macOS 14)',
    }));
    final key = File(_env['BAUDEX_E2E_PLATFORM_KEY_FILE']!).readAsStringSync().trim();
    final r = await anon.patch('/admin/organizations/$org/business-profile',
        data: {'businessProfile': 'pharmacy', 'expiryQuarantineDays': 90},
        options: Options(headers: {'x-platform-admin-key': key}));
    expect(r.statusCode, 200, reason: '${r.data}');
    await d.post('/cash-register/open', data: {'openingAmount': 100000});
    final c = _unwrap((await d.post('/categories', data: {'name': 'Cat $tag $run', 'slug': 'cat-$tag-$run'})).data) as Map;
    final s = _unwrap((await d.post('/suppliers', data: {
      'name': 'Lab $tag $run', 'documentType': 'nit', 'documentNumber': '8${'$tag$run'.hashCode % 100000000}'})).data) as Map;
    final cl = _unwrap((await d.post('/customers', data: {
      'firstName': 'Cli', 'lastName': run, 'documentType': 'cc', 'documentNumber': '2${'$tag$run'.hashCode % 99999999}',
      'email': 'cli3-$tag-$run@baudex.test', 'creditLimit': 5000000, 'paymentTerms': 30})).data) as Map;
    if (tag == 'main') { token = tk; orgId = org; }
    return (d, org, c, s, cl);
  }

  setUpAll(() async {
    useBusinessProfile('pharmacy');
    final (d, _, c, s, cl) = await tenant('main');
    dio = d; cat = c; sup = s; cli = cl;
    appDio = Dio(BaseOptions(baseUrl: _base!, headers: {
      'Authorization': 'Bearer $token', 'X-Device-Id': '$device-main', 'User-Agent': 'Baudex (Desktop; macOS 14)',
    }));
    otherDio = (await tenant('otro')).$1;
    out['org'] = orgId;
  });

  setUp(() async {
    isar = await openTestIsar();
    Get.testMode = true;
    queue = _QueueSync();
    Get.put<SyncService>(queue);
    remote = InventoryRemoteDataSourceImpl(dio: appDio);
    Get.put<InventoryRemoteDataSource>(remote);
    Get.put<ProductRemoteDataSource>(_ProductRemote());
    repo = InventoryOfflineRepository(database: TestIsarDatabase(isar));
    notices.clear();
  });

  tearDown(() async {
    Get.reset();
    await closeTestIsar(isar);
  });

  tearDownAll(() {
    final path = _env['BAUDEX_E2E_BODIES_OUT'];
    if (path != null) File(path).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
  });

  // ───────── servidor ─────────
  Future<String> product(String name, {Dio? d, Map? category}) async {
    final body = CreateProductRequestModel.fromParams(
      name: '$name $run', sku: '$name-$run', categoryId: (category ?? cat)['id'] as String,
      stock: 0, minStock: 0, unit: 'unit',
      prices: const [CreateProductPriceParams(type: PriceType.price1, amount: 5000)],
      hasExpirationTracking: true, sanitaryRegistry: 'INVIMA PROD',
    ).toJson();
    final r = await (d ?? dio).post('/products', data: body);
    return (_unwrap(r.data) as Map)['id'] as String;
  }

  /// Recibe los lotes en orden, uno por recepción (el primero entra primero).
  Future<void> receive(String pid, List<(String, int, int)> lots, {Dio? d, Map? supplier}) async {
    final dd = d ?? dio;
    final po = _unwrap((await dd.post('/purchase-orders', data: {
      'supplierId': (supplier ?? sup)['id'], 'items': [
        for (var i = 0; i < lots.length; i++) {'productId': pid, 'lineNumber': i + 1, 'quantity': lots[i].$2, 'unitCost': 1000},
      ]})).data) as Map<String, dynamic>;
    await dd.post('/purchase-orders/${po['id']}/approve', data: {});
    await dd.post('/purchase-orders/${po['id']}/send', data: {});
    final items = (po['items'] as List).cast<Map<String, dynamic>>()
      ..sort((a, b) => ((a['lineNumber'] ?? 0) as num).compareTo((b['lineNumber'] ?? 0) as num));
    for (var i = 0; i < lots.length; i++) {
      final (lot, q, exp) = lots[i];
      final p = ReceivePurchaseOrderParams(
        id: po['id'] as String,
        items: [ReceivePurchaseOrderItemParams(itemId: items[i]['id'] as String, receivedQuantity: q,
            supplierLotNumber: '$lot-$run', expirationDate: _day(exp), sanitaryRegistry: 'INV-$lot')],
        receivedDate: DateTime.now(), warehouseId: null);
      final r = await dd.post('/purchase-orders/${po['id']}/receive', data: ReceivePurchaseOrderRequestModel.fromParams(p).toJson());
      expect(r.statusCode, anyOf(200, 201), reason: '${r.data}');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
    }
  }

  Future<Map<String, double>> serverLots(String pid) async {
    final rows = await _sql('select "supplierLotNumber", "currentQuantity" from inventory_batches '
        'where "productId"=\'$pid\' and deleted_at is null order by 1');
    return {
      for (final l in rows.split('\n').where((l) => l.isNotEmpty))
        l.split('|')[0].replaceAll('-$run', ''): double.parse(l.split('|')[1])
    };
  }

  Future<String> batchId(String pid, String lot) =>
      _sql('select id from inventory_batches where "productId"=\'$pid\' and "supplierLotNumber"=\'$lot-$run\'');

  // ───────── equipo ─────────
  /// Bajada completa de los lotes del producto (convertidor real) + producto en Isar.
  Future<void> download(String pid) async {
    final full = await remote.getBatches(productId: pid, limit: 50);
    final rows = syncInventoryBatchRows(full).cast<IsarInventoryBatch>();
    final stock = double.parse(await _sql("select stock from products where id='$pid'"));
    await isar.writeTxn(() async {
      await isar.isarInventoryBatchs.putAllByServerId(rows);
      final local = await isar.isarProducts.filter().serverIdEqualTo(pid).findFirst();
      await isar.isarProducts.put((local ??
          IsarProduct.create(
              serverId: pid, name: 'Med $run', sku: 'SKU-$pid',
              type: IsarProductType.product, status: IsarProductStatus.active,
              stock: stock, minStock: 0, categoryId: cat['id'] as String,
              createdAt: DateTime.now(), updatedAt: DateTime.now(), isSynced: true,
              taxCategory: IsarTaxCategory.noGravado, taxRate: 0, isTaxable: false,
              hasRetention: false))
        ..stock = stock);
    });
  }

  Future<Map<String, String>> isarLots(String pid) async {
    final all = await isar.isarInventoryBatchs.filter().productIdEqualTo(pid).deletedAtIsNull().findAll();
    return {
      for (final b in all)
        (b.supplierLotNumber ?? b.batchNumber).replaceAll('-$run', ''): '${b.currentQuantity.toDouble()}/${b.status.name}'
    };
  }

  Future<Map<String, String>> expiryScreen(String pid) async {
    final rows = await readPharmacyExpiryRows(isar, productId: pid);
    return {for (final r in rows) (r.supplierLotNumber ?? '').replaceAll('-$run', ''): '${r.currentQuantity}/${r.status}'};
  }

  Future<String> wh(String pid) => _sql('select "warehouseId" from inventory_batches where "productId"=\'$pid\' limit 1');

  Future<Map<String, dynamic>> writeOff(String pid, String batch, int n) async => {
        'productId': pid, 'adjustmentQuantity': -n, 'warehouseId': await wh(pid),
        'notes': 'Baja de lote vencido', 'movementDate': DateTime.now().toIso8601String(),
        'unitCost': 0.0, 'batchId': batch,
      };

  SyncOperation asOp(({String entityType, String entityId, Map<String, dynamic> data}) op,
          {Map<String, dynamic>? override}) =>
      SyncOperation.create(
        entityType: op.entityType, entityId: op.entityId, operationType: SyncOperationType.create,
        payload: jsonEncode({...op.data, ...?override}), organizationId: orgId);

  SyncService uploader() =>
      SyncService(null)..debugOnInventoryRejectedNotice = (t, m) => notices.add('$t|$m');

  test('1) CON internet: bueno primero, vencido después → baja de 5 del vencido', () async {
    final pid = await product('R3On');
    await receive(pid, [('G', 5, 200), ('V', 5, -10)]);
    await download(pid);
    final v = await batchId(pid, 'V');
    // Lo que hace InventoryRepositoryImpl con internet: sube y refleja en el equipo.
    final req = await writeOff(pid, v, 5);
    await remote.createStockAdjustment(relativeAdjustmentPayload({...req, 'idempotencyKey': 'r3-on-$run'}));
    await repo.reflectServerAdjustments(pid, [(quantity: -5, warehouseId: req['warehouseId'] as String)],
        batchId: v,
        serverBatches: await remote.getBatches(productId: pid, limit: 50),
        serverStock: double.parse(await _sql("select stock from products where id='$pid'")));
    final s = await serverLots(pid), i = await isarLots(pid);
    await download(pid);
    final i2 = await isarLots(pid), scr = await expiryScreen(pid);
    out['1'] = {'server': s, 'isar': i, 'isar_bajada': i2, 'vencimientos': scr};
    expect(s, {'G': 5, 'V': 0});
    expect(i['G'], startsWith('5.0/'));
    expect(i['V'], startsWith('0.0/'));
    expect(i2['G'], startsWith('5.0/'));
    expect(i2['V'], startsWith('0.0/'));
    expect(scr['V'] == null || scr['V']!.startsWith('0.0'), isTrue, reason: '$scr');
  });

  test('2) SIN internet: baja de 5 del vencido, subida, bajada y Vencimientos', () async {
    final pid = await product('R3Off');
    await receive(pid, [('G', 5, 200), ('V', 5, -10)]);
    await download(pid);
    final v = await batchId(pid, 'V');
    final res = await repo.createStockAdjustment(await writeOff(pid, v, 5));
    expect(res.isRight(), isTrue, reason: '$res');
    final local = await isarLots(pid);
    expect(queue.ops.single.data['batchId'], v);
    await uploader().debugSyncInventoryStockOperation(asOp(queue.ops.single));
    final s = await serverLots(pid);
    final meta = await _sql("select m.metadata->>'batchId', string_agg(bm.\"batchId\"::text||':'||bm.quantity::text, ',') "
        "from inventory_movements m join inventory_batch_movements bm on bm.\"movementId\"=m.id "
        "where m.\"productId\"='$pid' and m.type='adjustment' group by 1");
    await download(pid);
    final i2 = await isarLots(pid), scr = await expiryScreen(pid);
    out['2'] = {'isar_offline': local, 'server': s, 'mov': meta, 'isar_bajada': i2, 'vencimientos': scr, 'avisos': [...notices]};
    expect(local['G'], startsWith('5.0/'));
    expect(local['V'], startsWith('0.0/'));
    expect(s, {'G': 5, 'V': 0});
    expect(meta, startsWith('$v|$v:-5'));
    expect(i2['G'], startsWith('5.0/'));
    expect(i2['V'], startsWith('0.0/'));
    expect(notices, isEmpty);
  });

  test('3) baja parcial 3 de 5 y luego otra de 2 (dos seguidas sin internet), y una tercera ya no cabe', () async {
    final pid = await product('R3Parcial');
    await receive(pid, [('G', 5, 200), ('V', 5, -10)]);
    await download(pid);
    final v = await batchId(pid, 'V');
    expect((await repo.createStockAdjustment(await writeOff(pid, v, 3))).isRight(), isTrue);
    final after3 = await isarLots(pid);
    expect((await repo.createStockAdjustment(await writeOff(pid, v, 2))).isRight(), isTrue);
    final third = await repo.createStockAdjustment(await writeOff(pid, v, 1));
    final local = await isarLots(pid);
    expect(queue.ops, hasLength(2));
    for (final op in queue.ops) {
      await uploader().debugSyncInventoryStockOperation(asOp(op));
    }
    // Reintento de la primera (respuesta perdida): misma clave → no se repite.
    await uploader().debugSyncInventoryStockOperation(asOp(queue.ops.first));
    final s = await serverLots(pid);
    await download(pid);
    final i2 = await isarLots(pid);
    out['3'] = {'tras_3': after3, 'isar_offline': local, 'tercera': third.fold((f) => f.message, (_) => 'aplicada'),
      'server': s, 'isar_bajada': i2, 'avisos': [...notices]};
    expect(after3['V'], startsWith('2.0/active'));
    expect(after3['G'], startsWith('5.0/'));
    expect(third.isLeft(), isTrue);
    expect(s, {'G': 5, 'V': 0});
    expect(i2['V'], startsWith('0.0/'));
    expect(notices, isEmpty);
  });

  test('4) rechazo por cantidad (otro equipo ya bajó 3): la app devuelve y avisa; el vencido NO se vende', () async {
    final pid = await product('R3Rech');
    await receive(pid, [('G', 5, 200), ('V', 5, -10)]);
    await download(pid);
    final v = await batchId(pid, 'V');
    expect((await repo.createStockAdjustment(await writeOff(pid, v, 5))).isRight(), isTrue);
    // Otro equipo, en línea, da de baja 3 del mismo lote.
    final other = await dio.post('/inventory/adjustments/relative', data: {
      'productId': pid, 'adjustmentQuantity': -3, 'warehouseId': await wh(pid), 'batchId': v,
      'notes': 'otro equipo', 'idempotencyKey': 'r3-other-$run'});
    expect(other.statusCode, anyOf(200, 201));
    await uploader().debugSyncInventoryStockOperation(asOp(queue.ops.single));
    final s = await serverLots(pid);
    final i = await isarLots(pid);
    final stockLocal = (await isar.isarProducts.filter().serverIdEqualTo(pid).findFirst())!.stock;
    // ¿Se puede vender el vencido devuelto? Regla de la app (por FECHA).
    final lots = await pharmacyLotsOf(isar, pid);
    final order = consumptionOrder(lots, _today()).map((l) => l.lotNumber?.replaceAll('-$run', '')).toList();
    final ok5 = checkPharmacySale(5, stockLocal, lots, _today());
    final no6 = checkPharmacySale(6, stockLocal, lots, _today());
    out['4'] = {'server': s, 'isar': i, 'stock_local': stockLocal, 'orden_venta': order,
      'venta5': ok5.code, 'venta6': no6.code, 'vendible': no6.sellable, 'avisos': [...notices]};
    expect(s, {'G': 5, 'V': 2});
    expect(i['G'], startsWith('5.0/'));
    expect(i['V'], startsWith('2.0/'), reason: 'queda lo que dice el servidor');
    expect(stockLocal, 7);
    expect(notices.single, startsWith('La baja del lote NO se aplicó|'));
    expect(notices.single, contains('solo tiene 2 unidades'));
    expect(order, ['G'], reason: 'el vencido no entra en el orden de venta');
    expect(ok5.blocked, isFalse);
    expect(no6.code, kNotEnoughUnexpired);
  });

  test('5) rechazos con lote de otra bodega, de otro producto y de otro negocio', () async {
    final pid = await product('R3Ajeno');
    await receive(pid, [('G', 5, 200), ('V', 5, -10)]);
    final p2 = await product('R3Otro');
    await receive(p2, [('O', 4, 100)]);
    final w2 = (_unwrap((await dio.post('/warehouses', data: {'name': 'B2 $run', 'code': 'B${run.substring(run.length - 6)}'})).data) as Map)['id'] as String;
    final (od, _, oc, os, _) = await tenant('ajeno');
    final px = await product('R3X', d: od, category: oc);
    await receive(px, [('X', 4, 100)], d: od, supplier: os);
    final xId = await batchId(px, 'X');
    final res = <String, dynamic>{};
    for (final (tag, override) in [
      ('bodega', {'warehouseId': w2}),
      ('producto', {'batchId': await batchId(p2, 'O')}),
      ('negocio', {'batchId': xId}),
    ]) {
      await isar.writeTxn(() => isar.clear());
      queue.ops.clear(); notices.clear();
      await download(pid);
      final v = await batchId(pid, 'V');
      expect((await repo.createStockAdjustment(await writeOff(pid, v, 1))).isRight(), isTrue);
      // La cola llega al servidor con un dato que ya no cuadra allá.
      await uploader().debugSyncInventoryStockOperation(asOp(queue.ops.last, override: override));
      res[tag] = {'server': await serverLots(pid), 'isar': await isarLots(pid), 'aviso': notices.join(' / ')};
    }
    res['ajeno_intacto'] = await serverLots(px);
    res['otro_producto'] = await serverLots(p2);
    out['5'] = res;
    for (final tag in ['bodega', 'producto', 'negocio']) {
      final r = res[tag] as Map;
      expect(r['server'], {'G': 5, 'V': 5}, reason: tag);
      expect((r['aviso'] as String), startsWith('La baja del lote NO se aplicó|'), reason: '$tag ${r['aviso']}');
    }
    expect((res['bodega'] as Map)['isar']['V'], startsWith('5.0/'));
    expect((res['negocio'] as Map)['aviso'], contains('ya no tiene ese lote'));
    expect(res['ajeno_intacto'], {'X': 4});
    expect(res['otro_producto'], {'O': 4});
  });

  test('6) venta sin internet de hace 3 días con lotes BUENOS: la app no bloquea, sube y descuenta', () async {
    final pid = await product('R3Bueno');
    await receive(pid, [('B', 5, 200)]);
    await download(pid);
    final lots = await pharmacyLotsOf(isar, pid);
    final check = checkPharmacySale(2, 5, lots, _today().subtract(const Duration(days: 3)));
    final body = CreateInvoiceRequestModel.fromParams(
      customerId: cli['id'] as String,
      items: [CreateInvoiceItemParams(description: 'Medicamento', quantity: 2, unitPrice: 5000, productId: pid)],
      date: DateTime.now().subtract(const Duration(days: 3)), dueDate: DateTime.now().add(const Duration(days: 30)),
      paymentMethod: 'cash', status: 'paid',
    ).toJson()..['metadata'] = {'soldAt': _noonUtc(-3)};
    final r = await dio.post('/invoices', data: body);
    final id = (_unwrap(r.data) as Map?)?['id'];
    final review = await _sql("select coalesce(metadata->'pharmacyReview'->>'reason','') from inventory_movements "
        "where \"referenceId\"='$id' and type='sale'");
    out['6'] = {'http': r.statusCode, 'bloqueo_app': check.code, 'server': await serverLots(pid), 'marca': review};
    expect(check.blocked, isFalse);
    expect(r.statusCode, anyOf(200, 201), reason: '${r.data}');
    expect(await serverLots(pid), {'B': 3});
    expect(review, 'soldAt_too_old');
  });

  test('7) cuerpo del ajuste NORMAL sin internet: sin batchId y sale por orden de entrada', () async {
    final pid = await product('R3Normal');
    await receive(pid, [('G', 5, 200), ('V', 5, -10)]);
    await download(pid);
    final req = await writeOff(pid, 'x', 3)..remove('batchId');
    expect((await repo.createStockAdjustment(req)).isRight(), isTrue);
    expect(queue.ops.single.data.containsKey('batchId'), isFalse);
    await uploader().debugSyncInventoryStockOperation(asOp(queue.ops.single));
    out['7'] = {'cuerpo': queue.ops.single.data.keys.toList(), 'server': await serverLots(pid)};
    expect(await serverLots(pid), {'G': 2, 'V': 5});
    expect(notices, isEmpty);
  });
}
