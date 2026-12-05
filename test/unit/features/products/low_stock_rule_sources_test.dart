// Regla única de stock bajo en TODAS las fuentes que leen la base del
// equipo (sin internet): lista de productos, estadísticas de productos,
// contador del tablero, saldos de inventario (repositorio y datasource) y
// estadísticas de inventario. Base Isar temporal, nunca la real.
import 'package:baudex_desktop/app/data/local/enums/isar_enums.dart';
import 'package:baudex_desktop/features/dashboard/data/datasources/dashboard_local_datasource_isar.dart';
import 'package:baudex_desktop/features/inventory/data/datasources/inventory_local_datasource_isar.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:baudex_desktop/features/inventory/data/repositories/inventory_offline_repository.dart';
import 'package:baudex_desktop/features/inventory/domain/repositories/inventory_repository.dart';
import 'package:baudex_desktop/features/products/data/models/isar/isar_product.dart';
import 'package:baudex_desktop/features/products/data/repositories/product_offline_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';

import '../../../helpers/test_isar.dart';

void main() {
  late Isar isar;

  IsarProduct product(
    String id, {
    required double stock,
    required double minStock,
    IsarProductType type = IsarProductType.product,
    IsarProductStatus status = IsarProductStatus.active,
  }) =>
      IsarProduct.create(
        serverId: id,
        name: 'Producto $id',
        sku: 'SKU-$id',
        type: type,
        status: status,
        stock: stock,
        minStock: minStock,
        categoryId: 'cat',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        isSynced: true,
        taxCategory: IsarTaxCategory.noGravado,
        taxRate: 0,
        isTaxable: false,
        hasRetention: false,
      );

  IsarInventoryBatch batch(String productId, int qty) => IsarInventoryBatch.create(
        serverId: 'lote-$productId',
        productId: productId,
        productName: 'Producto $productId',
        productSku: 'SKU-$productId',
        batchNumber: 'L-$productId',
        originalQuantity: qty,
        currentQuantity: qty,
        consumedQuantity: 0,
        unitCost: 1000,
        totalCost: qty * 1000,
        entryDate: DateTime(2026, 1, 1),
        status: IsarInventoryBatchStatus.active,
        warehouseId: 'w1',
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
        isSynced: true,
      );

  // Esperados con stock bajo: a (3 de 5), b (agotado, 0 de 5), g (5 de 5).
  const expected = {'a', 'b', 'g'};

  setUp(() async {
    isar = await openTestIsar();
    await isar.writeTxn(() async {
      await isar.isarProducts.putAll([
        product('a', stock: 3, minStock: 5),
        product('b', stock: 0, minStock: 5), // agotado: SÍ cuenta
        product('c', stock: 0, minStock: 0), // sin mínimo: no
        product('d', stock: 0, minStock: 5, type: IsarProductType.service),
        product('e', stock: 1, minStock: 5, status: IsarProductStatus.inactive),
        product('f', stock: 10, minStock: 5),
        product('g', stock: 5, minStock: 5), // igual al mínimo: sí
      ]);
      await isar.isarInventoryBatchs.putAll([
        batch('a', 3),
        batch('b', 0),
        batch('e', 1),
        batch('f', 10),
        batch('g', 5),
      ]);
    });
  });

  tearDown(() => closeTestIsar(isar));

  test('productos: lista de stock bajo, filtro y estadística', () async {
    final repo = ProductOfflineRepository(database: TestIsarDatabase(isar));
    final low = (await repo.getLowStockProducts()).getOrElse(() => []);
    expect(low.map((p) => p.id).toSet(), expected);

    final filtered = (await repo.getProducts(lowStock: true, limit: 50))
        .getOrElse(() => throw 'falló');
    expect(filtered.data.map((p) => p.id).toSet(), expected);

    final stats = (await repo.getProductStats()).getOrElse(() => throw 'falló');
    expect(stats.lowStock, 3);
  });

  test('tablero sin internet: mismo número', () async {
    final ds = DashboardLocalDataSourceIsar(
      database: TestIsarDatabase(isar),
      businessClock: (d) => d,
      now: () => DateTime(2026, 11, 12, 15),
    );
    final stats = await ds.getCachedDashboardStats(
      startDate: DateTime(2026, 11, 12),
      endDate: DateTime(2026, 11, 12, 23, 59, 59),
    );
    expect(stats!.products.lowStockProducts, 3);
  });

  test('inventario › saldos: filtro "Stock bajo" incluye agotados', () async {
    final repo = InventoryOfflineRepository(database: TestIsarDatabase(isar));
    final low = (await repo.getBalances(
            const InventoryBalanceQueryParams(lowStock: true, limit: 50)))
        .getOrElse(() => throw 'falló');
    expect(low.data.map((b) => b.productId).toSet(), expected);

    final stats = (await repo.getInventoryStats(const InventoryStatsParams()))
        .getOrElse(() => throw 'falló');
    expect(stats.movementsByType['lowStock'], 3);
  });

  test('inventario sin lotes en el equipo: usa el stock del producto', () async {
    // Producto con stock 50 y mínimo 5 sin lotes descargados: no es stock
    // bajo (antes, con la regla nueva, habría salido como agotado).
    await isar.writeTxn(
        () => isar.isarProducts.put(product('h', stock: 50, minStock: 5)));
    final repo = InventoryOfflineRepository(database: TestIsarDatabase(isar));
    final low = (await repo.getBalances(
            const InventoryBalanceQueryParams(lowStock: true, limit: 50)))
        .getOrElse(() => throw 'falló');
    expect(low.data.map((b) => b.productId), isNot(contains('h')));
  });

  test('datasource de saldos: usa el mínimo real (antes 10 fijo)', () async {
    final ds = InventoryLocalDataSourceIsar(TestIsarDatabase(isar));
    final low = await ds.getCachedBalances(
        const InventoryBalanceQueryParams(lowStock: true, limit: 50));
    // b tiene un lote en 0; d (servicio) no tiene lotes.
    expect(low!.data.map((b) => b.productId).toSet(), expected);
    final f = await ds.getCachedBalanceByProduct('f');
    expect(f!.isLowStock, isFalse);
    expect(f.minStock, 5);
    final a = await ds.getCachedBalanceByProduct('a');
    expect(a!.isLowStock, isTrue);
  });
}
