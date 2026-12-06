// lib/features/suppliers/presentation/controllers/supplier_detail_controller.dart
import 'dart:async';
import 'package:get/get.dart';
import 'package:isar/isar.dart';
import '../../../../app/data/local/isar_database.dart';
import '../../../purchase_orders/data/models/isar/isar_purchase_order.dart';
import '../../domain/rules/supplier_purchase_summary.dart';
import '../../../../app/config/constants/api_constants.dart';
import '../../../../app/core/network/dio_client.dart';
import '../../../../app/core/network/network_info.dart';
import '../../../../app/core/utils/tolerant_json.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../app/core/theme/futuristic_notifications.dart';
import '../../../../app/core/mixins/sync_auto_refresh_mixin.dart';
import '../../../../app/core/utils/formatters.dart';
import '../../domain/entities/supplier.dart';
import '../../domain/usecases/get_supplier_by_id_usecase.dart';
import '../../domain/usecases/delete_supplier_usecase.dart';
import '../../domain/usecases/update_supplier_usecase.dart';
import 'package:baudex_desktop/app/core/errors/automatic_work.dart';
import 'suppliers_controller.dart';

class SupplierDetailController extends GetxController with SyncAutoRefreshMixin {
  final GetSupplierByIdUseCase getSupplierByIdUseCase;
  final DeleteSupplierUseCase deleteSupplierUseCase;
  final UpdateSupplierUseCase updateSupplierUseCase;

  /// Órdenes de compra del proveedor guardadas en el equipo (para el
  /// resumen de compras). Inyectable en pruebas.
  final Future<List<SupplierOrderFact>> Function(String supplierId)
      loadOrderFacts;

  SupplierDetailController({
    required this.getSupplierByIdUseCase,
    required this.deleteSupplierUseCase,
    required this.updateSupplierUseCase,
    Future<List<SupplierOrderFact>> Function(String supplierId)? loadOrderFacts,
    Future<Map<String, dynamic>?> Function(String supplierId)? loadServerStats,
  })  : loadOrderFacts = loadOrderFacts ?? _localOrderFacts,
        loadServerStats = loadServerStats ?? _serverStats;

  /// Estadísticas que calcula el servidor (con internet). Inyectable.
  final Future<Map<String, dynamic>?> Function(String supplierId)
      loadServerStats;

  /// `GET /suppliers/:id/purchase-stats`. Con el servidor viejo (404), sin
  /// internet o con cualquier error: null, y queda el cálculo local.
  static Future<Map<String, dynamic>?> _serverStats(String supplierId) async {
    try {
      if (supplierId.startsWith('supplier_offline_')) return null;
      if (!Get.isRegistered<DioClient>() || !Get.isRegistered<NetworkInfo>()) {
        return null;
      }
      if (!await Get.find<NetworkInfo>().isConnected) return null;
      final response = await Get.find<DioClient>()
          .get('${ApiConstants.supplierById(supplierId)}/purchase-stats');
      final data = unwrapData(response.data,
          looksLikeIt: (m) => m.containsKey('totalOrders'));
      return data is Map ? Map<String, dynamic>.from(data) : null;
    } catch (_) {
      return null;
    }
  }

  /// Lee las órdenes del proveedor de la base del equipo (con o sin
  /// internet). Si la base no está lista, resumen vacío.
  static Future<List<SupplierOrderFact>> _localOrderFacts(
      String supplierId) async {
    try {
      final Isar isar = IsarDatabase.instance.database;
      final orders = await isar.isarPurchaseOrders
          .filter()
          .supplierIdEqualTo(supplierId)
          .and()
          .deletedAtIsNull()
          .findAll();
      return orders
          .map((o) => SupplierOrderFact(
                status: o.status.name,
                totalAmount: o.totalAmount,
                orderDate: o.orderDate,
                createdAt: o.createdAt,
              ))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  // ==================== REACTIVE VARIABLES ====================

  final Rx<Supplier?> supplier = Rx<Supplier?>(null);
  final RxBool isLoading = false.obs;
  final RxBool isUpdatingStatus = false.obs;
  final RxBool isDeleting = false.obs;
  final RxString error = ''.obs;
  final RxString supplierId = ''.obs;

  /// Resumen de compras (órdenes, total comprado, última compra, promedio
  /// mensual) calculado con las órdenes del equipo. Antes era siempre cero.
  final Rx<SupplierPurchaseSummary> purchaseSummary =
      SupplierPurchaseSummary.empty.obs;

  // UI State
  final RxInt selectedTab = 0.obs; // 0: General, 1: Comercial, 2: Historial
  final RxBool showAllDetails = false.obs;

  @override
  void onInit() {
    super.onInit();
    setupSyncListener();
    _initializeData();
  }

  @override
  Future<void> onSyncCompleted() async {
    if (supplierId.value.isNotEmpty) {
      await loadSupplier();
    }
  }

  // ==================== INITIALIZATION ====================

  void _initializeData() {
    // Obtener el ID del proveedor desde los argumentos o parámetros de ruta
    final args = Get.arguments as Map<String, dynamic>?;
    final paramId = Get.parameters['id'];

    if (args != null && args.containsKey('supplierId')) {
      supplierId.value = args['supplierId'] as String;
    } else if (paramId != null) {
      supplierId.value = paramId;
    }

    if (supplierId.value.isNotEmpty) {
      loadSupplier();
    } else {
      error.value = 'ID de proveedor no válido';
    }
  }

  // ==================== DATA LOADING ====================

  Future<void> loadSupplier() async {
    try {
      isLoading.value = true;
      error.value = '';

      final result = await getSupplierByIdUseCase(supplierId.value);

      result.fold(
        (failure) {
          error.value = failure.message;
          if (!AutomaticWork.swallow('Error', failure.message)) Get.snackbar(
            'Error',
            failure.message,
            snackPosition: SnackPosition.TOP,
            backgroundColor: Colors.red.shade100,
            colorText: Colors.red.shade800,
          );
        },
        (loadedSupplier) {
          supplier.value = loadedSupplier;
          unawaited(loadPurchaseSummary());
        },
      );
    } catch (e) {
      error.value = 'Error inesperado: $e';
      if (!AutomaticWork.swallow('Error', 'Error inesperado: $e')) Get.snackbar(
        'Error',
        'Error inesperado: $e',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.red.shade100,
        colorText: Colors.red.shade800,
      );
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> loadPurchaseSummary() async {
    final id = supplier.value?.id ?? supplierId.value;
    if (id.isEmpty) return;
    // Primero lo del equipo (al instante, con o sin internet)…
    final facts = await loadOrderFacts(id);
    if (isClosed) return;
    purchaseSummary.value =
        SupplierPurchaseSummary.fromOrders(facts, now: DateTime.now());
    // …y si el servidor tiene sus estadísticas, esas mandan.
    final server = SupplierPurchaseSummary.fromServer(await loadServerStats(id));
    if (server != null && !isClosed) purchaseSummary.value = server;
  }

  Future<void> refreshSupplier() async {
    await loadSupplier();
  }

  // ==================== SUPPLIER ACTIONS ====================

  Future<void> toggleSupplierStatus() async {
    if (supplier.value == null) return;

    try {
      isUpdatingStatus.value = true;

      final newStatus =
          supplier.value!.status == SupplierStatus.active
              ? SupplierStatus.inactive
              : SupplierStatus.active;

      final params = UpdateSupplierParams(
        id: supplier.value!.id,
        status: newStatus,
      );

      final result = await updateSupplierUseCase(params);

      result.fold(
        (failure) {
          if (!AutomaticWork.swallow('Error', failure.message)) Get.snackbar(
            'Error',
            failure.message,
            snackPosition: SnackPosition.TOP,
            backgroundColor: Colors.red.shade100,
            colorText: Colors.red.shade800,
          );
        },
        (updatedSupplier) {
          supplier.value = updatedSupplier;

          final statusText =
              updatedSupplier.status == SupplierStatus.active
                  ? 'activado'
                  : 'desactivado';

          Get.snackbar(
            'Éxito',
            'Proveedor $statusText correctamente',
            snackPosition: SnackPosition.TOP,
            backgroundColor: Colors.green.shade100,
            colorText: Colors.green.shade800,
          );
        },
      );
    } catch (e) {
      if (!AutomaticWork.swallow('Error', 'Error inesperado: $e')) Get.snackbar(
        'Error',
        'Error inesperado: $e',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.red.shade100,
        colorText: Colors.red.shade800,
      );
    } finally {
      isUpdatingStatus.value = false;
    }
  }

  Future<void> deleteSupplier() async {
    if (supplier.value == null) return;

    try {
      final result = await Get.dialog<bool>(
        AlertDialog(
          title: const Text('Confirmar eliminación'),
          content: Text(
            '¿Está seguro de que desea eliminar el proveedor "${supplier.value!.name}"?\n\n'
            'Esta acción no se puede deshacer.',
          ),
          actions: [
            TextButton(
              onPressed: () => Get.back(result: false),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              onPressed: () => Get.back(result: true),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red,
                foregroundColor: Colors.white,
              ),
              child: const Text('Eliminar'),
            ),
          ],
        ),
      );

      if (result == true) {
        isDeleting.value = true;

        final deleteResult = await deleteSupplierUseCase(supplier.value!.id);

        deleteResult.fold(
          (failure) {
            if (!AutomaticWork.swallow('Error', failure.message)) Get.snackbar(
              'Error',
              failure.message,
              snackPosition: SnackPosition.TOP,
              backgroundColor: Colors.red.shade100,
              colorText: Colors.red.shade800,
            );
          },
          (_) {
            Get.snackbar(
              'Éxito',
              'Proveedor eliminado correctamente',
              snackPosition: SnackPosition.TOP,
              backgroundColor: Colors.green.shade100,
              colorText: Colors.green.shade800,
            );

            // Quitarlo de la lista antes de volver a ella.
            if (Get.isRegistered<SuppliersController>()) {
              Get.find<SuppliersController>()
                  .removeSupplierFromList(supplier.value!.id);
            }
            Get.back(result: true);
          },
        );
      }
    } catch (e) {
      if (!AutomaticWork.swallow('Error', 'Error inesperado: $e')) Get.snackbar(
        'Error',
        'Error inesperado: $e',
        snackPosition: SnackPosition.TOP,
        backgroundColor: Colors.red.shade100,
        colorText: Colors.red.shade800,
      );
    } finally {
      isDeleting.value = false;
    }
  }

  // ==================== NAVIGATION ====================

  void goToEdit() {
    if (supplier.value != null) {
      // Al volver del formulario, el detalle muestra lo editado (lo lee
      // del equipo, ya guardado ahí con o sin internet).
      Get.toNamed(
        '/suppliers/edit/${supplier.value!.id}',
        arguments: {'supplierId': supplier.value!.id},
      )?.then((_) {
        if (!isClosed) loadSupplier();
      });
    }
  }

  void goToCreatePurchaseOrder() {
    if (supplier.value != null) {
      Get.toNamed(
        '/purchase-orders/create',
        arguments: {'supplierId': supplier.value!.id},
      );
    }
  }

  void goToPurchaseHistory() {
    if (supplier.value != null) {
      Get.toNamed(
        '/purchase-orders',
        arguments: {'supplierId': supplier.value!.id},
      );
    }
  }

  // ==================== UI HELPERS ====================

  void switchTab(int index) {
    selectedTab.value = index;
  }

  void toggleDetails() {
    showAllDetails.value = !showAllDetails.value;
  }

  String getStatusText(SupplierStatus status) {
    switch (status) {
      case SupplierStatus.active:
        return 'Activo';
      case SupplierStatus.inactive:
        return 'Inactivo';
      case SupplierStatus.blocked:
        return 'Bloqueado';
    }
  }

  Color getStatusColor(SupplierStatus status) {
    switch (status) {
      case SupplierStatus.active:
        return Colors.green;
      case SupplierStatus.inactive:
        return Colors.orange;
      case SupplierStatus.blocked:
        return Colors.red;
    }
  }

  IconData getStatusIcon(SupplierStatus status) {
    switch (status) {
      case SupplierStatus.active:
        return Icons.check_circle;
      case SupplierStatus.inactive:
        return Icons.pause_circle;
      case SupplierStatus.blocked:
        return Icons.block;
    }
  }

  String getDocumentTypeText(DocumentType? type) {
    if (type == null) return 'Sin documento';

    switch (type) {
      case DocumentType.nit:
        return 'NIT';
      case DocumentType.cc:
        return 'Cédula de Ciudadanía';
      case DocumentType.ce:
        return 'Cédula de Extranjería';
      case DocumentType.passport:
        return 'Pasaporte';
      case DocumentType.rut:
        return 'RUT';
      case DocumentType.other:
        return 'Otro';
    }
  }

  String formatCurrency(double amount) {
    return AppFormatters.formatCurrency(amount);
  }

  String formatDate(DateTime date) {
    return AppFormatters.formatDate(date);
  }

  String formatDateTime(DateTime dateTime) {
    return AppFormatters.formatDateTime(dateTime);
  }

  String formatPercentage(double percentage) {
    return '${percentage.toStringAsFixed(1)}%';
  }

  // ==================== CONTACT HELPERS ====================

  // Llamar, escribir y abrir el sitio web no están disponibles en el
  // equipo (no hay cómo abrirlos): se quitaron los botones que solo decían
  // "próximamente".

  /// Copia un dato de contacto y avisa cuál ("El teléfono quedó copiado").
  void copyToClipboard(String text, {String label = 'El dato'}) {
    Clipboard.setData(ClipboardData(text: text));
    FuturisticNotifications.showSuccess('Copiado', '$label quedó copiado');
  }

  // ==================== COMPUTED PROPERTIES ====================

  bool get hasSupplier => supplier.value != null;

  bool get canEdit => hasSupplier && !isLoading.value;

  bool get canDelete => hasSupplier && !isLoading.value && !isDeleting.value;

  bool get canToggleStatus =>
      hasSupplier && !isLoading.value && !isUpdatingStatus.value;

  bool get hasContactInfo =>
      hasSupplier &&
      (supplier.value!.hasEmail ||
          supplier.value!.hasPhone ||
          supplier.value!.hasMobile ||
          supplier.value!.hasAddress);

  bool get hasCommercialInfo =>
      hasSupplier &&
      (supplier.value!.hasCreditLimit ||
          supplier.value!.hasDiscount ||
          supplier.value!.paymentTermsDays != 30);

  String get displayTitle =>
      hasSupplier ? supplier.value!.displayName : 'Proveedor';

  List<Map<String, dynamic>> get supplierSummary {
    if (!hasSupplier) return [];

    return [
      {
        'label': 'Estado',
        'value': getStatusText(supplier.value!.status),
        'color': getStatusColor(supplier.value!.status),
        'icon': getStatusIcon(supplier.value!.status),
      },
      if (supplier.value!.documentNumber != null)
        {
          'label': getDocumentTypeText(supplier.value!.documentType),
          'value': supplier.value!.documentNumber,
          'icon': Icons.badge,
        },
      if (supplier.value!.hasEmail)
        {
          'label': 'Correo',
          'value': supplier.value!.email,
          'icon': Icons.email,
          'action': () => copyToClipboard(supplier.value!.email!, label: 'El correo'),
        },
      if (supplier.value!.hasPhone)
        {
          'label': 'Teléfono',
          'value': supplier.value!.phone,
          'icon': Icons.phone,
          'action': () => copyToClipboard(supplier.value!.phone!, label: 'El teléfono'),
        },
      if (supplier.value!.hasMobile)
        {
          'label': 'Móvil',
          'value': supplier.value!.mobile,
          'icon': Icons.smartphone,
          'action': () => copyToClipboard(supplier.value!.mobile!, label: 'El celular'),
        },
      {
        'label': 'Moneda',
        'value': supplier.value!.currency,
        'icon': Icons.monetization_on,
      },
      {
        'label': 'Términos de pago',
        'value': '${supplier.value!.paymentTermsDays} días',
        'icon': Icons.schedule,
      },
      if (supplier.value!.hasCreditLimit)
        {
          'label': 'Límite de crédito',
          'value': formatCurrency(supplier.value!.creditLimit),
          'icon': Icons.credit_card,
        },
      if (supplier.value!.hasDiscount)
        {
          'label': 'Descuento',
          'value': formatPercentage(supplier.value!.discountPercentage),
          'icon': Icons.discount,
        },
    ];
  }
}
