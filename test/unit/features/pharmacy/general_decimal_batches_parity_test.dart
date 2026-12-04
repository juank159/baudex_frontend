// Negocio GENERAL con lotes de cantidades 2,5 / 0,75 / 10: todo lo que lee
// el campo ENTERO del lote (resumen, valoración, conteos y FIFO local) da
// EXACTAMENTE lo mismo que la 1.0.27. La 1.0.27 guardaba el entero truncado
// (`double.parse(x).toInt()`); aquí se compara contra esa fórmula.
import 'dart:ffi';
import 'dart:io';

import 'package:baudex_desktop/app/data/local/isar_database.dart';
import 'package:baudex_desktop/features/inventory/data/models/inventory_batch_model.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:baudex_desktop/features/inventory/data/repositories/inventory_offline_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';

import 'pharmacy_profile_helper.dart';

Map<String, dynamic> serverBatch(String id, String original, String current,
        String cost, String day) =>
    {
      'id': id,
      'productId': 'prod-1',
      'batchNumber': 'BATCH-$id',
      'originalQuantity': original,
      'currentQuantity': current,
      'unitCost': cost,
      'purchaseDate': '2026-11-${day}T15:00:00.000Z',
      'warehouseId': 'wh-1',
      'status': 'active',
      'createdAt': '2026-11-${day}T15:00:00.000Z',
      'updatedAt': '2026-11-${day}T15:00:00.000Z',
    };

/// Lo que guardaba la 1.0.27 (copiado de su `fromJson`/`toEntity`).
({int original, int current, int consumed, double totalCost}) v1027(
    Map<String, dynamic> json) {
  final original = double.parse(json['originalQuantity'].toString()).toInt();
  final current = double.parse(json['currentQuantity'].toString()).toInt();
  final cost = double.parse(json['unitCost'].toString());
  return (
    original: original,
    current: current,
    consumed: original - current,
    totalCost: current * cost,
  );
}

void main() {
  final jsons = [
    serverBatch('A', '5.500', '2.500', '1000.00', '01'),
    serverBatch('B', '0.750', '0.750', '2000.00', '02'),
    serverBatch('C', '10.000', '10.000', '300.00', '03'),
  ];

  IsarInventoryBatch download(Map<String, dynamic> json) =>
      IsarInventoryBatch.fromEntity(
          InventoryBatchModel.fromJson(json).toEntity());

  test('bajada: enteros, costo total y derivados idénticos a la 1.0.27', () {
    for (final json in jsons) {
      final old = v1027(json);
      final entity = InventoryBatchModel.fromJson(json).toEntity();
      final batch = download(json);
      for (final (original, current, consumed, totalCost) in [
        (entity.originalQuantity, entity.currentQuantity,
            entity.consumedQuantity, entity.totalCost),
        (batch.originalQuantity, batch.currentQuantity,
            batch.consumedQuantity, batch.totalCost),
      ]) {
        expect(original, old.original, reason: json['id'] as String);
        expect(current, old.current);
        expect(consumed, old.consumed);
        expect(totalCost, old.totalCost);
      }
      // Derivados que pintan las pantallas de lotes.
      expect(entity.hasStock, old.current > 0);
      expect(entity.currentValue, old.current * entity.unitCost);
      expect(entity.remainingQuantity, old.original - old.consumed);
      expect(batch.hasStock, old.current > 0);
      expect(batch.currentValue, old.current * batch.unitCost);
      // Ida y vuelta por Isar: la entidad sigue con los mismos enteros.
      expect(batch.toEntity().currentQuantity, old.current);
      expect(batch.toEntity().originalQuantity, old.original);
      expect(batch.toEntity().consumedQuantity, old.consumed);
    }
    // Valores concretos: 2,5 → 2 · 0,75 → 0 · 10 → 10 (truncado).
    expect(jsons.map((j) => download(j).currentQuantity), [2, 0, 10]);
    expect(jsons.map((j) => download(j).originalQuantity), [5, 0, 10]);
    expect(jsons.map((j) => download(j).consumedQuantity), [3, 0, 0]);
    // El decimal queda aparte, en los campos exactos.
    expect(jsons.map((j) => download(j).currentQtyExact), [2.5, 0.75, 10.0]);
    expect(jsons.map((j) => download(j).currentQty), [2.5, 0.75, 10.0]);
  });

  test('resumen, valoración y conteo (suman el entero): igual que la 1.0.27',
      () {
    final batches = jsons.map(download).toList();
    final old = jsons.map(v1027).toList();
    expect(batches.fold<int>(0, (s, b) => s + b.currentQuantity),
        old.fold<int>(0, (s, o) => s + o.current)); // 12
    expect(batches.fold<double>(0, (s, b) => s + b.currentQuantity * b.unitCost),
        old.fold<double>(0, (s, o) => s + o.totalCost)); // 5000
    expect(batches.where((b) => b.hasStock).length,
        old.where((o) => o.current > 0).length); // 2
    expect(batches.fold<int>(0, (s, b) => s + b.currentQuantity), 12);
    expect(
        batches.fold<double>(0, (s, b) => s + b.currentQuantity * b.unitCost),
        5000);
  });

  test('operaciones con enteros (venta, anulación, ajuste): mismos enteros y '
      'mismo estado que la 1.0.27', () {
    // 1.0.27 sobre el lote A (entero 2 de 5).
    final a = download(jsons[0]);
    a.consume(1);
    expect([a.currentQuantity, a.consumedQuantity], [1, 4]);
    expect(a.status, IsarInventoryBatchStatus.active);
    expect(() => a.consume(2), throwsException); // pedía más que el entero
    a.consume(1);
    expect([a.currentQuantity, a.consumedQuantity], [0, 5]);
    expect(a.status, IsarInventoryBatchStatus.depleted); // entero en 0
    expect(a.currentQtyExact, 0.5); // el decimal no se pierde
    a.addQuantity(2);
    expect([a.currentQuantity, a.consumedQuantity], [2, 3]);
    expect(a.status, IsarInventoryBatchStatus.active);
    a.updateQuantity(4);
    expect([a.currentQuantity, a.consumedQuantity], [4, 1]);
    // El lote de 0,75 (entero 0) no se podía consumir en la 1.0.27.
    final b = download(jsons[1]);
    expect(() => b.consume(1), throwsException);
    expect(b.currentQuantity, 0);
  });

  group('FIFO local sobre Isar', () {
    late Directory dir;
    late Isar isar;

    setUpAll(() async {
      final lib = '${Platform.environment['HOME']}/.pub-cache/hosted/pub.dev/'
          'isar_flutter_libs-3.1.0+1/macos/libisar.dylib';
      await Isar.initializeIsarCore(libraries: {Abi.current(): lib});
    });

    setUp(() async {
      Get.testMode = true;
      dir = await Directory.systemTemp.createTemp('isar_farmacia_paridad');
      isar = await Isar.open([IsarInventoryBatchSchema], directory: dir.path);
      IsarDatabase.debugSetDatabase(isar);
      await isar.writeTxn(
          () => isar.isarInventoryBatchs.putAll(jsons.map(download).toList()));
    });

    tearDown(() async {
      Get.reset();
      IsarDatabase.debugSetDatabase(null);
      await isar.close();
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    for (final profile in <String?>['sin servicio', 'general']) {
      test('perfil $profile: consume 2 de A y 10 de C; el de 0,75 no cuenta',
          () async {
        if (profile != 'sin servicio') useBusinessProfile(profile);
        final repo = InventoryOfflineRepository();
        Future<List<String>> fifo(int quantity) async =>
            (await repo.calculateFifoConsumption('prod-1', quantity)).fold(
              (f) => ['FALLA: $f ${f.message}'],
              (list) => [
                for (final c in list)
                  '${c.lot.lotNumber}:${c.quantityConsumed}:${c.totalCost}',
              ],
            );
        // Lo que daba la 1.0.27 con enteros 2 / 0 / 10.
        expect(await fifo(1), ['BATCH-A:1:1000.0']);
        expect(await fifo(12), ['BATCH-A:2:2000.0', 'BATCH-C:10:3000.0']);
        expect((await fifo(13)).single, contains('Faltan 1 unidades'));
      });
    }
  });
}
