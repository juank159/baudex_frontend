// lib/features/inventory/presentation/controllers/inventory_batches_controller.dart
import 'dart:async';
import 'package:get/get.dart';
import 'package:flutter/material.dart';
import '../../../../app/core/utils/formatters.dart';
import '../../domain/entities/inventory_batch.dart';
import '../../domain/usecases/get_inventory_batches_usecase.dart';
import '../../domain/repositories/inventory_repository.dart';
import '../services/inventory_export_service.dart';
import '../services/pharmacy_audit_export_service.dart';
import '../../data/pharmacy_expiry_reader.dart';
import '../../domain/rules/pharmacy_expiry_rows.dart';
import '../../../settings/presentation/controllers/organization_controller.dart';
import '../../../../app/core/services/business_profile_service.dart';
import '../../../../app/data/local/isar_database.dart';
import 'package:baudex_desktop/app/core/errors/automatic_work.dart';
import 'package:baudex_desktop/app/core/theme/futuristic_notifications.dart';

class InventoryBatchesController extends GetxController {
  final GetInventoryBatchesUseCase getInventoryBatchesUseCase;

  /// `true` en la instancia de farmacia que cubre todo el negocio (lista de
  /// vencimientos): no toma el producto de la ruta ni carga lotes de uno.
  final bool wholeBusiness;

  InventoryBatchesController({
    required this.getInventoryBatchesUseCase,
    this.wholeBusiness = false,
  });

  /// Etiqueta de la instancia de farmacia de todo el negocio.
  static const String pharmacyTag = 'pharmacy-expiry';

  /// La instancia de farmacia de todo el negocio (se crea la primera vez).
  static InventoryBatchesController pharmacyInstance() {
    if (Get.isRegistered<InventoryBatchesController>(tag: pharmacyTag)) {
      return Get.find<InventoryBatchesController>(tag: pharmacyTag);
    }
    return Get.put<InventoryBatchesController>(
      InventoryBatchesController(
        getInventoryBatchesUseCase: Get.find<GetInventoryBatchesUseCase>(),
        wholeBusiness: true,
      ),
      tag: pharmacyTag,
    );
  }

  // ==================== CONTROLLERS ====================
  
  final TextEditingController searchTextController = TextEditingController();

  // ==================== REACTIVE VARIABLES ====================

  final RxList<InventoryBatch> inventoryBatches = <InventoryBatch>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool isLoadingMore = false.obs;
  final RxString error = ''.obs;
  final RxString productId = ''.obs;

  // Pagination
  final RxInt currentPage = 1.obs;
  final RxInt totalPages = 1.obs;
  final RxInt totalItems = 0.obs;
  final RxBool hasMore = false.obs;

  // Filters
  final RxString searchQuery = ''.obs;
  final RxString selectedWarehouse = ''.obs;
  final RxString selectedStatus = ''.obs;
  final RxBool showExpiredOnly = false.obs;
  final RxBool showNearExpiryOnly = false.obs;
  final RxBool showActiveOnly = false.obs;
  final RxString sortBy = 'purchaseDate'.obs;
  final RxString sortOrder = 'desc'.obs;

  // UI State
  final RxBool showFilters = false.obs;
  final RxInt selectedTab =
      0.obs; // 0: Todos, 1: Activos, 2: Vencidos, 3: Consumidos

  // Product info
  final RxString productName = ''.obs;
  final RxString productSku = ''.obs;

  @override
  void onInit() {
    super.onInit();
    // No llamar _initializeData aquí porque los parámetros de ruta
    // aún no están disponibles
  }

  @override
  void onReady() {
    super.onReady();
    // Llamar aquí cuando los parámetros de ruta ya están disponibles
    _initializeData();
  }

  @override
  void onClose() {
    searchTextController.dispose();
    super.onClose();
  }

  // ==================== INITIALIZATION ====================

  void _initializeData() async {
    if (wholeBusiness) return;
    // Obtener el productId desde los argumentos o parámetros de ruta
    final args = Get.arguments as Map<String, dynamic>?;
    final paramId = Get.parameters['productId'];

    if (args != null && args.containsKey('productId')) {
      productId.value = args['productId'] as String;
      productName.value = args['productName'] as String? ?? '';
      productSku.value = args['productSku'] as String? ?? '';
    } else if (paramId != null && paramId.isNotEmpty) {
      productId.value = paramId;
    }

    if (productId.value.isNotEmpty) {
      loadInventoryBatches();
    }
    // Si no hay productId, este controller fue cargado como dependencia indirecta
    // (ej: desde PO binding). No es un error, simplemente no aplica en este contexto.
  }

  // ==================== DATA LOADING ====================

  Future<void> _loadBatchCounts() async {
    try {

      // Cargar todos los lotes sin filtros para contar cada categoría
      final params = InventoryBatchQueryParams(
        productId: productId.value,
        page: 1,
        limit: 1000, // Cargar muchos para tener todos
        sortBy: 'purchaseDate',
        sortOrder: 'desc',
      );

      final result = await getInventoryBatchesUseCase(params);

      result.fold(
        (failure) {
        },
        (paginatedResult) {
          final allBatches = paginatedResult.data;

          // Calcular contadores
          activeBatchesCount.value = allBatches.where((b) => b.isActive).length;
          expiredBatchesCount.value =
              allBatches.where((b) => b.isExpiredByDate).length;
          consumedBatchesCount.value =
              allBatches.where((b) => b.isConsumed).length;

          // Actualizar el total FIJO (nunca cambia después de esto)
          totalFixedItems.value = allBatches.length;

        },
      );
    } catch (e) {
    }
  }

  Future<void> loadInventoryBatches({bool refresh = false}) async {
    try {
      if (refresh) {
        currentPage.value = 1;
        inventoryBatches.clear();
      }

      isLoading.value = refresh || inventoryBatches.isEmpty;
      isLoadingMore.value = !refresh && inventoryBatches.isNotEmpty;
      error.value = '';

      final params = InventoryBatchQueryParams(
        productId: productId.value,
        page: currentPage.value,
        limit: 20,
        search: searchQuery.value.isNotEmpty ? searchQuery.value : null,
        warehouseId:
            selectedWarehouse.value.isNotEmpty ? selectedWarehouse.value : null,
        status: _getSelectedStatus(),
        expiredOnly: showExpiredOnly.value ? true : null,
        nearExpiryOnly: showNearExpiryOnly.value ? true : null,
        activeOnly: showActiveOnly.value ? true : null,
        sortBy: sortBy.value,
        sortOrder: sortOrder.value,
      );

      final result = await getInventoryBatchesUseCase(params);

      result.fold(
        (failure) {
          error.value = failure.message;
          if (!AutomaticWork.swallow('Error al cargar lotes', failure.message)) FuturisticNotifications.showError(
            'Error al cargar lotes',
            failure.message,
          );
        },
        (paginatedResult) {

          if (refresh) {
            inventoryBatches.value = paginatedResult.data;
          } else {
            inventoryBatches.addAll(paginatedResult.data);
          }

          currentPage.value = paginatedResult.meta?.currentPage ?? 1;
          totalPages.value = paginatedResult.meta?.totalPages ?? 1;
          totalItems.value =
              paginatedResult.meta?.totalItems ?? paginatedResult.data.length;
          hasMore.value = paginatedResult.meta?.hasNext ?? false;

          // Calcular contadores SOLO la primera vez (nunca más)
          if (totalFixedItems.value == 0 && selectedTab.value == 0) {
            totalFixedItems.value = inventoryBatches.length;
            activeBatchesCount.value = inventoryBatches.where((b) => b.isActive).length;
            expiredBatchesCount.value = inventoryBatches.where((b) => b.isExpiredByDate).length;
            consumedBatchesCount.value = inventoryBatches.where((b) => b.isConsumed).length;
          }

          // Update product info from first batch if available
          if (inventoryBatches.isNotEmpty && productName.value.isEmpty) {
            final firstBatch = inventoryBatches.first;
            productName.value = firstBatch.productName;
            productSku.value = firstBatch.productSku;
          }

        },
      );
    } catch (e) {
      error.value = 'Error inesperado: $e';
      if (!AutomaticWork.swallow('Error al cargar lotes', 'Error inesperado: $e')) FuturisticNotifications.showError(
        'Error al cargar lotes',
        'Error inesperado: $e',
      );
    } finally {
      isLoading.value = false;
      isLoadingMore.value = false;
    }
  }

  InventoryBatchStatus? _getSelectedStatus() {
    if (selectedStatus.value.isEmpty) return null;
    return InventoryBatchStatus.values.firstWhere(
      (status) => status.name == selectedStatus.value,
    );
  }

  Future<void> loadMore() async {
    if (!hasMore.value || isLoadingMore.value) return;

    currentPage.value++;
    await loadInventoryBatches();
  }

  Future<void> refreshBatches() async {
    await loadInventoryBatches(refresh: true);
  }

  // ==================== SEARCH & FILTERS ====================

  void updateSearchQuery(String query) {
    searchQuery.value = query;
    // NO actualizar searchTextController.text aquí para evitar loop
    _debounceSearch();
  }

  void clearSearch() {
    searchQuery.value = '';
    searchTextController.clear();
    loadInventoryBatches(refresh: true);
  }

  Timer? _searchTimer;
  void _debounceSearch() {
    _searchTimer?.cancel();
    if (searchQuery.value.isEmpty) {
      // Si está vacío, buscar inmediatamente
      loadInventoryBatches(refresh: true);
    } else {
      // Si hay texto, esperar 800ms para evitar demasiadas peticiones
      _searchTimer = Timer(const Duration(milliseconds: 800), () {
        loadInventoryBatches(refresh: true);
      });
    }
  }

  void updateWarehouse(String? warehouse) {
    selectedWarehouse.value = warehouse ?? '';
    loadInventoryBatches(refresh: true);
  }

  void updateStatus(String? status) {
    selectedStatus.value = status ?? '';
    loadInventoryBatches(refresh: true);
  }

  void toggleExpiredOnly() {
    showExpiredOnly.value = !showExpiredOnly.value;
    if (showExpiredOnly.value) {
      showNearExpiryOnly.value = false;
      showActiveOnly.value = false;
    }
    loadInventoryBatches(refresh: true);
  }

  void toggleNearExpiryOnly() {
    showNearExpiryOnly.value = !showNearExpiryOnly.value;
    if (showNearExpiryOnly.value) {
      showExpiredOnly.value = false;
      showActiveOnly.value = false;
    }
    loadInventoryBatches(refresh: true);
  }

  void toggleActiveOnly() {
    showActiveOnly.value = !showActiveOnly.value;
    if (showActiveOnly.value) {
      showExpiredOnly.value = false;
      showNearExpiryOnly.value = false;
    }
    loadInventoryBatches(refresh: true);
  }

  void updateSort(String field, String order) {
    sortBy.value = field;
    sortOrder.value = order;
    loadInventoryBatches(refresh: true);
  }

  void toggleFilters() {
    showFilters.value = !showFilters.value;
  }

  void clearFilters() {
    searchQuery.value = '';
    selectedWarehouse.value = '';
    selectedStatus.value = '';
    showExpiredOnly.value = false;
    showNearExpiryOnly.value = false;
    showActiveOnly.value = false;
    sortBy.value = 'purchaseDate';
    sortOrder.value = 'desc';
    loadInventoryBatches(refresh: true);
  }

  // ==================== TAB MANAGEMENT ====================

  void switchTab(int index) {
    selectedTab.value = index;

    // Apply filters based on tab
    switch (index) {
      case 0: // Todos
        showActiveOnly.value = false;
        showExpiredOnly.value = false;
        showNearExpiryOnly.value = false;
        selectedStatus.value = '';
        break;
      case 1: // Activos
        showActiveOnly.value = true;
        showExpiredOnly.value = false;
        showNearExpiryOnly.value = false;
        selectedStatus.value = 'active';
        break;
      case 2: // Vencidos
        showActiveOnly.value = false;
        showExpiredOnly.value = true;
        showNearExpiryOnly.value = false;
        selectedStatus.value = '';
        break;
      case 3: // Agotados
        showActiveOnly.value = false;
        showExpiredOnly.value = false;
        showNearExpiryOnly.value = false;
        selectedStatus.value = 'depleted';
        break;
    }

    loadInventoryBatches(refresh: true);
  }

  // ==================== UI HELPERS ====================

  bool get hasCustomSort =>
      !(sortBy.value == 'purchaseDate' && sortOrder.value == 'desc');

  String getCurrentSortLabel() {
    switch ('${sortBy.value}_${sortOrder.value}') {
      case 'purchaseDate_desc':
        return hasCustomSort ? 'Más Reciente' : 'Ordenar';
      case 'purchaseDate_asc':
        return 'Más Antiguo';
      case 'expirationDate_asc':
        return 'Vence Próximo';
      case 'expirationDate_desc':
        return 'Vence Lejano';
      case 'currentQuantity_desc':
        return 'Mayor Cantidad';
      case 'currentQuantity_asc':
        return 'Menor Cantidad';
      default:
        return 'Ordenar';
    }
  }

  String formatCurrency(double amount) {
    return AppFormatters.formatCurrency(amount);
  }

  String formatDate(DateTime date) {
    return AppFormatters.formatDate(date);
  }

  Color getBatchStatusColor(InventoryBatch batch) {
    if (batch.isExpiredByDate) return Colors.red;
    if (batch.isNearExpiry) return Colors.orange;
    if (batch.isConsumed) return Colors.grey;
    if (batch.isActive) return Colors.green;
    return Colors.blue;
  }

  IconData getBatchStatusIcon(InventoryBatch batch) {
    if (batch.isExpiredByDate) return Icons.dangerous;
    if (batch.isNearExpiry) return Icons.warning;
    if (batch.isConsumed) return Icons.inventory_2;
    if (batch.isActive) return Icons.check_circle;
    return Icons.help;
  }

  String getBatchAgeText(InventoryBatch batch) {
    final days = batch.daysInStock;
    if (days == 0) return 'Hoy';
    if (days == 1) return '1 día';
    return '$days días';
  }

  String getExpiryText(InventoryBatch batch) {
    if (!batch.hasExpiry) return 'Sin vencimiento';

    final days = batch.daysUntilExpiry;
    if (days < 0) return 'Vencido hace ${(-days)} días';
    if (days == 0) return 'Vence hoy';
    if (days == 1) return 'Vence mañana';
    return 'Vence en $days días';
  }

  // ==================== NAVIGATION ====================

  void goToProductDetail() {
    if (productId.value.isNotEmpty) {
      Get.toNamed(
        '/products/detail/${productId.value}',
        arguments: {'productId': productId.value},
      );
    }
  }

  void goToProductKardex() {
    if (productId.value.isNotEmpty) {
      Get.toNamed(
        '/inventory/product/${productId.value}/kardex',
        arguments: {'productId': productId.value},
      );
    }
  }

  void goToPurchaseOrder(String? purchaseOrderId) {
    if (purchaseOrderId != null && purchaseOrderId.isNotEmpty) {
      Get.toNamed(
        '/purchase-orders/detail/$purchaseOrderId',
        arguments: {'purchaseOrderId': purchaseOrderId},
      );
    }
  }

  void goToSupplierDetail(String? supplierId) {
    if (supplierId != null && supplierId.isNotEmpty) {
      Get.toNamed(
        '/suppliers/detail/$supplierId',
        arguments: {'supplierId': supplierId},
      );
    }
  }

  // ==================== COMPUTED PROPERTIES ====================

  bool get hasBatches => inventoryBatches.isNotEmpty;
  bool get hasError => error.value.isNotEmpty;
  bool get hasFiltersApplied =>
      searchQuery.value.isNotEmpty ||
      selectedWarehouse.value.isNotEmpty ||
      selectedStatus.value.isNotEmpty ||
      showExpiredOnly.value ||
      showNearExpiryOnly.value ||
      showActiveOnly.value;

  String get displayTitle =>
      productName.value.isNotEmpty
          ? 'Lotes - ${productName.value}'
          : 'Lotes de Inventario';

  // Contadores fijos desde el backend o carga inicial completa
  final RxInt totalFixedItems = 0.obs; // Total FIJO (nunca cambia)
  final RxInt activeBatchesCount = 0.obs;
  final RxInt expiredBatchesCount = 0.obs;
  final RxInt nearExpiryBatchesCount = 0.obs;
  final RxInt consumedBatchesCount = 0.obs;

  int get totalCurrentQuantity =>
      inventoryBatches.fold(0, (sum, b) => sum + b.currentQuantity);
  double get totalCurrentValue =>
      inventoryBatches.fold(0.0, (sum, b) => sum + b.displayValue);
  

  String get summaryText {
    if (inventoryBatches.isEmpty) return 'No hay lotes para este producto';
    
    final currentLotes = inventoryBatches.length;
    int totalQuantity = 0;
    double totalValue = 0.0;
    
    // Calcular según el estado de los lotes
    for (final batch in inventoryBatches) {
      if (batch.isActive) {
        // Activos: cantidad actual + valor actual
        totalQuantity += batch.currentQuantity;
        totalValue += batch.currentValue;
      } else if (batch.isConsumed) {
        // Agotados: cantidad consumida + valor consumido
        totalQuantity += batch.consumedQuantity;
        totalValue += batch.consumedValue;
      } else {
        // Otros estados: usar cantidad actual + valor actual
        totalQuantity += batch.currentQuantity;
        totalValue += batch.currentValue;
      }
    }
    
    return '$currentLotes lotes • $totalQuantity unidades • ${formatCurrency(totalValue)}';
  }

  List<Map<String, dynamic>> get tabData {
    return [
      {
        'title': 'Todos', 
        'count': totalFixedItems.value, // FIJO: siempre muestra el total real
        'icon': Icons.inventory,
      },
      {
        'title': 'Activos',
        'count': activeBatchesCount.value,
        'icon': Icons.check_circle,
      },
      {
        'title': 'Vencidos',
        'count': expiredBatchesCount.value,
        'icon': Icons.dangerous,
      },
      {
        'title': 'Agotados',
        'count': consumedBatchesCount.value,
        'icon': Icons.inventory_2,
      },
    ];
  }

  // ==================== FARMACIA: CUARENTENA Y AUDITORÍA ====================
  //
  // Todo sale de la base del equipo (funciona sin internet) y solo se usa
  // si el negocio es farmacia. Sin producto elegido, cubre todo el negocio.

  /// Lector de los lotes con sus datos de farmacia. Por defecto, Isar.
  Future<List<PharmacyExpiryRow>> Function(String? productId)
      pharmacyRowsReader = (productId) => readPharmacyExpiryRows(
            IsarDatabase.instance.database,
            productId: productId,
          );

  final RxList<PharmacyExpiryRow> pharmacyRows = <PharmacyExpiryRow>[].obs;
  final Rx<PharmacyExpiryFilter> pharmacyFilter =
      PharmacyExpiryFilter.quarantine.obs;
  final RxBool pharmacyLoading = false.obs;
  final RxBool pharmacyExporting = false.obs;
  final RxString pharmacyError = ''.obs;
  final RxInt pharmacyQuarantineCount = 0.obs;
  final RxInt pharmacyExpiredCount = 0.obs;

  /// Hoy según el negocio y plazo de cuarentena con que se calculó la lista.
  DateTime pharmacyToday = BusinessProfileService.today();
  int pharmacyQuarantineDays = BusinessProfileService.quarantineDays;

  /// Lotes del filtro elegido ("Por vencer (cuarentena)" o "Vencidos").
  List<PharmacyExpiryRow> get pharmacyVisibleRows => filterPharmacyRows(
        pharmacyRows,
        pharmacyFilter.value,
        pharmacyToday,
        pharmacyQuarantineDays,
      );

  void setPharmacyFilter(PharmacyExpiryFilter filter) =>
      pharmacyFilter.value = filter;

  /// Carga los lotes y cuenta cuántos están por vencer y cuántos vencidos.
  /// No hace nada si el negocio no es farmacia.
  Future<void> loadPharmacyExpiry() async {
    if (!BusinessProfileService.isPharmacy) return;
    pharmacyLoading.value = true;
    pharmacyError.value = '';
    try {
      pharmacyToday = BusinessProfileService.today();
      pharmacyQuarantineDays = BusinessProfileService.quarantineDays;
      final rows = await pharmacyRowsReader(
        productId.value.isEmpty ? null : productId.value,
      );
      final counts =
          pharmacyCounts(rows, pharmacyToday, pharmacyQuarantineDays);
      pharmacyRows.assignAll(rows);
      pharmacyQuarantineCount.value = counts.quarantine;
      pharmacyExpiredCount.value = counts.expired;
    } catch (e) {
      pharmacyError.value = 'No se pudieron leer los lotes de este equipo.';
    } finally {
      pharmacyLoading.value = false;
    }
  }

  String? get _businessName {
    try {
      if (Get.isRegistered<OrganizationController>()) {
        return Get.find<OrganizationController>().currentOrganization?.name;
      }
    } catch (_) {}
    return null;
  }

  /// Reporte de auditoría (Excel) con todos los lotes cargados.
  Future<void> exportPharmacyAudit({bool share = false}) async {
    if (!BusinessProfileService.isPharmacy || pharmacyExporting.value) return;
    if (pharmacyRows.isEmpty) {
      FuturisticNotifications.showWarning(
        'Sin lotes',
        'Todavía no hay lotes en este equipo para el reporte.',
      );
      return;
    }
    pharmacyExporting.value = true;
    try {
      if (share) {
        await PharmacyAuditExportService.share(
          rows: pharmacyRows,
          today: pharmacyToday,
          quarantineDays: pharmacyQuarantineDays,
          businessName: _businessName,
        );
        return;
      }
      final path = await PharmacyAuditExportService.download(
        rows: pharmacyRows,
        today: pharmacyToday,
        quarantineDays: pharmacyQuarantineDays,
        businessName: _businessName,
      );
      if (path == null) return; // el usuario canceló
      FuturisticNotifications.showSuccess(
        'Reporte guardado',
        'Archivo "${path.split(RegExp(r'[\\/]')).last}" guardado.',
        duration: const Duration(seconds: 5),
      );
    } catch (e) {
      FuturisticNotifications.showError(
        'No se pudo generar el reporte',
        'Intenta de nuevo. Si sigue fallando, avísale a soporte.',
      );
    } finally {
      pharmacyExporting.value = false;
    }
  }

  // ==================== EXPORT FUNCTIONALITY ====================

  Future<void> exportBatchesToExcel() async {
    try {
      if (inventoryBatches.isEmpty) {
        FuturisticNotifications.showWarning('Sin datos', 'No hay lotes para compartir');
        return;
      }

      isLoading.value = true;
      await InventoryExportService.exportBatchesToExcel(
        inventoryBatches,
        productName.value,
      );
      FuturisticNotifications.showSuccess('Éxito', 'Lotes compartidos correctamente');
    } catch (e) {
      FuturisticNotifications.showError('Error', 'Error compartiendo Excel: $e');
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> downloadBatchesToExcel() async {
    try {
      if (inventoryBatches.isEmpty) {
        FuturisticNotifications.showWarning('Sin datos', 'No hay lotes para descargar');
        return;
      }

      isLoading.value = true;
      final filePath = await InventoryExportService.downloadBatchesToExcel(
        inventoryBatches,
        productName.value,
      );

      // Extract just the filename for cleaner notification
      final fileName = filePath.split('/').last;

      FuturisticNotifications.showSuccess(
        'Descarga completada',
        'Archivo "$fileName" guardado exitosamente',
        duration: const Duration(seconds: 5),
      );
    } catch (e) {
      if (e.toString().contains('cancelada por el usuario')) {
        FuturisticNotifications.showSuccess('Cancelado', 'Descarga cancelada');
      } else {
        if (!AutomaticWork.swallow('Error', 'Error descargando Excel: $e')) FuturisticNotifications.showError(
          'Error',
          'Error descargando Excel: $e',
        );
      }
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> exportBatchesToPdf() async {
    try {
      if (inventoryBatches.isEmpty) {
        FuturisticNotifications.showWarning('Sin datos', 'No hay lotes para compartir');
        return;
      }

      isLoading.value = true;
      await InventoryExportService.exportBatchesToPDF(
        inventoryBatches,
        productName.value,
      );
      FuturisticNotifications.showSuccess('Éxito', 'Lotes compartidos correctamente');
    } catch (e) {
      FuturisticNotifications.showError('Error', 'Error compartiendo PDF: $e');
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> downloadBatchesToPdf() async {
    try {
      if (inventoryBatches.isEmpty) {
        FuturisticNotifications.showWarning('Sin datos', 'No hay lotes para descargar');
        return;
      }

      isLoading.value = true;
      final filePath = await InventoryExportService.downloadBatchesToPDF(
        inventoryBatches,
        productName.value,
      );

      // Extract just the filename for cleaner notification
      final fileName = filePath.split('/').last;

      FuturisticNotifications.showSuccess(
        'Descarga completada',
        'Archivo "$fileName" guardado exitosamente',
        duration: const Duration(seconds: 5),
      );
    } catch (e) {
      if (e.toString().contains('cancelada por el usuario')) {
        FuturisticNotifications.showSuccess('Cancelado', 'Descarga cancelada');
      } else {
        if (!AutomaticWork.swallow('Error', 'Error descargando PDF: $e')) FuturisticNotifications.showError(
          'Error',
          'Error descargando PDF: $e',
        );
      }
    } finally {
      isLoading.value = false;
    }
  }
}
