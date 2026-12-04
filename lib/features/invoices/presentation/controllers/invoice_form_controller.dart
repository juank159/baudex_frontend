// lib/features/invoices/presentation/controllers/invoice_form_controller.dart
import 'package:baudex_desktop/app/core/diagnostics/action_timings.dart';
import 'dart:async';
import 'package:baudex_desktop/app/core/utils/snackbar_policy.dart';
import 'package:isar/isar.dart';
import 'package:baudex_desktop/app/data/local/isar_database.dart';
import 'package:baudex_desktop/app/core/errors/server_rejection.dart';
import 'package:baudex_desktop/app/core/services/business_profile_service.dart';
import 'package:baudex_desktop/features/inventory/data/models/isar/isar_inventory_batch.dart';
import 'package:baudex_desktop/features/inventory/data/pharmacy_lots.dart';
import 'package:baudex_desktop/features/invoices/domain/rules/pharmacy_sale_check_rule.dart';
import 'package:baudex_desktop/features/inventory/domain/rules/batch_expiry_rules.dart';
import 'package:baudex_desktop/app/data/local/local_first.dart';
import 'package:baudex_desktop/app/data/local/sync_service.dart';
import 'package:baudex_desktop/app/data/local/full_sync_service.dart';
import 'package:baudex_desktop/features/customers/domain/repositories/customer_repository.dart';
import 'package:baudex_desktop/features/products/data/models/isar/isar_product.dart';
import 'package:baudex_desktop/features/customers/data/models/isar/isar_customer.dart';
import 'package:baudex_desktop/app/core/utils/app_logger.dart';
import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/services/audio_notification_service.dart';
import 'package:baudex_desktop/features/cash_register/presentation/controllers/cash_register_controller.dart';
import 'package:baudex_desktop/features/cash_register/presentation/widgets/open_cash_register_dialog.dart';
import 'package:baudex_desktop/features/settings/presentation/controllers/organization_controller.dart';
import 'package:baudex_desktop/app/core/utils/formatters.dart';
import 'package:baudex_desktop/app/core/theme/futuristic_notifications.dart';
import 'package:baudex_desktop/features/customers/domain/usecases/get_customer_by_id_usecase.dart';
import 'package:baudex_desktop/features/invoices/domain/repositories/invoice_repository.dart';
import 'package:baudex_desktop/features/invoices/presentation/controllers/thermal_printer_controller.dart';
import 'package:baudex_desktop/features/invoices/presentation/widgets/enhanced_payment_dialog.dart';
import '../../../../app/shared/utils/subscription_error_handler.dart';
import '../../../../app/shared/services/subscription_validation_service.dart';
import '../../data/models/create_invoice_request_model.dart';
import '../../../breb/domain/breb_charge.dart';
import '../../../breb/data/breb_local_stock.dart';
import '../../../../app/core/network/network_info.dart';

import 'package:baudex_desktop/features/products/domain/entities/product_price.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:get/get.dart';
import '../widgets/scan_code_cache.dart';
import '../../domain/price_entry.dart' as price_entry;
import '../../domain/invoice_entry_metrics.dart';
import '../../data/short_code_index_keeper.dart';
import '../../../products/data/product_code_events.dart';
import 'package:intl/intl.dart';

import '../../../../app/core/services/tenant_datetime_service.dart';
import '../../../dashboard/presentation/controllers/dashboard_controller.dart';

// Domain entities
import '../../domain/entities/invoice.dart';
import '../../domain/usecases/create_invoice_usecase.dart';
import '../../domain/usecases/update_invoice_usecase.dart';
import '../../domain/usecases/get_invoice_by_id_usecase.dart';

// Customer and Product entities
import '../../../customers/domain/entities/customer.dart';
import '../../../customer_credits/data/credit_limit_guard.dart';
import '../../../customers/data/repositories/customer_offline_repository.dart';
import '../../../customers/data/final_consumer_resolver.dart';
import '../../../customers/domain/usecases/get_customers_usecase.dart';
import '../../../customers/domain/usecases/search_customers_usecase.dart';
import '../../../customers/domain/usecases/create_customer_usecase.dart';
import '../../../products/domain/entities/product.dart';
import '../../../products/data/repositories/product_offline_repository.dart';
import '../../../products/domain/entities/product_presentation.dart';
import '../../../products/domain/entities/tax_enums.dart';
import '../../../products/domain/repositories/product_repository.dart';
import '../../../products/domain/usecases/get_product_presentations_usecase.dart';
import '../../../products/data/datasources/product_presentation_local_datasource.dart';
import '../../data/presentation_lookup.dart';
import '../../../products/data/models/isar/isar_product_presentation.dart';
import '../../../products/presentation/bindings/product_presentation_binding.dart';
import '../widgets/presentation_picker_dialog.dart';
import '../../../products/domain/usecases/get_products_usecase.dart';
import '../../../products/domain/usecases/search_products_usecase.dart';

// Bindings
import '../../../customers/presentation/bindings/customer_binding.dart';
import '../../../products/presentation/bindings/product_binding.dart';

// Presentation models
import 'package:baudex_desktop/features/invoices/data/models/invoice_form_models.dart';

// ✅ NUEVO IMPORT: Controlador de impresión térmica
import '../../../settings/presentation/controllers/user_preferences_controller.dart';
import 'package:baudex_desktop/app/core/errors/automatic_work.dart';

/// Qué factura edita un formulario. Las pestañas pasan `readFromRoute: false`
/// y solo editan la que se les indica; la pantalla suelta lee la de la ruta.
String? resolveInvoiceIdToEdit({
  required bool readFromRoute,
  String? explicitId,
  String? routeId,
}) {
  final id = (explicitId != null && explicitId.isNotEmpty)
      ? explicitId
      : (readFromRoute ? routeId : null);
  return (id == null || id.isEmpty) ? null : id;
}

/// El guardado falló porque la factura a actualizar no está en la base local
/// de este equipo (mensajes del repositorio sin internet). Un "no encontrada"
/// del servidor NO cuenta: ahí la factura puede seguir viva en el equipo.
bool isInvoiceMissingFailure(String message) => RegExp(
      r'factura no encontrada en (isar|el equipo)',
      caseSensitive: false,
    ).hasMatch(message);

class InvoiceFormController extends GetxController {
  // ==================== DEPENDENCIES ====================

  final CreateInvoiceUseCase _createInvoiceUseCase;
  final UpdateInvoiceUseCase _updateInvoiceUseCase;
  final GetInvoiceByIdUseCase _getInvoiceByIdUseCase;
  GetCustomersUseCase? _getCustomersUseCase;
  SearchCustomersUseCase? _searchCustomersUseCase;
  CreateCustomerUseCase? _createCustomerUseCase;
  GetProductsUseCase? _getProductsUseCase;
  SearchProductsUseCase? _searchProductsUseCase;
  GetCustomerByIdUseCase? _getCustomerByIdUseCase;

  /// La pantalla de una sola factura (`/invoices/edit/:id`) toma la factura a
  /// editar de la ruta. Las pestañas NO: `Get.parameters` es global y guarda
  /// el `id` de la última pantalla de detalle visitada (un producto, un
  /// cliente, otra factura), así que una pestaña nueva abría como
  /// "Editar Factura" de algo que no existe.
  final bool _readInvoiceIdFromRoute;
  final String? _explicitEditInvoiceId;

  // ✅ NUEVO: Controlador de impresión térmica
  late final ThermalPrinterController _thermalPrinterController;

  // Helper para obtener preferencias de usuario
  bool get shouldValidateStock {
    try {
      final ctrl = Get.find<UserPreferencesController>();
      return ctrl.validateStockBeforeInvoice && !ctrl.allowOverselling;
    } catch (_) {
      return true; // default seguro
    }
  }

  InvoiceFormController({
    required CreateInvoiceUseCase createInvoiceUseCase,
    required UpdateInvoiceUseCase updateInvoiceUseCase,
    required GetInvoiceByIdUseCase getInvoiceByIdUseCase,
    GetCustomersUseCase? getCustomersUseCase,
    SearchCustomersUseCase? searchCustomersUseCase,
    CreateCustomerUseCase? createCustomerUseCase,
    GetProductsUseCase? getProductsUseCase,
    SearchProductsUseCase? searchProductsUseCase,
    GetCustomerByIdUseCase? getCustomerByIdUseCase,
    bool readInvoiceIdFromRoute = true,
    String? editInvoiceId,
  }) : _readInvoiceIdFromRoute = readInvoiceIdFromRoute,
       _explicitEditInvoiceId = editInvoiceId,
       _createInvoiceUseCase = createInvoiceUseCase,
       _updateInvoiceUseCase = updateInvoiceUseCase,
       _getInvoiceByIdUseCase = getInvoiceByIdUseCase,
       _getCustomersUseCase = getCustomersUseCase,
       _searchCustomersUseCase = searchCustomersUseCase,
       _createCustomerUseCase = createCustomerUseCase,
       _getProductsUseCase = getProductsUseCase,
       _searchProductsUseCase = searchProductsUseCase,
       _getCustomerByIdUseCase = getCustomerByIdUseCase {

    // ✅ INICIALIZAR CONTROLADOR DE IMPRESIÓN (REUTILIZAR SI YA EXISTE)
    try {
      _thermalPrinterController = Get.find<ThermalPrinterController>();

    } catch (e) {
      _thermalPrinterController = Get.put(ThermalPrinterController());

    }
  }

  // ==================== OBSERVABLES ====================

  // Estados de carga
  final _isLoading = false.obs;
  final _isSaving = false.obs;
  final _isLoadingCustomers = false.obs;
  final _isLoadingProducts = false.obs;

  // ✅ NUEVO: Estado de impresión
  final _isPrinting = false.obs;
  int _printsInFlight = 0; // tiquetes en la fila de impresión

  // Modo de edición
  final _isEditMode = false.obs;
  final _editingInvoiceId = Rxn<String>();

  // Datos del formulario
  final _selectedCustomer = Rxn<Customer>();
  final _invoiceItems = <InvoiceItemFormData>[].obs;
  final _invoiceDate = DateTime.now().obs; // Se reemplaza en _initializeForm() con TenantDateTimeService
  final _dueDate = DateTime.now().obs; // Se reemplaza en _initializeForm() con TenantDateTimeService
  final _paymentMethod = PaymentMethod.cash.obs;
  final _taxPercentage = 0.0.obs; // Se establece desde el primer producto agregado
  final _discountPercentage = 0.0.obs;
  final _discountAmount = 0.0.obs;

  // Datos disponibles
  final _availableCustomers = <Customer>[].obs;
  final _availableProducts = <Product>[].obs;

  // ✅ NUEVO: Para manejar selección automática cuando se actualiza un producto
  final _lastUpdatedItemIndex = Rxn<int>();
  final _shouldHighlightUpdatedItem = false.obs;

  // Form controllers
  final formKey = GlobalKey<FormState>();
  final notesController = TextEditingController();
  final termsController = TextEditingController();

  // ==================== GETTERS ====================

  // Estados de carga
  bool get isLoading => _isLoading.value;
  bool get isSaving => _isSaving.value;
  bool get isLoadingCustomers => _isLoadingCustomers.value;
  bool get isLoadingProducts => _isLoadingProducts.value;

  // Formato de número para precios
  final format = NumberFormat('#,###', 'es_CO');

  // ✅ NUEVO: Getter para estado de impresión
  bool get isPrinting => _isPrinting.value;

  // Modo de edición
  bool get isEditMode => _isEditMode.value;
  String? get editingInvoiceId => _editingInvoiceId.value;

  // Datos del formulario
  static const String DEFAULT_CUSTOMER_NAME = 'Consumidor Final';

  // ==================== CACHE DE OPTIMIZACIÓN ====================

  // Cache del cliente "Consumidor Final" para evitar búsquedas repetidas
  Customer? _cachedDefaultCustomer;
  DateTime? _customerCacheTime;
  static const Duration _customerCacheExpiry = Duration(minutes: 30);

  Customer? get selectedCustomer => _selectedCustomer.value;
  List<InvoiceItemFormData> get invoiceItems => _invoiceItems;
  DateTime get invoiceDate => _invoiceDate.value;
  DateTime get dueDate => _dueDate.value;
  PaymentMethod get paymentMethod => _paymentMethod.value;
  double get taxPercentage => _taxPercentage.value;
  double get discountPercentage => _discountPercentage.value;
  double get discountAmount => _discountAmount.value;

  // Datos disponibles
  List<Customer> get availableCustomers => _availableCustomers;
  List<Product> get availableProducts => _availableProducts;

  // ✅ NUEVO: Getters para selección automática
  int? get lastUpdatedItemIndex => _lastUpdatedItemIndex.value;
  bool get shouldHighlightUpdatedItem => _shouldHighlightUpdatedItem.value;

  // ✅ NUEVO: Getters de observables para reactividad externa
  Rxn<int> get lastUpdatedItemIndexObs => _lastUpdatedItemIndex;

  /// La lista de productos como observable: la pantalla la escucha para que
  /// siempre haya una fila elegida mientras la factura tenga productos.
  RxList<InvoiceItemFormData> get invoiceItemsObs => _invoiceItems;

  /// Avisa cuál fila se acaba de agregar o cambiar, para que la pantalla la
  /// deje elegida (a ella van los atajos Ctrl+número).
  ///
  /// Un producto nuevo entra siempre en la posición 0. Asignar 0 sobre 0 no
  /// avisaba a nadie: tras vaciar la lista (o con otra fila elegida), el
  /// producto recién agregado quedaba sin elegir. Por eso aquí se avisa
  /// SIEMPRE, cambie o no el número.
  void _markItemTouched(int index) {
    if (_lastUpdatedItemIndex.value == index) {
      _lastUpdatedItemIndex.refresh();
    } else {
      _lastUpdatedItemIndex.value = index;
    }
  }
  RxBool get shouldHighlightUpdatedItemObs => _shouldHighlightUpdatedItem;

  /// ¿Se puede cobrar esta venta por Bre-B? Solo ventas nuevas y negocios
  /// con al menos una llave configurada (Configuración → Bre-B).
  bool get canChargeWithBreb {
    if (isEditMode) return false;
    try {
      if (!Get.isRegistered<OrganizationController>()) return false;
      return brebEnabled(
        Get.find<OrganizationController>().currentOrganization?.settings,
      );
    } catch (_) {
      return false;
    }
  }

  // Validación del formulario
  bool get canSave =>
      invoiceItems.isNotEmpty &&
      invoiceItems.every((item) => item.isValid) &&
      selectedCustomer != null;

  // ✅ CÁLCULOS ACTUALIZADOS PARA USAR IVA POR ITEM

  /// Subtotal SIN IVA (base gravable) - usa el IVA individual de cada item
  double get subtotalWithoutTax {
    return _invoiceItems.fold(0.0, (sum, item) {
      return sum + item.subtotalWithoutTax;
    });
  }

  /// Subtotal CON IVA (precio de venta)
  double get subtotal {
    return subtotalWithoutTax + taxAmount;
  }

  /// Descuento total aplicado
  double get totalDiscountAmount {
    final percentageDiscount = (subtotalWithoutTax * discountPercentage) / 100;
    return percentageDiscount + discountAmount;
  }

  /// Base gravable después de descuentos
  double get taxableAmount {
    return subtotalWithoutTax - totalDiscountAmount;
  }

  /// ✅ IVA total calculado sumando el IVA de cada item
  double get taxAmount {
    final baseSubtotal = subtotalWithoutTax;
    if (baseSubtotal <= 0) return 0;

    final subtotalAfterDiscount = baseSubtotal - totalDiscountAmount;
    final discountRatio =
        subtotalAfterDiscount > 0 ? subtotalAfterDiscount / baseSubtotal : 0;

    // Sumar el IVA de cada item, ajustado proporcionalmente al descuento
    return _invoiceItems.fold(0.0, (sum, item) {
      return sum + (item.taxAmount * discountRatio);
    });
  }

  /// Total final (base + IVA)
  double get total {
    return taxableAmount + taxAmount;
  }

  /// ✅ Recalcular el IVA promedio ponderado para mostrar en UI
  void _recalculateAverageTaxPercentage() {
    final taxable = taxableAmount;
    if (taxable <= 0) {
      _taxPercentage.value = 0;
      return;
    }

    // Calcular IVA promedio ponderado basado en el monto de impuesto real
    final averageTax = (taxAmount / taxable) * 100;
    _taxPercentage.value = double.parse(averageTax.toStringAsFixed(2));

  }

  // UI helpers
  String get pageTitle => isEditMode ? 'Editar Factura' : 'Punto de Venta';
  String get saveButtonText => isEditMode ? 'Actualizar' : 'Procesar Venta';

  // ==================== LIFECYCLE ====================

  @override
  void onInit() {
    super.onInit();
    // Facturación NO pausa la descarga periódica (a diferencia de los demás
    // formularios): la caja pasa el día entero aquí, y con la descarga
    // pausada no llegaban los clientes, precios ni stock que se cambian en
    // otro equipo. La descarga solo escribe en la base local; el carrito y
    // el cliente elegido viven en memoria y no se tocan.
    final instanceId = hashCode;

    _initializeForm();
    // ✅ SOLO INICIALIZAR LO MÍNIMO EN onInit PARA EVITAR ANR
    _initializeMinimal();
  }

  // ✅ NUEVA FUNCIÓN: Auto-inicializar dependencias faltantes
  void _autoInitializeDependencies() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {

        // Inicializar si faltan dependencias críticas
        if (!Get.isRegistered<CreateCustomerUseCase>() ||
            _createCustomerUseCase == null) {

          // Inicializar CustomerBinding completo
          CustomerBinding().dependencies();

          // Esperar un poco para que se registren todas las dependencias
          await Future.delayed(const Duration(milliseconds: 100));

          // Verificar y actualizar referencias

          // Actualizar las referencias
          final getCustomersUseCase =
              Get.isRegistered<GetCustomersUseCase>()
                  ? Get.find<GetCustomersUseCase>()
                  : null;
          final searchCustomersUseCase =
              Get.isRegistered<SearchCustomersUseCase>()
                  ? Get.find<SearchCustomersUseCase>()
                  : null;
          final getCustomerByIdUseCase =
              Get.isRegistered<GetCustomerByIdUseCase>()
                  ? Get.find<GetCustomerByIdUseCase>()
                  : null;
          final createCustomerUseCase =
              Get.isRegistered<CreateCustomerUseCase>()
                  ? Get.find<CreateCustomerUseCase>()
                  : null;

          // Re-asignar las dependencias
          _getCustomersUseCase = getCustomersUseCase;
          _searchCustomersUseCase = searchCustomersUseCase;
          _createCustomerUseCase = createCustomerUseCase;
          _getCustomerByIdUseCase = getCustomerByIdUseCase;

        }

        await Future.delayed(const Duration(milliseconds: 50));

        if (_getProductsUseCase == null &&
            !Get.isRegistered<GetProductsUseCase>()) {

          ProductBinding().dependencies();

          // Actualizar las referencias
          final getProductsUseCase =
              Get.isRegistered<GetProductsUseCase>()
                  ? Get.find<GetProductsUseCase>()
                  : null;
          final searchProductsUseCase =
              Get.isRegistered<SearchProductsUseCase>()
                  ? Get.find<SearchProductsUseCase>()
                  : null;

          // Re-asignar las dependencias
          _getProductsUseCase = getProductsUseCase;
          _searchProductsUseCase = searchProductsUseCase;

        }

      } catch (e) {

      }
    });
  }

  @override
  void onClose() {
    _disposeControllers();
    _shortCodes?.dispose();
    _shortCodes = null;
    super.onClose();
  }

  // ==================== INITIALIZATION ====================

  // ✅ NUEVA FUNCIÓN: Inicialización mínima para evitar ANR
  void _initializeMinimal() {
    // Cargar cliente por defecto de forma asíncrona pero inmediata
    _loadDefaultCustomer();

    // Programar carga completa después del primer frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadDataAfterFirstFrame();
    });
  }

  void _initializeForm() {
    final dtService = Get.find<TenantDateTimeService>();
    _invoiceDate.value = dtService.now();
    _dueDate.value = dtService.now();
    termsController.text = 'Venta de contado';

    final invoiceId = resolveInvoiceIdToEdit(
      readFromRoute: _readInvoiceIdFromRoute,
      explicitId: _explicitEditInvoiceId,
      routeId: _readInvoiceIdFromRoute ? Get.parameters['id'] : null,
    );
    if (invoiceId != null && invoiceId.isNotEmpty) {
      _isEditMode.value = true;
      _editingInvoiceId.value = invoiceId;
      // Cargar factura después para no bloquear
      _loadInvoiceForEditAsync(invoiceId);
    }
  }

  // ✅ NUEVA FUNCIÓN: Cargar datos después del primer frame
  void _loadDataAfterFirstFrame() async {
    try {

      // Esperar un poco más para asegurar que la UI esté lista
      await Future.delayed(const Duration(milliseconds: 500));

      // 🔔 VERIFICAR ESTADO DE SUSCRIPCIÓN (ASYNC - funciona online y offline)
      // Usa ISAR si no hay datos en memoria
      await SubscriptionValidationService.showExpirationWarningIfNeededAsync();

      // Auto-inicializar dependencias si es necesario
      _autoInitializeDependencies();

      // Esperar otro poco
      await Future.delayed(const Duration(milliseconds: 200));

      // Cliente ya está cargándose en _initializeMinimal

      // Cargar otros datos de forma escalonada
      _loadInitialDataStaggered();
    } catch (e) {

    }
  }

  // ✅ OPTIMIZACIÓN: Cargar productos en background para búsqueda offline
  void _loadInitialDataStaggered() async {
    try {

      _availableCustomers.clear();

      // Cargar productos en background para búsqueda offline
      _loadProducts();
      // Códigos cortos en memoria: el valor de un producto sin registrar se
      // decide sin consultar la base (ver [decideValueEntry]).
      unawaited(refreshShortCodeIndex());
    } catch (e) {

    }
  }

  void debugPriceCalculations() {

  }

  /// ⚡ OPTIMIZADO: Cargar cliente por defecto con cache
  Future<void> _loadDefaultCustomer() async {
    try {
      // Verificar cache primero
      if (_cachedDefaultCustomer != null && _customerCacheTime != null) {
        final timeSinceCache = DateTime.now().difference(_customerCacheTime!);
        if (timeSinceCache < _customerCacheExpiry) {
          _selectedCustomer.value = _cachedDefaultCustomer;
          return;
        }
      }

      // ✅ ESTABLECER CLIENTE FALLBACK INMEDIATAMENTE
      _setFallbackDefaultCustomer();

      // Resolver el Consumidor Final real del tenant en segundo plano
      // (equipo primero, luego servidor) sin bloquear la pantalla.
      FinalConsumerResolver.resolve()
          .timeout(const Duration(seconds: 12))
          .then((defaultCustomer) {
            if (defaultCustomer == null) return; // queda el marcador

            _cachedDefaultCustomer = defaultCustomer;
            _customerCacheTime = DateTime.now();

            // Solo reemplazar el marcador: si el cajero ya eligió otro
            // cliente (o se cargó una factura para editar), no tocarlo.
            final current = _selectedCustomer.value;
            if (current == null ||
                FinalConsumerResolver.isPlaceholderId(current.id)) {
              _selectedCustomer.value = defaultCustomer;
            }
          })
          .catchError((_) {
            // Mantener el marcador; al facturar se vuelve a intentar.
          });
    } catch (e) {

      _setFallbackDefaultCustomer();
    }
  }

  // ✅ FUNCIÓN OBSOLETA: Ahora se usa _loadDefaultCustomer que busca por nombre
  void _loadDefaultCustomerAsync() {
    _loadDefaultCustomer();
  }

  // ✅ NUEVA FUNCIÓN: Cargar factura para edición asíncronamente
  void _loadInvoiceForEditAsync(String invoiceId) {
    // Programar carga después de que la UI esté lista
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future.delayed(const Duration(milliseconds: 1000));
      _loadInvoiceForEdit(invoiceId);
    });
  }

  /// Asegurar que tenemos un cliente válido antes de crear factura
  /// ✅ MEJORADO: Permite clientes offline cuando no hay conexión
  Future<Customer?> _ensureValidCustomer() async {
    final currentCustomer = selectedCustomer;

    if (currentCustomer == null) {

      return null;
    }

    // Verificar si el cliente actual es válido (tiene UUID real)
    if (_isValidUUID(currentCustomer.id) &&
        !currentCustomer.id.startsWith('fallback_')) {
      return currentCustomer;
    }

    // ✅ NUEVO: Permitir clientes creados offline (customer_offline_...)
    if (currentCustomer.id.startsWith('customer_offline_')) {

      return currentCustomer;
    }

    // Si es el cliente fallback "Consumidor Final", buscar el real
    if (_isDefaultCustomer(currentCustomer)) {
      final realCustomer = await _findOrCreateDefaultCustomer();
      if (realCustomer != null) {
        // Actualizar el cliente seleccionado al real
        _selectedCustomer.value = realCustomer;
        return realCustomer;
      }

      // ✅ NUEVO: Si estamos offline y no se pudo crear/encontrar cliente,
      // usar el fallback para permitir facturación offline
      final isOffline = await _checkIfOffline();
      if (isOffline) {

        return currentCustomer; // Retornar el fallback
      }
    }

    return null;
  }

  /// Verificar si estamos en modo offline
  Future<bool> _checkIfOffline() async {
    try {
      if (Get.isRegistered<NetworkInfo>()) {
        final networkInfo = Get.find<NetworkInfo>();
        final isConnected = await networkInfo.isConnected;
        return !isConnected;
      }
      return false;
    } catch (e) {

      return false;
    }
  }

  /// Verificar si un string es un UUID válido
  bool _isValidUUID(String id) {
    final uuidRegex = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    );
    return uuidRegex.hasMatch(id.toLowerCase());
  }

  /// Verificar si un cliente es el cliente por defecto
  bool _isDefaultCustomer(Customer customer) =>
      FinalConsumerResolver.isFinalConsumer(customer);

  /// Consumidor Final real del tenant (con cache). La app NO lo crea: lo
  /// crea el servidor, así nunca hay duplicados.
  Future<Customer?> _findOrCreateDefaultCustomer() async {
    if (_cachedDefaultCustomer != null && _customerCacheTime != null) {
      final timeSinceCache = DateTime.now().difference(_customerCacheTime!);
      if (timeSinceCache < _customerCacheExpiry) {
        return _cachedDefaultCustomer;
      }
    }

    final customer = await FinalConsumerResolver.resolve();
    if (customer != null) {
      _cachedDefaultCustomer = customer;
      _customerCacheTime = DateTime.now();
    }
    return customer;
  }

  void _setFallbackDefaultCustomer() {
    final fallbackCustomer = Customer(
      id: '${FinalConsumerResolver.placeholderPrefix}_${DateTime.now().millisecondsSinceEpoch}',
      firstName: 'Consumidor',
      lastName: 'Final',
      email: 'ventas@empresa.com',
      documentType: DocumentType.cc,
      documentNumber: FinalConsumerResolver.documentNumber,
      address: 'Venta mostrador',
      city: 'Cúcuta',
      state: 'Norte de Santander',
      country: 'Colombia',
      status: CustomerStatus.active,
      creditLimit: 0,
      currentBalance: 0,
      paymentTerms: 1,
      totalPurchases: 0,
      totalOrders: 0,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    _selectedCustomer.value = fallbackCustomer;

  }

  // ✅ FUNCIÓN OBSOLETA - YA NO SE USA
  // Se reemplazó por _loadInitialDataStaggered para evitar ANR

  // ==================== INVOICE LOADING (EDIT MODE) ====================

  Future<void> _loadInvoiceForEdit(String invoiceId) async {
    try {
      _isLoading.value = true;

      final result = await _getInvoiceByIdUseCase(
        GetInvoiceByIdParams(id: invoiceId),
      );

      result.fold(
        (failure) {

          _showError('Error al cargar factura', failure.message);
          Get.back();
        },
        (invoice) {
          _populateFormFromInvoice(invoice);

        },
      );
    } catch (e) {

      _showError('Error inesperado', 'No se pudo cargar la factura');
      Get.back();
    } finally {
      _isLoading.value = false;
    }
  }

  /// Estado con que se cargó la factura que se edita (farmacia: decide si
  /// al finalizarla se revisan vencidos). No cambia nada en otros negocios.
  InvoiceStatus? _editingOriginalStatus;

  void _populateFormFromInvoice(Invoice invoice) {
    _editingOriginalStatus = invoice.status;
    _invoiceDate.value = invoice.date;
    _dueDate.value = invoice.dueDate;
    _paymentMethod.value = invoice.paymentMethod;
    _taxPercentage.value = invoice.taxPercentage;
    _discountPercentage.value = invoice.discountPercentage;
    _discountAmount.value = invoice.discountAmount;
    notesController.text = invoice.notes ?? '';
    termsController.text = invoice.terms ?? '';
    _selectedCustomer.value = invoice.customer;
    _invoiceItems.value =
        invoice.items
            .map((item) => InvoiceItemFormData.fromEntity(item))
            .toList();
    // Productos de la factura que se edita (para validar stock al cambiar
    // cantidades): solo esos, no todo el catálogo.
    unawaited(_loadProductsInInvoice());
  }

  // // ✅ MÉTODO CORREGIDO EN invoice_form_controller.dart
  // void addOrUpdateProductToInvoice(Product product, {double quantity = 1}) {
  //   print('🛒 Procesando producto: ${product.name} (cantidad: $quantity)');

  //   // ✅ DETECCIÓN DE PRODUCTO TEMPORAL
  //   final isTemporary =
  //       product.id.startsWith('temp_') ||
  //       product.id.startsWith('unregistered_') ||
  //       (product.metadata?['isTemporary'] == true);

  //   if (isTemporary) {
  //     print('🎭 Producto TEMPORAL detectado: ${product.name}');
  //   } else {
  //     print('📦 Producto REGISTRADO: ${product.name}');

  //     // Solo validar stock para productos registrados
  //     if (product.stock <= 0) {
  //       _showError('Sin Stock', '${product.name} no tiene stock disponible');
  //       return;
  //     }
  //   }

  //   _ensureProductIsAvailable(product);

  //   final defaultPrice = product.getPriceByType(PriceType.price1);
  //   final unitPrice = defaultPrice?.finalAmount ?? product.sellingPrice ?? 0;

  //   if (unitPrice <= 0) {
  //     _showError('Sin Precio', '${product.name} no tiene precio configurado');
  //     return;
  //   }

  //   final existingIndex = _invoiceItems.indexWhere(
  //     (item) => item.productId == product.id,
  //   );

  //   if (existingIndex != -1) {
  //     final existingItem = _invoiceItems[existingIndex];
  //     final newQuantity = existingItem.quantity + quantity;

  //     // Solo validar stock para productos registrados
  //     if (!isTemporary && newQuantity > product.stock) {
  //       _showError(
  //         'Stock Insuficiente',
  //         'Solo hay ${product.stock} unidades disponibles de ${product.name}',
  //       );
  //       return;
  //     }

  //     final updatedItem = existingItem.copyWith(quantity: newQuantity);
  //     _invoiceItems[existingIndex] = updatedItem;

  //     print(
  //       '✅ Cantidad actualizada: ${existingItem.description} -> $newQuantity',
  //     );
  //     _showProductUpdatedMessage(product.name, newQuantity);
  //   } else {
  //     // Solo validar stock para productos registrados
  //     if (!isTemporary && quantity > product.stock) {
  //       _showError(
  //         'Stock Insuficiente',
  //         'Solo hay ${product.stock} unidades disponibles de ${product.name}',
  //       );
  //       return;
  //     }

  //     final newItem = InvoiceItemFormData(
  //       id: DateTime.now().millisecondsSinceEpoch.toString(),
  //       description: product.name,
  //       quantity: quantity,
  //       unitPrice: unitPrice,
  //       unit: product.unit ?? 'pcs',
  //       productId:
  //           product
  //               .id, // ✅ El ID temporal se maneja en el CreateInvoiceItemRequestModel
  //     );

  //     _invoiceItems.add(newItem);

  //     if (isTemporary) {
  //       print(
  //         '➕ Producto TEMPORAL agregado: ${product.name} - Precio: \$${unitPrice.toStringAsFixed(2)}',
  //       );
  //     } else {
  //       print(
  //         '➕ Producto REGISTRADO agregado: ${product.name} - Precio: \$${unitPrice.toStringAsFixed(2)}',
  //       );
  //     }

  //     _showProductAddedMessage(product.name);
  //   }

  //   _recalculateTotals();
  // }

  /// Punto de entrada desde el POS: decide si mostrar selector de
  /// presentación (cartón / kilo / cajetilla / unidad) o agregar el producto
  /// directo. Solo abre el dialog cuando el producto tiene >1 presentación
  /// activa — productos con presentación única (factor=1, herencia del
  /// backfill) se comportan exactamente como antes.
  Future<void> handleProductSelection(
    Product product, {
    double quantity = 1,
  }) async {
    // Producto temporal: nunca tiene presentaciones, ruta legacy directa.
    final isTemporary =
        product.id.startsWith('temp_') ||
        product.id.startsWith('unregistered_') ||
        (product.metadata?['isTemporary'] == true);

    if (isTemporary) {
      addOrUpdateProductToInvoice(product, quantity: quantity);
      return;
    }

    final watch = Stopwatch()..start();
    List<ProductPresentation> active = [];

    // Primero lo que el equipo ya sabe (memoria y base local), sin esperar
    // al servidor.
    final lookup = _presentationLookup();
    if (lookup != null) {
      List<ProductPresentation>? known;
      var answered = false;
      try {
        known = await lookup.known(product.id);
        answered = true;
      } catch (_) {
        // Problema con la base local: la pregunta de siempre, abajo.
      }
      if (answered && known == null) {
        // El equipo no lo sabe (presentaciones sin terminar de bajar): la
        // línea entra YA y se pregunta en segundo plano. Si resulta que
        // tiene varias presentaciones, se pregunta cuál en ese momento.
        final before = _unitsOf(product.id);
        addOrUpdateProductToInvoice(product, quantity: quantity);
        if (_unitsOf(product.id) > before) {
          InvoiceEntryMetrics.instance.presentationsFromServer++;
          unawaited(_askPresentationsLater(lookup, product, quantity));
        }
        return;
      }
      if (answered) {
        active = known!.where((p) => p.isActive).toList();
        InvoiceEntryMetrics.instance.record(
          EntryMetric.presentations,
          watch.elapsedMicroseconds / 1000,
        );
        return _addWithPresentations(product, quantity, active);
      }
    }

    try {
      // Defensa: si por algún motivo el usecase no fue registrado en el
      // InitialBinding (build viejo, hot-reload sucio), lo registramos
      // ahora antes de seguir. Idempotente.
      if (!Get.isRegistered<GetProductPresentationsUseCase>()) {
        ProductPresentationBinding.registerCore();
      }
      final useCase = Get.find<GetProductPresentationsUseCase>();
      final result = await useCase(
        GetProductPresentationsParams(productId: product.id),
      );
      result.fold(
        (failure) {
          // Si falla (offline sin cache, etc.), seguimos con flujo legacy.
        },
        (list) {
          active = list.where((p) => p.isActive).toList();
        },
      );
    } catch (e) {
      // Flujo legacy.
    }
    InvoiceEntryMetrics.instance.record(
      EntryMetric.presentations,
      watch.elapsedMicroseconds / 1000,
    );
    return _addWithPresentations(product, quantity, active);
  }

  /// Agrega el producto; si tiene varias presentaciones activas, pregunta.
  Future<void> _addWithPresentations(
    Product product,
    double quantity,
    List<ProductPresentation> active,
  ) async {
    if (active.length <= 1) {
      // 0 o 1 presentación → comportamiento legacy (no enviamos presentationId).
      addOrUpdateProductToInvoice(product, quantity: quantity);
      return;
    }

    // >1 presentaciones activas → preguntar al usuario.
    final selected = await Get.dialog<ProductPresentation>(
      PresentationPickerDialog(product: product, presentations: active),
      barrierDismissible: true,
    );
    if (selected == null) return; // canceló

    addOrUpdateProductToInvoice(
      product,
      quantity: quantity,
      presentation: selected,
    );
  }

  // ── Presentaciones sin frenar la venta (ver [PresentationLookup]) ──

  PresentationLookup? _presentations;
  final Map<String, double> _pendingPresentationUnits = {};

  PresentationLookup? _presentationLookup() {
    if (_presentations != null) return _presentations;
    try {
      if (!Get.isRegistered<GetProductPresentationsUseCase>()) {
        ProductPresentationBinding.registerCore();
      }
      if (!Get.isRegistered<ProductPresentationLocalDataSource>()) return null;
      final local = Get.find<ProductPresentationLocalDataSource>();
      return _presentations = PresentationLookup(
        readLocal: (id) async => [
          for (final m in await local.getPresentationsByProductId(id))
            m.toEntity(),
        ],
        isModuleComplete: () => localCollectionReady(
            IsarDatabase.instance.database.isarProductPresentations),
        fetch: (id) async {
          final result = await Get.find<GetProductPresentationsUseCase>()(
            GetProductPresentationsParams(productId: id),
          );
          return result.fold((_) => null, (list) => list);
        },
      );
    } catch (_) {
      return null;
    }
  }

  /// Unidades de [productId] en la factura sin presentación elegida.
  double _unitsOf(String productId) {
    var units = 0.0;
    for (final item in _invoiceItems) {
      if (item.productId == productId && item.presentationId == null) {
        units += item.quantity;
      }
    }
    return units;
  }

  /// La línea ya entró; ahora sí se pregunta por las presentaciones. Si el
  /// producto tiene varias, se abre el selector de siempre y lo que entró
  /// como unidad se cambia por la presentación elegida (o se quita si el
  /// cajero cancela, igual que antes).
  Future<void> _askPresentationsLater(
    PresentationLookup lookup,
    Product product,
    double quantity,
  ) async {
    final id = product.id;
    final alreadyAsking = _pendingPresentationUnits.containsKey(id);
    _pendingPresentationUnits[id] =
        (_pendingPresentationUnits[id] ?? 0) + quantity;
    if (alreadyAsking) return;
    List<ProductPresentation>? list;
    try {
      list = await lookup.resolve(id);
    } catch (_) {}
    final units = _pendingPresentationUnits.remove(id) ?? 0;
    if (isClosed || list == null || units <= 0) return;
    final active = list.where((p) => p.isActive).toList();
    if (active.length <= 1) return;
    final selected = await Get.dialog<ProductPresentation>(
      PresentationPickerDialog(product: product, presentations: active),
      barrierDismissible: true,
    );
    if (isClosed || !_takeBackUnits(id, units)) return;
    if (selected == null) return; // canceló: no queda agregado
    addOrUpdateProductToInvoice(
      product,
      quantity: units,
      presentation: selected,
    );
  }

  /// La línea "sin registrar" [temporaryProductId] entró sin esperar a la
  /// base; resultó que SÍ existía un producto con ese código: se cambia
  /// por [registered] (misma cantidad), sin aviso de "producto quitado".
  /// No hace nada si el cajero ya quitó esa línea.
  void replaceUnregisteredLine(String temporaryProductId, Product registered) {
    final index = _invoiceItems.indexWhere(
      (i) => i.productId == temporaryProductId,
    );
    if (index == -1) return;
    final quantity = _invoiceItems[index].quantity;
    _invoiceItems.removeAt(index);
    _recalculateTotals();
    unawaited(handleProductSelection(registered, quantity: quantity));
  }

  /// Quita [units] de la línea sin presentación de [productId]. `false` si
  /// esa línea ya no está (el cajero la quitó).
  bool _takeBackUnits(String productId, double units) {
    final index = _invoiceItems.indexWhere(
      (i) => i.productId == productId && i.presentationId == null,
    );
    if (index == -1) return false;
    final item = _invoiceItems[index];
    if (item.quantity > units) {
      _invoiceItems[index] = item.copyWith(quantity: item.quantity - units);
    } else {
      _invoiceItems.removeAt(index);
    }
    _recalculateTotals();
    return true;
  }

  void addOrUpdateProductToInvoice(
    Product product, {
    double quantity = 1,
    ProductPresentation? presentation,
  }) {
    // Solo farmacia: antes de agregar se revisa en la base del equipo que
    // no se esté vendiendo un lote vencido. En cualquier otro negocio esta
    // condición es falsa y la función sigue exactamente como siempre.
    if (!_pharmacyCheckPassed && BusinessProfileService.isPharmacy) {
      _addPharmacyChecked(product, quantity: quantity, presentation: presentation);
      return;
    }
    final instanceId = hashCode;
    if (presentation != null) {
    }

    // ✅ DETECCIÓN DE PRODUCTO TEMPORAL
    final isTemporary =
        product.id.startsWith('temp_') ||
        product.id.startsWith('unregistered_') ||
        (product.metadata?['isTemporary'] == true);

    if (isTemporary) {

    } else {

      // Solo validar stock si la preferencia está activa y no permite sobreventa
      if (shouldValidateStock && product.stock <= 0) {
        _showError('Sin stock', '${product.name} no tiene unidades disponibles');
        AudioNotificationService.instance.announceOutOfStock();
        return;
      }
    }

    _ensureProductIsAvailable(product);

    // Si viene una presentación, su precio toma precedencia.
    // Si no, fallback al esquema actual: price1 → cualquier activo → sellingPrice.
    double unitPrice;
    if (presentation != null && presentation.price > 0) {
      unitPrice = presentation.price;
    } else {
      final defaultPrice = product.getPriceByType(PriceType.price1);
      unitPrice = defaultPrice?.finalAmount ?? 0;
      if (unitPrice <= 0) {
        final anyPrice = product.prices?.firstWhereOrNull(
          (p) => p.type != PriceType.cost && p.finalAmount > 0,
        );
        unitPrice = anyPrice?.finalAmount ?? product.sellingPrice ?? 0;
      }
    }

    if (unitPrice <= 0) {
      _showError('Sin Precio', '${product.name} no tiene precio de venta configurado');
      return;
    }

    // Si hay presentación, el match para "item existente" debe considerar
    // también la presentación: 2 cartones + 5 unidades sueltas son items distintos.
    final existingIndex = _invoiceItems.indexWhere(
      (item) =>
          item.productId == product.id &&
          item.presentationId == presentation?.id,
    );

    if (existingIndex != -1) {
      // ✅ MODIFICACIÓN: Actualizar producto existente SIN moverlo de posición
      final existingItem = _invoiceItems[existingIndex];
      final newQuantity = existingItem.quantity + quantity;

      // Solo validar stock si la preferencia está activa
      if (!isTemporary && shouldValidateStock && newQuantity > product.stock) {
        _showError(
          'Sin unidades suficientes',
          'Solo hay ${AppFormatters.formatStock(product.stock)} unidades disponibles de ${product.name}',
        );
        AudioNotificationService.instance.announceOutOfStock();
        return;
      }

      final updatedItem = existingItem.copyWith(quantity: newQuantity);

      // ✅ NUEVO: Actualizar en la misma posición, NO mover al inicio
      _invoiceItems[existingIndex] = updatedItem;

      // ✅ NUEVO: Notificar que este item fue actualizado para selección automática
      _markItemTouched(existingIndex);
      _shouldHighlightUpdatedItem.value = true;

      // Limpiar el highlight después de un breve momento
      Future.delayed(const Duration(milliseconds: 300), () {
        _shouldHighlightUpdatedItem.value = false;
      });

      // Sin aviso flotante: la fila resaltada ya muestra la nueva cantidad.
      // Cada escaneo repetido dejaba un aviso de 2,4 s en cola (con animación
      // continua): 20 escaneos = casi un minuto de avisos y la caja trabada.
    } else {
      // Solo validar stock si la preferencia está activa
      if (!isTemporary && shouldValidateStock && quantity > product.stock) {
        _showError(
          'Sin unidades suficientes',
          'Solo hay ${AppFormatters.formatStock(product.stock)} unidades disponibles de ${product.name}',
        );
        AudioNotificationService.instance.announceOutOfStock();
        return;
      }

      // ✅ DETERMINAR EL IVA DEL PRODUCTO
      // 1. isTaxable debe ser true
      // 2. taxCategory NO puede ser NO_GRAVADO ni EXENTO
      // 3. taxRate debe ser mayor a 0
      double itemTaxPercentage = 0;
      final isNoGravado = product.taxCategory == TaxCategory.noGravado;
      final isExento = product.taxCategory == TaxCategory.exento;
      final hasTax = product.isTaxable && !isNoGravado && !isExento && product.taxRate > 0;

      if (hasTax) {
        itemTaxPercentage = product.taxRate;

      } else {

      }

      final newItem = InvoiceItemFormData(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        description: product.name,
        quantity: quantity,
        unitPrice: unitPrice,
        unit: presentation?.name ?? product.unit ?? 'pcs',
        productId: product.id,
        taxPercentage: itemTaxPercentage, // ✅ INCLUIR IVA INDIVIDUAL
        presentationId: presentation?.id,
        presentationName: presentation?.name,
        presentationFactor: presentation?.factor,
      );

      // ✅ MODIFICACIÓN: Agregar al inicio de la lista
      _invoiceItems.insert(0, newItem);

      // ✅ ACTUALIZAR EL IVA DE LA FACTURA (promedio ponderado para mostrar)
      _recalculateAverageTaxPercentage();

      // ✅ NUEVO: Notificar que se agregó un nuevo producto en el índice 0
      _markItemTouched(0);
      _shouldHighlightUpdatedItem.value = true;

      // Limpiar el highlight después de un breve momento
      Future.delayed(const Duration(milliseconds: 300), () {
        _shouldHighlightUpdatedItem.value = false;
      });

      if (isTemporary) {
      } else {
      }
    }

    _recalculateTotals();
  }

  // ==================== FARMACIA: NO VENDER VENCIDOS ====================

  /// `true` solo mientras [_addPharmacyChecked] llama al cuerpo normal de
  /// [addOrUpdateProductToInvoice] después de pasar la revisión.
  bool _pharmacyCheckPassed = false;

  /// Las revisiones van en fila, para que dos lecturas seguidas del lector
  /// de códigos entren a la factura en el mismo orden en que se leyeron.
  Future<void> _pharmacyQueue = Future<void>.value();

  /// Lector de los lotes de un producto. Por defecto, la base del equipo
  /// (por índice de producto): funciona sin internet.
  Future<List<ExpiryLot<IsarInventoryBatch>>> Function(String productId)
      pharmacyLotReader = (productId) =>
          pharmacyLotsOf(IsarDatabase.instance.database, productId);

  /// Existencias actuales de un producto en la base del equipo (para la
  /// revisión antes de guardar). `null` si no está.
  Future<double?> Function(String productId) pharmacyStockReader =
      (productId) async => (await IsarDatabase.instance.database.isarProducts
              .where()
              .serverIdEqualTo(productId)
              .findFirst())
          ?.stock;

  bool _isTemporaryProductId(String? id) =>
      id == null ||
      id.isEmpty ||
      id.startsWith('temp_') ||
      id.startsWith('unregistered_');

  /// Unidades base de [productId] que ya están en la factura (cantidad ×
  /// factor de la presentación), en todas sus líneas.
  double _unitsInInvoice(String productId) => _invoiceItems
      .where((item) => item.productId == productId)
      .fold<double>(
        0,
        (sum, item) => sum + item.quantity * (item.presentationFactor ?? 1),
      );

  /// Revisa una venta de [requested] unidades de [productId]. Devuelve el
  /// mensaje para el cajero si hay que bloquear, o `null` si se puede vender.
  /// Si no se pueden leer los lotes, no bloquea (queda registrado).
  Future<String?> _pharmacyBlockReason({
    required String productId,
    required String productName,
    required double requested,
    required double stock,
  }) async {
    try {
      final lots = await pharmacyLotReader(productId);
      final check = checkPharmacySale(
        requested,
        stock,
        lots,
        BusinessProfileService.today(),
      );
      return check.blocked ? pharmacyBlockMessage(productName, check) : null;
    } catch (e) {
      AppLogger.w('Farmacia: no se pudieron leer los lotes de $productId: $e');
      return null;
    }
  }

  /// Agrega el producto solo si la regla de farmacia lo permite. Devuelve
  /// cuando ya se agregó o se rechazó (para las pruebas).
  Future<void> _addPharmacyChecked(
    Product product, {
    double quantity = 1,
    ProductPresentation? presentation,
  }) {
    final next = _pharmacyQueue.then((_) async {
      final isTemporary = _isTemporaryProductId(product.id) ||
          (product.metadata?['isTemporary'] == true);
      if (!isTemporary) {
        final reason = await _pharmacyBlockReason(
          productId: product.id,
          productName: product.name,
          requested: _unitsInInvoice(product.id) +
              quantity * (presentation?.factor ?? 1),
          stock: product.stock,
        );
        if (isClosed) return;
        if (reason != null) {
          _showError('Producto vencido', reason);
          AudioNotificationService.instance.announceOutOfStock();
          return;
        }
      }
      if (isClosed) return;
      _pharmacyCheckPassed = true;
      try {
        addOrUpdateProductToInvoice(
          product,
          quantity: quantity,
          presentation: presentation,
        );
      } finally {
        _pharmacyCheckPassed = false;
      }
    });
    _pharmacyQueue = next.catchError((_) {});
    return next;
  }

  /// Espera a que terminen las revisiones de farmacia en curso.
  @visibleForTesting
  Future<void> get pharmacyChecksDone => _pharmacyQueue;

  /// Segunda revisión, justo antes de guardar la venta: toda la factura
  /// contra los lotes del equipo (la cantidad pudo cambiarse en la fila, o
  /// un lote pudo vencer con la factura abierta). `true` = no guardar.
  ///
  /// Es obligatoria: si el negocio permite vender sin stock, el servidor no
  /// rechaza esta venta; el bloqueo real es este.
  Future<bool> _pharmacyBlocksSale() async {
    await _pharmacyQueue;
    final unitsByProduct = <String, double>{};
    final names = <String, String>{};
    for (final item in _invoiceItems) {
      final id = item.productId;
      if (_isTemporaryProductId(id)) continue;
      unitsByProduct[id!] = (unitsByProduct[id] ?? 0) +
          item.quantity * (item.presentationFactor ?? 1);
      names.putIfAbsent(id, () => item.description);
    }
    for (final entry in unitsByProduct.entries) {
      double? stock;
      try {
        stock = await pharmacyStockReader(entry.key);
      } catch (_) {}
      stock ??= _availableProducts
          .firstWhereOrNull((p) => p.id == entry.key)
          ?.stock;
      if (stock == null) continue;
      final reason = await _pharmacyBlockReason(
        productId: entry.key,
        productName: names[entry.key]!,
        requested: entry.value,
        stock: stock,
      );
      if (reason != null) {
        _showError('Producto vencido', reason);
        return true;
      }
    }
    return false;
  }

  /// Vuelve a leer de la base local los productos indicados y actualiza la
  /// lista en memoria (stock después de una venta).
  Future<void> _refreshProductsInMemory(Set<String> productIds) async {
    if (productIds.isEmpty ||
        !Get.isRegistered<ProductOfflineRepository>()) {
      return;
    }
    final repo = Get.find<ProductOfflineRepository>();
    for (final id in productIds) {
      final index = _availableProducts.indexWhere((p) => p.id == id);
      if (index == -1) continue;
      final result = await repo.getProductById(id);
      result.fold((_) {}, (product) {
        final current = _availableProducts.indexWhere((p) => p.id == id);
        if (current != -1) _availableProducts[current] = product;
      });
    }
  }

  void _ensureProductIsAvailable(Product product) {
    final instanceId = hashCode;
    final existingIndex = _availableProducts.indexWhere(
      (p) => p.id == product.id,
    );

    if (existingIndex == -1) {
      _availableProducts.add(product);
    } else {
      _availableProducts[existingIndex] = product;
    }
  }

  /// Normaliza texto para búsqueda: minúsculas y sin tildes
  String _normalizeSearch(String text) {
    const withAccents =    'áéíóúàèìòùäëïöüâêîôûãõñ';
    const withoutAccents = 'aeiouaeiouaeiouaeiouaon';
    var result = text.toLowerCase();
    for (int i = 0; i < withAccents.length; i++) {
      result = result.replaceAll(withAccents[i], withoutAccents[i]);
    }
    return result;
  }

  /// Producto de un código de barras escaneado. Primero la búsqueda EXACTA
  /// en el equipo (instantánea); si no aparece, lo mismo que hacía antes el
  /// buscador: la búsqueda general, el código exacto o, si no, la primera
  /// coincidencia (p. ej. códigos guardados con un cero adelante).
  ///
  /// También encuentra el producto cuyo SKU es EXACTAMENTE el código leído
  /// (negocios que guardan el código de barras en el SKU).
  ///
  /// Con [localOnly] (cola del lector) responde solo con las búsquedas
  /// exactas del equipo, sin la búsqueda "que contenga" ni el servidor:
  /// una lectura que no aparece no frena las lecturas siguientes. Quien
  /// llama decide si vale la pena preguntar después al servidor
  /// ([scanMayExistOnServer]).
  Future<Product?> findProductByBarcode(
    String code, {
    bool localOnly = false,
  }) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return null;
    // Re-escaneo de un producto que YA está en la factura: se resuelve en
    // memoria. Con el catálogo completo y la sincronización escribiendo en
    // la base local, cada consulta podía esperar segundos y la cola de
    // escaneos se atrasaba (43 de 100 re-escaneos no entraban en 15 s).
    final cached = _scanCache.lookup(
      trimmed,
      isInInvoice: (id) => _invoiceItems.any((i) => i.productId == id),
    );
    if (cached != null) return cached;
    if (Get.isRegistered<ProductOfflineRepository>()) {
      try {
        final repo = Get.find<ProductOfflineRepository>();
        var sawInactive = false;
        // Búsqueda EXACTA por el índice de códigos de barras (con y sin el
        // cero adelante). Antes, si no aparecía, se hacía la búsqueda
        // "que contenga" en todo el catálogo (y con el catálogo bajando,
        // también al servidor): segundos por escaneo con catálogos grandes.
        for (final variant in price_entry.barcodeVariants(trimmed)) {
          final exact = await repo.getProductByBarcode(variant);
          final product = exact.fold((_) => null, (p) => p);
          if (product == null) continue;
          if (product.status == ProductStatus.active) {
            _scanCache.remember(trimmed, product);
            return product;
          }
          sawInactive = true;
        }
        // El mismo código guardado como SKU (búsqueda exacta por índice).
        final bySku = (await repo.getProductBySku(trimmed))
            .fold((_) => null, (p) => p);
        if (bySku != null) {
          if (bySku.status == ProductStatus.active) {
            _scanCache.remember(trimmed, bySku);
            return bySku;
          }
          sawInactive = true;
        }
        // Cola del lector: lo exacto del equipo ya respondió. (Si el único
        // que apareció está inactivo, sigue la búsqueda de siempre: puede
        // haber otro activo con el mismo código.)
        if (localOnly && !sawInactive) return null;
        // Catálogo completo en el equipo y ningún código igual: no existe.
        if (!sawInactive &&
            await localCollectionReady(
                IsarDatabase.instance.database.isarProducts)) {
          return null;
        }
      } catch (_) {
        // Problema con la base local: la búsqueda de siempre.
      }
    }
    final results = await searchProducts(trimmed);
    if (results.isEmpty) return null;
    final found = results.firstWhereOrNull(
          (p) => p.barcode?.toLowerCase() == trimmed.toLowerCase(),
        ) ??
        results.first;
    if (found.barcode?.toLowerCase() == trimmed.toLowerCase()) {
      _scanCache.remember(trimmed, found);
    }
    return found;
  }

  /// ¿Un código leído que no está en el equipo puede existir en el
  /// servidor? Solo mientras el catálogo no ha terminado de bajar y hay
  /// internet. Con el catálogo completo, lo del equipo es todo lo que hay.
  Future<bool> scanMayExistOnServer() async {
    try {
      if (!Get.isRegistered<ProductOfflineRepository>()) return false;
      if (await localCollectionReady(
          IsarDatabase.instance.database.isarProducts)) {
        return false;
      }
      return Get.isRegistered<NetworkInfo>() &&
          await Get.find<NetworkInfo>().isConnected;
    } catch (_) {
      return false;
    }
  }

  /// Códigos ya escaneados en esta factura (ver [ScanCodeCache]).
  final ScanCodeCache _scanCache = ScanCodeCache();

  /// Códigos cortos (SKU o código de barras de hasta 7 dígitos) de los
  /// productos del equipo, en memoria. Se carga en segundo plano, recibe al
  /// instante los productos creados/editados en el equipo y se marca
  /// pendiente cuando la sincronización escribe productos.
  ShortCodeIndexKeeper? _shortCodes;

  ShortCodeIndexKeeper? _shortCodeKeeper() {
    if (_shortCodes != null) return _shortCodes;
    if (!Get.isRegistered<ProductOfflineRepository>()) return null;
    try {
      final repo = Get.find<ProductOfflineRepository>();
      final products = IsarDatabase.instance.database.isarProducts;
      return _shortCodes = ShortCodeIndexKeeper(
        loadCodes: repo.activeProductCodes,
        isCatalogComplete: () => localCollectionReady(products),
        codeChanges: ProductCodeEvents.stream,
        collectionChanges: products.watchLazy(),
        onLoaded: (ms) => InvoiceEntryMetrics.instance
            .record(EntryMetric.indexLoad, ms, entryContext()),
        onLoadFailed: (e) {
          InvoiceEntryMetrics.instance
            ..indexLoadFailures += 1
            ..lastIndexLoadError = '$e'.split('\n').first;
        },
      );
    } catch (e) {
      AppLogger.w('No se pudo preparar los códigos cortos: $e');
      return null;
    }
  }

  /// Qué hacer con un valor escrito por el cajero ("500", "20000"), al
  /// instante y sin consultar la base: producto registrado con ese código
  /// corto, producto sin registrar, o `PriceEntryNeedsLookup` cuando el
  /// índice no puede asegurarlo (se consulta la base, en milisegundos).
  price_entry.PriceEntryDecision decideValueEntry(String value) {
    final keeper = _shortCodeKeeper();
    if (keeper == null) return const price_entry.PriceEntryNeedsLookup();
    return keeper.decide(value);
  }

  /// Lo que se pinta EN LA MISMA TECLA con un valor: producto registrado
  /// con ese código corto, o "Producto sin registrar". Nunca espera a la
  /// base, al servidor ni a la sincronización; si el índice no puede
  /// asegurarlo (`certain: false`), la pantalla lo confirma después con
  /// [findRegisteredProductForValue].
  price_entry.ValueEntryGuess guessValueEntry(String value) {
    final keeper = _shortCodeKeeper();
    if (keeper == null) return const price_entry.ValueEntryGuess(certain: false);
    return keeper.guess(value);
  }

  /// Producto ACTIVO del equipo cuyo SKU o código de barras es EXACTAMENTE
  /// [value] (dos lecturas por índice). Solo la base local: no hace la
  /// búsqueda "que contenga" ni espera al servidor, aunque el catálogo
  /// esté bajando.
  Future<Product?> findRegisteredProductForValue(String value) async {
    final q = value.trim();
    if (q.isEmpty || !Get.isRegistered<ProductOfflineRepository>()) return null;
    try {
      final repo = Get.find<ProductOfflineRepository>();
      final bySku = (await repo.getProductBySku(q)).fold((_) => null, (p) => p);
      if (bySku != null && bySku.status == ProductStatus.active) return bySku;
      final byBarcode =
          (await repo.getProductByBarcode(q)).fold((_) => null, (p) => p);
      if (byBarcode != null && byBarcode.status == ProductStatus.active) {
        return byBarcode;
      }
    } catch (_) {
      // Sin base local: no hay producto que confirmar.
    }
    return null;
  }

  /// Estado del índice y de la sincronización ahora (lecturas en memoria),
  /// para la medición del buscador.
  EntryContext entryContext() {
    final keeper = _shortCodes;
    final index = keeper?.index;
    var syncRunning = false;
    var fullPending = false;
    var queue = 0;
    try {
      if (Get.isRegistered<SyncService>()) {
        final sync = Get.find<SyncService>();
        syncRunning = sync.syncState == SyncState.syncing;
        queue = sync.pendingOperationsCount;
      }
      if (Get.isRegistered<FullSyncService>()) {
        fullPending = Get.find<FullSyncService>().hasPendingFullDownload;
      }
    } catch (_) {}
    return EntryContext(
      indexLoaded: index != null,
      indexComplete: index?.complete ?? false,
      indexStale: keeper?.isStale ?? false,
      indexSize: index?.length ?? 0,
      syncRunning: syncRunning,
      fullDownloadPending: fullPending,
      queueSize: queue,
    );
  }

  /// Carga (o rehace) el índice de códigos cortos en segundo plano.
  Future<void> refreshShortCodeIndex() async {
    try {
      await _shortCodeKeeper()?.refresh();
    } catch (e) {
      AppLogger.w('No se pudo cargar los códigos cortos: $e');
    }
  }

  /// Producto por id local (lo usa el índice de códigos cortos).
  Future<Product?> productByLocalId(int localId) async {
    if (!Get.isRegistered<ProductOfflineRepository>()) return null;
    try {
      final p = await Get.find<ProductOfflineRepository>().getProductByLocalId(localId);
      return p != null && p.status == ProductStatus.active ? p : null;
    } catch (_) {
      return null;
    }
  }

  /// Producto cuyo código (SKU) es EXACTAMENTE [sku]. Lo usa el Enter con un
  /// valor: si existe un producto con ese código se agrega ese; si no, es un
  /// producto no registrado.
  ///
  /// Va directo a la base local por coincidencia exacta (instantáneo). Antes
  /// hacía la búsqueda completa "que contenga", con espera al servidor de
  /// hasta 2,5 s mientras el catálogo no había terminado de bajar: por eso
  /// tardaban en salir la voz y el diálogo del producto no registrado.
  Future<Product?> findProductBySku(String sku) async {
    final trimmed = sku.trim();
    if (trimmed.isEmpty) return null;
    try {
      if (Get.isRegistered<ProductOfflineRepository>()) {
        final exact = await Get.find<ProductOfflineRepository>().getProductBySku(trimmed);
        final product = exact.fold((_) => null, (p) => p);
        if (product != null && product.status == ProductStatus.active) return product;
        // Con el catálogo completo en el equipo, si no está aquí no existe.
        if (await localCollectionReady((IsarDatabase.instance.database as Isar).isarProducts)) {
          return null;
        }
      }
    } catch (_) {
      // Cualquier problema con la base local: se usa la búsqueda de siempre.
    }
    // Catálogo aún bajando (o sin base local): búsqueda completa, como antes.
    final results = await searchProducts(trimmed);
    return results.firstWhereOrNull((p) => p.sku.toLowerCase() == trimmed.toLowerCase());
  }

  Future<List<Product>> searchProducts(String query) async {
    if (query.trim().isEmpty) return [];

    try {
      // ═══════════════════════════════════════════════════════════════════
      // FUENTE DE VERDAD: ISAR directo via `ProductOfflineRepository`.
      //
      // Por qué no `_availableProducts`: esa lista en memoria puede
      // estar incompleta cuando el `_loadProducts()` está corriendo
      // (cache-first + refresh API en background). Si el usuario busca
      // mientras eso pasa, vería sub-resultados. ISAR siempre tiene la
      // totalidad del catálogo sincronizado, así que es más confiable.
      //
      // Búsqueda nativa por nameContains/skuContains/barcodeContains/
      // descriptionContains, case-insensitive, sin caps.
      // ═══════════════════════════════════════════════════════════════════
      List<Product> results = const [];
      var isarAvailable = false;

      if (Get.isRegistered<ProductOfflineRepository>()) {
        final repo = Get.find<ProductOfflineRepository>();
        // Texto sin números ("ar", "leche"): tope de 100. Con 2 letras
        // salían cientos y convertir cada uno congelaba los equipos lentos;
        // el cajero sigue escribiendo para afinar. Con números (código,
        // SKU, precio de producto no registrado) se trae todo, como siempre.
        final isarSearch = await repo.searchProducts(
          query,
          limit: RegExp(r'\d').hasMatch(query) ? null : 100,
        );
        isarSearch.fold(
          (failure) => AppLogger.w('ISAR search falló: ${failure.message}'),
          (list) {
            results = list;
            isarAvailable = true;
          },
        );

        // Sin coincidencia exacta: probar sin tildes ("cafe" → "CAFÉ").
        // Lo resuelve la base; antes se recorría todo el catálogo en
        // memoria quitando tildes, y eso frenaba cada búsqueda sin
        // resultados (por ejemplo, el precio de un producto no registrado).
        // Un valor o código (solo números) no tiene tildes que ignorar: esa
        // segunda pasada por el catálogo sobraba cada vez que el cajero
        // digitaba el precio de un producto no registrado.
        if (isarAvailable && results.isEmpty && RegExp(r'[^\d.,\s]').hasMatch(query)) {
          final loose = await repo.searchProductsIgnoringAccents(query);
          loose.fold(
            (failure) => AppLogger.w('ISAR search falló: ${failure.message}'),
            (list) => results = list,
          );
        }
      }

      // Último recurso: si la base local no respondió, buscar en memoria.
      if (!isarAvailable && results.isEmpty) {
        results = _searchInLocalProducts(query);
      }

      // Mientras el catálogo no termina de bajar al equipo (instalación nueva
      // o descarga completa en curso), la base local tiene solo una parte:
      // con internet, se suman los resultados del servidor.
      results = await _withServerResultsIfIncomplete<Product>(
        local: results,
        collection: () => (IsarDatabase.instance.database as Isar).isarProducts,
        remote: () async {
          if (!Get.isRegistered<ProductRepository>()) return const [];
          final r = await Get.find<ProductRepository>().searchProducts(query, limit: 100);
          return r.fold((_) => const <Product>[], (list) => list);
        },
        idOf: (p) => p.id,
      );

      // Dedupe por id y filtrar SOLO activos. Los sin stock SÍ aparecen
      // (con `canSelect=false` en `_buildResultItem`); el cajero ve que
      // existen pero no puede venderlos si `shouldValidateStock=true`.
      final uniqueResults = <String, Product>{};
      for (final product in results) {
        if (product.status == ProductStatus.active) {
          uniqueResults[product.id] = product;
        }
      }

      final finalResults = uniqueResults.values.toList();

      return finalResults;
    } catch (e) {

      return _searchInLocalProducts(query);
    }
  }

  /// Búsqueda local: nombre, SKU, descripción, código de barras
  /// Normaliza tildes y mayúsculas para match flexible
  List<Product> _searchInLocalProducts(String query) {
    final searchTerm = _normalizeSearch(query);

    return _availableProducts.where((product) {
      if (product.status != ProductStatus.active) return false;

      final name = _normalizeSearch(product.name);
      final sku = _normalizeSearch(product.sku);
      final desc = product.description != null
          ? _normalizeSearch(product.description!)
          : '';
      final barcode = product.barcode != null
          ? _normalizeSearch(product.barcode!)
          : '';

      return name.contains(searchTerm) ||
          sku.contains(searchTerm) ||
          desc.contains(searchTerm) ||
          barcode.contains(searchTerm) ||
          barcode == searchTerm ||
          sku == searchTerm;
    }).toList();
  }

  /// Antes se cargaba TODO el catálogo en memoria al abrir cada pestaña
  /// (miles de productos convertidos uno por uno: la pantalla se congelaba
  /// al abrir, peor en equipos de gama baja). La búsqueda ya va a la base
  /// local; en memoria solo hacen falta los productos de ESTA factura, que
  /// se agregan al elegirlos (_ensureProductIsAvailable).
  Future<void> _loadProducts() async {
    _isLoadingProducts.value = true;
    await _loadProductsInInvoice();
    _isLoadingProducts.value = false;
  }

  /// Trae de la base local los productos que ya están en la factura (al
  /// editar o duplicar) y aún no están en memoria.
  Future<void> _loadProductsInInvoice() async {
    try {
      if (!Get.isRegistered<ProductOfflineRepository>()) return;
      final repo = Get.find<ProductOfflineRepository>();
      final ids = _invoiceItems
          .map((item) => item.productId)
          .whereType<String>()
          .where((id) =>
              id.isNotEmpty && !_availableProducts.any((p) => p.id == id))
          .toSet();
      for (final id in ids) {
        final result = await repo.getProductById(id);
        result.fold((_) {}, _ensureProductIsAvailable);
      }
    } catch (_) {}
  }

  // ==================== CUSTOMER MANAGEMENT ====================

  Future<void> _loadCustomers() async {
    if (_getCustomersUseCase == null) {

      _availableCustomers.clear();
      _isLoadingCustomers.value = false;
      return;
    }

    try {
      _isLoadingCustomers.value = true;

      // ✅ YIELD PARA NO BLOQUEAR
      await Future.delayed(const Duration(milliseconds: 50));

      final result = await _getCustomersUseCase!(
            const GetCustomersParams(
              page: 1,
              limit: 50, // ✅ REDUCIR LÍMITE
              status: CustomerStatus.active,
            ),
          )
          .timeout(
            const Duration(seconds: 6), // ✅ TIMEOUT MÁS CORTO
            onTimeout: () {

              return Left(ServerFailure('Timeout al cargar clientes'));
            },
          );

      // ✅ YIELD ENTRE OPERACIONES
      await Future.delayed(const Duration(milliseconds: 10));

      result.fold(
        (failure) {

          _availableCustomers.clear();
        },
        (paginatedResult) {
          _availableCustomers.value = paginatedResult.data;

        },
      );
    } catch (e) {

      _availableCustomers.clear();
    } finally {
      _isLoadingCustomers.value = false;
    }
  }

  /// Junta resultados locales con los del servidor SOLO si el módulo aún no
  /// terminó de bajar al equipo y hay internet. Con el módulo completo no se
  /// toca la red (búsqueda instantánea, igual con o sin conexión).
  Future<List<T>> _withServerResultsIfIncomplete<T>({
    required List<T> local,
    required IsarCollection<dynamic> Function() collection,
    required Future<List<T>> Function() remote,
    required String Function(T) idOf,
  }) async {
    try {
      // Mientras el módulo baja, el equipo tiene solo una PARTE: aunque haya
      // encontrado algo (otro "Hugo"), el buscado puede faltar. Se suman
      // los del servidor, con espera corta (2,5 s; antes 6 s).
      if (await localCollectionReady(collection())) return local;
      if (!Get.isRegistered<NetworkInfo>() ||
          !await Get.find<NetworkInfo>().isConnected) {
        return local;
      }
      final fromServer = await remote().timeout(
        const Duration(milliseconds: 2500),
        onTimeout: () => <T>[],
      );
      if (fromServer.isEmpty) return local;
      final merged = <String, T>{for (final item in local) idOf(item): item};
      for (final item in fromServer) {
        merged.putIfAbsent(idOf(item), () => item);
      }
      return merged.values.toList();
    } catch (_) {
      return local;
    }
  }

  Future<List<Customer>> searchCustomers(String query) async {
    if (query.trim().isEmpty) return [];

    try {
      // Mismo patrón que productos: ISAR directo via offline repo. NO
      // golpea el API. Resultados idénticos online u offline, sin caps.
      List<Customer> results = const [];

      if (Get.isRegistered<CustomerOfflineRepository>()) {
        final isarSearch = await Get.find<CustomerOfflineRepository>()
            .searchCustomers(query, limit: null);
        isarSearch.fold(
          (failure) => AppLogger.w('ISAR customer search falló: ${failure.message}'),
          (list) => results = list,
        );

      }

      // Mientras los clientes no terminan de bajar al equipo, se suman los
      // del servidor (con internet).
      results = await _withServerResultsIfIncomplete<Customer>(
        local: results,
        collection: () => (IsarDatabase.instance.database as Isar).isarCustomers,
        remote: () async {
          if (!Get.isRegistered<CustomerRepository>()) return const [];
          final r = await Get.find<CustomerRepository>().searchCustomers(query, limit: 50);
          return r.fold((_) => const <Customer>[], (list) => list);
        },
        idOf: (c) => c.id,
      );

      // Fallback defensivo si por algún motivo el offline repo no está.
      if (results.isEmpty) {
        results = _searchInLocalCustomers(query);

      }

      final filteredResults = results
          .where((customer) => customer.status == CustomerStatus.active)
          .toList();

      return filteredResults;
    } catch (e) {

      return [];
    }
  }

  List<Customer> _searchInLocalCustomers(String query) {
    final searchTerm = query.toLowerCase();

    return _availableCustomers.where((customer) {
      return customer.status == CustomerStatus.active &&
          (customer.firstName.toLowerCase().contains(searchTerm) ||
              customer.lastName.toLowerCase().contains(searchTerm) ||
              (customer.companyName?.toLowerCase().contains(searchTerm) ??
                  false) ||
              customer.email.toLowerCase().contains(searchTerm) ||
              (customer.phone?.contains(searchTerm) ?? false) ||
              customer.documentNumber.contains(searchTerm));
    }).toList();
  }

  void selectCustomer(Customer customer) {
    _selectedCustomer.value = customer;

    if (customer.paymentTerms > 0) {
      _dueDate.value = _invoiceDate.value.add(
        Duration(days: customer.paymentTerms),
      );
    } else {
      _dueDate.value = _invoiceDate.value;
    }
  }

  void clearCustomer() {
    _loadDefaultCustomer();

  }

  // ==================== ITEM MANAGEMENT ====================

  // void addItem(InvoiceItemFormData item) {
  //   _invoiceItems.add(item);
  //   _recalculateTotals();
  //   print('➕ Item agregado: ${item.description}');
  // }

  void addItem(InvoiceItemFormData item) {
    _invoiceItems.insert(0, item); // Agregar al inicio
    _markItemTouched(0);
    _recalculateTotals();

  }

  // void updateItem(int index, InvoiceItemFormData updatedItem) {
  //   if (index >= 0 && index < _invoiceItems.length) {
  //     _invoiceItems[index] = updatedItem;
  //     _recalculateTotals();
  //     print('✏️ Item actualizado en posición $index');
  //   }
  // }

  void updateItem(int index, InvoiceItemFormData updatedItem) {
    if (index >= 0 && index < _invoiceItems.length) {
      // ✅ CORREGIDO: Actualizar en la misma posición, NO mover al inicio
      _invoiceItems[index] = updatedItem;

      _recalculateTotals();
    }
  }

  void removeItem(int index) {
    if (index >= 0 && index < _invoiceItems.length) {
      final removedItem = _invoiceItems.removeAt(index);
      _recalculateTotals();

      FuturisticNotifications.showWarning(
        'Producto quitado',
        removedItem.description,
        duration: const Duration(seconds: 1),
      );
    }
  }

  void moveItem(int fromIndex, int toIndex) {
    if (fromIndex >= 0 &&
        fromIndex < _invoiceItems.length &&
        toIndex >= 0 &&
        toIndex < _invoiceItems.length) {
      final item = _invoiceItems.removeAt(fromIndex);
      _invoiceItems.insert(toIndex, item);

    }
  }

  void clearItems() {
    _invoiceItems.clear();
    _clearUpdatedItemSelection(); // ✅ NUEVO: Limpiar selección
    _recalculateTotals();

  }

  // ✅ NUEVO: Método para limpiar la selección de item actualizado
  void _clearUpdatedItemSelection() {
    _lastUpdatedItemIndex.value = null;
    _shouldHighlightUpdatedItem.value = false;
  }

  // ==================== DATE MANAGEMENT ====================

  void setInvoiceDate(DateTime date) {
    // Preservar hora actual si el DatePicker devuelve solo fecha (hora 00:00:00)
    if (date.hour == 0 && date.minute == 0 && date.second == 0) {
      try {
        final dtService = Get.find<TenantDateTimeService>();
        final now = dtService.now();
        date = DateTime(date.year, date.month, date.day, now.hour, now.minute, now.second);
      } catch (_) {
        final now = DateTime.now();
        date = DateTime(date.year, date.month, date.day, now.hour, now.minute, now.second);
      }
    }
    _invoiceDate.value = date;
    final daysDifference = _dueDate.value.difference(_invoiceDate.value).inDays;
    if (daysDifference < 1) {
      _dueDate.value = DateTime(date.year, date.month, date.day).add(const Duration(days: 30));
    }

  }

  void setDueDate(DateTime date) {
    if (date.isAfter(_invoiceDate.value) ||
        date.isAtSameMomentAs(_invoiceDate.value)) {
      _dueDate.value = date;

    } else {
      _showError(
        'Fecha inválida',
        'La fecha de vencimiento debe ser posterior a la fecha de emisión',
      );
    }
  }

  // ==================== PAYMENT & DISCOUNT MANAGEMENT ====================

  void setPaymentMethod(PaymentMethod method) {
    _paymentMethod.value = method;

  }

  void setTaxPercentage(double percentage) {
    if (percentage >= 0 && percentage <= 100) {
      _taxPercentage.value = percentage;
      _recalculateTotals();

    }
  }

  void setDiscountPercentage(double percentage) {
    if (percentage >= 0 && percentage <= 100) {
      _discountPercentage.value = percentage;
      _recalculateTotals();

    }
  }

  void setDiscountAmount(double amount) {
    if (amount >= 0) {
      _discountAmount.value = amount;
      _recalculateTotals();

    }
  }

  // ==================== CALCULATIONS ====================

  void _recalculateTotals() {
    // ✅ Recalcular IVA promedio cuando cambian los items
    _recalculateAverageTaxPercentage();
    update();
  }

  // ==================== PAYMENT & SAVE ====================

  // ✅ MÉTODO PRINCIPAL ACTUALIZADO CON IMPRESIÓN, CUENTA BANCARIA Y PAGOS MÚLTIPLES
  Future<bool> saveInvoiceWithPayment(
    double receivedAmount,
    double change,
    PaymentMethod paymentMethod,
    InvoiceStatus status,
    bool shouldPrint, {
    String? bankAccountId,
    List<MultiplePaymentData>? multiplePayments,
    bool createCreditForRemaining = false,
    double? balanceApplied,
    // Multi-moneda
    String? paymentCurrency,
    double? paymentCurrencyAmount,
    double? exchangeRate,
  }) =>
      // Solo mide (Diagnóstico → tiempos de las acciones); no cambia nada.
      ActionTimings.instance.measure(
        'Procesar venta: total (botón cargando)',
        () => _saveInvoiceWithPayment(
          receivedAmount,
          change,
          paymentMethod,
          status,
          shouldPrint,
          bankAccountId: bankAccountId,
          multiplePayments: multiplePayments,
          createCreditForRemaining: createCreditForRemaining,
          balanceApplied: balanceApplied,
          paymentCurrency: paymentCurrency,
          paymentCurrencyAmount: paymentCurrencyAmount,
          exchangeRate: exchangeRate,
        ),
      );

  Future<bool> _saveInvoiceWithPayment(
    double receivedAmount,
    double change,
    PaymentMethod paymentMethod,
    InvoiceStatus status,
    bool shouldPrint, {
    String? bankAccountId,
    List<MultiplePaymentData>? multiplePayments,
    bool createCreditForRemaining = false,
    double? balanceApplied,
    // Multi-moneda
    String? paymentCurrency,
    double? paymentCurrencyAmount,
    double? exchangeRate,
  }) async {
    if (!_validateForm()) return false;

    // Solo farmacia: no se guarda una venta con unidades de un lote vencido.
    // Incluye el borrador que se finaliza editándolo (un borrador no ha
    // descontado inventario); no una factura ya procesada que se edita.
    if (needsPharmacyExpiryCheck(
          isPharmacy: BusinessProfileService.isPharmacy,
          savingAsDraft: status == InvoiceStatus.draft,
          isEditMode: isEditMode,
          editedWasDraft: _editingOriginalStatus == null
              ? null
              : _editingOriginalStatus == InvoiceStatus.draft,
        ) &&
        await _pharmacyBlocksSale()) {
      return false;
    }

    // CONSUMIDOR FINAL: venta rápida, nunca queda debiendo (ni a crédito,
    // ni parte pagada y el resto fiado, ni factura pendiente). Se revisa
    // aquí, antes de guardar nada, con o sin internet.
    if (!isEditMode &&
        status != InvoiceStatus.draft &&
        (selectedCustomer == null ||
            FinalConsumerResolver.isFinalConsumer(selectedCustomer))) {
      final paid = multiplePayments != null && multiplePayments.isNotEmpty
          ? multiplePayments.fold<double>(0, (sum, p) => sum + p.amount)
          : (paymentMethod == PaymentMethod.credit ? 0.0 : total);
      final leavesDebt = paymentMethod == PaymentMethod.credit ||
          createCreditForRemaining ||
          status == InvoiceStatus.pending ||
          status == InvoiceStatus.partiallyPaid ||
          status == InvoiceStatus.overdue ||
          paid + (balanceApplied ?? 0) < total - 0.009;
      if (leavesDebt) {
        _showError(
          'Consumidor Final',
          'El Consumidor Final no puede comprar a crédito ni quedar debiendo. '
              'Cobre el total o seleccione un cliente registrado.',
        );
        return false;
      }
    }

    // Phase 2: bloquear venta en efectivo si NO hay caja abierta.
    // Aplica si el método principal es cash O si entre los pagos
    // múltiples hay alguno en efectivo.
    final hasCashPayment = paymentMethod == PaymentMethod.cash ||
        (multiplePayments?.any((p) => p.method == PaymentMethod.cash) ??
            false);
    if (hasCashPayment) {
      final blocked = await ActionTimings.instance.measure(
        'Procesar venta: revisar caja',
        _ensureCashRegisterOpenOrPrompt,
      );
      if (blocked) return false;
    }

    // LÍMITE DE CRÉDITO: si esta venta deja plata fiada (venta 100% a
    // crédito, o pago parcial con el resto a crédito), validar ANTES de
    // guardar que la deuda pendiente del cliente + lo nuevo no supere su
    // cupo. Si lo supera, se avisa aquí y la venta NO se guarda.
    if (!isEditMode) {
      double amountOnCredit = 0;
      if (paymentMethod == PaymentMethod.credit &&
          status == InvoiceStatus.pending) {
        amountOnCredit = total;
      } else if (createCreditForRemaining) {
        final paid = (multiplePayments ?? const <MultiplePaymentData>[])
            .fold<double>(0, (sum, p) => sum + p.amount);
        amountOnCredit = total - paid - (balanceApplied ?? 0);
      }
      if (amountOnCredit > 0.009) {
        final blocked = await _blockIfOverCreditLimit(amountOnCredit);
        if (blocked) return false;
      }
    }

    try {
      _isSaving.value = true;

      _paymentMethod.value = paymentMethod;

      // ✅ CONSTRUIR NOTAS CON INFORMACIÓN DE PAGOS MÚLTIPLES
      final paymentInfo = multiplePayments != null && multiplePayments.isNotEmpty
          ? _buildMultiplePaymentNotes(multiplePayments, status, createCreditForRemaining)
          : _buildPaymentNotes(receivedAmount, change, status);
      notesController.text = paymentInfo;

      _adjustDueDateByPaymentMethod(paymentMethod, status);

      if (bankAccountId != null) {

      }
      if (multiplePayments != null && multiplePayments.isNotEmpty) {
        for (final payment in multiplePayments) {

        }
      }

      Invoice? savedInvoice;

      if (isEditMode) {

        savedInvoice = await _updateExistingInvoice(status);
      } else {

        savedInvoice = await ActionTimings.instance.measure(
          'Procesar venta: guardar la factura',
          () => _createNewInvoice(
            status,
            bankAccountId: bankAccountId,
            multiplePayments: multiplePayments,
            createCreditForRemaining: createCreditForRemaining,
            balanceApplied: balanceApplied,
            paymentCurrency: paymentCurrency,
            paymentCurrencyAmount: paymentCurrencyAmount,
            exchangeRate: exchangeRate,
          ),
        );
      }

      // ✅ VALIDAR SI LA FACTURA SE GUARDÓ CORRECTAMENTE

      if (savedInvoice != null) {
        // ✅ NUEVA LÓGICA: IMPRIMIR SI SE SOLICITÓ
        if (shouldPrint) {
          // El tiquete sale en segundo plano: la venta ya quedó guardada y
          // el cajero puede seguir con la siguiente. Si la impresora falla,
          // el aviso sale igual (lo muestra _printInvoiceAutomatically).
          unawaited(_printInvoiceAutomatically(savedInvoice));
        }

        // Phase 2: refrescar Caja Registradora si está abierta. La venta
        // en efectivo afecta el "esperado" del turno actual; el badge del
        // AppBar y la pantalla de caja deben reflejar el cambio inmediato
        // sin esperar al auto-refresh de 60s.
        try {
          if (Get.isRegistered<CashRegisterController>()) {
            Get.find<CashRegisterController>().loadCurrent(silent: true);
          }
        } catch (_) {}

        // ✅ NO MOSTRAR SNACKBAR AQUÍ - LA PANTALLA LO MOSTRARÁ
        return true; // ✅ ÉXITO
      } else {

        return false; // ✅ FALLÓ
      }
    } catch (e) {

      _showError('Error inesperado', 'No se pudo procesar la venta');
      return false; // ✅ ERROR
    } finally {
      _isSaving.value = false;
    }
  }

  // ✅ NUEVA FUNCIÓN: IMPRESIÓN AUTOMÁTICA
  Future<void> _printInvoiceAutomatically(Invoice invoice) async {
    try {
      _printsInFlight++;
      _isPrinting.value = true;

      // ✅ NUEVO: Asegurar que la configuración de impresora esté cargada

      final printerConfigLoaded =
          await _thermalPrinterController.ensurePrinterConfigLoaded();

      if (!printerConfigLoaded) {
        _showPrintError(
          'No hay impresora configurada. Configura una en Configuración > Impresoras.',
        );
        return;
      }

      // Usar el controlador de impresión térmica
      final success = await _thermalPrinterController.printInvoice(invoice);

      if (success) {

        //_showPrintSuccess('Factura impresa exitosamente');
      } else {

        _showPrintError(
          'Error al imprimir: ${_thermalPrinterController.lastError ?? "Error desconocido"}',
        );
      }
    } catch (e) {

      _showPrintError('Error inesperado al imprimir: $e');
    } finally {
      _printsInFlight--;
      _isPrinting.value = _printsInFlight > 0;
    }
  }

  // ✅ NUEVA FUNCIÓN: IMPRIMIR FACTURA MANUALMENTE
  Future<void> printInvoice(Invoice invoice) async {
    // Ya no se rechaza si hay un tiquete saliendo: la impresora lleva una
    // fila y este sale apenas termine el anterior.
    try {
      _printsInFlight++;
      _isPrinting.value = true;

      // Asegurar que la configuración de impresora esté cargada
      final printerConfigLoaded =
          await _thermalPrinterController.ensurePrinterConfigLoaded();
      if (!printerConfigLoaded) {
        _showPrintError(
          'No hay impresora configurada. Configura una en Configuración > Impresoras.',
        );
        return;
      }

      final success = await _thermalPrinterController.printInvoice(invoice);

      if (success) {
        //_showPrintSuccess('Factura impresa exitosamente');
      } else {
        _showPrintError(
          'Error al imprimir: ${_thermalPrinterController.lastError ?? "Error desconocido"}',
        );
      }
    } catch (e) {

      _showPrintError('Error inesperado al imprimir: $e');
    } finally {
      _printsInFlight--;
      _isPrinting.value = _printsInFlight > 0;
    }
  }

  /// Ajusta la fecha de vencimiento según el método de pago y estado
  ///
  /// Reglas de negocio:
  /// - Borrador: +30 días
  /// - Pagos inmediatos (efectivo, tarjeta, transferencia): mismo día (fin del día)
  /// - Crédito: según términos del cliente o 30 días
  /// - Cheque: +15 días
  /// - Pago parcial: se ajustará en backend con +30 días para el saldo
  void _adjustDueDateByPaymentMethod(
    PaymentMethod method,
    InvoiceStatus status,
  ) {
    // Para borradores, siempre 30 días
    if (status == InvoiceStatus.draft) {
      _dueDate.value = _invoiceDate.value.add(const Duration(days: 30));
      return;
    }

    switch (method) {
      case PaymentMethod.cash:
      case PaymentMethod.creditCard:
      case PaymentMethod.debitCard:
      case PaymentMethod.bankTransfer:
      case PaymentMethod.clientBalance:
        // Para pagos inmediatos: mismo día (el backend ajustará al final del día)
        // Si hay pago parcial, el backend extenderá la fecha para el saldo
        _dueDate.value = _invoiceDate.value;
        break;

      case PaymentMethod.credit:
        // Crédito: usar términos del cliente o 30 días por defecto
        final creditDays = selectedCustomer?.paymentTerms ?? 30;
        _dueDate.value = _invoiceDate.value.add(Duration(days: creditDays));
        break;

      case PaymentMethod.check:
        // Cheque: 15 días para permitir cobro
        _dueDate.value = _invoiceDate.value.add(const Duration(days: 15));
        break;

      case PaymentMethod.other:
        // Otro: usar términos del cliente o 30 días
        if (selectedCustomer != null && selectedCustomer!.paymentTerms > 0) {
          _dueDate.value = _invoiceDate.value.add(
            Duration(days: selectedCustomer!.paymentTerms),
          );
        } else {
          _dueDate.value = _invoiceDate.value.add(const Duration(days: 30));
        }
        break;
    }

  }

  String _buildPaymentNotes(
    double receivedAmount,
    double change,
    InvoiceStatus status,
  ) {
    final buffer = StringBuffer();
    // buffer.writeln('=== INFORMACIÓN DE FACTURA ===');
    buffer.writeln('Estado: ${status.displayName.toUpperCase()}');

    if (status == InvoiceStatus.draft) {
      buffer.writeln('PENDIENTE DE REVISIÓN Y APROBACIÓN');
      buffer.writeln(
        'Creado por: [Usuario actual]',
      ); // Aquí puedes agregar el usuario actual
      buffer.writeln('Requiere aprobación de supervisor');
    } else {
      buffer.writeln('Metodo de Pago: ${paymentMethod.displayName}');
    }

    // ✅ MOSTRAR SUBTOTAL SIN IVA CORRECTAMENTE
    buffer.writeln(
      //'Subtotal sin IVA: \$${subtotalWithoutTax.toStringAsFixed(2)}',
      'Subtotal sin IVA: \$${format.format(subtotalWithoutTax)}',
    );

    if (totalDiscountAmount > 0) {
      buffer.writeln('Descuento: \$${totalDiscountAmount.toStringAsFixed(2)}');
    }

    if (taxAmount > 0) {
      buffer.writeln('IVA ($taxPercentage%): \$${format.format(taxAmount)}');
    }

    // ✅ MOSTRAR EL TOTAL CORRECTO (que debe coincidir con el precio del producto)
    buffer.writeln('TOTAL: \$${format.format(total)}');

    if (status != InvoiceStatus.draft) {
      // ✅ INFORMACIÓN ESPECÍFICA SEGÚN MÉTODO DE PAGO (solo si no es borrador)
      switch (paymentMethod) {
        case PaymentMethod.cash:
          buffer.writeln('Recibido: \$${format.format(receivedAmount)}');
          buffer.writeln('Cambio: \$${format.format(change)}');
          break;
        case PaymentMethod.credit:
          buffer.writeln(
            'Vencimiento: ${_dueDate.value.toString().split(' ')[0]}',
          );
          buffer.writeln(
            'Términos: ${selectedCustomer?.paymentTerms ?? 30} días',
          );
          break;
        case PaymentMethod.check:
          buffer.writeln('Pago con cheque - Pendiente de cobro');
          break;
        case PaymentMethod.creditCard:
        case PaymentMethod.debitCard:
          buffer.writeln('Pago con tarjeta procesado');
          break;
        case PaymentMethod.bankTransfer:
          buffer.writeln('Transferencia bancaria confirmada');
          break;
        default:
          buffer.writeln('Pago procesado');
      }
    }

    buffer.writeln('Fecha: ${AppFormatters.formatDateTime(Get.find<TenantDateTimeService>().now())}');
    buffer.writeln('Cliente: ${selectedCustomer?.displayName ?? 'N/A'}');

    if (notesController.text.isNotEmpty &&
        !notesController.text.contains('INFORMACIÓN DE')) {
      buffer.writeln('\n=== NOTAS ADICIONALES ===');
      buffer.writeln(notesController.text);
    }

    return buffer.toString();
  }

  /// ✅ NUEVO: Construir notas para pagos múltiples
  String _buildMultiplePaymentNotes(
    List<MultiplePaymentData> payments,
    InvoiceStatus status,
    bool createCreditForRemaining,
  ) {
    final buffer = StringBuffer();
    buffer.writeln('Estado: ${status.displayName.toUpperCase()}');

    // Calcular totales de pagos
    double totalPaid = 0;
    for (final payment in payments) {
      totalPaid += payment.amount;
    }
    final remaining = total - totalPaid;

    buffer.writeln('=== PAGOS MÚLTIPLES ===');

    for (int i = 0; i < payments.length; i++) {
      final payment = payments[i];
      final bankInfo = payment.bankAccountName != null
          ? ' (${payment.bankAccountName})'
          : '';
      buffer.writeln(
        'Pago ${i + 1}: ${payment.method.displayName}$bankInfo - \$${format.format(payment.amount)}',
      );
    }

    buffer.writeln('------------------------');
    buffer.writeln('Subtotal sin IVA: \$${format.format(subtotalWithoutTax)}');

    if (totalDiscountAmount > 0) {
      buffer.writeln('Descuento: \$${totalDiscountAmount.toStringAsFixed(2)}');
    }

    if (taxAmount > 0) {
      buffer.writeln('IVA ($taxPercentage%): \$${format.format(taxAmount)}');
    }

    buffer.writeln('TOTAL FACTURA: \$${format.format(total)}');
    buffer.writeln('TOTAL PAGADO: \$${format.format(totalPaid)}');

    if (remaining > 0) {
      if (createCreditForRemaining) {
        buffer.writeln('CRÉDITO GENERADO: \$${format.format(remaining)}');
        buffer.writeln(
          'Vencimiento crédito: ${_dueDate.value.toString().split(' ')[0]}',
        );
      } else {
        buffer.writeln('SALDO PENDIENTE: \$${format.format(remaining)}');
      }
    } else if (remaining < 0) {
      buffer.writeln('CAMBIO: \$${format.format(remaining.abs())}');
    }

    buffer.writeln('------------------------');
    buffer.writeln('Fecha: ${AppFormatters.formatDateTime(Get.find<TenantDateTimeService>().now())}');
    buffer.writeln('Cliente: ${selectedCustomer?.displayName ?? 'N/A'}');

    if (notesController.text.isNotEmpty &&
        !notesController.text.contains('PAGOS MÚLTIPLES')) {
      buffer.writeln('\n=== NOTAS ADICIONALES ===');
      buffer.writeln(notesController.text);
    }

    return buffer.toString();
  }

  Future<void> saveInvoice() async {
    if (!_validateForm()) return;

    try {
      _isSaving.value = true;

      const defaultStatus = InvoiceStatus.draft;

      if (isEditMode) {
        await _updateExistingInvoice(defaultStatus);
      } else {
        await _createNewInvoice(defaultStatus);
      }
    } catch (e) {

      _showError('Error inesperado', 'No se pudo guardar la factura');
    } finally {
      _isSaving.value = false;
    }
  }

  // ✅ MODIFICADO: Retornar la factura creada con cuenta bancaria y pagos múltiples
  Future<Invoice?> _createNewInvoice(
    InvoiceStatus status, {
    String? bankAccountId,
    List<MultiplePaymentData>? multiplePayments,
    bool createCreditForRemaining = false,
    double? balanceApplied,
    String? paymentCurrency,
    double? paymentCurrencyAmount,
    double? exchangeRate,
  }) async {
    // 🔒 VALIDACIÓN FRONTEND: Verificar suscripción ANTES de llamar al backend
    // Usa validación ASYNC que consulta ISAR si no hay datos en memoria (offline)
    final canCreate = await SubscriptionValidationService.canCreateInvoiceAsync();
    if (!canCreate) {
      return null; // Bloquear operación
    }

    // 🔍 VALIDAR Y RESOLVER CLIENTE ANTES DE CREAR FACTURA
    final validCustomer = await _ensureValidCustomer();
    if (validCustomer == null) {

      _showError(
        'No se pudo cargar el Consumidor Final',
        'Revise la conexión con el servidor e intente de nuevo, o seleccione un cliente.',
      );
      return null;
    }

    final items =
        _invoiceItems
            .map(
              (item) => CreateInvoiceItemParams(
                description: item.description,
                quantity: item.quantity,
                unitPrice: item.unitPrice,
                discountPercentage: item.discountPercentage,
                discountAmount: item.discountAmount,
                unit: item.unit,
                notes: item.notes,
                productId: item.productId,
                presentationId: item.presentationId,
              ),
            )
            .toList();

    // ✅ CONSTRUIR METADATA CON INFORMACIÓN DE PAGOS MÚLTIPLES Y SALDO APLICADO
    Map<String, dynamic>? invoiceMetadata;

    // 💰 NUEVO: Incluir saldo a favor aplicado en metadata
    if (balanceApplied != null && balanceApplied > 0) {
      invoiceMetadata = {
        'clientBalanceApplied': balanceApplied,
        'clientId': validCustomer.id,
      };

    }

    // Incluir info de moneda del pago simple en metadata
    if (paymentCurrency != null && multiplePayments == null) {
      invoiceMetadata = {
        ...?invoiceMetadata,
        'paymentCurrency': paymentCurrency,
        'paymentCurrencyAmount': paymentCurrencyAmount,
        'exchangeRate': exchangeRate,
      };

    }

    // Para facturas a crédito puro, señalar que se debe generar CustomerCredit
    if (paymentMethod == PaymentMethod.credit && status == InvoiceStatus.pending) {
      invoiceMetadata = {
        ...?invoiceMetadata,
        'createCreditForRemaining': true,
        'remainingBalance': total,
        'isPureCreditInvoice': true,
      };

    }

    if (multiplePayments != null && multiplePayments.isNotEmpty) {
      // Calcular total pagado y saldo restante
      double totalPaid = 0;
      for (final payment in multiplePayments) {
        totalPaid += payment.amount;
      }
      // ✅ Considerar el saldo aplicado para el cálculo del restante
      final effectiveTotal = total - (balanceApplied ?? 0);
      final remaining = effectiveTotal - totalPaid;

      invoiceMetadata = {
        ...?invoiceMetadata,
        'multiplePayments': multiplePayments.map((p) {
          return <String, dynamic>{
            'amount': p.amount,
            'method': p.method.value,
            'bankAccountId': p.bankAccountId,
            'bankAccountName': p.bankAccountName,
            if (p.paymentCurrency != null) 'paymentCurrency': p.paymentCurrency,
            if (p.paymentCurrencyAmount != null) 'paymentCurrencyAmount': p.paymentCurrencyAmount,
            if (p.exchangeRate != null) 'exchangeRate': p.exchangeRate,
          };
        }).toList(),
        'totalPaid': totalPaid,
        'remainingBalance': remaining > 0 ? remaining : 0,
        'createCreditForRemaining': createCreditForRemaining && remaining > 0,
        'isMultiplePayment': true,
      };

      for (var i = 0; i < multiplePayments.length; i++) {
        final p = multiplePayments[i];

      }
    }

    final result = await _createInvoiceUseCase(
      CreateInvoiceParams(
        customerId: validCustomer.id,
        items: items,
        number: null,
        date: invoiceDate,
        dueDate: dueDate,
        paymentMethod: paymentMethod,
        status: status,
        taxPercentage: taxPercentage,
        discountPercentage: discountPercentage,
        discountAmount: discountAmount,
        notes: notesController.text.isNotEmpty ? notesController.text : null,
        terms: termsController.text.isNotEmpty ? termsController.text : null,
        bankAccountId: bankAccountId, // 🏦 Cuenta bancaria para registrar el pago
        metadata: invoiceMetadata, // 💳 Información de pagos múltiples
      ),
    );

    return result.fold(
      (failure) {

        // 🔒 USAR HANDLER GLOBAL PARA ERRORES DE SUSCRIPCIÓN
        final handled = SubscriptionErrorHandler.handleFailure(
          failure,
          context: 'crear factura',
        );

        if (!handled) {
          // Farmacia: el servidor rechazó la venta por un lote vencido
          // (400). Se muestra su motivo tal cual, sin el prefijo técnico.
          final pharmacyReason = BusinessProfileService.isPharmacy
              ? reasonForUser(failure.message)
              : '';
          if (pharmacyReason.startsWith('No se puede vender')) {
            _showError('Producto vencido', pharmacyReason);
          } else {
            // Solo mostrar error genérico si no fue un error de suscripción
            _showError('Error al procesar venta', failure.message);
          }
        }
        return null;
      },
      (invoice) async {

        // El inventario lo descuenta el servidor al crear la factura (y el
        // equipo, en el repositorio, para verlo al instante o sin internet).
        // Aquí antes se volvía a descontar producto por producto contra un
        // endpoint que ya no existe: una petición fallida por producto en
        // cada venta, y riesgo de descontar dos veces.

        // 📊 Avisar al tablero: se actualiza cuando el cajero salga de
        // facturación (recargarlo aquí frenaba la venta siguiente).
        try {
          if (Get.isRegistered<DashboardController>()) {
            Get.find<DashboardController>().requestSyncRefresh();
          }
        } catch (_) {}

        _prepareForNewSale();
        return invoice; // ✅ RETORNAR LA FACTURA CREADA
      },
    );
  }

  // ==================== COBRO POR BRE-B ====================

  /// Borrador de la venta para cobrarla por Bre-B: el mismo cuerpo con el que
  /// se crea una factura. La factura NO se guarda aquí: la crea el servidor,
  /// ya pagada, cuando llega el aviso del banco. `null` si la venta no se
  /// puede cobrar así (ya se mostró el motivo).
  Future<Map<String, dynamic>?> buildBrebDraft() async {
    if (!_validateForm()) return null;

    // Solo farmacia: tampoco se cobra por Bre-B una venta con vencidos.
    if (BusinessProfileService.isPharmacy && await _pharmacyBlocksSale()) {
      return null;
    }

    final canCreate = await SubscriptionValidationService.canCreateInvoiceAsync();
    if (!canCreate) return null;

    final validCustomer = await _ensureValidCustomer();
    if (validCustomer == null) {
      _showError(
        'No se pudo cargar el Consumidor Final',
        'Revise la conexión con el servidor e intente de nuevo, o seleccione un cliente.',
      );
      return null;
    }
    // El servidor crea la venta: el cliente y los productos deben existir allá.
    if (!_isValidUUID(validCustomer.id)) {
      _showError(
        'Cliente sin sincronizar',
        'Este cliente se creó sin conexión y aún no ha subido al servidor. '
            'Espere la sincronización o cobre con otro método.',
      );
      return null;
    }
    // Los productos NO registrados (el cajero escribe el valor y un nombre,
    // p. ej. "verduras") son válidos: el servidor los recibe como temporales,
    // igual que en cualquier venta. Solo estorba un producto registrado que
    // se creó sin conexión y todavía no ha subido.
    final unsynced = _invoiceItems.where(
      (item) =>
          item.productId != null &&
          !_isValidUUID(item.productId!) &&
          !isTemporaryProductId(item.productId),
    );
    if (unsynced.isNotEmpty) {
      _showError(
        'Producto sin sincronizar',
        '"${unsynced.first.description}" se creó sin conexión y aún no ha subido al servidor. '
            'Espere la sincronización o cobre con otro método.',
      );
      return null;
    }

    final items = _invoiceItems
        .map(
          (item) => CreateInvoiceItemParams(
            description: item.description,
            quantity: item.quantity,
            unitPrice: item.unitPrice,
            discountPercentage: item.discountPercentage,
            discountAmount: item.discountAmount,
            unit: item.unit,
            notes: item.notes,
            productId: item.productId,
            presentationId: item.presentationId,
          ),
        )
        .toList();

    return CreateInvoiceRequestModel.fromParams(
      customerId: validCustomer.id,
      items: items,
      date: invoiceDate,
      dueDate: invoiceDate,
      paymentMethod: PaymentMethod.bankTransfer.value,
      taxPercentage: taxPercentage,
      discountPercentage: discountPercentage,
      discountAmount: discountAmount,
      terms: termsController.text.isNotEmpty ? termsController.text : null,
    ).toJson();
  }

  /// La venta ya quedó creada y pagada en el servidor (cobro Bre-B confirmado):
  /// se trae la factura, se imprime si se pide y se deja el formulario listo
  /// para la siguiente venta. Si no se puede traer la factura (se cayó la
  /// conexión), la venta igual existe: se avisa y se sigue.
  Future<Invoice?> completeBrebSale(String invoiceId, {bool shouldPrint = true}) async {
    // La venta la creó el servidor: se trae su stock para verlo ya en el equipo
    // (sin esperar la sincronización). No bloquea el cierre de la venta.
    final soldProductIds = _invoiceItems
        .map((item) => item.productId)
        .whereType<String>()
        .where(_isValidUUID)
        .toList();
    unawaited(refreshLocalStockFromServer(soldProductIds));

    Invoice? invoice;
    try {
      final result = await _getInvoiceByIdUseCase(GetInvoiceByIdParams(id: invoiceId));
      invoice = result.fold((_) => null, (found) => found);
    } catch (_) {
      invoice = null;
    }

    if (invoice != null && shouldPrint) {
      unawaited(_printInvoiceAutomatically(invoice));
    }
    try {
      if (Get.isRegistered<DashboardController>()) {
        Get.find<DashboardController>().requestSyncRefresh();
      }
    } catch (_) {}

    _prepareForNewSale();
    return invoice;
  }

  // ✅ MODIFICADO: Retornar la factura actualizada
  Future<Invoice?> _updateExistingInvoice(InvoiceStatus status) async {
    // 🔒 VALIDACIÓN FRONTEND: Verificar suscripción ANTES de llamar al backend
    // Usa validación ASYNC que consulta ISAR si no hay datos en memoria (offline)
    final canUpdate = await SubscriptionValidationService.canUpdateInvoiceAsync();
    if (!canUpdate) {
      return null; // Bloquear operación
    }

    // 🔍 VALIDAR Y RESOLVER CLIENTE ANTES DE ACTUALIZAR FACTURA
    final validCustomer = await _ensureValidCustomer();
    if (validCustomer == null) {
      _showError(
        'No se pudo cargar el Consumidor Final',
        'Revise la conexión con el servidor e intente de nuevo, o seleccione un cliente.',
      );
      return null;
    }

    final items =
        _invoiceItems
            .map(
              (item) => CreateInvoiceItemParams(
                description: item.description,
                quantity: item.quantity,
                unitPrice: item.unitPrice,
                discountPercentage: item.discountPercentage,
                discountAmount: item.discountAmount,
                unit: item.unit,
                notes: item.notes,
                productId: item.productId,
                presentationId: item.presentationId,
              ),
            )
            .toList();

    final result = await _updateInvoiceUseCase(
      UpdateInvoiceParams(
        id: editingInvoiceId!,
        number: null,
        date: invoiceDate,
        dueDate: dueDate,
        paymentMethod: paymentMethod,
        status: status,
        taxPercentage: taxPercentage,
        discountPercentage: discountPercentage,
        discountAmount: discountAmount,
        notes: notesController.text.isNotEmpty ? notesController.text : null,
        terms: termsController.text.isNotEmpty ? termsController.text : null,
        customerId: validCustomer.id,
        items: items,
      ),
    );

    return result.fold(
      (failure) {
        // 🔒 USAR HANDLER GLOBAL PARA ERRORES DE SUSCRIPCIÓN
        final handled = SubscriptionErrorHandler.handleFailure(
          failure,
          context: 'editar factura',
        );

        if (!handled) {
          // Solo mostrar error genérico si no fue un error de suscripción
          if (isInvoiceMissingFailure(failure.message)) {
            // La factura que se editaba ya no existe en este equipo. Lo
            // digitado se conserva y pasa a ser una factura nueva: sin esto
            // el cajero quedaba atascado sin poder cobrar.
            _isEditMode.value = false;
            _editingInvoiceId.value = null;
            _editingOriginalStatus = null;
            _showError(
              'Este borrador ya no existe',
              'La factura que estaba editando ya no está en este equipo '
                  '(pudo procesarse o eliminarse). Lo que digitó sigue en '
                  'pantalla como factura nueva: vuelva a procesarla.',
            );
          } else {
            _showError('Error al actualizar factura', failure.message);
          }
        }
        return null;
      },
      (invoice) {
        // Navegar primero, luego snackbar (se muestra en el listado)
        Get.back(result: invoice);
        _showSuccessWithStatus('Factura actualizada exitosamente', status);
        return invoice; // ✅ RETORNAR LA FACTURA ACTUALIZADA
      },
    );
  }

  void clearFormForNewSale() {
    _prepareForNewSale();
  }

  void _prepareForNewSale() {
    final dtService = Get.find<TenantDateTimeService>();
    final soldProductIds = _invoiceItems
        .map((item) => item.productId)
        .whereType<String>()
        .toSet();
    _invoiceItems.clear();
    _loadDefaultCustomer();
    _invoiceDate.value = dtService.now();
    _dueDate.value = dtService.now();
    notesController.clear();
    termsController.text = 'Venta de contado';
    _taxPercentage.value = 0.0; // Se establecerá desde el primer producto agregado
    _discountPercentage.value = 0.0;
    _discountAmount.value = 0.0;
    _recalculateTotals();

    // La venta descontó stock en la base local: refrescar en memoria solo
    // los productos vendidos. Antes se recargaba el catálogo entero después
    // de cada venta y eso frenaba el equipo justo al empezar la siguiente.
    // (La búsqueda lee la base local, y al agregar un producto al carrito se
    // usa su dato fresco, así que no hace falta más.)
    unawaited(_refreshProductsInMemory(soldProductIds));

  }

  void clearForm() {
    notesController.clear();
    termsController.text = _getDefaultTerms();

    final dtService = Get.find<TenantDateTimeService>();
    _selectedCustomer.value = null;
    _invoiceItems.clear();
    _invoiceDate.value = dtService.now();
    _dueDate.value = dtService.now().add(const Duration(days: 30));
    _paymentMethod.value = PaymentMethod.cash;
    _taxPercentage.value = 0.0; // Se establecerá desde el primer producto agregado
    _discountPercentage.value = 0.0;
    _discountAmount.value = 0.0;

    formKey.currentState?.reset();

    _showSuccess('Formulario limpiado exitosamente');
  }

  void previewInvoice() {
    if (!_validateForm()) return;
    _showInfo('Vista Previa', 'Función de vista previa en desarrollo');
  }

  // ==================== VALIDATIONS ====================

  bool _validateForm() {
    if (invoiceItems.isEmpty) {
      _showError(
        'Sin productos',
        'Debe agregar al menos un producto a la venta',
      );
      return false;
    }

    if (invoiceItems.any((item) => !item.isValid)) {
      _showError(
        'Productos inválidos',
        'Algunos productos tienen datos incorrectos',
      );
      return false;
    }

    if (selectedCustomer == null) {
      _showError('Cliente requerido', 'Debe seleccionar un cliente');
      return false;
    }

    return true;
  }

  Future<void> confirmDraftInvoice(String invoiceId) async {
    try {

      _showSuccess('Factura confirmada y lista para procesamiento');
    } catch (e) {

      _showError('Error', 'No se pudo confirmar la factura');
    }
  }

  // ==================== MESSAGE HELPERS ====================

  void _showSuccessWithStatus(String message, InvoiceStatus status) {
    Color backgroundColor;
    Color textColor;
    Color iconColor;
    IconData statusIcon;
    String statusMessage;

    switch (status) {
      case InvoiceStatus.paid:
        backgroundColor = Colors.green.shade100;
        textColor = Colors.green.shade800;
        iconColor = Colors.green.shade600;
        statusIcon = Icons.check_circle;
        statusMessage = 'Venta procesada y pagada';
        break;
      case InvoiceStatus.pending:
        backgroundColor = Colors.orange.shade100;
        textColor = Colors.orange.shade800;
        iconColor = Colors.orange.shade600;
        statusIcon = Icons.schedule;
        statusMessage = 'Factura pendiente de pago';
        break;
      case InvoiceStatus.draft:
        backgroundColor = Colors.blue.shade100;
        textColor = Colors.blue.shade800;
        iconColor = Colors.blue.shade600;
        statusIcon = Icons.edit;
        statusMessage = 'Guardada como borrador - Pendiente de revisión';
        break;
      case InvoiceStatus.cancelled:
        backgroundColor = Colors.red.shade100;
        textColor = Colors.red.shade800;
        iconColor = Colors.red.shade600;
        statusIcon = Icons.cancel;
        statusMessage = 'Factura cancelada';
        break;
      case InvoiceStatus.overdue:
        backgroundColor = Colors.red.shade100;
        textColor = Colors.red.shade800;
        iconColor = Colors.red.shade600;
        statusIcon = Icons.warning;
        statusMessage = 'Factura vencida';
        break;
      case InvoiceStatus.partiallyPaid:
        backgroundColor = Colors.amber.shade100;
        textColor = Colors.amber.shade800;
        iconColor = Colors.amber.shade600;
        statusIcon = Icons.schedule;
        statusMessage = 'Pago parcial recibido';
        break;
      default:
        backgroundColor = Colors.green.shade100;
        textColor = Colors.green.shade800;
        iconColor = Colors.green.shade600;
        statusIcon = Icons.check_circle;
        statusMessage = 'Procesada exitosamente';
    }

    replacePreviousSnackbar();
    Get.snackbar(
      status == InvoiceStatus.draft ? '¡Borrador Guardado!' : '¡Éxito!',
      statusMessage,
      snackPosition: SnackPosition.TOP,
      backgroundColor: backgroundColor,
      colorText: textColor,
      icon: Icon(statusIcon, color: iconColor),
      duration: Duration(seconds: status == InvoiceStatus.draft ? 5 : 4),
      margin: const EdgeInsets.all(8),
    );
  }

  // ✅ NUEVOS MENSAJES PARA IMPRESIÓN
  void _showPrintSuccess(String message) {
    replacePreviousSnackbar();
    Get.snackbar(
      '🖨️ Impresión Exitosa',
      message,
      snackPosition: SnackPosition.TOP,
      backgroundColor: Colors.green.shade100,
      colorText: Colors.green.shade800,
      icon: const Icon(Icons.print, color: Colors.green),
      duration: const Duration(seconds: 3),
      margin: const EdgeInsets.all(8),
    );
  }

  void _showPrintError(String message) {
    replacePreviousSnackbar();
    Get.snackbar(
      '🖨️ Error de Impresión',
      message,
      snackPosition: SnackPosition.TOP,
      backgroundColor: Colors.red.shade100,
      colorText: Colors.red.shade800,
      icon: const Icon(Icons.print_disabled, color: Colors.red),
      duration: const Duration(seconds: 4),
      margin: const EdgeInsets.all(8),
    );
  }

  void _showError(String title, String message) {
    if (AutomaticWork.swallow(title, message)) return;
    FuturisticNotifications.showError(
      title,
      message,
      duration: const Duration(seconds: 4),
    );
  }

  void _showSuccess(String message) {
    replacePreviousSnackbar();
    Get.snackbar(
      '¡Éxito!',
      message,
      snackPosition: SnackPosition.TOP,
      backgroundColor: Colors.green.shade100,
      colorText: Colors.green.shade800,
      icon: const Icon(Icons.check_circle, color: Colors.green),
      duration: const Duration(seconds: 3),
      margin: const EdgeInsets.all(8),
    );
  }

  void _showInfo(String title, String message) {
    FuturisticNotifications.showInfo(
      title,
      message,
      duration: const Duration(seconds: 3),
    );
  }

  // ==================== UTILITY METHODS ====================

  String _getDefaultTerms() {
    return 'Términos y condiciones:\n'
        '• El pago debe realizarse en la fecha de vencimiento\n'
        '• Después del vencimiento se aplicarán intereses\n'
        '• Factura válida por 30 días';
  }

  void _disposeControllers() {
    notesController.dispose();
    termsController.dispose();
  }

  // ==================== DEBUG METHODS ====================

  void debugFormState() {

  }

  /// Bloquea la venta si lo que quedaría fiado supera el cupo del cliente.
  /// Usa la deuda PENDIENTE (créditos activos locales), no el historial de
  /// compras. Devuelve `true` si la venta debe detenerse.
  Future<bool> _blockIfOverCreditLimit(double amountOnCredit) async {
    final customer = selectedCustomer;
    if (customer == null) return false;

    final check = await CreditLimitGuard.check(
      customerId: customer.id,
      amount: amountOnCredit,
      fallbackCreditLimit: customer.creditLimit,
    );
    if (check == null || check.allowed) return false;

    await Get.dialog<void>(
      AlertDialog(
        icon: Icon(Icons.block_rounded, color: Colors.red.shade700, size: 36),
        title: const Text('Límite de crédito excedido'),
        content: Text(
          '${'${customer.firstName} ${customer.lastName}'.trim()}\n\n${check.message}',
        ),
        actions: [
          FilledButton(
            onPressed: () => Get.back(),
            child: const Text('Entendido'),
          ),
        ],
      ),
      barrierDismissible: false,
    );
    return true;
  }

  /// Phase 2: bloqueo de ventas en efectivo cuando no hay caja abierta.
  ///
  /// Devuelve `true` si la operación debe abortar (no se permite),
  /// `false` si puede continuar (caja abierta o usuario decide ignorar
  /// — futuro setting `requireCashRegister`).
  ///
  /// Si la caja está cerrada, muestra un diálogo modal explicando la
  /// regla con un botón directo "Ir a abrir caja".
  Future<bool> _ensureCashRegisterOpenOrPrompt() async {
    // Si el tenant tiene el módulo de caja apagado en settings, no
    // exigimos caja abierta — facturación con efectivo funciona normal,
    // los pagos cash se registran en `payments` igual. Esto es lo que
    // permite que clientes "sin caja" facturen sin restricciones.
    if (Get.isRegistered<OrganizationController>() &&
        !Get.find<OrganizationController>().isCashRegisterEnabled) {
      return false;
    }

    if (!Get.isRegistered<CashRegisterController>()) return false;
    final ctrl = Get.find<CashRegisterController>();
    // Caja ya abierta según el equipo: se vende de una vez y el estado se
    // refresca en segundo plano (antes cada venta esperaba al servidor).
    if (ctrl.hasOpenRegister) {
      unawaited(ctrl.loadCurrent(silent: true));
      return false;
    }
    // Cerrada según el equipo: confirmar (pudieron abrirla en otro equipo).
    await ctrl.loadCurrent(silent: true);
    if (ctrl.hasOpenRegister) return false; // OK, hay caja abierta

    // Caja CERRADA — dialog con opción de abrir INLINE (sin navegar),
    // para no perder los ítems del carrito si el usuario eligió abrir.
    final shouldOpen = await Get.dialog<bool>(
      AlertDialog(
        icon: Icon(Icons.point_of_sale_rounded,
            color: Colors.amber.shade700, size: 36),
        title: const Text('Caja cerrada'),
        content: const Text(
          'No hay una caja abierta en este momento. Para registrar ventas '
          'en efectivo necesitas abrir la caja primero (declarar el saldo '
          'inicial del turno).\n\n'
          'Si pagas con tarjeta o transferencia, puedes guardar la factura '
          'sin caja — solo se bloquean los pagos en efectivo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.lock_open_rounded, size: 18),
            label: const Text('Abrir caja ahora'),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.amber.shade700,
            ),
            onPressed: () => Get.back(result: true),
          ),
        ],
      ),
      barrierDismissible: false,
    );

    if (shouldOpen == true) {
      // Abrir dialog INLINE — no navega, no perdemos los ítems del
      // carrito. Si el usuario completa la apertura, retornamos false
      // (no bloqueado) y el flujo de procesar venta sigue.
      final ctx = Get.context;
      if (ctx != null) {
        final opened = await showOpenCashRegisterDialog(ctx);
        if (opened) return false; // caja recién abierta → continuar
      }
    }
    return true; // bloquea el guardado
  }
}
