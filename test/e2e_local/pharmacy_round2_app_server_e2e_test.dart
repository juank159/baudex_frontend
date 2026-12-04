// QA ronda 2 (farmacia entrega 1, app 1.0.29 ↔ servidor farmacia-entrega1).
// Código REAL de la app (modelos de recepción, mapper de la cola, conversión
// de la bajada a Isar, lector de vencimientos y Excel de auditoría) contra un
// servidor de PRUEBAS con un negocio en perfil 'pharmacy'.
//
//   BAUDEX_E2E_URL=http://127.0.0.1:3990/api \
//   BAUDEX_E2E_PLATFORM_KEY_FILE=archivo \
//   BAUDEX_E2E_BODIES_OUT=/ruta/salida.json \
//   flutter test test/e2e_local/pharmacy_round2_app_server_e2e_test.dart
//
// A) dos recepciones de UNA orden (FV-A en línea, FV-B sin internet por la cola)
//    → cada lote con su factura en servidor, bajada (delta y completa), Isar y Excel.
// B) venta sin internet de AYER con un lote que vencía ayer → se descuenta al subir.
// C) reloj atrás: venta subida con `soldAt` viejo consume un lote YA vencido.
// D) "Dar de baja": el ajuste negativo que arma la app, ¿descuenta el lote vencido?
import 'dart:convert';
import 'dart:io';

import 'package:baudex_desktop/app/data/local/full_sync_service.dart';
import 'package:baudex_desktop/app/data/local/sync/purchase_order_receive_mapper.dart';
import 'package:baudex_desktop/features/inventory/data/inventory_adjustment_payload.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:baudex_desktop/features/inventory/data/pharmacy_expiry_reader.dart';
import 'package:baudex_desktop/features/inventory/presentation/services/pharmacy_audit_export_service.dart';
import 'package:baudex_desktop/features/invoices/data/models/create_invoice_request_model.dart';
import 'package:baudex_desktop/features/invoices/domain/repositories/invoice_repository.dart';
import 'package:baudex_desktop/features/products/data/models/create_product_request_model.dart';
import 'package:baudex_desktop/features/products/domain/entities/product_price.dart';
import 'package:baudex_desktop/features/products/domain/repositories/product_repository.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/purchase_order_request_model.dart';
import 'package:baudex_desktop/features/purchase_orders/data/repositories/purchase_order_repository_impl.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/repositories/purchase_order_repository.dart';
import 'package:dio/dio.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';

import '../helpers/test_isar.dart';
import '../unit/features/pharmacy/pharmacy_profile_helper.dart';

final _env = Platform.environment;
final _base = _env['BAUDEX_E2E_URL'];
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

DateTime _bogotaNow() => DateTime.now().toUtc().subtract(const Duration(hours: 5));

String _day(int n) {
  final now = _bogotaNow();
  return DateTime.utc(now.year, now.month, now.day).add(Duration(days: n)).toIso8601String().substring(0, 10);
}

/// Mediodía de Bogotá del día [n] (relativo a hoy), en UTC, como lo manda la cola.
String _noonUtc(int n) => DateTime.parse('${_day(n)}T17:00:00Z').toIso8601String();

void main() {
  if (_base == null || !(_base!.startsWith('http://127.0.0.1') || _base!.startsWith('http://localhost'))) {
    test('omitida: falta BAUDEX_E2E_URL local', () {}, skip: true);
    return;
  }

  final run = DateTime.now().millisecondsSinceEpoch.toRadixString(16);
  final device = 'qa2-app-$run';
  late Dio dio;
  late String orgId;
  late Map cat, sup, cli;
  late Isar isar;
  final out = <String, dynamic>{'run': run};

  Future<Response> send(String method, String path, Object? body, String tag) async {
    out['body_$tag'] = body;
    final r = await dio.request(path, data: body, options: Options(method: method));
    out['http_$tag'] = r.statusCode;
    if ((r.statusCode ?? 500) >= 400) out['err_$tag'] = r.data;
    return r;
  }

  setUpAll(() async {
    useBusinessProfile('pharmacy');
    isar = await openTestIsar();
    final email = 'qa2-farm-$run@baudex.test';
    final anon = Dio(BaseOptions(baseUrl: _base!, validateStatus: (_) => true,
        headers: {'X-Device-Id': device, 'User-Agent': 'Baudex (Desktop; macOS 14)'}));
    final reg = await anon.post('/auth/register', data: {
      'email': email, 'password': 'Prueba123!', 'firstName': 'QA', 'lastName': 'R2',
      'organizationName': 'QA Farm R2 $run',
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
    final key = File(_env['BAUDEX_E2E_PLATFORM_KEY_FILE']!).readAsStringSync().trim();
    final r = await anon.patch('/admin/organizations/$orgId/business-profile',
        data: {'businessProfile': 'pharmacy', 'expiryQuarantineDays': 90},
        options: Options(headers: {'x-platform-admin-key': key}));
    expect(r.statusCode, 200, reason: '${r.data}');
    await dio.post('/cash-register/open', data: {'openingAmount': 100000});
    cat = _unwrap((await dio.post('/categories', data: {'name': 'Cat $run', 'slug': 'cat-$run'})).data) as Map;
    sup = _unwrap((await dio.post('/suppliers', data: {
      'name': 'Lab $run', 'documentType': 'nit', 'documentNumber': '8${run.hashCode % 100000000}'})).data) as Map;
    cli = _unwrap((await dio.post('/customers', data: {
      'firstName': 'Cli', 'lastName': run, 'documentType': 'cc', 'documentNumber': '2${run.hashCode % 99999999}',
      'email': 'cli2-$run@baudex.test', 'creditLimit': 5000000, 'paymentTerms': 30})).data) as Map;
  });

  tearDownAll(() async {
    await closeTestIsar(isar);
    final path = _env['BAUDEX_E2E_BODIES_OUT'];
    if (path != null) File(path).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
  });

  Future<String> product(String name) async {
    final body = CreateProductRequestModel.fromParams(
      name: '$name $run', sku: '$name-$run', categoryId: cat['id'] as String,
      stock: 0, minStock: 0, unit: 'unit',
      prices: const [CreateProductPriceParams(type: PriceType.price1, amount: 5000)],
      hasExpirationTracking: true, sanitaryRegistry: 'INVIMA PROD',
    ).toJson();
    final r = await send('POST', '/products', body, 'product_$name');
    return (_unwrap(r.data) as Map)['id'] as String;
  }

  Future<(String, List<Map<String, dynamic>>)> order(String pid, List<num> qtys) async {
    final po = _unwrap((await dio.post('/purchase-orders', data: {
      'supplierId': sup['id'], 'items': [
        for (var i = 0; i < qtys.length; i++) {'productId': pid, 'lineNumber': i + 1, 'quantity': qtys[i], 'unitCost': 1000},
      ]})).data) as Map<String, dynamic>;
    await dio.post('/purchase-orders/${po['id']}/approve', data: {});
    await dio.post('/purchase-orders/${po['id']}/send', data: {});
    final items = (po['items'] as List).cast<Map<String, dynamic>>()
      ..sort((a, b) => ((a['lineNumber'] ?? 0) as num).compareTo((b['lineNumber'] ?? 0) as num));
    return (po['id'] as String, items);
  }

  Future<Response> receiveOnline(String poId, String itemId, int q, String lot, String exp,
      {String? fv, String? fvDate, String tag = 'recv'}) {
    final p = ReceivePurchaseOrderParams(
      id: poId,
      items: [ReceivePurchaseOrderItemParams(itemId: itemId, receivedQuantity: q,
          supplierLotNumber: lot, expirationDate: exp, sanitaryRegistry: 'INV-$lot')],
      receivedDate: DateTime.now(), warehouseId: null,
      supplierInvoiceNumber: fv, supplierInvoiceDate: fvDate,
    );
    return send('POST', '/purchase-orders/$poId/receive', ReceivePurchaseOrderRequestModel.fromParams(p).toJson(), tag);
  }

  Future<Map<String, String>> lotsOf(String pid) async {
    final rows = await _sql('select "supplierLotNumber", "currentQuantity" from inventory_batches '
        'where "productId"=\'$pid\' and deleted_at is null order by 1');
    return {for (final l in rows.split('\n').where((l) => l.isNotEmpty)) l.split('|')[0]: l.split('|')[1]};
  }

  Map<String, dynamic> sale(String pid, double q, {String? soldAt}) {
    final j = CreateInvoiceRequestModel.fromParams(
      customerId: cli['id'] as String,
      items: [CreateInvoiceItemParams(description: 'Medicamento', quantity: q, unitPrice: 5000, productId: pid)],
      date: DateTime.now(), dueDate: DateTime.now().add(const Duration(days: 30)),
      paymentMethod: 'cash', status: 'paid',
    ).toJson();
    // Igual que sync_service al subir una venta de la cola: metadata.soldAt = createdAt de la operación.
    if (soldAt != null) j['metadata'] = {'soldAt': soldAt};
    return j;
  }

  test('A) dos recepciones con FV-A y FV-B: servidor, bajada, Isar y Excel', () async {
    final pid = await product('DosFacturas');
    final (poId, items) = await order(pid, [10]);
    final lotA = 'A-$run', lotB = 'B-$run';
    final r1 = await receiveOnline(poId, items[0]['id'] as String, 4, lotA, _day(200),
        fv: 'FV-A-$run', fvDate: _day(-5), tag: 'recv_A');
    expect(r1.statusCode, anyOf(200, 201), reason: '${r1.data}');

    // Recepción SIN internet: cola → JSON → mapper → toJson (como sync_service).
    final offline = ReceivePurchaseOrderParams(
      id: poId,
      items: [ReceivePurchaseOrderItemParams(itemId: items[0]['id'] as String, receivedQuantity: 6,
          supplierLotNumber: lotB, expirationDate: _day(300), sanitaryRegistry: 'INV-$lotB')],
      receivedDate: DateTime.now(), warehouseId: null,
      supplierInvoiceNumber: 'FV-B-$run', supplierInvoiceDate: _day(-1),
    );
    final queued = jsonDecode(jsonEncode(PurchaseOrderRepositoryImpl.receiveSyncData(offline))) as Map<String, dynamic>;
    out['queue_B'] = queued;
    final resend = ReceivePurchaseOrderRequestModel.fromParams(receiveParamsFromQueue(poId, queued)).toJson();
    final r2 = await send('POST', '/purchase-orders/$poId/receive', resend, 'recv_B_resend');
    expect(r2.statusCode, anyOf(200, 201), reason: '${r2.data}');

    // 1) Servidor
    final db = await _sql('select "supplierLotNumber", "expirationDate", "sanitaryRegistry", '
        'coalesce("supplierInvoiceNumber",\'NULL\'), coalesce("supplierInvoiceDate"::text,\'NULL\'), "currentQuantity" '
        'from inventory_batches where "productId"=\'$pid\' and deleted_at is null order by 1');
    out['A_db'] = db;
    expect(db, contains('$lotA|${_day(200)}|INV-$lotA|FV-A-$run|${_day(-5)}|4'));
    expect(db, contains('$lotB|${_day(300)}|INV-$lotB|FV-B-$run|${_day(-1)}|6'));

    // 2) Bajada delta (/sync/changes) con el convertidor real de la app → Isar.
    final ch = _unwrap((await dio.get('/sync/changes/inventory_batches',
        queryParameters: {'since': '1970-01-01T00:00:00.000000Z', 'limit': 500})).data);
    final chItems = ((ch is Map ? (ch['items'] ?? ch['changes'] ?? ch['data'] ?? []) : ch) as List)
        .map((j) => Map<String, dynamic>.from(j as Map))
        .where((j) => j['productId'] == pid)
        .toList();
    final rowsDelta = syncInventoryBatchRows(chItems).cast<IsarInventoryBatch>();
    out['A_delta'] = [for (final b in rowsDelta) '${b.supplierLotNumber}|${b.supplierInvoiceNumber}|${b.supplierInvoiceDate}'];

    // 2b) Bajada completa (/inventory/batches) → mismo convertidor.
    final full = _unwrap((await dio.get('/inventory/batches', queryParameters: {'productId': pid, 'limit': 50})).data);
    final fullItems = ((full is Map ? (full['data'] ?? full['items'] ?? []) : full) as List)
        .map((j) => Map<String, dynamic>.from(j as Map)).toList();
    final rowsFull = syncInventoryBatchRows(fullItems).cast<IsarInventoryBatch>();
    out['A_full'] = [for (final b in rowsFull) '${b.supplierLotNumber}|${b.supplierInvoiceNumber}|${b.supplierInvoiceDate}'];

    // 3) Isar (lo que guarda la bajada delta) y lector de Vencimientos.
    await isar.writeTxn(() => isar.isarInventoryBatchs.putAllByServerId(rowsDelta));
    final rows = await readPharmacyExpiryRows(isar, productId: pid);
    out['A_isar_rows'] = [for (final r in rows) '${r.supplierLotNumber}|${r.supplierInvoiceNumber}|${r.supplierInvoiceDate}|${r.sanitaryRegistry}|${r.expirationDate}'];

    // 4) Excel de auditoría.
    final bytes = PharmacyAuditExportService.buildExcel(rows: rows, today: DateTime.now(), quarantineDays: 90).encode()!;
    final sheet = Excel.decodeBytes(bytes).tables[PharmacyAuditExportService.sheetName]!;
    final xl = [
      for (final row in sheet.rows)
        row.map((c) => c?.value?.toString() ?? '').join(' | ')
    ].where((l) => l.contains(run)).toList();
    out['A_excel'] = xl;

    for (final (lot, fv, d) in [(lotA, 'FV-A-$run', _day(-5)), (lotB, 'FV-B-$run', _day(-1))]) {
      for (final (src, list) in [('delta', rowsDelta), ('full', rowsFull)]) {
        final b = list.firstWhere((b) => b.supplierLotNumber == lot);
        expect(b.supplierInvoiceNumber, fv, reason: '$src $lot');
        expect(b.supplierInvoiceDate?.toIso8601String().substring(0, 10), d, reason: '$src $lot');
      }
      final r = rows.firstWhere((r) => r.supplierLotNumber == lot);
      expect(r.supplierInvoiceNumber, fv, reason: 'isar $lot');
      expect(r.sanitaryRegistry, 'INV-$lot');
      final line = xl.firstWhere((l) => l.contains(lot), orElse: () => '');
      expect(line, contains(fv), reason: 'excel $lot: $line');
      final other = fv.contains('FV-A') ? 'FV-B-$run' : 'FV-A-$run';
      expect(line, isNot(contains(other)), reason: 'excel $lot no debe llevar la otra factura');
    }
  });

  test('B) venta sin internet de AYER, lote que vencía ayer → se descuenta al subir', () async {
    final pid = await product('Ayer');
    final (poId, items) = await order(pid, [5]);
    final r = await receiveOnline(poId, items[0]['id'] as String, 5, 'Y-$run', _day(-1), tag: 'recv_Y');
    expect(r.statusCode, anyOf(200, 201), reason: '${r.data}');
    final s = await send('POST', '/invoices', sale(pid, 3, soldAt: _noonUtc(-1)), 'sale_yesterday');
    out['B_lots'] = await lotsOf(pid);
    expect(s.statusCode, anyOf(200, 201), reason: '${s.data}');
    expect(double.parse((await lotsOf(pid))['Y-$run']!), 2);
  });

  test('C) reloj atrás: soldAt viejo consume un lote ya vencido (alcance)', () async {
    final res = <String, dynamic>{};
    for (final (tag, back) in [('31d', 31), ('400d', 400), ('3650d', 3650)]) {
      final pid = await product('Reloj$tag');
      final (poId, items) = await order(pid, [5]);
      await receiveOnline(poId, items[0]['id'] as String, 5, 'V$tag-$run', _day(-30), tag: 'recv_V$tag');
      final online = await send('POST', '/invoices', sale(pid, 2), 'sale_online_$tag');
      final s = await send('POST', '/invoices', sale(pid, 2, soldAt: _noonUtc(-back)), 'sale_clock_$tag');
      final inv = _unwrap(s.data);
      final id = inv is Map ? inv['id'] : null;
      res[tag] = {
        'online_http': online.statusCode,
        'soldAt_http': s.statusCode,
        'lote_restante': (await lotsOf(pid))['V$tag-$run'],
        'factura': id == null ? null : await _sql('select date::text, status from invoices where id=\'$id\''),
        'pago': id == null ? null : await _sql('select "paymentDate"::text from payments where "invoiceId"=\'$id\''),
      };
    }
    out['C'] = res;
    // Solo documenta: el hallazgo se reporta (no se cambia el servidor aquí).
    // ignore: avoid_print
    print('C) ${jsonEncode(res)}');
  });

  test('D) Dar de baja: el ajuste que arma la app descuenta el lote vencido', () async {
    final res = <String, dynamic>{};
    // D1: lote bueno G entra PRIMERO, el vencido V después (caso normal en farmacia).
    // D2: el vencido entra primero.
    for (final (tag, first, second) in [
      ('D1', ('G', 200), ('V', -3)),
      ('D2', ('V', -3), ('G', 200)),
    ]) {
      final pid = await product('Baja$tag');
      final (poId, items) = await order(pid, [5, 5]);
      await receiveOnline(poId, items[0]['id'] as String, 5, '${first.$1}-$tag-$run', _day(first.$2), tag: 'recv_${tag}_1');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await receiveOnline(poId, items[1]['id'] as String, 5, '${second.$1}-$tag-$run', _day(second.$2), tag: 'recv_${tag}_2');
      final wh = await _sql('select "warehouseId" from inventory_batches where "supplierLotNumber"=\'V-$tag-$run\'');
      // Lo que arma la app desde "Dar de baja": el ajuste lleva el lote.
      final batchId = await _sql('select id from inventory_batches where "supplierLotNumber"=\'V-$tag-$run\'');
      final body = relativeAdjustmentPayload({
        'productId': pid, 'adjustmentQuantity': -5, 'warehouseId': wh,
        'notes': 'Baja de lote vencido V-$tag', 'idempotencyKey': 'qa2-$tag-$run', 'unitCost': null,
        'batchId': batchId,
      });
      expect(body['batchId'], batchId);
      final r = await send('POST', '/inventory/adjustments/relative', body, 'writeoff_$tag');
      res[tag] = {
        'http': r.statusCode,
        'lotes': await lotsOf(pid),
        'stock': await _sql('select stock from products where id=\'$pid\''),
      };
    }
    out['D'] = res;
    // ignore: avoid_print
    print('D) ${jsonEncode(res)}');
    for (final tag in ['D1', 'D2']) {
      final lots = (res[tag] as Map)['lotes'] as Map<String, String>;
      expect(double.parse(lots['V-$tag-$run']!), 0, reason: '$tag: la baja debe vaciar el lote vencido; lotes=$lots');
      expect(double.parse(lots['G-$tag-$run']!), 5, reason: '$tag: el lote bueno no se toca; lotes=$lots');
    }
  });
}
