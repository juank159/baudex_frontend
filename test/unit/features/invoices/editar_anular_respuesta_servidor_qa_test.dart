// QA (sin commitear), ronda 2: el candidato `pagos-simultaneos` (c1706ee)
// ahora también devuelve la factura YA actualizada al EDITAR (PATCH) y al
// ANULAR (antes la leía antes del COMMIT: ítems viejos / estado sin anular).
// "Quitar pago" (DELETE /invoices/:id/payments/:pid) no lo llama ninguna
// versión de la app (1.0.21 a 1.0.32), así que no se prueba aquí.
//
// Aquí se alimenta el código REAL de la app (repositorio con internet, cola
// sin internet con SyncService.syncAll real, Isar real) con la respuesta VIEJA
// y con la NUEVA y se compara lo que queda guardado en el equipo.
//
// El servidor falso siempre aplica el cambio en su "base"; solo la respuesta
// difiere (old = foto de antes, new = foto de después).
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baudex_desktop/app/core/errors/exceptions.dart';
import 'package:baudex_desktop/app/core/network/api_interceptor.dart';
import 'package:baudex_desktop/app/core/network/dio_client.dart';
import 'package:baudex_desktop/app/core/network/network_info.dart';
import 'package:baudex_desktop/app/core/services/idempotency_service.dart';
import 'package:baudex_desktop/app/core/storage/secure_storage_service.dart';
import 'package:baudex_desktop/app/data/local/enums/isar_enums.dart';
import 'package:baudex_desktop/app/data/local/isar_database.dart';
import 'package:baudex_desktop/features/products/data/models/isar/isar_product.dart';
import 'package:baudex_desktop/app/data/local/sync_queue.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/auth/domain/entities/user.dart';
import 'package:baudex_desktop/features/auth/presentation/controllers/auth_controller.dart';
import 'package:baudex_desktop/features/invoices/data/datasources/invoice_local_datasource.dart';
import 'package:baudex_desktop/features/invoices/data/datasources/invoice_remote_datasource.dart';
import 'package:baudex_desktop/features/invoices/data/models/invoice_model.dart';
import 'package:baudex_desktop/features/invoices/data/models/isar/isar_invoice.dart';
import 'package:baudex_desktop/features/invoices/data/repositories/invoice_offline_repository_simple.dart';
import 'package:baudex_desktop/features/invoices/data/repositories/invoice_repository_impl.dart';
import 'package:baudex_desktop/features/invoices/domain/entities/invoice.dart';
import 'package:baudex_desktop/features/invoices/domain/repositories/invoice_repository.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:isar/isar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/test_isar.dart';

const _at = '2026-11-27T10:00:00.000Z';
const _customerId = 'b0000000-0000-4000-8000-000000000001';
const _bank = 'd0000000-0000-4000-8000-000000000001';

enum _Resp { old, fresh }

/// Cómo contesta el servidor falso los POST de pago.
enum _PayMode { ok, bank404 }

Map<String, dynamic> _invoiceJson(String id,
        {required String status,
        required double total,
        required double paid,
        List<Map<String, dynamic>> payments = const []}) =>
    {
      'id': id,
      'number': 'FV-${id.substring(id.length - 3)}',
      'date': _at,
      'dueDate': _at,
      'status': status,
      'paymentMethod': 'credit',
      'subtotal': total,
      'taxPercentage': 0,
      'taxAmount': 0,
      'discountPercentage': 0,
      'discountAmount': 0,
      'total': total,
      'paidAmount': paid,
      'balanceDue': total - paid > 0 ? total - paid : 0,
      'customerId': _customerId,
      'createdById': 'user-1',
      'items': [
        {
          'id': 'e$id'.substring(0, 36),
          'description': 'Servicio',
          'quantity': 1,
          'unitPrice': total,
          'discountPercentage': 0,
          'discountAmount': 0,
          'subtotal': total,
          'unit': 'und',
          'invoiceId': id,
          'createdAt': _at,
          'updatedAt': _at,
        }
      ],
      'payments': [...payments],
      'createdAt': _at,
      'updatedAt': _at,
    };

class _Server {
  late HttpServer _http;
  _Resp resp = _Resp.fresh;
  _PayMode payMode = _PayMode.ok;

  /// "Base" del servidor: factura por id.
  final db = <String, Map<String, dynamic>>{};
  final calls = <String>[];
  final patches = <Map<String, dynamic>>[];
  final seenKeys = <String>{};
  int _p = 0;

  /// Como el servidor real (IdempotencyInterceptor): misma clave
  /// `Idempotency-Key` → devuelve lo ya procesado, sin repetirlo.
  final idemCache = <String, Object>{};

  /// Claves `Idempotency-Key` recibidas en cada POST de pago múltiple.
  final multipleKeys = <String>[];

  /// Mientras sea true, el pago múltiple SÍ se guarda pero la respuesta no
  /// se puede leer: reproduce lo que veía la app vieja (y deja la operación
  /// trabada en la cola).
  bool unreadableMultiple = false;

  int get port => _http.port;
  String get baseUrl => 'http://127.0.0.1:$port/api';

  Map<String, dynamic> _copy(Map<String, dynamic> m) =>
      jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

  /// Aplica pagos al estado del servidor; devuelve (antes, después, pagos).
  (Map<String, dynamic>, Map<String, dynamic>, List<Map<String, dynamic>>) _pay(
      String id, List<Map<String, dynamic>> items) {
    final before = _copy(db[id]!);
    final inv = db[id]!;
    final created = <Map<String, dynamic>>[];
    for (final it in items) {
      // Como el servidor real: un pago con la misma clave no se repite.
      final key = it['idempotencyKey'] as String?;
      if (key != null && !seenKeys.add(key)) continue;
      final p = {
        'id': 'c1000000-0000-4000-8000-${(++_p).toString().padLeft(12, '0')}',
        'amount': it['amount'],
        'paymentMethod': it['paymentMethod'] ?? 'cash',
        'paymentDate': _at,
        'invoiceId': id,
        'createdById': 'user-1',
        'organizationId': 'org-1',
        'createdAt': _at,
        'updatedAt': _at,
      };
      created.add(p);
      (inv['payments'] as List).add(p);
      inv['paidAmount'] = (inv['paidAmount'] as num) + (it['amount'] as num);
    }
    final total = (inv['total'] as num).toDouble();
    final paid = (inv['paidAmount'] as num).toDouble();
    inv['balanceDue'] = total - paid > 0 ? total - paid : 0;
    inv['status'] = total - paid <= 0 ? 'paid' : 'partially_paid';
    return (before, _copy(inv), created);
  }

  Future<void> start() async {
    _http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _http.listen((req) async {
      final raw = await utf8.decoder.bind(req).join();
      void reply(int status, Object body) {
        req.response.statusCode = status;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(body));
        req.response.close();
      }

      final path = req.uri.path;
      if (path.endsWith('/health')) return reply(200, {'ok': true});
      calls.add('${req.method} $path');
      final seg = path.split('/'); // ['', 'api', 'invoices', id, ...]
      if (seg.length < 4 || seg[2] != 'invoices') {
        return reply(200, {'success': true, 'data': <String, dynamic>{}});
      }
      final id = seg[3];
      if (!db.containsKey(id)) {
        return reply(404, {'success': false, 'message': 'Factura no encontrada'});
      }
      final body = raw.isEmpty ? <String, dynamic>{} : jsonDecode(raw) as Map<String, dynamic>;

      if (req.method == 'GET' && seg.length == 4) {
        return reply(200, {'success': true, 'data': db[id]});
      }
      if (req.method == 'POST' && seg.length == 5 && seg[4] == 'confirm') {
        if (db[id]!['status'] != 'draft') {
          return reply(400, {
            'success': false,
            'statusCode': 400,
            'message': 'Solo se pueden confirmar facturas en borrador',
          });
        }
        final before = _copy(db[id]!);
        db[id]!['status'] = 'pending';
        return reply(200, {'success': true, 'data': resp == _Resp.old ? before : db[id]});
      }
      if (req.method == 'POST' && seg.length >= 5 && seg[4] == 'payments') {
        if (payMode == _PayMode.bank404) {
          return reply(404, {
            'success': false,
            'statusCode': 404,
            'message': 'Cuenta bancaria no encontrada',
          });
        }
        final multiple = seg.length == 6 && seg[5] == 'multiple';
        final idemKey = req.headers.value('idempotency-key');
        if (multiple && idemKey != null) multipleKeys.add(idemKey);
        Object? out = idemKey == null ? null : idemCache[idemKey];
        if (out == null) {
          final items = multiple
              ? (body['payments'] as List).cast<Map<String, dynamic>>()
              : [body];
          final (before, after, created) = _pay(id, items);
          final invoice = resp == _Resp.old ? before : after;
          out = !multiple
              ? {'success': true, 'data': invoice}
              // Forma REAL del servidor: SmartResponseInterceptor la envuelve.
              : {
                  'success': true,
                  'data': {
                    'invoice': invoice,
                    'payments': created,
                    'remainingBalance': after['balanceDue'],
                    'creditCreated': false,
                  },
                  'timestamp': _at,
                };
          if (idemKey != null) idemCache[idemKey] = out;
        }
        if (multiple && unreadableMultiple) {
          return reply(200, {'success': true, 'data': <String, dynamic>{}});
        }
        return reply(200, out);
      }
      if (req.method == 'POST' && seg.length == 5 && seg[4] == 'apply-balance') {
        final amount = (body['amount'] as num?) ?? 0;
        final (before, after, _) = _pay(id, [
          {'amount': amount, 'paymentMethod': 'client_balance'}
        ]);
        return reply(200, {
          'success': true,
          'data': {
            'invoice': resp == _Resp.old ? before : after,
            'balanceUsed': amount,
            'remainingBalance': 0,
            'remainingDebt': after['balanceDue'],
          },
          'timestamp': _at,
        });
      }
      if (req.method == 'POST' && seg.length == 5 && seg[4] == 'cancel') {
        final before = _copy(db[id]!);
        if (db[id]!['status'] == 'paid') {
          return reply(400, {'success': false, 'statusCode': 400, 'message': 'No se puede cancelar una factura pagada'});
        }
        db[id]!['status'] = 'cancelled';
        calls.add('CANCEL-APLICADO $id');
        return reply(200, {'success': true, 'data': resp == _Resp.old ? before : db[id]});
      }
      if (req.method == 'PATCH' && seg.length == 4) {
        final before = _copy(db[id]!);
        final inv = db[id]!;
        if (body['items'] is List) {
          var total = 0.0;
          var k = 0;
          final list = <Map<String, dynamic>>[];
          for (final it in (body['items'] as List).cast<Map<String, dynamic>>()) {
            final q = (it['quantity'] as num).toDouble();
            final p = (it['unitPrice'] as num).toDouble();
            total += q * p;
            list.add({
              'id': 'e1000000-0000-4000-8000-${(++k).toString().padLeft(12, '0')}',
              'description': it['description'],
              'quantity': q,
              'unitPrice': p,
              'discountPercentage': 0,
              'discountAmount': 0,
              'subtotal': q * p,
              'unit': it['unit'] ?? 'und',
              'productId': it['productId'],
              'invoiceId': id,
              'createdAt': _at,
              'updatedAt': _at,
            });
          }
          inv['items'] = list;
          inv['subtotal'] = total;
          inv['total'] = total;
          final paid = (inv['paidAmount'] as num).toDouble();
          inv['balanceDue'] = total - paid > 0 ? total - paid : 0;
        }
        if (body['notes'] != null) inv['notes'] = body['notes'];
        patches.add(body);
        return reply(200, {'success': true, 'data': resp == _Resp.old ? before : _copy(inv)});
      }
      reply(404, {'success': false, 'message': 'ruta no simulada'});
    });
  }

  Future<void> stop() => _http.close(force: true);
}

// ───────────── dobles (mismos que sale_routes_equivalence_test) ─────────────

class _Storage implements SecureStorageService {
  @override
  Future<String?> getToken() async => 'token-de-prueba';
  @override
  Future<bool> hasToken() async => true;
  @override
  Future<String> getOrCreateDeviceId() async => 'equipo-prueba';
  @override
  Future<String?> peekDeviceId() async => 'equipo-prueba';
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Client implements DioClient {
  _Client(String baseUrl, SecureStorageService storage)
      : _dio = Dio(BaseOptions(baseUrl: baseUrl, connectTimeout: const Duration(seconds: 3)))
          ..interceptors.add(ApiInterceptor(storage));
  final Dio _dio;

  Exception _convert(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return const RequestTimeoutException();
      case DioExceptionType.badResponse:
        final status = e.response?.statusCode;
        final data = e.response?.data;
        final message = data is Map ? (data['message']?.toString() ?? '') : '';
        if (status == 400) return ServerException('Solicitud incorrecta: $message', statusCode: 400);
        return ServerException('Error: $message', statusCode: status);
      default:
        return DioClient.connectionExceptionFor(e);
    }
  }

  Future<Response> _run(Future<Response> Function() f) async {
    try {
      return await f();
    } on DioException catch (e) {
      throw _convert(e);
    }
  }

  @override
  Future<Response> post(String endpoint,
          {dynamic data, Map<String, dynamic>? queryParameters, Options? options}) =>
      _run(() => _dio.post(endpoint, data: data, queryParameters: queryParameters, options: options));
  @override
  Future<Response> get(String endpoint, {Map<String, dynamic>? queryParameters, Options? options}) =>
      _run(() => _dio.get(endpoint, queryParameters: queryParameters, options: options));
  @override
  Future<Response> patch(String endpoint,
          {dynamic data, Map<String, dynamic>? queryParameters, Options? options}) =>
      _run(() => _dio.patch(endpoint, data: data, queryParameters: queryParameters, options: options));
  @override
  Future<Response> put(String endpoint,
          {dynamic data, Map<String, dynamic>? queryParameters, Options? options}) =>
      _run(() => _dio.put(endpoint, data: data, queryParameters: queryParameters, options: options));
  @override
  Future<Response> delete(String endpoint,
          {dynamic data, Map<String, dynamic>? queryParameters, Options? options}) =>
      _run(() => _dio.delete(endpoint, data: data, queryParameters: queryParameters, options: options));
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Net implements NetworkInfo {
  bool connected = true;
  @override
  Future<bool> get isConnected async => connected;
  @override
  bool get isServerReachable => connected;
  @override
  void markServerUnreachable() => connected = false;
  @override
  void resetServerReachability() => connected = true;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Auth extends GetxController implements AuthController {
  @override
  bool get isAuthenticated => true;
  @override
  User? get currentUser => User(
        id: 'user-1',
        firstName: 'Caja',
        lastName: 'Uno',
        email: 'caja@prueba.test',
        role: UserRole.user,
        status: UserStatus.active,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        organizationId: 'org-1',
        organizationSlug: 'org-1',
      );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _QueueOnlySync extends SyncService {
  _QueueOnlySync() : super(IsarDatabase.instance);
  @override
  Future<void> onInit() async {}
}

// ───────────────────────── utilidades ─────────────────────────

int _seq = 0;
String _newId() => 'f0000000-0000-4000-8000-${(++_seq).toString().padLeft(12, '0')}';

/// La factura existe igual en el servidor y en el equipo (sincronizada).
Future<String> _seedInvoice(_Server server, {String status = 'pending', double total = 10000}) async {
  final id = _newId();
  server.db[id] = _invoiceJson(id, status: status, total: total, paid: 0);
  await InvoiceLocalDataSourceImpl(storageService: _Storage())
      .cacheInvoice(InvoiceModel.fromJson(jsonDecode(jsonEncode(server.db[id])) as Map<String, dynamic>));
  return id;
}

Future<IsarInvoice> _isarInv(Isar isar, String id) async =>
    (await isar.isarInvoices.filter().serverIdEqualTo(id).findFirst())!;

/// Lo que muestra la app (lectura local-first = repo offline sobre Isar).
Future<Invoice> _shown(String id) async =>
    (await InvoiceOfflineRepositorySimple().getInvoiceById(id)).fold((f) => throw f.message, (i) => i);

String _fmt(IsarInvoice i) =>
    'pagado=${i.paidAmount.toStringAsFixed(0)} saldo=${i.balanceDue.toStringAsFixed(0)} '
    'estado=${i.status.name} pagosGuardados=${IsarInvoice.decodePayments(i.paymentsJson).length} '
    'isSynced=${i.isSynced}';

IsarProduct _product(String id, double stock) => IsarProduct.create(
      serverId: id,
      name: id,
      sku: 'SKU-$id',
      type: IsarProductType.product,
      status: IsarProductStatus.active,
      stock: stock,
      minStock: 0,
      categoryId: 'cat',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      isSynced: true,
      taxCategory: IsarTaxCategory.noGravado,
      taxRate: 0,
      isTaxable: false,
      hasRetention: false,
    );

/// Factura con 2 unidades de 'huevo' (5.000 c/u), igual en servidor y equipo,
/// y el producto en el equipo con 6 en stock (las 2 ya descontadas).
Future<String> _seedWithProduct(_Server server, Isar isar, {String status = 'pending'}) async {
  final id = _newId();
  final inv = _invoiceJson(id, status: status, total: 10000, paid: 0);
  final item = (inv['items'] as List).single as Map<String, dynamic>;
  item['productId'] = 'huevo';
  item['quantity'] = 2;
  item['unitPrice'] = 5000;
  item['subtotal'] = 10000;
  item['description'] = 'Huevo';
  server.db[id] = inv;
  await InvoiceLocalDataSourceImpl(storageService: _Storage())
      .cacheInvoice(InvoiceModel.fromJson(jsonDecode(jsonEncode(inv)) as Map<String, dynamic>));
  await isar.writeTxn(() => isar.isarProducts.put(_product('huevo', 6)));
  return id;
}

Future<double> _stock(Isar isar) async =>
    (await isar.isarProducts.filter().serverIdEqualTo('huevo').findFirst())!.stock;

String _items(IsarInvoice i) {
  final m = jsonDecode(i.metadataJson ?? '{}');
  final fromMeta = (m is Map && m['items'] is List) ? (m['items'] as List) : const [];
  return 'total=${i.total.toStringAsFixed(0)} items=${fromMeta.map((e) => '${e['quantity']}x${e['unitPrice']}').toList()}';
}

const _newItems = [
  CreateInvoiceItemParams(description: 'Huevo', quantity: 3, unitPrice: 3000, unit: 'und', productId: 'huevo'),
  CreateInvoiceItemParams(description: 'Leche', quantity: 1, unitPrice: 4000, unit: 'und', productId: 'leche'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Isar isar;
  late _Server server;

  setUpAll(() async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => ['wifi'],
    );
    isar = await openTestIsar();
    server = _Server();
    await server.start();
    dotenv.testLoad(fileInput: 'SERVER_IP=127.0.0.1\nSERVER_PORT=${server.port}\nAPP_ENV=development');
    Get.testMode = true;
  });

  tearDownAll(() async {
    await server.stop();
    await closeTestIsar(isar);
  });

  group('1. con internet', () {
    late InvoiceRepositoryImpl repo;

    setUp(() async {
      Get.reset();
      Get.testMode = true;
      Get.put<AuthController>(_Auth());
      Get.put<SyncService>(_QueueOnlySync());
      await isar.writeTxn(() => isar.clear());
      repo = InvoiceRepositoryImpl(
        remoteDataSource: InvoiceRemoteDataSourceImpl(dioClient: _Client(server.baseUrl, _Storage())),
        localDataSource: InvoiceLocalDataSourceImpl(storageService: _Storage()),
        networkInfo: _Net(),
        offlineRepository: InvoiceOfflineRepositorySimple(),
      );
    });

    for (final r in _Resp.values) {
      test('anular (pendiente, 2 huevos) — respuesta ${r.name}', () async {
        server.resp = r;
        final id = await _seedWithProduct(server, isar);
        final res = await repo.cancelInvoice(id);
        expect(res.isRight(), isTrue, reason: res.fold((f) => f.message, (_) => ''));
        final i = await _isarInv(isar, id);
        final shown = await _shown(id);
        final st = await _stock(isar);
        print('ONLINE anular [${r.name}] Isar: ${_fmt(i)} | app muestra ${shown.status.name} | '
            'pantalla recibe ${res.fold((_) => '', (v) => v.status.name)} | stock equipo=$st | servidor=${server.db[id]!['status']}');
        expect(server.db[id]!['status'], 'cancelled');
        expect(st, 6, reason: 'con internet la app no toca el stock local al anular (igual con las dos respuestas)');
        expect(i.status.name, r == _Resp.old ? 'pending' : 'cancelled');
      });

      test('editar borrador con ítems (10.000 → 13.000) — respuesta ${r.name}', () async {
        server.resp = r;
        final id = await _seedWithProduct(server, isar, status: 'draft');
        final res = await repo.updateInvoice(id: id, items: _newItems, notes: 'editada');
        expect(res.isRight(), isTrue, reason: res.fold((f) => f.message, (_) => ''));
        final i = await _isarInv(isar, id);
        final shown = await _shown(id);
        final st = await _stock(isar);
        print('ONLINE editar [${r.name}] Isar: ${_items(i)} ${_fmt(i)} | app muestra total=${shown.total} '
            'items=${shown.items.length} | stock equipo=$st | PATCH enviados=${server.patches.length}');
        expect(server.patches, hasLength(1));
        expect(server.db[id]!['total'], 13000);
        expect(st, 6, reason: 'editar un borrador no mueve stock en el equipo');
        if (r == _Resp.old) {
          expect(i.total, 10000, reason: 'vieja: el equipo queda con la factura SIN la edición');
          expect(shown.items, hasLength(1));
        } else {
          expect(i.total, 13000);
          expect(shown.items, hasLength(2), reason: 'sin ítems duplicados');
          expect(shown.status, InvoiceStatus.draft);
        }
        server.patches.clear();
      });
    }
  });

  group('2. sin internet + cola (SyncService.syncAll real)', () {
    late SyncService sync;
    late NetworkInfoImpl net;
    final offline = InvoiceOfflineRepositorySimple();

    Future<List<SyncOperation>> invoiceOps() async =>
        (await isar.syncOperations.where().findAll()).where((o) => o.entityType == 'Invoice').toList();

    setUp(() async {
      Get.reset();
      Get.testMode = true;
      await isar.writeTxn(() => isar.clear());
      net = NetworkInfoImpl(Connectivity());
      final client = _Client(server.baseUrl, _Storage());
      Get.put<AuthController>(_Auth());
      Get.put<SecureStorageService>(_Storage());
      Get.put<IsarDatabase>(IsarDatabase.instance);
      Get.put<IdempotencyService>(IdempotencyService());
      Get.put<NetworkInfo>(net);
      Get.put<DioClient>(client);
      sync = SyncService(IsarDatabase.instance);
      Get.put<SyncService>(sync);
      for (var i = 0; i < 50 && !sync.isOnline; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(sync.isOnline, isTrue);
    });

    tearDown(() async {
      sync.onClose();
      net.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });

    Future<void> drain() async {
      for (var k = 0; k < 3; k++) {
        await sync.syncAll(ignoreBackoff: true);
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }

    for (final r in _Resp.values) {
      test('anular sin internet (devuelve 2 al stock) y luego cola — respuesta ${r.name}', () async {
        server.resp = r;
        server.calls.clear();
        final id = await _seedWithProduct(server, isar);
        final res = await offline.cancelInvoice(id);
        expect(res.isRight(), isTrue, reason: res.fold((f) => f.message, (_) => ''));
        final before = '${_fmt(await _isarInv(isar, id))} stock=${await _stock(isar)}';
        await drain();
        final i = await _isarInv(isar, id);
        final st = await _stock(isar);
        final ops = await invoiceOps();
        print('COLA anular [${r.name}] antes de subir: $before | después: ${_fmt(i)} stock=$st | '
            'servidor=${server.db[id]!['status']} anulaciones aplicadas=${server.calls.where((c) => c.startsWith('CANCEL-APLICADO')).length} '
            '| ops=${ops.map((o) => o.status.name).toList()}');
        expect(server.db[id]!['status'], 'cancelled');
        expect(server.calls.where((c) => c.startsWith('CANCEL-APLICADO')), hasLength(1), reason: 'se anula UNA vez');
        expect(ops.every((o) => o.status == SyncStatus.completed), isTrue);
        expect(st, 8, reason: 'el stock devuelto en el equipo no se pierde ni se devuelve dos veces');
        expect(i.status.name, r == _Resp.old ? 'pending' : 'cancelled');
      });

      test('editar borrador sin internet y luego cola — respuesta ${r.name}', () async {
        server.resp = r;
        server.patches.clear();
        final id = await _seedWithProduct(server, isar, status: 'draft');
        final res = await offline.updateInvoice(id: id, items: _newItems, notes: 'editada');
        expect(res.isRight(), isTrue, reason: res.fold((f) => f.message, (_) => ''));
        final before = _items(await _isarInv(isar, id));
        await drain();
        final i = await _isarInv(isar, id);
        final shown = await _shown(id);
        final ops = await invoiceOps();
        print('COLA editar [${r.name}] antes: $before | después: ${_items(i)} ${_fmt(i)} items app=${shown.items.length} '
            '| PATCH=${server.patches.length} servidor total=${server.db[id]!['total']} | ops=${ops.map((o) => o.status.name).toList()}');
        expect(server.patches, hasLength(1), reason: 'sube UNA vez');
        expect(ops.every((o) => o.status == SyncStatus.completed), isTrue);
        // La cola NO usa la respuesta del PATCH: el equipo queda igual con las
        // dos respuestas. (Ya existía: editar ÍTEMS sin internet no cambia los
        // ítems en el equipo ni los manda al servidor; solo notas/fechas/etc.)
        expect(server.patches.single.containsKey('items'), isFalse);
        expect(server.patches.single['notes'], 'editada');
        expect(i.total, 10000);
        expect(i.notes, 'editada');
        expect(shown.items, hasLength(1));
      });
    }
  });
}
