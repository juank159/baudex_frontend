// QA (validación independiente, farmacia entrega 1). Cuerpos REALES que arma
// la app 1.0.28 (modelos de producto, recepción en línea, recepción reenviada
// desde la cola y venta) enviados a un servidor de PRUEBAS, y lectura de la
// base para comprobar el resultado.
//
//   BAUDEX_E2E_URL=http://127.0.0.1:3990/api \
//   BAUDEX_E2E_PROFILE=none|general|pharmacy \
//   BAUDEX_E2E_BODIES_OUT=/ruta/salida.json \
//   [BAUDEX_E2E_PLATFORM_KEY_FILE=archivo]   (solo pharmacy: activa el perfil)
//   flutter test test/e2e_local/pharmacy_app_server_e2e_test.dart
//
// none     = servicio de perfil NO registrado (como si fallara el arranque).
// general  = servicio registrado en 'general'.
// pharmacy = servicio en 'pharmacy' + perfil activado en el servidor.
import 'dart:convert';
import 'dart:io';

import 'package:baudex_desktop/app/data/local/sync/purchase_order_receive_mapper.dart';
import 'package:baudex_desktop/features/inventory/data/models/inventory_batch_model.dart';
import 'package:baudex_desktop/features/invoices/data/models/create_invoice_request_model.dart';
import 'package:baudex_desktop/features/invoices/domain/repositories/invoice_repository.dart';
import 'package:baudex_desktop/features/products/data/models/create_product_request_model.dart';
import 'package:baudex_desktop/features/products/data/models/product_model.dart';
import 'package:baudex_desktop/features/products/data/models/update_product_request_model.dart';
import 'package:baudex_desktop/features/products/domain/entities/product_price.dart';
import 'package:baudex_desktop/features/products/domain/repositories/product_repository.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/purchase_order_model.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/purchase_order_request_model.dart';
import 'package:baudex_desktop/features/purchase_orders/data/repositories/purchase_order_repository_impl.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/repositories/purchase_order_repository.dart';
import 'package:baudex_desktop/features/settings/data/models/organization_model.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../unit/features/pharmacy/pharmacy_profile_helper.dart';

final _env = Platform.environment;
final _base = _env['BAUDEX_E2E_URL'];
final _profile = _env['BAUDEX_E2E_PROFILE'] ?? 'general';
final _psql = (_env['BAUDEX_E2E_PSQL'] ??
        'docker exec inv-test-pg psql -U postgres -d baudex_sim')
    .split(' ');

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

String _day(int n) {
  final now = DateTime.now().toUtc().subtract(const Duration(hours: 5)); // Bogotá
  final d = DateTime.utc(now.year, now.month, now.day).add(Duration(days: n));
  return d.toIso8601String().substring(0, 10);
}

void main() {
  if (_base == null || !(_base!.startsWith('http://127.0.0.1') || _base!.startsWith('http://localhost'))) {
    test('omitida: falta BAUDEX_E2E_URL local', () {}, skip: true);
    return;
  }

  final run = DateTime.now().millisecondsSinceEpoch.toRadixString(16);
  final device = 'qa-app-$run';
  late Dio dio;
  late String orgId;
  final bodies = <String, dynamic>{};
  final out = <String, dynamic>{'profile': _profile, 'run': run};

  Future<Response> send(String method, String path, Object? body, String tag) async {
    bodies[tag] = body;
    final r = await dio.request(path, data: body, options: Options(method: method));
    out['http_$tag'] = r.statusCode;
    if ((r.statusCode ?? 500) >= 400) out['err_$tag'] = r.data;
    return r;
  }

  setUpAll(() async {
    if (_profile == 'none') {
      // sin servicio registrado
    } else {
      useBusinessProfile(_profile == 'pharmacy' ? 'pharmacy' : 'general');
    }
    final email = 'qa-farm-$_profile-$run@baudex.test';
    final anon = Dio(BaseOptions(baseUrl: _base!, validateStatus: (_) => true,
        headers: {'X-Device-Id': device, 'User-Agent': 'Baudex (Desktop; macOS 14)'}));
    final reg = await anon.post('/auth/register', data: {
      'email': email, 'password': 'Prueba123!', 'firstName': 'QA', 'lastName': _profile,
      'organizationName': 'QA Farm $_profile $run',
    });
    expect(reg.statusCode, anyOf(200, 201), reason: '${reg.data}');
    await _sql("update active_sessions set is_active=false where user_id=(select id from users where email='$email')");
    final login = await anon.post('/auth/login', data: {'email': email, 'password': 'Prueba123!'});
    final token = _unwrap(login.data)['token'] as String;
    orgId = await _sql("select organization_id from users where email='$email'");
    out['org'] = orgId;
    dio = Dio(BaseOptions(baseUrl: _base!, validateStatus: (_) => true, headers: {
      'Authorization': 'Bearer $token', 'X-Device-Id': device, 'User-Agent': 'Baudex (Desktop; macOS 14)',
    }));
    if (_profile == 'pharmacy') {
      final key = File(_env['BAUDEX_E2E_PLATFORM_KEY_FILE']!).readAsStringSync().trim();
      final r = await anon.patch('/admin/organizations/$orgId/business-profile',
          data: {'businessProfile': 'pharmacy', 'expiryQuarantineDays': 90},
          options: Options(headers: {'x-platform-admin-key': key}));
      expect(r.statusCode, 200, reason: '${r.data}');
    }
    await dio.post('/cash-register/open', data: {'openingAmount': 100000});
  });

  tearDownAll(() {
    out['bodies'] = bodies;
    final path = _env['BAUDEX_E2E_BODIES_OUT'];
    if (path != null) File(path).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
  });

  test('app 1.0.28 ($_profile) ↔ servidor: producto, recepción, reenvío, venta y bajada', () async {
    // Organización tal como la lee la app.
    final orgResp = await dio.get('/organizations/current');
    final org = OrganizationModel.fromJson(_unwrap(orgResp.data) as Map<String, dynamic>);
    out['org_businessProfile'] = org.businessProfile;
    out['org_days'] = org.expiryQuarantineDays;

    final cat = _unwrap((await dio.post('/categories', data: {'name': 'Cat $run', 'slug': 'cat-$run'})).data);
    final sup = _unwrap((await dio.post('/suppliers', data: {
      'name': 'Lab $run', 'documentType': 'nit', 'documentNumber': '9${run.hashCode % 100000000}'})).data);
    final cli = _unwrap((await dio.post('/customers', data: {
      'firstName': 'Cli', 'lastName': run, 'documentType': 'cc', 'documentNumber': '1${run.hashCode % 99999999}',
      'email': 'cli-$run@baudex.test', 'creditLimit': 5000000, 'paymentTerms': 30})).data);

    // 1) Crear producto con el modelo de la app (con los campos de farmacia llenos).
    final create = CreateProductRequestModel.fromParams(
      name: 'Acetaminofen QA $run', sku: 'QA-$run', categoryId: cat['id'] as String,
      stock: 0, minStock: 0, unit: 'unit',
      prices: const [CreateProductPriceParams(type: PriceType.price1, amount: 5000)],
      hasExpirationTracking: true, sanitaryRegistry: 'INVIMA 2020M-QA1',
    ).toJson();
    final pr = await send('POST', '/products', create, 'product_create');
    final product = _unwrap(pr.data) as Map<String, dynamic>;
    final pid = product['id'] as String;

    // 2) Editar con el modelo de la app (PUT, como la app).
    final update = UpdateProductRequestModel.fromParams(
      name: 'Acetaminofen QA $run', sanitaryRegistry: 'INVIMA 2020M-QA2',
    ).toJson();
    await send('PUT', '/products/$pid', update, 'product_update');
    out['db_product'] = await _sql('select coalesce("sanitaryRegistry",\'NULL\'), "hasExpirationTracking" from products where id=\'$pid\'');

    // 3) Orden con el MISMO producto dos veces (10 y 5).
    final po = _unwrap((await dio.post('/purchase-orders', data: {
      'supplierId': sup['id'], 'items': [
        {'productId': pid, 'lineNumber': 1, 'quantity': 10, 'unitCost': 1000},
        {'productId': pid, 'lineNumber': 2, 'quantity': 5, 'unitCost': 3000},
      ]})).data) as Map<String, dynamic>;
    await dio.post('/purchase-orders/${po['id']}/approve', data: {});
    await dio.post('/purchase-orders/${po['id']}/send', data: {});
    final items = (po['items'] as List).cast<Map<String, dynamic>>()
      ..sort((a, b) => ((a['lineNumber'] ?? 0) as num).compareTo((b['lineNumber'] ?? 0) as num));

    // 4) Recepción EN LÍNEA parcial: línea 1 → 6 (lote L1, vence +200), línea 2 → 5 (L2 VENCIDO ayer).
    final online = ReceivePurchaseOrderParams(
      id: po['id'] as String,
      items: [
        ReceivePurchaseOrderItemParams(itemId: items[0]['id'] as String, receivedQuantity: 6,
            supplierLotNumber: 'L1-$run', expirationDate: _day(200), sanitaryRegistry: 'INV-L1'),
        ReceivePurchaseOrderItemParams(itemId: items[1]['id'] as String, receivedQuantity: 5,
            supplierLotNumber: 'L2-$run', expirationDate: _day(-1), sanitaryRegistry: 'INV-L2'),
      ],
      receivedDate: DateTime.now(), warehouseId: null,
      supplierInvoiceNumber: 'FV-$run', supplierInvoiceDate: _day(-2),
    );
    await send('POST', '/purchase-orders/${po['id']}/receive',
        ReceivePurchaseOrderRequestModel.fromParams(online).toJson(), 'receive_online');

    // 5) Recepción SIN INTERNET (cola) de lo que falta de la línea 1 → 4 (lote L3, vence HOY),
    //    reenviada como lo hace sync_service: cola → JSON → mapper → toJson.
    final offline = ReceivePurchaseOrderParams(
      id: po['id'] as String,
      items: [
        ReceivePurchaseOrderItemParams(itemId: items[0]['id'] as String, receivedQuantity: 4,
            supplierLotNumber: 'L3-$run', expirationDate: _day(0), sanitaryRegistry: 'INV-L3'),
      ],
      receivedDate: DateTime.now(), warehouseId: null,
      supplierInvoiceNumber: 'FV2-$run', supplierInvoiceDate: _day(-1),
    );
    final queued = jsonDecode(jsonEncode(PurchaseOrderRepositoryImpl.receiveSyncData(offline))) as Map<String, dynamic>;
    bodies['receive_queue'] = queued;
    final resend = ReceivePurchaseOrderRequestModel.fromParams(
        receiveParamsFromQueue(po['id'] as String, queued)).toJson();
    await send('POST', '/purchase-orders/${po['id']}/receive', resend, 'receive_resend');

    out['db_lots'] = await _sql('select split_part("supplierLotNumber",\'-\',1), "currentQuantity", '
        '"expirationDate", coalesce("sanitaryRegistry",\'NULL\'), status from inventory_batches '
        'where "productId"=\'$pid\' and deleted_at is null order by "supplierLotNumber"');
    out['db_po'] = await _sql('select status, coalesce("supplierInvoiceNumber",\'NULL\'), coalesce("supplierInvoiceDate"::text,\'NULL\') '
        'from purchase_orders where id=\'${po['id']}\'');
    out['db_stock_after_receive'] = await _sql('select stock from products where id=\'$pid\'');

    // 6) Venta en efectivo de 3 y venta a crédito de 2 con el modelo de la app.
    Map<String, dynamic> sale(double q, String method, {String? status}) => CreateInvoiceRequestModel.fromParams(
          customerId: cli['id'] as String,
          items: [CreateInvoiceItemParams(description: 'Acetaminofen', quantity: q, unitPrice: 5000, productId: pid)],
          date: DateTime.now(), dueDate: DateTime.now().add(const Duration(days: 30)),
          paymentMethod: method, status: status,
        ).toJson();
    final s1 = await send('POST', '/invoices', sale(3, 'cash', status: 'paid'), 'sale_cash');
    final s2 = await send('POST', '/invoices', sale(2, 'credit', status: 'pending'), 'sale_credit');
    // 7) Pedir más de lo vendible (15 − 5 vencidas − 5 vendidas = 5): 6.
    await send('POST', '/invoices', sale(6, 'cash', status: 'paid'), 'sale_over');
    for (final e in {'cash': s1, 'credit': s2}.entries) {
      final id = (_unwrap(e.value.data) is Map) ? _unwrap(e.value.data)['id'] : null;
      out['consumo_${e.key}'] = id == null ? null : await _sql(
          'select split_part(b."supplierLotNumber",\'-\',1), -bm.quantity from inventory_batch_movements bm '
          'join inventory_batches b on b.id=bm."batchId" join inventory_movements m on m.id=bm."movementId" '
          'where m."referenceId"=\'$id\' and m.type=\'sale\' order by 1');
    }
    out['db_stock_final'] = await _sql('select stock from products where id=\'$pid\'');
    out['db_lots_final'] = await _sql('select split_part("supplierLotNumber",\'-\',1), "currentQuantity" from inventory_batches '
        'where "productId"=\'$pid\' and deleted_at is null order by 1');

    // 8) Bajada (otro equipo): lo que lee la app de /sync/changes.
    Future<List> changes(String entity) async {
      final r = await dio.get('/sync/changes/$entity', queryParameters: {'since': '1970-01-01T00:00:00.000000Z', 'limit': 500});
      final d = _unwrap(r.data);
      return (d is Map ? (d['items'] ?? d['changes'] ?? d['data'] ?? []) : d) as List;
    }
    final lots = (await changes('inventory_batches'))
        .map((j) => InventoryBatchModel.fromJson(Map<String, dynamic>.from(j as Map)))
        .where((b) => b.productId == pid)
        .toList();
    out['down_lots'] = [for (final b in lots) '${b.supplierLotNumber}|${b.expiryDate?.toIso8601String()}|${b.currentQuantity}|${(b as dynamic).sanitaryRegistry}'];
    final pos = (await changes('purchase_orders'))
        .where((j) => (j as Map)['id'] == po['id'])
        .map((j) => PurchaseOrderModel.fromJson(Map<String, dynamic>.from(j as Map)))
        .toList();
    out['down_po'] = [for (final p in pos) '${(p as dynamic).supplierInvoiceNumber}|${(p as dynamic).supplierInvoiceDate}'];
    final prods = (await changes('products'))
        .where((j) => (j as Map)['id'] == pid)
        .map((j) => ProductModel.fromJson(Map<String, dynamic>.from(j as Map)))
        .toList();
    out['down_product'] = [for (final p in prods) '${p.sanitaryRegistry}|${p.hasExpirationTracking}'];
  });
}
