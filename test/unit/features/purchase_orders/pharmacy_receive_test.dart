// Recepción de compra en farmacia: qué es obligatorio, qué viaja al
// servidor, qué queda en la cola sin internet y qué se reenvía después.
import 'dart:convert';

import 'package:baudex_desktop/app/core/errors/exceptions.dart';
import 'package:baudex_desktop/app/core/network/network_info.dart';
import 'package:baudex_desktop/app/data/local/sync/purchase_order_receive_mapper.dart';
import 'package:baudex_desktop/app/data/local/sync_queue.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/features/purchase_orders/data/datasources/purchase_order_local_datasource.dart';
import 'package:baudex_desktop/features/purchase_orders/data/datasources/purchase_order_remote_datasource.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/purchase_order_model.dart';
import 'package:baudex_desktop/features/purchase_orders/data/models/purchase_order_request_model.dart';
import 'package:baudex_desktop/features/purchase_orders/data/repositories/purchase_order_repository_impl.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/repositories/purchase_order_repository.dart';
import 'package:baudex_desktop/features/purchase_orders/domain/services/pharmacy_receipt_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';

import '../pharmacy/general_reference.dart';
import '../pharmacy/pharmacy_profile_helper.dart';

class _Remote extends Mock implements PurchaseOrderRemoteDataSource {}

class _Local extends Mock implements PurchaseOrderLocalDataSource {}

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

/// Recepción de una droguería: acetaminofén con lote, vencimiento e INVIMA;
/// la gaseosa no maneja vencimiento.
ReceivePurchaseOrderParams pharmacyParams() => ReceivePurchaseOrderParams(
      id: 'po-1',
      items: const [
        ReceivePurchaseOrderItemParams(
          itemId: 'item-1',
          receivedQuantity: 10,
          damagedQuantity: 0,
          missingQuantity: 0,
          supplierLotNumber: 'L2291',
          expirationDate: '2027-01-15',
          sanitaryRegistry: 'INVIMA 2019M-0012345',
        ),
        ReceivePurchaseOrderItemParams(
          itemId: 'item-2',
          receivedQuantity: 8,
          damagedQuantity: 0,
          missingQuantity: 0,
        ),
      ],
      receivedDate: DateTime.utc(2026, 12, 3, 15, 30),
      warehouseId: 'wh-1',
      supplierInvoiceNumber: 'FE-10234',
      supplierInvoiceDate: '2026-12-01',
    );

Map<String, dynamic> body(ReceivePurchaseOrderParams params) =>
    jsonDecode(jsonEncode(
            ReceivePurchaseOrderRequestModel.fromParams(params).toJson()))
        as Map<String, dynamic>;

void main() {
  setUpAll(() {
    registerFallbackValue(PurchaseOrderModel.fromJson(referenceOrderJson()));
    registerFallbackValue(const ReceivePurchaseOrderParams(id: 'x', items: []));
  });

  setUp(() => Get.testMode = true);
  tearDown(Get.reset);

  group('obligatorios (se validan en la app)', () {
    PharmacyReceiptLine line({
      bool tracks = true,
      int qty = 10,
      String? lot,
      DateTime? exp,
    }) =>
        PharmacyReceiptLine(
          itemId: 'item-1',
          productName: 'Acetaminofén 500 mg',
          receivedQuantity: qty,
          tracksExpiry: tracks,
          supplierLotNumber: lot,
          expirationDate: exp,
        );

    test('producto con vencimiento: lote y fecha obligatorios', () {
      final e = pharmacyReceiptLineErrors(line());
      expect(e.missingLot, isTrue);
      expect(e.missingExpiration, isTrue);
      expect(pharmacyReceiptLineErrors(line(lot: 'L1')).missingExpiration,
          isTrue);
      expect(pharmacyReceiptLineErrors(line(lot: '   ')).missingLot, isTrue);
      expect(
          pharmacyReceiptLineErrors(line(lot: 'L1', exp: DateTime(2027, 1, 15)))
              .hasErrors,
          isFalse);
    });

    test('producto sin vencimiento: nada es obligatorio', () {
      expect(pharmacyReceiptLineErrors(line(tracks: false)).hasErrors, isFalse);
    });

    test('línea de la que no se recibe nada: no se exige', () {
      expect(pharmacyReceiptLineErrors(line(qty: 0)).hasErrors, isFalse);
    });

    test('mensaje con el nombre del producto', () {
      final lines = [line()];
      expect(
        pharmacyReceiptErrorMessage(lines, pharmacyReceiptErrors(lines)),
        'Falta el lote o la fecha de vencimiento de Acetaminofén 500 mg.',
      );
    });

    test('fecha escrita: DD/MM/AAAA, y las que no existen no pasan', () {
      expect(parseDayMonthYear('15/01/2027'), DateTime(2027, 1, 15));
      expect(parseDayMonthYear('15012027'), DateTime(2027, 1, 15));
      expect(parseDayMonthYear('31/02/2027'), isNull);
      expect(parseDayMonthYear('15/01/27'), isNull);
      expect(parseDayMonthYear(''), isNull);
      expect(formatTypedDate('15012027'), '15/01/2027');
      expect(formatTypedDate('150'), '15/0');
    });
  });

  group('cuerpo que viaja al servidor', () {
    test('farmacia: lleva lote, vencimiento, INVIMA y factura del proveedor',
        () {
      useBusinessProfile('pharmacy');
      final json = body(pharmacyParams());
      expect(json['supplierInvoiceNumber'], 'FE-10234');
      expect(json['supplierInvoiceDate'], '2026-12-01');
      expect(json['receivedDate'], '2026-12-03T15:30:00.000Z');
      final first = (json['receivedItems'] as List).first as Map;
      expect(first['purchaseOrderItemId'], 'item-1');
      expect(first['receivedQuantity'], 10.0);
      expect(first['supplierLotNumber'], 'L2291');
      expect(first['expirationDate'], '2027-01-15');
      expect(first['sanitaryRegistry'], 'INVIMA 2019M-0012345');
      final second = (json['receivedItems'] as List)[1] as Map;
      expect(second.containsKey('sanitaryRegistry'), isFalse,
          reason: 'solo se envía si tiene valor');
    });

    test('farmacia sin factura ni INVIMA: no se inventan campos', () {
      useBusinessProfile('pharmacy');
      final json = body(referenceReceiveParams().first);
      expect(json.keys, ['receivedItems', 'receivedDate', 'notes']);
    });

    test('perfil apagado: los campos nuevos se quitan al enviar', () {
      useBusinessProfile('general');
      final json = body(pharmacyParams());
      expect(json.containsKey('supplierInvoiceNumber'), isFalse);
      expect(json.containsKey('supplierInvoiceDate'), isFalse);
      for (final item in json['receivedItems'] as List) {
        expect((item as Map).containsKey('sanitaryRegistry'), isFalse);
      }
      expect(json.keys, ['receivedItems', 'receivedDate', 'notes']);
    });
  });

  group('sin internet', () {
    late _Sync sync;
    late PurchaseOrderRepositoryImpl repo;
    late _Remote remote;
    late _Network network;

    setUp(() {
      sync = _Sync();
      Get.put<SyncService>(sync);
      final local = _Local();
      when(() => local.getCachedPurchaseOrderById(any())).thenAnswer(
          (_) async => PurchaseOrderModel.fromJson(referenceOrderJson()));
      when(() => local.cachePurchaseOrder(any())).thenAnswer((_) async {});
      network = _Network();
      when(() => network.isConnected).thenAnswer((_) async => false);
      remote = _Remote();
      repo = PurchaseOrderRepositoryImpl(
        remoteDataSource: remote,
        localDataSource: local,
        networkInfo: network,
      );
    });

    test('farmacia: la recepción queda en la cola con todos los datos',
        () async {
      useBusinessProfile('pharmacy');
      final result = await repo.receivePurchaseOrder(pharmacyParams());
      expect(result.isRight(), isTrue);
      verifyNever(() => remote.receivePurchaseOrder(any()));

      expect(sync.queued, hasLength(1), reason: 'una sola operación');
      final data = sync.queued.single;
      expect(data['action'], 'receive');
      expect(data['supplierInvoiceNumber'], 'FE-10234');
      expect(data['supplierInvoiceDate'], '2026-12-01');
      expect(data['warehouseId'], 'wh-1');
      final first = (data['items'] as List).first as Map;
      expect(first['supplierLotNumber'], 'L2291');
      expect(first['expirationDate'], '2027-01-15');
      expect(first['sanitaryRegistry'], 'INVIMA 2019M-0012345');

      // La orden queda en el equipo con la factura del proveedor.
      final order = result.getOrElse(() => throw StateError('sin orden'));
      expect(order.supplierInvoiceNumber, 'FE-10234');
      expect(order.supplierInvoiceDate, DateTime(2026, 12, 1));
    });

    test('al volver el internet: el reenvío conserva lote, vencimiento, '
        'INVIMA y factura (antes se descartaban)', () async {
      useBusinessProfile('pharmacy');
      await repo.receivePurchaseOrder(pharmacyParams());
      // La cola guarda el contenido como JSON.
      final stored = jsonDecode(jsonEncode(sync.queued.single))
          as Map<String, dynamic>;

      final resent = receiveParamsFromQueue('po-1', stored);
      final json = body(resent);
      expect(json['supplierInvoiceNumber'], 'FE-10234');
      expect(json['supplierInvoiceDate'], '2026-12-01');
      expect(json['receivedDate'], '2026-12-03T15:30:00.000Z');
      final first = (json['receivedItems'] as List).first as Map;
      expect(first['purchaseOrderItemId'], 'item-1');
      expect(first['receivedQuantity'], 10.0);
      expect(first['supplierLotNumber'], 'L2291');
      expect(first['expirationDate'], '2027-01-15');
      expect(first['sanitaryRegistry'], 'INVIMA 2019M-0012345');
      expect(resent.warehouseId, 'wh-1');
      // Lo mismo que habría salido en línea.
      expect(jsonEncode(json), jsonEncode(body(pharmacyParams())));
    });

    test('perfil apagado con la recepción en cola: sube sin los campos nuevos',
        () async {
      useBusinessProfile('pharmacy');
      await repo.receivePurchaseOrder(pharmacyParams());
      final stored = jsonDecode(jsonEncode(sync.queued.single))
          as Map<String, dynamic>;

      useBusinessProfile('general');
      final json = body(receiveParamsFromQueue('po-1', stored));
      expect(json.containsKey('supplierInvoiceNumber'), isFalse);
      expect(((json['receivedItems'] as List).first as Map)
          .containsKey('sanitaryRegistry'), isFalse);
      // Lote y vencimiento ya existían en el servidor: sí viajan.
      expect(((json['receivedItems'] as List).first as Map)['supplierLotNumber'],
          'L2291');
    });

    test('negocio general: aunque alguien pase campos de farmacia, la cola '
        'no los guarda', () async {
      useBusinessProfile('general');
      await repo.receivePurchaseOrder(pharmacyParams());
      final data = sync.queued.single;
      expect(data.containsKey('supplierInvoiceNumber'), isFalse);
      expect(data.containsKey('supplierInvoiceDate'), isFalse);
      for (final item in data['items'] as List) {
        expect((item as Map).containsKey('sanitaryRegistry'), isFalse);
      }
    });

    test('el servidor RECHAZA la recepción (400): no se encola', () async {
      useBusinessProfile('pharmacy');
      when(() => network.isConnected).thenAnswer((_) async => true);
      when(() => remote.receivePurchaseOrder(any())).thenThrow(
          const ServerException('Cantidad mayor a la pendiente', statusCode: 400));
      final result = await repo.receivePurchaseOrder(pharmacyParams());
      expect(result.isLeft(), isTrue);
      expect(sync.queued, isEmpty);
    });
  });

  group('orden creada y recibida sin internet (los ids de línea cambian)', () {
    final queued = [
      {
        'purchaseOrderItemId': 'local-1',
        'receivedQuantity': 10,
        'supplierLotNumber': 'L-A',
        'expirationDate': '2027-01-15',
        'sanitaryRegistry': 'INVIMA A',
      },
      {
        'purchaseOrderItemId': 'local-2',
        'receivedQuantity': 5,
        'supplierLotNumber': 'L-B',
        'expirationDate': '2027-06-30',
      },
    ];

    test('se busca por producto', () {
      final lots = lotDataForServerLines(
        serverProductIds: ['prod-2', 'prod-1'],
        localLines: const [
          LocalOrderLine(id: 'local-1', productId: 'prod-1'),
          LocalOrderLine(id: 'local-2', productId: 'prod-2'),
        ],
        queuedItems: queued,
      );
      expect(lots[0].supplierLotNumber, 'L-B');
      expect(lots[0].sanitaryRegistry, isNull);
      expect(lots[1].supplierLotNumber, 'L-A');
      expect(lots[1].expirationDate, '2027-01-15');
      expect(lots[1].sanitaryRegistry, 'INVIMA A');
    });

    test('el mismo producto dos veces en la orden: cada línea con su lote, '
        'en orden', () {
      final lots = lotDataForServerLines(
        serverProductIds: ['prod-1', 'prod-1'],
        localLines: const [
          LocalOrderLine(id: 'local-1', productId: 'prod-1'),
          LocalOrderLine(id: 'local-2', productId: 'prod-1'),
        ],
        queuedItems: queued,
      );
      expect(lots.map((l) => l.supplierLotNumber), ['L-A', 'L-B']);
    });

    test('la línea se identificó por producto al recibir', () {
      final lots = lotDataForServerLines(
        serverProductIds: ['prod-1'],
        localLines: const [LocalOrderLine(id: 'x', productId: 'prod-1')],
        queuedItems: [
          {
            'purchaseOrderItemId': 'prod-1',
            'receivedQuantity': 1,
            'supplierLotNumber': 'L-P',
          },
        ],
      );
      expect(lots.single.supplierLotNumber, 'L-P');
    });

    test('negocio general (cola sin lotes): todo vacío, como antes', () {
      final lots = lotDataForServerLines(
        serverProductIds: ['prod-1', 'prod-2'],
        localLines: const [
          LocalOrderLine(id: 'local-1', productId: 'prod-1'),
          LocalOrderLine(id: 'local-2', productId: 'prod-2'),
        ],
        queuedItems: [
          {'purchaseOrderItemId': 'local-1', 'receivedQuantity': 10},
          {'purchaseOrderItemId': 'local-2', 'receivedQuantity': 5},
        ],
      );
      expect(lots.every((l) => l.isEmpty), isTrue);
      expect(
          lotDataForServerLines(
            serverProductIds: ['prod-1'],
            localLines: const [],
            queuedItems: null,
          ).single.isEmpty,
          isTrue);
    });

    test('factura del proveedor inyectada en el CREATE', () {
      final invoice = queuedSupplierInvoice(
          {'supplierInvoiceNumber': 'FE-1', 'supplierInvoiceDate': '2026-12-01'});
      expect(invoice.number, 'FE-1');
      expect(invoice.date, '2026-12-01');
      expect(queuedSupplierInvoice(null).number, isNull);
    });
  });
}
