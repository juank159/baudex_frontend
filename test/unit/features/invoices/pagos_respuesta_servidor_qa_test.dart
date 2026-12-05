// QA (sin commitear): el servidor candidato `pagos-simultaneos` cambia la
// RESPUESTA de abono / pago múltiple / confirmar: antes devolvía la factura
// SIN el cambio (leída antes del COMMIT), ahora la devuelve ya actualizada.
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
import 'package:baudex_desktop/app/data/local/isar_database.dart';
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

  // ───────────── 1. Con internet: la respuesta se guarda tal cual ─────────────
  group('1. con internet (InvoiceRepositoryImpl → cacheInvoice → lectura local)', () {
    late InvoiceRepositoryImpl repo;
    late _Net net;

    setUp(() async {
      Get.reset();
      Get.testMode = true;
      Get.put<AuthController>(_Auth());
      Get.put<SyncService>(_QueueOnlySync());
      await isar.writeTxn(() => isar.clear());
      net = _Net();
      repo = InvoiceRepositoryImpl(
        remoteDataSource: InvoiceRemoteDataSourceImpl(dioClient: _Client(server.baseUrl, _Storage())),
        localDataSource: InvoiceLocalDataSourceImpl(storageService: _Storage()),
        networkInfo: net,
        offlineRepository: InvoiceOfflineRepositorySimple(),
      );
      server.payMode = _PayMode.ok;
    });

    for (final r in _Resp.values) {
      test('abono 4.000 sobre 10.000 — respuesta ${r.name}', () async {
        server.resp = r;
        final id = await _seedInvoice(server);
        final res = await repo.addPayment(
            invoiceId: id, amount: 4000, paymentMethod: PaymentMethod.cash);
        expect(res.isRight(), isTrue, reason: res.fold((f) => f.message, (_) => ''));
        final i = await _isarInv(isar, id);
        final shown = await _shown(id);
        print('ONLINE abono [${r.name}] Isar: ${_fmt(i)} | app muestra pagado=${shown.paidAmount}');
        expect(server.db[id]!['paidAmount'], 4000, reason: 'el servidor sí lo tiene');
        if (r == _Resp.old) {
          expect(i.paidAmount, 0, reason: 'vieja: el equipo queda SIN el abono');
          expect(i.status.name, 'pending');
        } else {
          expect(i.paidAmount, 4000, reason: 'nueva: correcto, sin doble conteo');
          expect(i.balanceDue, 6000);
          expect(i.status.name, 'partiallyPaid');
        }
      });

      test('confirmar borrador — respuesta ${r.name}', () async {
        server.resp = r;
        final id = await _seedInvoice(server, status: 'draft');
        final res = await repo.confirmInvoice(id);
        expect(res.isRight(), isTrue, reason: res.fold((f) => f.message, (_) => ''));
        final i = await _isarInv(isar, id);
        print('ONLINE confirmar [${r.name}] Isar: ${_fmt(i)} | entidad devuelta ${res.fold((_) => '', (v) => v.status.name)}');
        expect(i.status.name, r == _Resp.old ? 'draft' : 'pending');
      });

      test('pago múltiple 3.000+2.000 — respuesta ${r.name} (forma real envuelta)', () async {
        server.resp = r;
        final id = await _seedInvoice(server);
        final res = await repo.addMultiplePayments(invoiceId: id, payments: const [
          PaymentItemData(amount: 3000, paymentMethod: PaymentMethod.cash),
          PaymentItemData(amount: 2000, paymentMethod: PaymentMethod.bankTransfer, bankAccountId: _bank),
        ]);
        final i = await _isarInv(isar, id);
        final err = res.fold((f) => f.message, (_) => null);
        print('ONLINE pago múltiple [${r.name}] resultado=${err ?? 'ok'} | servidor pagado=${server.db[id]!['paidAmount']} | Isar: ${_fmt(i)}');
        expect(server.db[id]!['paidAmount'], 5000);
        expect(err, isNull, reason: 'el servidor lo guardó: la app no debe decir "Error inesperado"');
        if (r == _Resp.fresh) {
          expect(i.paidAmount, 5000, reason: 'nueva: correcto, sin doble conteo');
          expect(i.balanceDue, 5000);
          expect(i.status.name, 'partiallyPaid');
          expect(res.fold((_) => null, (v) => v.paymentsCreated), 2);
        }
      });

      test('aplicar saldo a favor 2.000 — respuesta ${r.name} (forma real envuelta)', () async {
        server.resp = r;
        final id = await _seedInvoice(server);
        final ds = InvoiceRemoteDataSourceImpl(dioClient: _Client(server.baseUrl, _Storage()));
        final res = await ds.applyClientBalance(id, amount: 2000);
        expect(server.db[id]!['paidAmount'], 2000);
        expect(res.balanceUsed, 2000);
        expect(res.remainingDebt, 8000);
        // Lo que la pantalla copia tal cual (sin sumar nada encima).
        expect(res.invoice.paidAmount, r == _Resp.fresh ? 2000 : 0);
      });
    }
  });

  // ───────────── 2-4. Sin internet + cola (SyncService real) ─────────────
  group('2-4. sin internet + cola (SyncService.syncAll real)', () {
    late SyncService sync;
    late NetworkInfoImpl net;
    final offline = InvoiceOfflineRepositorySimple();

    Future<List<SyncOperation>> invoiceOps() async =>
        (await isar.syncOperations.where().findAll()).where((o) => o.entityType == 'Invoice').toList();

    setUp(() async {
      Get.reset();
      Get.testMode = true;
      await isar.writeTxn(() => isar.clear());
      server.payMode = _PayMode.ok;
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
      test('abono sin internet 4.000 y luego cola — respuesta ${r.name}', () async {
        server.resp = r;
        final id = await _seedInvoice(server);
        final res = await offline.addPayment(invoiceId: id, amount: 4000, paymentMethod: PaymentMethod.cash);
        expect(res.isRight(), isTrue);
        final before = _fmt(await _isarInv(isar, id));
        await drain();
        final i = await _isarInv(isar, id);
        final ops = await invoiceOps();
        print('COLA abono [${r.name}] antes de subir: $before | después: ${_fmt(i)} | '
            'servidor pagado=${server.db[id]!['paidAmount']} | ops=${ops.map((o) => o.status.name).toList()}');
        expect(server.db[id]!['paidAmount'], 4000, reason: 'subió UNA vez');
        expect(ops.every((o) => o.status == SyncStatus.completed), isTrue);
        if (r == _Resp.old) {
          expect(i.paidAmount, 0, reason: 'vieja: el equipo retrocede y lo da por sincronizado');
          expect(i.isSynced, isTrue);
        } else {
          expect(i.paidAmount, 4000, reason: 'nueva: correcto y sin doble conteo');
          expect(i.status.name, 'partiallyPaid');
        }
      });

      test('pago múltiple sin internet 3.000+2.000 y luego cola — respuesta ${r.name}', () async {
        server.resp = r;
        final id = await _seedInvoice(server);
        final res = await offline.addMultiplePayments(invoiceId: id, payments: const [
          PaymentItemData(amount: 3000, paymentMethod: PaymentMethod.cash),
          PaymentItemData(amount: 2000, paymentMethod: PaymentMethod.bankTransfer, bankAccountId: _bank),
        ]);
        expect(res.isRight(), isTrue, reason: res.fold((f) => f.message, (_) => ''));
        final before = _fmt(await _isarInv(isar, id));
        await drain();
        final i = await _isarInv(isar, id);
        final ops = await invoiceOps();
        print('COLA pago múltiple [${r.name}] antes: $before | después: ${_fmt(i)} | '
            'servidor pagado=${server.db[id]!['paidAmount']} pagos=${(server.db[id]!['payments'] as List).length} | '
            'ops=${ops.map((o) => '${o.status.name} retries=${o.retryCount} err=${o.error}').toList()} | '
            'llamadas=${server.calls.where((c) => c.contains(id)).length}');
        expect(ops.every((o) => o.status == SyncStatus.completed), isTrue,
            reason: 'ya no queda pendiente para siempre');
        expect(server.db[id]!['paidAmount'], 5000, reason: 'subió UNA vez');
        expect((server.db[id]!['payments'] as List).length, 2);
        expect(i.isSynced, isTrue);
        if (r == _Resp.fresh) {
          expect(i.paidAmount, 5000, reason: 'nueva: correcto y sin doble conteo');
          expect(IsarInvoice.decodePayments(i.paymentsJson), hasLength(2));
          expect(i.status.name, 'partiallyPaid');
        }
      });

      test('confirmar sin internet y luego cola — respuesta ${r.name}', () async {
        server.resp = r;
        final id = await _seedInvoice(server, status: 'draft');
        final res = await offline.confirmInvoice(id);
        expect(res.isRight(), isTrue, reason: res.fold((f) => f.message, (_) => ''));
        final before = _fmt(await _isarInv(isar, id));
        await drain();
        final i = await _isarInv(isar, id);
        final ops = await invoiceOps();
        print('COLA confirmar [${r.name}] antes: $before | después: ${_fmt(i)} | servidor=${server.db[id]!['status']} '
            '| ops=${ops.map((o) => o.status.name).toList()}');
        expect(server.db[id]!['status'], 'pending');
        expect(ops.every((o) => o.status == SyncStatus.completed), isTrue);
        expect(i.status.name, r == _Resp.old ? 'draft' : 'pending');
      });
    }

    for (final expired in [false, true])
    test('pago múltiple YA trabado en la cola (app vieja): al actualizar se completa solo y sin duplicar'
        '${expired ? ' — clave del servidor ya vencida (>14 días): lo frenan las claves por pago' : ''}', () async {
      server.resp = _Resp.fresh;
      server.multipleKeys.clear();
      final id = await _seedInvoice(server);
      // App vieja: el servidor lo guarda pero la app no entiende la respuesta.
      server.unreadableMultiple = true;
      final res = await offline.addMultiplePayments(invoiceId: id, payments: const [
        PaymentItemData(amount: 3000, paymentMethod: PaymentMethod.cash),
        PaymentItemData(amount: 2000, paymentMethod: PaymentMethod.bankTransfer, bankAccountId: _bank),
      ]);
      expect(res.isRight(), isTrue);
      await drain();
      var ops = await invoiceOps();
      expect(ops.single.status, isNot(SyncStatus.completed), reason: 'trabada como en los equipos');
      expect(ops.single.retryCount, greaterThan(0));
      expect(server.db[id]!['paidAmount'], 5000, reason: 'el servidor ya lo tenía');
      final stuckAttempts = server.multipleKeys.length;

      // Llega la versión nueva (la respuesta se lee bien).
      server.unreadableMultiple = false;
      if (expired) server.idemCache.clear();
      await drain();
      ops = await invoiceOps();
      final i = await _isarInv(isar, id);
      print('COLA trabada→actualizada intentos=${server.multipleKeys.length} (trabada=$stuckAttempts) '
          'claves distintas=${server.multipleKeys.toSet().length} | servidor pagado=${server.db[id]!['paidAmount']} '
          'pagos=${(server.db[id]!['payments'] as List).length} | Isar: ${_fmt(i)}');
      expect(ops.single.status, SyncStatus.completed);
      expect(server.multipleKeys.length, greaterThan(stuckAttempts));
      expect(server.multipleKeys.toSet(), hasLength(1),
          reason: 'cada reintento usa la MISMA clave de idempotencia');
      expect(server.db[id]!['paidAmount'], 5000, reason: 'no se duplicó');
      expect((server.db[id]!['payments'] as List).length, 2);
      expect(i.paidAmount, 5000);
      expect(i.isSynced, isTrue);
      expect(i.status.name, 'partiallyPaid');
    });

    test('3. confirmar encolado y otro equipo ya lo confirmó (400 borrador): se da por hecho', () async {
      final id = await _seedInvoice(server, status: 'draft');
      expect((await offline.confirmInvoice(id)).isRight(), isTrue);
      server.db[id]!['status'] = 'pending'; // el otro equipo confirmó primero
      server.calls.clear();
      await drain();
      final ops = await invoiceOps();
      final i = await _isarInv(isar, id);
      final confirms = server.calls.where((c) => c == 'POST /api/invoices/$id/confirm').length;
      print('COLA confirmar-400 ops=${ops.map((o) => '${o.status.name} retries=${o.retryCount}').toList()} '
          '| POST confirm=$confirms | GET=${server.calls.where((c) => c == 'GET /api/invoices/$id').length} | Isar: ${_fmt(i)}');
      expect(ops.single.status, SyncStatus.completed);
      expect(confirms, 1, reason: 'no queda reintentando');
      expect(i.status.name, 'pending');
    });

    test('4. abono encolado con cuenta bancaria ajena/borrada (404): qué pasa', () async {
      server.payMode = _PayMode.bank404;
      final id = await _seedInvoice(server);
      // El aviso al usuario es un snackbar de GetX: sin pantalla en la prueba
      // revienta al dibujarse. Puede dispararse ya en la subida automática
      // que lanza el propio encolado (dentro de addPayment), así que TODO el
      // flujo corre en la zona vigilada; cada intento de aviso se cuenta como
      // "se avisó".
      final notices = <Object>[];
      final done = Completer<void>();
      var queued = false;
      runZonedGuarded(() async {
        try {
          final res = await offline.addPayment(
              invoiceId: id, amount: 4000, paymentMethod: PaymentMethod.bankTransfer, bankAccountId: _bank);
          queued = res.isRight();
          server.calls.clear();
          await drain();
          done.complete();
        } catch (e, st) {
          if (!done.isCompleted) done.completeError(e, st);
        }
      }, (e, _) => notices.add(e));
      await done.future;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(queued, isTrue);
      print('COLA abono-404 avisos intentados al usuario (snackbar)=${notices.length}');
      expect(notices, isNotEmpty, reason: 'se intentó avisar al usuario del rechazo');
      final ops = await invoiceOps();
      final i = await _isarInv(isar, id);
      final posts = server.calls.where((c) => c == 'POST /api/invoices/$id/payments').length;
      print('COLA abono-404 ops=${ops.map((o) => '${o.status.name} retries=${o.retryCount} err=${o.error}').toList()} '
          '| POST en 3 pasadas=$posts | Isar: ${_fmt(i)} | servidor pagado=${server.db[id]!['paidAmount']}');
      expect(ops.single.status, isNot(SyncStatus.completed), reason: 'nunca se da por subido');
      expect(server.db[id]!['paidAmount'], 0);
    });
  });
}
