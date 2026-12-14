// lib/features/purchase_orders/presentation/controllers/purchase_order_form_controller.dart
import 'dart:async';

import 'package:get/get.dart';
import 'package:flutter/material.dart';
import '../../../invoices/presentation/widgets/items_scroll_math.dart';
import '../../../../app/core/utils/formatters.dart';
import '../../../../app/shared/widgets/cost_above_price_dialog.dart';
import '../../../../app/data/local/sync_service.dart';
import '../../../../app/core/network/network_info.dart';
import '../../../../app/core/services/tenant_datetime_service.dart';
import '../../domain/entities/purchase_order.dart';
import '../../domain/usecases/create_purchase_order_usecase.dart';
import '../../domain/usecases/update_purchase_order_usecase.dart';
import '../../domain/usecases/get_purchase_order_by_id_usecase.dart';
import '../../domain/repositories/purchase_order_repository.dart';
import '../../../suppliers/domain/entities/supplier.dart';
import '../../../suppliers/data/repositories/supplier_offline_repository.dart';
import '../../../suppliers/domain/usecases/search_suppliers_usecase.dart';
import '../../../products/domain/entities/product.dart';
import '../../../products/domain/usecases/search_products_usecase.dart';
import '../../../products/data/repositories/product_offline_repository.dart';
import '../../../products/domain/services/product_code_rules.dart';
import '../../domain/services/scanned_product_rules.dart';
import '../widgets/product_selector_widget.dart';
import 'purchase_orders_controller.dart';
import '../../../settings/presentation/controllers/organization_controller.dart';
import '../../../settings/domain/entities/organization.dart';
import '../../../../app/core/theme/elegant_light_theme.dart';

// Sin GetSingleTickerProviderStateMixin: no crea animaciones propias (el
// ticker sin usar podía quedar vivo al volver a la lista).
class PurchaseOrderFormController extends GetxController {
  final CreatePurchaseOrderUseCase createPurchaseOrderUseCase;
  final UpdatePurchaseOrderUseCase updatePurchaseOrderUseCase;
  final GetPurchaseOrderByIdUseCase getPurchaseOrderByIdUseCase;
  final SearchSuppliersUseCase searchSuppliersUseCase;
  final SearchProductsUseCase searchProductsUseCase;

  PurchaseOrderFormController({
    required this.createPurchaseOrderUseCase,
    required this.updatePurchaseOrderUseCase,
    required this.getPurchaseOrderByIdUseCase,
    required this.searchSuppliersUseCase,
    required this.searchProductsUseCase,
  });

  // ==================== REACTIVE VARIABLES ====================

  final RxBool isLoading = false.obs;
  final RxBool isSaving = false.obs;
  final RxString error = ''.obs;
  final Rx<PurchaseOrder?> purchaseOrder = Rx<PurchaseOrder?>(null);
  final RxBool isEditMode = false.obs;

  // Form validation - Generate unique key per instance to avoid conflicts
  late final GlobalKey<FormState> formKey;
  final RxBool isFormValid = false.obs;

  // Form Controllers - Basic Info
  final supplierController = TextEditingController();
  final orderDateController = TextEditingController();
  final expectedDeliveryDateController = TextEditingController();
  final currencyController = TextEditingController();
  final notesController = TextEditingController();
  final internalNotesController = TextEditingController();

  // Form Controllers - Delivery Info
  final deliveryAddressController = TextEditingController();
  final contactPersonController = TextEditingController();
  final contactPhoneController = TextEditingController();
  final contactEmailController = TextEditingController();

  // Dropdowns and selections
  final RxString selectedSupplierId = ''.obs;
  final RxString selectedSupplierName = ''.obs;
  final Rx<Supplier?> selectedSupplier = Rx<Supplier?>(null);
  final Rx<PurchaseOrderPriority> priority = PurchaseOrderPriority.medium.obs;
  final Rx<DateTime> orderDate = DateTime.now().obs;
  final Rx<DateTime> expectedDeliveryDate =
      DateTime.now().add(const Duration(days: 7)).obs;

  // Items management
  final RxList<PurchaseOrderItemForm> items = <PurchaseOrderItemForm>[].obs;
  final RxDouble subtotal = 0.0.obs;
  final RxDouble taxAmount = 0.0.obs;
  final RxDouble discountAmount = 0.0.obs;
  final RxDouble totalAmount = 0.0.obs;

  // Multi-moneda (opcional). Si selectedPurchaseCurrency == null o coincide
  // con la moneda base de la organización, el PO se guarda sin los 3 campos
  // multi-moneda. Si el usuario elige otra moneda, se activa el cálculo
  // automático: totalAmount (base) = foreignAmount * exchangeRate.
  final Rxn<String> selectedPurchaseCurrency = Rxn<String>();
  final Rxn<double> exchangeRate = Rxn<double>();
  final Rxn<double> foreignAmount = Rxn<double>();
  final exchangeRateController = TextEditingController();
  final foreignAmountController = TextEditingController();

  // Config reactiva de la organización (multi-moneda). Se hidrata en onInit
  // desde OrganizationController y se mantiene sincronizada vía worker, así
  // el dropdown aparece al abrir el form sin necesidad de forzar refresh.
  final RxBool multiCurrencyEnabledRx = false.obs;
  final RxString baseCurrencyCodeRx = 'COP'.obs;
  final RxList<Map<String, dynamic>> acceptedCurrenciesRx =
      <Map<String, dynamic>>[].obs;
  Worker? _orgWorker;

  /// `true` si el usuario escribió la tasa a mano en esta orden: entonces no
  /// se reemplaza cuando cambia la tasa de la configuración.
  bool _rateEditedByUser = false;

  // Getters legacy (no-reactivos) por compatibilidad con código existente.
  bool get multiCurrencyEnabled => multiCurrencyEnabledRx.value;
  String get baseCurrencyCode => baseCurrencyCodeRx.value;
  List<Map<String, dynamic>> get acceptedCurrencies =>
      acceptedCurrenciesRx.toList();

  // Active item tracking
  final RxInt activeItemIndex = (-1).obs;

  /// Item cuya cantidad debe recibir el foco (después de leer un código con
  /// la cámara); -1 si ninguno.
  final RxInt quantityFocusIndex = (-1).obs;

  /// Renglón que se acaba de agregar o sumar: se resalta 1,2 s; -1 ninguno.
  final RxInt touchedItemIndex = (-1).obs;
  Timer? _touchedTimer;
  static const Duration touchedHighlight = Duration(milliseconds: 1200);

  /// Renglón cuyo costo debe recibir el foco (al llevar al usuario a un
  /// producto sin costo); -1 si ninguno.
  final RxInt costFocusIndex = (-1).obs;

  /// Barra fija "Agregar producto" (para devolverle el foco).
  final addBarKey = GlobalKey<ProductSelectorWidgetState>();

  /// Clave de cada renglón (por su `localKey`), para traerlo a la vista.
  final Map<int, GlobalKey> _rowKeys = {};
  GlobalKey rowKeyFor(PurchaseOrderItemForm item) =>
      _rowKeys.putIfAbsent(item.localKey, () => GlobalKey());

  // ScrollController para la lista de items
  final itemsScrollController = ScrollController();

  // Validation flags
  final RxBool supplierError = false.obs;
  final RxBool orderDateError = false.obs;
  final RxBool expectedDeliveryDateError = false.obs;
  final RxBool itemsError = false.obs;

  // UI State
  final RxBool showDeliveryInfo = false.obs;
  final RxInt currentStep = 0.obs;
  final RxBool isStepValid = false.obs;

  @override
  void onInit() {
    super.onInit();
    SyncService.notifyFormOpened();
    try {
      // Initialize truly unique form key using timestamp to prevent GlobalKey conflicts
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final uniqueId = 'PurchaseOrderForm_${timestamp}_${hashCode.toString()}';
      formKey = GlobalKey<FormState>(debugLabel: uniqueId);

      _initializeForm();
      _setupFormValidation();
      // Arrancar watcher de organization para que el dropdown multi-moneda
      // aparezca al abrir el form sin depender de que el usuario entre a
      // settings primero.
      _startOrgWatcher();
    } catch (e) {
      error.value = 'Error en inicialización: $e';
    }
  }

  @override
  void onClose() {
    SyncService.notifyFormClosed();

    try {
      // Dispose form key and clear form state
      if (formKey.currentState != null) {
        formKey.currentState?.reset();
      }

      // Clear all reactive variables
      isLoading.value = false;
      isSaving.value = false;
      error.value = '';
      items.clear();

      _touchedTimer?.cancel();
      _rowKeys.clear();

      // Dispose scroll controller
      itemsScrollController.dispose();

      // Dispose all text controllers
      _disposeControllers();

      // Cerrar watcher del org para no fugar listeners.
      _orgWorker?.dispose();
      _orgWorker = null;

    } catch (e) {
    }

    super.onClose();
  }

  // ==================== INITIALIZATION ====================

  void _initializeForm() {
    // Valores por defecto — usar timezone del tenant (no DateTime.now() del device)
    final dtService = Get.find<TenantDateTimeService>();
    orderDate.value = dtService.now();
    expectedDeliveryDate.value = dtService.now().add(const Duration(days: 7));
    currencyController.text = 'COP';
    orderDateController.text = _formatDate(orderDate.value);
    expectedDeliveryDateController.text = _formatDate(
      expectedDeliveryDate.value,
    );

    // Verificar si viene un supplierId preseleccionado
    final args = Get.arguments as Map<String, dynamic>?;
    if (args != null && args.containsKey('supplierId')) {
      selectedSupplierId.value = args['supplierId'] as String;
      // TODO: Cargar nombre del proveedor
    }

    // Si hay un ID en los argumentos, cargar la orden
    if (args != null && args.containsKey('purchaseOrderId')) {
      final purchaseOrderId = args['purchaseOrderId'] as String;
      loadPurchaseOrder(purchaseOrderId);
    }
  }

  void _setupFormValidation() {
    // Escuchar cambios en los campos principales
    supplierController.addListener(_validateForm);
    orderDateController.addListener(_validateForm);
    expectedDeliveryDateController.addListener(_validateForm);

    // Escuchar cambios en items y en el item activo
    ever(items, (_) {
      _recomputeDuplicates();
      _validateForm();
      _watchForNewDuplicates();
    });
    ever(activeItemIndex, (_) => _validateForm());
  }

  // Cantidad de duplicados previos — usado para detectar el MOMENTO exacto
  // en que aparecen duplicados nuevos (no en cada tick).
  int _lastDuplicateCount = 0;

  void _watchForNewDuplicates() {
    final currentCount = duplicateItemIndices.length;
    if (currentCount > _lastDuplicateCount && currentCount > 0) {
      _elegantSnack(
        'Producto repetido detectado',
        'Hay $currentCount producto(s) repetido(s). No podrás guardar hasta eliminarlos.',
        type: 'error',
      );
    }
    _lastDuplicateCount = currentCount;
  }

  void _disposeControllers() {
    try {
      // Dispose each controller only if it hasn't been disposed already
      _safeDispose(supplierController, 'supplierController');
      _safeDispose(orderDateController, 'orderDateController');
      _safeDispose(
        expectedDeliveryDateController,
        'expectedDeliveryDateController',
      );
      _safeDispose(currencyController, 'currencyController');
      _safeDispose(notesController, 'notesController');
      _safeDispose(internalNotesController, 'internalNotesController');
      _safeDispose(deliveryAddressController, 'deliveryAddressController');
      _safeDispose(contactPersonController, 'contactPersonController');
      _safeDispose(contactPhoneController, 'contactPhoneController');
      _safeDispose(contactEmailController, 'contactEmailController');
      _safeDispose(exchangeRateController, 'exchangeRateController');
      _safeDispose(foreignAmountController, 'foreignAmountController');
    } catch (e) {
    }
  }

  void _safeDispose(TextEditingController controller, String name) {
    try {
      controller.dispose();
    } catch (e) {
      if (e.toString().contains('disposed')) {
      } else {
      }
    }
  }

  // ==================== DATA LOADING ====================

  Future<void> loadPurchaseOrder(String purchaseOrderId) async {
    try {
      isLoading.value = true;
      isEditMode.value = true;
      error.value = '';

      final result = await getPurchaseOrderByIdUseCase(purchaseOrderId);

      result.fold(
        (failure) {
          error.value = failure.message;
          _elegantSnack('Error', failure.message, type: 'error');
        },
        (loadedPurchaseOrder) {
          purchaseOrder.value = loadedPurchaseOrder;
          _populateForm(loadedPurchaseOrder);
        },
      );
    } catch (e) {
      error.value = 'Error inesperado: $e';
      _elegantSnack('Error', 'Error inesperado: $e', type: 'error');
    } finally {
      isLoading.value = false;
    }
  }

  void _populateForm(PurchaseOrder order) {
    // Poblar datos del proveedor
    selectedSupplierId.value = order.supplierId ?? '';
    selectedSupplierName.value = order.supplierName ?? '';
    supplierController.text = order.supplierName ?? '';

    // Crear objeto Supplier básico si tenemos la información
    if (order.supplierId != null && order.supplierName != null) {
      selectedSupplier.value = Supplier(
        id: order.supplierId!,
        name: order.supplierName!,
        documentType: DocumentType.nit,
        documentNumber: '000000000',
        status: SupplierStatus.active,
        currency: order.currency ?? 'COP',
        paymentTermsDays: 30,
        creditLimit: 0.0,
        discountPercentage: 0.0,
        organizationId: 'default',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
    }

    // Poblar prioridad (puede venir del campo priority o metadata)
    priority.value = order.priority ?? PurchaseOrderPriority.medium;
    final dtService = Get.find<TenantDateTimeService>();
    orderDate.value = order.orderDate ?? dtService.now();
    expectedDeliveryDate.value = order.expectedDeliveryDate ?? dtService.now();
    orderDateController.text = _formatDate(order.orderDate ?? dtService.now());
    expectedDeliveryDateController.text = _formatDate(
      order.expectedDeliveryDate ?? dtService.now(),
    );

    currencyController.text = order.currency ?? 'COP';

    // Cargar multi-moneda si la PO fue creada con moneda foránea.
    if (order.purchaseCurrency != null) {
      selectedPurchaseCurrency.value = order.purchaseCurrency;
      exchangeRate.value = order.exchangeRate;
      foreignAmount.value = order.purchaseCurrencyAmount;
      exchangeRateController.text =
          AppFormatters.formatRate(order.exchangeRate ?? 0);
      foreignAmountController.text =
          AppFormatters.formatRate(order.purchaseCurrencyAmount ?? 0);
    }

    notesController.text = order.notes ?? '';
    internalNotesController.text = order.internalNotes ?? '';

    deliveryAddressController.text = order.deliveryAddress ?? '';
    contactPersonController.text = order.contactPerson ?? '';
    contactPhoneController.text = order.contactPhone ?? '';
    contactEmailController.text = order.contactEmail ?? '';

    showDeliveryInfo.value = order.hasDeliveryInfo;

    // Cargar items
    // La lista muestra el más reciente arriba (#n arriba, #1 abajo): las
    // líneas guardadas entran al revés y al guardar se envían otra vez en
    // su orden original (ver [itemsInLineOrder]).
    activeItemIndex.value = -1;
    items.value = order.items.reversed
        .map((item) => PurchaseOrderItemForm.fromEntity(item))
        .toList();

    // Calcular totales y validar formulario
    calculateTotals();
    _validateForm();

    // Forzar actualización de la UI
    update();

  }

  // ==================== FORM VALIDATION ====================

  void _validateForm() {
    // Validación básica
    final hasSupplier = selectedSupplierId.value.isNotEmpty;
    final hasValidDate = orderDate.value.isBefore(expectedDeliveryDate.value);
    final hasItems = items.isNotEmpty && items.any((item) => item.isValid);
    final noDupes = duplicateItemIndices.isEmpty;

    isFormValid.value = hasSupplier && hasValidDate && hasItems && noDupes;

    // Validar step actual
    switch (currentStep.value) {
      case 0: // Información básica
        isStepValid.value = hasSupplier && hasValidDate;
        break;
      case 1: // Items: con productos y sin repetidos. Los que no tienen
        // costo no deshabilitan "Siguiente": al tocarlo avisa y lleva al
        // primero que falte (ver _validateItems).
        isStepValid.value = items.isNotEmpty && noDupes;
        break;
      case 2: // Información adicional
        isStepValid.value = true; // Información adicional es opcional
        break;
      default:
        isStepValid.value = true;
    }
  }

  // ==================== DETECCIÓN DE DUPLICADOS ====================

  /// Índices de items que están repetidos en la lista (de la segunda
  /// aparición en adelante, en orden de llegada). Compara por productId,
  /// nombre, SKU y barcode. Se calcula una vez por cambio de la lista
  /// ([_recomputeDuplicates]); la vista solo lo lee.
  final RxSet<int> duplicateIndices = <int>{}.obs;
  Set<int> get duplicateItemIndices => duplicateIndices;

  /// Cuántas veces se calcularon los repetidos (prueba de rendimiento).
  @visibleForTesting
  int duplicateComputations = 0;

  /// Clave normalizada -> índice del renglón, para saber al instante si un
  /// producto ya está en la orden ("Ya en la orden").
  Map<String, int> _itemKeyIndex = const {};

  static List<String> _matchKeys(
      String id, String name, String sku, String barcode) {
    final keys = <String>[];
    if (id.isNotEmpty) keys.add('i:$id');
    final n = name.trim().toLowerCase();
    if (n.isNotEmpty) keys.add('n:$n');
    final k = sku.trim().toLowerCase();
    if (k.isNotEmpty) keys.add('s:$k');
    final b = barcode.trim().toLowerCase();
    if (b.isNotEmpty) keys.add('b:$b');
    return keys;
  }

  void _recomputeDuplicates() {
    duplicateComputations++;
    final seen = <String, int>{};
    final dupes = <int>{};
    // Del más viejo (abajo) al más nuevo (arriba): el repetido es el que
    // llegó después.
    for (var i = items.length - 1; i >= 0; i--) {
      final it = items[i];
      if (it.productId.isEmpty) continue;
      final keys = _matchKeys(
          it.productId, it.productName, it.productSku, it.productBarcode);
      if (keys.any(seen.containsKey)) dupes.add(i);
      for (final k in keys) {
        seen.putIfAbsent(k, () => i);
      }
    }
    _itemKeyIndex = seen;
    if (!(dupes.length == duplicateIndices.length &&
        dupes.every(duplicateIndices.contains))) {
      duplicateIndices
        ..clear()
        ..addAll(dupes);
    }
  }

  /// Renglón donde ya está [product] (mismo id, nombre, SKU o código de
  /// barras), o -1.
  int indexOfProductInOrder(Product product) {
    for (final k in _matchKeys(
        product.id, product.name, product.sku, product.barcode ?? '')) {
      final i = _itemKeyIndex[k];
      if (i != null && i < items.length) return i;
    }
    return -1;
  }

  bool isProductInOrder(Product product) =>
      indexOfProductInOrder(product) >= 0;

  bool _isPending(PurchaseOrderItemForm i) =>
      i.productId.isNotEmpty && !i.isValid;

  /// Renglones cerrados con producto pero sin costo (o sin cantidad): los
  /// que el resumen muestra como "n sin costo". El renglón abierto no
  /// cuenta: se está llenando.
  int get pendingCostCount {
    final open = activeItemIndex.value;
    var n = 0;
    for (var i = 0; i < items.length; i++) {
      if (i != open && _isPending(items[i])) n++;
    }
    return n;
  }

  /// Todos los renglones sin costo, abierto incluido (los que impiden
  /// seguir o guardar).
  int get pendingCostCountAll => items.where(_isPending).length;

  /// Primer renglón (de arriba) cerrado sin costo; si no hay, el abierto si
  /// le falta; si no, -1.
  int get firstPendingIndex {
    final open = activeItemIndex.value;
    for (var i = 0; i < items.length; i++) {
      if (i != open && _isPending(items[i])) return i;
    }
    if (open >= 0 && open < items.length && _isPending(items[open])) {
      return open;
    }
    return -1;
  }

  /// Mensaje al querer seguir con productos sin costo.
  static String pendingCostMessage(int count) => count == 1
      ? 'Hay 1 producto sin costo. Complétalo para continuar.'
      : 'Hay $count productos sin costo. Complétalos para continuar.';

  /// Descripción legible de los duplicados encontrados, para mostrar en banner.
  String get duplicatesSummary {
    final dupes = duplicateItemIndices;
    if (dupes.isEmpty) return '';
    final names = dupes
        .map((i) => items[i].productName)
        .where((n) => n.isNotEmpty)
        .toSet()
        .take(3)
        .toList();
    if (names.isEmpty) return '${dupes.length} producto(s) repetido(s)';
    final extra = dupes.length > names.length ? '…' : '';
    return '${names.join(', ')}$extra';
  }

  bool validateCurrentStep() {
    switch (currentStep.value) {
      case 0:
        return _validateBasicInfo();
      case 1:
        return _validateItems();
      case 2:
        return _validateAdditionalInfo();
      default:
        return true;
    }
  }

  bool _validateBasicInfo() {
    bool isValid = true;

    // Validar proveedor
    if (selectedSupplierId.value.isEmpty) {
      supplierError.value = true;
      isValid = false;
    } else {
      supplierError.value = false;
    }

    // Validar fechas
    if (orderDate.value.isAfter(expectedDeliveryDate.value)) {
      orderDateError.value = true;
      expectedDeliveryDateError.value = true;
      isValid = false;
    } else {
      orderDateError.value = false;
      expectedDeliveryDateError.value = false;
    }

    return isValid;
  }

  bool _validateItems() {
    bool isValid = true;

    if (items.isEmpty) {
      itemsError.value = true;
      _elegantSnack('Agrega productos',
          'Busca o lee el código del primer producto.', type: 'warning');
      return false;
    }
    itemsError.value = false;

    // Productos sin costo: avisa y lleva al primero que falte.
    final pending = pendingCostCountAll;
    if (pending > 0) {
      itemsError.value = true;
      _elegantSnack('Faltan costos', pendingCostMessage(pending),
          type: 'warning');
      revealFirstPending();
      return false;
    }

    // Bloquear si hay duplicados — no se avanza ni se guarda con repetidos
    if (duplicateItemIndices.isNotEmpty) {
      itemsError.value = true;
      isValid = false;
    }

    return isValid;
  }

  bool _validateAdditionalInfo() {
    // Validar email si está presente
    if (contactEmailController.text.isNotEmpty &&
        !GetUtils.isEmail(contactEmailController.text)) {
      return false;
    }

    return true;
  }

  // ==================== ITEMS MANAGEMENT ====================

  /// Agrega un producto desde la barra fija (buscado, lector USB o cámara).
  ///
  /// - Si ya está en la orden: suma 1 en su renglón, sin moverlo, lo trae a
  ///   la vista y lo resalta; el foco sigue en la barra. Devuelve `false`.
  /// - Si es nuevo: entra arriba (índice 0) abierto, con el foco en la
  ///   cantidad; el renglón que estuviera abierto se cierra (si le falta el
  ///   costo queda marcado "Falta el costo"). Devuelve `true`.
  ///
  /// [fromScan]: leído con el lector USB (código + Enter en la barra). El
  /// renglón nuevo se abre igual, pero el foco se queda en la barra: si
  /// pasara a la cantidad, la siguiente lectura de la ráfaga escribiría el
  /// código en la cantidad.
  bool addProductFromBar(Product product, {bool fromScan = false}) {
    final existing = _findExistingIndex(product);
    if (existing >= 0) {
      final it = items[existing];
      items[existing] = it.copyWith(quantity: it.quantity + 1);
      calculateTotals();
      _touch(existing);
      revealItem(existing);
      return false;
    }
    activeItemIndex.value = -1;
    // Lista nueva de una vez: `RxList.insert` corre los elementos uno a
    // uno y avisa en cada paso (estados intermedios con repetidos falsos).
    items.value = [
      PurchaseOrderItemForm(
        productId: product.id,
        productName: product.name,
        productSku: product.sku,
        productBarcode: product.barcode ?? '',
        quantity: 1,
        unitPrice: 0.0, // el costo se escribe, como siempre
      ),
      ...items,
    ];
    _shiftIndicesAfterInsert();
    activeItemIndex.value = 0;
    calculateTotals();
    _touch(0);
    // El foco a la cantidad cuando la lista ya subió: si se pidiera antes,
    // el campo se haría visible por su cuenta y cortaría la subida.
    final newKey = items[0].localKey;
    revealItem(0, then: () {
      if (fromScan) return;
      final i = items.indexWhere((it) => it.localKey == newKey);
      if (i >= 0 && activeItemIndex.value == i) quantityFocusIndex.value = i;
    });
    return true;
  }

  int _findExistingIndex(Product product) {
    final keys = _matchKeys(
        product.id, product.name, product.sku, product.barcode ?? '');
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      if (it.productId.isEmpty) continue;
      final own = _matchKeys(
          it.productId, it.productName, it.productSku, it.productBarcode);
      if (own.any(keys.contains)) return i;
    }
    return -1;
  }

  void _shiftIndicesAfterInsert() {
    if (touchedItemIndex.value >= 0) touchedItemIndex.value++;
    if (costFocusIndex.value >= 0) costFocusIndex.value++;
    if (quantityFocusIndex.value >= 0) quantityFocusIndex.value++;
  }

  void _touch(int index) {
    _touchedTimer?.cancel();
    touchedItemIndex.value = index;
    _touchedTimer = Timer(touchedHighlight, () {
      if (!isClosed) touchedItemIndex.value = -1;
    });
  }

  /// Trae el renglón [index] a la vista. Un solo dueño del scroll: aquí,
  /// después del frame. Arriba (índice 0): sube en 200 ms. Otro: posición
  /// estimada con el alto medio de las filas y luego `ensureVisible` si la
  /// fila ya está construida.
  void revealItem(int index, {VoidCallback? then}) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _reveal(index);
      if (!isClosed) then?.call();
    });
  }

  Future<void> _reveal(int index) async {
    {
      if (isClosed || !itemsScrollController.hasClients) return;
      if (index < 0 || index >= items.length) return;
      final pos = itemsScrollController.position;
      if (index == 0) {
        if (pos.pixels != 0) {
          await itemsScrollController.animateTo(0,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut);
        }
        return;
      }
      final ctx = _rowKeys[items[index].localKey]?.currentContext;
      if (ctx == null) {
        final target = scrollOffsetToReveal(
          index: index,
          itemCount: items.length,
          contentExtent: pos.maxScrollExtent + pos.viewportDimension,
          viewportExtent: pos.viewportDimension,
          currentOffset: pos.pixels,
        );
        if (target != null) {
          await itemsScrollController.animateTo(target,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut);
        }
      }
      if (isClosed || index >= items.length) return;
      final built = _rowKeys[items[index].localKey]?.currentContext;
      if (built != null && built.mounted) {
        await Scrollable.ensureVisible(built,
            alignment: 0.3,
            alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut);
      }
    }
  }

  /// Abre el primer renglón sin costo, lo trae a la vista y pone el foco en
  /// su costo.
  void revealFirstPending() {
    final i = firstPendingIndex;
    if (i < 0) return;
    if (currentStep.value != 1) currentStep.value = 1;
    activeItemIndex.value = i;
    costFocusIndex.value = i;
    revealItem(i);
  }

  void costFocusHandled() => costFocusIndex.value = -1;

  /// Devuelve el foco a la barra "Agregar producto".
  void focusAddBar() => addBarKey.currentState?.requestFocus();

  /// Cierra el renglón abierto sin exigir que esté completo (Esc o leer
  /// otro producto). Lo escrito ya está guardado en el item.
  void collapseActiveItem() => activeItemIndex.value = -1;

  /// Ítems en el orden en que se agregaron (línea 1 primero): la lista los
  /// muestra al revés (el más reciente arriba).
  List<PurchaseOrderItemForm> get itemsInLineOrder =>
      items.reversed.toList();

  void completeActiveItem() {
    if (activeItemIndex.value >= 0 && activeItemIndex.value < items.length) {
      final item = items[activeItemIndex.value];
      if (item.isValid) {
        activeItemIndex.value = -1;
      }
    }
  }

  void editItem(int index) {
    if (index >= 0 && index < items.length) {
      activeItemIndex.value = index;
    }
  }

  void removeItem(int index) {
    if (index < 0 || index >= items.length) return;
    {
      final removedName = items[index].productName;
      final removed = items[index];
      // Lista nueva de una vez (ver addProductFromBar).
      items.value = [
        for (var i = 0; i < items.length; i++)
          if (i != index) items[i],
      ];
      _rowKeys.remove(removed.localKey);
      for (final rx in [
        activeItemIndex,
        touchedItemIndex,
        quantityFocusIndex,
        costFocusIndex,
      ]) {
        if (rx.value == index) {
          rx.value = -1;
        } else if (rx.value > index) {
          rx.value--;
        }
      }
      calculateTotals();
      _elegantSnack(
        'Producto eliminado',
        '"$removedName" removido. Quedan ${items.length} productos.',
        type: 'warning',
      );
    }
  }

  void updateItemProduct(
    int index,
    String productId,
    String productName,
    double unitPrice,
  ) {
    if (index < items.length) {
      items[index] = items[index].copyWith(
        productId: productId,
        productName: productName,
        unitPrice: unitPrice,
      );
      calculateTotals();
    }
  }

  void updateItemQuantity(int index, int quantity) {
    if (index < items.length) {
      final oldItem = items[index];
      items[index] = items[index].copyWith(quantity: quantity);
      calculateTotals();
    } else {
    }
  }

  void updateItemPrice(int index, double unitPrice) {
    if (index < items.length) {
      // Si el usuario edita manualmente el precio en base, rompemos el link
      // con el precio extranjero (evita que se recalcule y sobrescriba el
      // valor manual al cambiar la tasa).
      items[index] = items[index].copyWith(
        unitPrice: unitPrice,
        clearForeignUnitPrice: true,
      );
      calculateTotals();
    }
  }

  /// El usuario ingresó el precio unitario EN moneda extranjera para un item.
  /// Internamente convertimos a base usando la tasa actual y guardamos ambos.
  void updateItemForeignPrice(int index, double foreignPrice) {
    if (index < 0 || index >= items.length) return;
    final rate = exchangeRate.value;
    if (rate == null || rate <= 0) {
      // Sin tasa válida, tratamos el valor como base y limpiamos el foreign
      items[index] = items[index].copyWith(
        unitPrice: foreignPrice,
        clearForeignUnitPrice: true,
      );
    } else {
      // Convención del proyecto: 1 foreign = rate base
      // baseAmount = foreignAmount * rate
      final baseUnitPrice = foreignPrice * rate;
      items[index] = items[index].copyWith(
        unitPrice: baseUnitPrice,
        foreignUnitPrice: foreignPrice,
      );
    }
    calculateTotals();
  }

  /// Recalcula unitPrice (en base) de todos los items que tienen
  /// foreignUnitPrice, usando la tasa actual. Se invoca al cambiar la tasa o
  /// la moneda seleccionada para mantener consistencia.
  void _reapplyForeignPricesToBase() {
    final rate = exchangeRate.value;
    if (rate == null || rate <= 0) return;
    bool anyChanged = false;
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      final f = it.foreignUnitPrice;
      if (f == null) continue;
      final newBase = f * rate;
      if ((newBase - it.unitPrice).abs() > 0.000001) {
        items[i] = it.copyWith(unitPrice: newBase);
        anyChanged = true;
      }
    }
    if (anyChanged) calculateTotals();
  }

  void updateItemDiscount(int index, double discountPercentage) {
    if (index < items.length) {
      items[index] = items[index].copyWith(
        discountPercentage: discountPercentage,
      );
      calculateTotals();
    }
  }

  void updateItemTax(int index, double taxPercentage) {
    if (index < items.length) {
      items[index] = items[index].copyWith(taxPercentage: taxPercentage);
      calculateTotals();
    }
  }

  void calculateTotals() {
    double calculatedSubtotal = 0.0;
    double calculatedTaxAmount = 0.0;
    double calculatedDiscountAmount = 0.0;

    for (final item in items) {
      if (item.isValid) {
        final itemSubtotal = item.quantity * item.unitPrice;
        final itemDiscountAmount =
            itemSubtotal * (item.discountPercentage / 100);
        final itemSubtotalAfterDiscount = itemSubtotal - itemDiscountAmount;
        final itemTaxAmount =
            itemSubtotalAfterDiscount * (item.taxPercentage / 100);

        calculatedSubtotal += itemSubtotal;
        calculatedDiscountAmount += itemDiscountAmount;
        calculatedTaxAmount += itemTaxAmount;
      }
    }

    subtotal.value = calculatedSubtotal;
    discountAmount.value = calculatedDiscountAmount;
    taxAmount.value = calculatedTaxAmount;
    totalAmount.value =
        calculatedSubtotal - calculatedDiscountAmount + calculatedTaxAmount;

    // Si hay moneda extranjera seleccionada, mantener el monto foráneo
    // sincronizado con el total base recién calculado.
    if (selectedPurchaseCurrency.value != null) {
      _recomputeForeignFromBase();
    }
  }

  // ==================== MULTI-MONEDA ====================

  /// Hidrata la config multi-moneda desde OrganizationController. Seguro de
  /// llamar múltiples veces (idempotente). Si el org aún no ha cargado,
  /// mantiene defaults y el worker la sincronizará cuando llegue.
  void _hydrateOrgConfig() {
    try {
      if (!Get.isRegistered<OrganizationController>()) return;
      final org = Get.find<OrganizationController>().currentOrganization;
      if (org == null) return;
      baseCurrencyCodeRx.value = org.currency;
      multiCurrencyEnabledRx.value = org.multiCurrencyEnabled;
      acceptedCurrenciesRx.value = List<Map<String, dynamic>>.from(
        org.acceptedCurrencies,
      );
    } catch (_) {}
  }

  /// Escucha cambios del org (cuando termina de cargarse o el usuario
  /// edita settings) y re-hidrata la config. Se arranca en onInit.
  void _startOrgWatcher() {
    try {
      if (!Get.isRegistered<OrganizationController>()) return;
      final ctrl = Get.find<OrganizationController>();

      // Sync inicial inmediato (si la org ya está en memoria).
      _hydrateOrgConfig();

      // Si aún no hay org cargada, disparamos la carga para asegurar que
      // el dropdown aparezca al abrir el form por primera vez.
      if (ctrl.currentOrganization == null) {
        // ignore: discarded_futures
        ctrl.loadCurrentOrganization().then((_) => _hydrateOrgConfig());
      }

      // Escuchar cambios futuros (p.ej. usuario edita settings y regresa).
      _orgWorker = ever<Organization?>(ctrl.currentOrganizationRx, (_) {
        _hydrateOrgConfig();
        _applyLatestRateIfNotEdited();
      });
    } catch (_) {}
  }

  /// Si cambió la tasa de la configuración del negocio y en esta orden hay
  /// una moneda extranjera elegida cuya tasa el usuario no escribió a mano,
  /// aplica la tasa nueva y recalcula. Una orden ya guardada (edición) no se
  /// toca: conserva la tasa con la que se hizo.
  void _applyLatestRateIfNotEdited() {
    final code = selectedPurchaseCurrency.value;
    if (code == null || _rateEditedByUser || isEditMode.value) return;
    final info = acceptedCurrencies.firstWhere(
      (c) => c['code'] == code,
      orElse: () => <String, dynamic>{},
    );
    final latest = (info['defaultRate'] as num?)?.toDouble();
    if (latest == null || latest <= 0 || latest == exchangeRate.value) return;
    exchangeRate.value = latest;
    exchangeRateController.text = AppFormatters.formatRate(latest);
    _recomputeForeignFromBase();
    _reapplyForeignPricesToBase();
  }

  /// Cambia la moneda seleccionada. Si es la base, limpia los campos
  /// multi-moneda. Si es otra, pre-carga la tasa desde acceptedCurrencies.
  void onCurrencyChanged(String? code) {
    if (code == null || code == baseCurrencyCode) {
      selectedPurchaseCurrency.value = null;
      exchangeRate.value = null;
      foreignAmount.value = null;
      exchangeRateController.clear();
      foreignAmountController.clear();
      return;
    }
    selectedPurchaseCurrency.value = code;
    _rateEditedByUser = false;
    final info = acceptedCurrencies.firstWhere(
      (c) => c['code'] == code,
      orElse: () => <String, dynamic>{},
    );
    final defaultRate = (info['defaultRate'] as num?)?.toDouble() ?? 1.0;
    exchangeRate.value = defaultRate;
    // Usa el mismo formateador que el dialog de pago de facturas (es_CO).
    exchangeRateController.text = AppFormatters.formatRate(defaultRate);
    _recomputeForeignFromBase();
    // Cualquier precio ya ingresado en moneda extranjera debe re-convertirse
    // a base con la nueva tasa (para items agregados antes de cambiar moneda).
    _reapplyForeignPricesToBase();
  }

  /// El usuario editó la tasa manualmente — re-calcular monto extranjero.
  /// Usa `parseRate` (igual que facturas) para interpretar correctamente el
  /// formato es_CO: "6" → 6, "6,00" → 6, "4.000" → 4000, "0,12" → 0.12.
  void onExchangeRateChanged(String text) {
    _rateEditedByUser = true;
    final parsed = AppFormatters.parseRate(text);
    if (parsed == null || parsed <= 0) return;
    exchangeRate.value = parsed;
    _recomputeForeignFromBase();
    _reapplyForeignPricesToBase();
  }

  /// El usuario editó el monto extranjero — re-calcular total base.
  /// Nota: por ahora la "fuente de verdad" es el total en base (subtotal+tax),
  /// por lo que normalmente no es necesario que el usuario edite el foráneo.
  void onForeignAmountChanged(String text) {
    final parsed = AppFormatters.parseRate(text);
    if (parsed == null || parsed <= 0) return;
    foreignAmount.value = parsed;
  }

  /// Recalcula `foreignAmount = totalAmount / exchangeRate`.
  void _recomputeForeignFromBase() {
    final rate = exchangeRate.value;
    if (rate == null || rate <= 0 || totalAmount.value <= 0) {
      foreignAmount.value = null;
      foreignAmountController.clear();
      return;
    }
    final f = totalAmount.value / rate;
    foreignAmount.value = f;
    foreignAmountController.text = f.toStringAsFixed(2);
  }

  // ==================== FORM SUBMISSION ====================

  Future<void> savePurchaseOrder() async {
    // Corte duro: productos duplicados no se guardan (ni como borrador)
    if (duplicateItemIndices.isNotEmpty) {
      final list = duplicatesSummary;
      _elegantSnack(
        'Hay productos repetidos',
        list.isEmpty
            ? 'Elimina los items duplicados antes de guardar.'
            : 'Duplicados: $list. Elimínalos antes de guardar.',
        type: 'error',
      );
      // Forzar al usuario al paso de items para que los vea
      currentStep.value = 1;
      itemsError.value = true;
      return;
    }

    // Productos sin costo: no se guardan a medias. Avisa y lleva al primero.
    final pending = pendingCostCountAll;
    if (pending > 0) {
      _elegantSnack('Faltan costos', pendingCostMessage(pending),
          type: 'warning');
      itemsError.value = true;
      revealFirstPending();
      return;
    }

    if (!isFormValid.value || !formKey.currentState!.validate()) {
      _elegantSnack(
        'Revisa el formulario',
        'Por favor completa los campos requeridos',
        type: 'warning',
      );
      return;
    }

    if (!await confirmCostsAbovePrice(await _costsAboveSellingPrice())) {
      currentStep.value = 1;
      return;
    }

    try {
      isSaving.value = true;
      error.value = '';

      if (isEditMode.value) {
        await _updatePurchaseOrder();
      } else {
        await _createPurchaseOrder();
      }
    } catch (e) {
      error.value = 'Error inesperado: $e';
      _elegantSnack('Error', 'Error inesperado: $e', type: 'error');
    } finally {
      isSaving.value = false;
    }
  }

  /// Ítems cuyo costo por unidad supera el precio de venta del producto
  /// (casi siempre el costo del paquete anotado como costo por unidad).
  /// Lee los productos de ISAR, así que funciona igual sin conexión.
  Future<List<CostAbovePrice>> _costsAboveSellingPrice() async {
    if (!Get.isRegistered<ProductOfflineRepository>()) return const [];
    final repo = Get.find<ProductOfflineRepository>();
    final warnings = <CostAbovePrice>[];
    for (final item in items.where((item) => item.isValid)) {
      try {
        final result = await repo.getProductById(item.productId);
        final product = result.fold((_) => null, (p) => p);
        final warning = CostAbovePrice.check(
          productName: product?.name ?? item.productName,
          unitCost: item.unitPrice,
          unitPrice: product?.sellingPrice,
        );
        if (warning != null) warnings.add(warning);
      } catch (_) {
        // Sin el producto no hay con qué comparar: no se avisa.
      }
    }
    return warnings;
  }

  Future<void> _createPurchaseOrder() async {
    final validItems =
        itemsInLineOrder.where((item) => item.isValid).toList();

    final params = CreatePurchaseOrderParams(
      supplierId: selectedSupplierId.value,
      supplierName: selectedSupplierName.value.isNotEmpty
          ? selectedSupplierName.value
          : null,
      priority: priority.value,
      orderDate: orderDate.value,
      expectedDeliveryDate: expectedDeliveryDate.value,
      currency:
          currencyController.text.trim().isNotEmpty
              ? currencyController.text.trim()
              : 'COP',
      items:
          validItems.asMap().entries.map((entry) {
            final index = entry.key;
            final item = entry.value;
            return item.toCreateParams(lineNumber: index + 1);
          }).toList(),
      notes:
          notesController.text.trim().isNotEmpty
              ? notesController.text.trim()
              : null,
      internalNotes:
          internalNotesController.text.trim().isNotEmpty
              ? internalNotesController.text.trim()
              : null,
      deliveryAddress:
          deliveryAddressController.text.trim().isNotEmpty
              ? deliveryAddressController.text.trim()
              : null,
      contactPerson:
          contactPersonController.text.trim().isNotEmpty
              ? contactPersonController.text.trim()
              : null,
      contactPhone:
          contactPhoneController.text.trim().isNotEmpty
              ? contactPhoneController.text.trim()
              : null,
      contactEmail:
          contactEmailController.text.trim().isNotEmpty
              ? contactEmailController.text.trim()
              : null,
      // Multi-moneda (solo si el usuario seleccionó moneda extranjera).
      purchaseCurrency: selectedPurchaseCurrency.value,
      purchaseCurrencyAmount: selectedPurchaseCurrency.value != null
          ? foreignAmount.value
          : null,
      exchangeRate: selectedPurchaseCurrency.value != null
          ? exchangeRate.value
          : null,
    );

    final result = await createPurchaseOrderUseCase(params);

    result.fold(
      (failure) {
        error.value = failure.message;
        _elegantSnack('No se pudo crear la orden', failure.message,
            type: 'error');
      },
      (createdPurchaseOrder) {
        _elegantSnack(
          'Orden creada',
          'La orden de compra se creó correctamente',
          type: 'success',
        );
        _navigateToListAndRefresh(createdPurchaseOrder);
      },
    );
  }

  Future<void> _updatePurchaseOrder() async {
    if (purchaseOrder.value == null) return;

    final params = UpdatePurchaseOrderParams(
      id: purchaseOrder.value!.id,
      supplierId: selectedSupplierId.value,
      priority: priority.value,
      orderDate: orderDate.value,
      expectedDeliveryDate: expectedDeliveryDate.value,
      currency:
          currencyController.text.trim().isNotEmpty
              ? currencyController.text.trim()
              : 'COP',
      items:
          itemsInLineOrder
              .where((item) => item.isValid)
              .map((item) => item.toUpdateParams())
              .toList(),
      notes:
          notesController.text.trim().isNotEmpty
              ? notesController.text.trim()
              : null,
      internalNotes:
          internalNotesController.text.trim().isNotEmpty
              ? internalNotesController.text.trim()
              : null,
      deliveryAddress:
          deliveryAddressController.text.trim().isNotEmpty
              ? deliveryAddressController.text.trim()
              : null,
      contactPerson:
          contactPersonController.text.trim().isNotEmpty
              ? contactPersonController.text.trim()
              : null,
      contactPhone:
          contactPhoneController.text.trim().isNotEmpty
              ? contactPhoneController.text.trim()
              : null,
      contactEmail:
          contactEmailController.text.trim().isNotEmpty
              ? contactEmailController.text.trim()
              : null,
      // Multi-moneda: mismo patrón que en create.
      purchaseCurrency: selectedPurchaseCurrency.value,
      purchaseCurrencyAmount: selectedPurchaseCurrency.value != null
          ? foreignAmount.value
          : null,
      exchangeRate: selectedPurchaseCurrency.value != null
          ? exchangeRate.value
          : null,
    );

    final result = await updatePurchaseOrderUseCase(params);

    result.fold(
      (failure) {
        error.value = failure.message;
        _elegantSnack('No se pudo actualizar la orden', failure.message,
            type: 'error');
      },
      (updatedPurchaseOrder) {
        _navigateToListAndRefresh(updatedPurchaseOrder);
      },
    );
  }

  /// Navega al listado inmediatamente y actualiza la PO en la lista
  void _navigateToListAndRefresh(PurchaseOrder savedOrder) {
    // Navegar inmediatamente — no bloquear al usuario
    Get.until((route) =>
        route.settings.name == '/purchase-orders' || route.isFirst);

    // Mostrar notificación de éxito inmediatamente
    _showSuccessNotification(savedOrder);

    // Invalidar cache para que loadPurchaseOrders() no sobreescriba con datos viejos
    PurchaseOrdersController.invalidateCache();

    // Actualizar la PO directamente en la lista (sin re-cargar del servidor)
    // Esto evita que el servidor sobrescriba cambios offline aún no sincronizados
    Future.microtask(() {
      if (Get.isRegistered<PurchaseOrdersController>()) {
        final listController = Get.find<PurchaseOrdersController>();
        listController.updateOrderInList(savedOrder);
      }
    });
  }

  void _showSuccessNotification(PurchaseOrder order) {
    final isUpdate = isEditMode.value;
    final hasTempId = order.id.startsWith('po_offline_') ||
        (order.id.startsWith('po_') && !RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$').hasMatch(order.id));
    // Detectar offline para CREATEs (ID temporal) Y para UPDATEs (servidor no alcanzable)
    bool isOffline = hasTempId;
    if (!isOffline && isUpdate) {
      try {
        final networkInfo = Get.find<NetworkInfo>();
        isOffline = !networkInfo.isServerReachable;
      } catch (_) {}
    }

    Future.delayed(const Duration(milliseconds: 300), () {
      if (isOffline) {
        _elegantSnack(
          'Guardado offline',
          'Se sincronizará automáticamente cuando vuelva la conexión',
          type: 'warning',
        );
      } else {
        final actionText = isUpdate ? 'actualizada' : 'creada';
        final title = isUpdate ? 'Orden actualizada' : 'Orden creada';
        _elegantSnack(
          title,
          'Orden ${order.orderNumber ?? '#${order.id.substring(0, 8)}'} $actionText exitosamente',
          type: 'success',
        );
      }
    });
  }

  // ==================== STEPPER NAVIGATION ====================

  void nextStep() {
    if (validateCurrentStep() && currentStep.value < 2) {
      currentStep.value++;
      _validateForm();
    }
  }

  void previousStep() {
    if (currentStep.value > 0) {
      currentStep.value--;
      _validateForm();
    }
  }

  void goToStep(int step) {
    if (step >= 0 && step <= 2) {
      currentStep.value = step;
      _validateForm();
    }
  }

  // ==================== UI HELPERS ====================

  void toggleDeliveryInfo() {
    showDeliveryInfo.value = !showDeliveryInfo.value;
  }

  void selectOrderDate() async {
    final selectedDate = await Get.dialog<DateTime>(
      DatePickerDialog(
        initialDate: orderDate.value,
        firstDate: Get.find<TenantDateTimeService>().now().subtract(const Duration(days: 30)),
        lastDate: Get.find<TenantDateTimeService>().now().add(const Duration(days: 365)),
      ),
    );

    if (selectedDate != null) {
      orderDate.value = selectedDate;
      orderDateController.text = _formatDate(selectedDate);
      _validateForm();
    }
  }

  void selectExpectedDeliveryDate() async {
    final selectedDate = await Get.dialog<DateTime>(
      DatePickerDialog(
        initialDate: expectedDeliveryDate.value,
        firstDate: orderDate.value,
        lastDate: Get.find<TenantDateTimeService>().now().add(const Duration(days: 365)),
      ),
    );

    if (selectedDate != null) {
      expectedDeliveryDate.value = selectedDate;
      expectedDeliveryDateController.text = _formatDate(selectedDate);
      _validateForm();
    }
  }

  // ==================== PROTECCIÓN CONTRA PÉRDIDA DE DATOS ====================

  /// True si el formulario tiene datos capturados que se perderían al salir
  /// o al limpiar. Se evalúa sobre campos relevantes para el usuario — se
  /// ignoran valores por defecto (fechas, prioridad media, moneda COP).
  bool get hasUnsavedChanges {
    if (selectedSupplierId.value.isNotEmpty) return true;
    // Cualquier item con producto seleccionado cuenta como dato no guardado
    if (items.any((i) => i.productId.isNotEmpty)) return true;
    final textFields = <TextEditingController>[
      notesController,
      internalNotesController,
      deliveryAddressController,
      contactPersonController,
      contactPhoneController,
      contactEmailController,
    ];
    for (final c in textFields) {
      if (c.text.trim().isNotEmpty) return true;
    }
    return false;
  }

  /// Muestra confirmación antes de limpiar el formulario. Si no hay datos,
  /// limpia directamente (sin molestar al usuario).
  Future<void> confirmClearForm() async {
    if (!hasUnsavedChanges) {
      clearForm();
      return;
    }
    final confirmed = await Get.dialog<bool>(
      AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.warning_amber_rounded,
                color: Color(0xFFB45309),
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                '¿Limpiar formulario?',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: const Text(
          'Se borrarán todos los datos que has capturado (proveedor, productos, notas). Esta acción no se puede deshacer.',
          style: TextStyle(fontSize: 14, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton.icon(
            onPressed: () => Get.back(result: true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: const Icon(Icons.cleaning_services_rounded, size: 16),
            label: const Text('Limpiar'),
          ),
        ],
      ),
      barrierDismissible: true,
    );
    if (confirmed == true) {
      clearForm();
      _elegantSnack(
        'Formulario limpio',
        'Todos los datos fueron eliminados',
        type: 'info',
      );
    }
  }

  /// Se dispara cuando el usuario intenta salir del form (back button).
  /// Retorna true si es seguro salir (no había datos o el usuario descartó).
  /// Si hay datos capturados, muestra opciones: Guardar / Descartar / Cancelar.
  Future<bool> confirmExit() async {
    if (!hasUnsavedChanges) return true;

    final canSave = isFormValid.value;
    final isEdit = isEditMode.value;

    final result = await Get.dialog<String>(
      AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFDBEAFE),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.save_alt_rounded,
                color: Color(0xFF1D4ED8),
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isEdit ? '¿Descartar cambios?' : '¿Guardar antes de salir?',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          canSave
              ? 'Tienes datos sin guardar. ¿Qué quieres hacer?'
              : 'Tienes datos capturados pero el formulario está incompleto, así que aún no se puede guardar. Puedes descartar los cambios o regresar a completarlos.',
          style: const TextStyle(fontSize: 14, height: 1.4),
        ),
        actionsAlignment: MainAxisAlignment.spaceBetween,
        actions: [
          TextButton(
            onPressed: () => Get.back(result: 'cancel'),
            child: const Text('Cancelar'),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton.icon(
                onPressed: () => Get.back(result: 'discard'),
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 16,
                  color: Color(0xFFEF4444),
                ),
                label: const Text(
                  'Descartar',
                  style: TextStyle(color: Color(0xFFEF4444)),
                ),
              ),
              if (canSave) ...[
                const SizedBox(width: 6),
                ElevatedButton.icon(
                  onPressed: () => Get.back(result: 'save'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF3B82F6),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(Icons.save_rounded, size: 16),
                  label: Text(isEdit ? 'Guardar' : 'Guardar borrador'),
                ),
              ],
            ],
          ),
        ],
      ),
      barrierDismissible: false,
    );

    if (result == 'save') {
      await savePurchaseOrder();
      // savePurchaseOrder() navega por sí mismo al listado si tuvo éxito.
      // Devolvemos false para que PopScope no haga un pop adicional.
      return false;
    }
    return result == 'discard';
  }

  void clearForm() {
    formKey.currentState?.reset();

    selectedSupplierId.value = '';
    selectedSupplierName.value = '';
    supplierController.clear();

    final dtService = Get.find<TenantDateTimeService>();
    priority.value = PurchaseOrderPriority.medium;
    orderDate.value = dtService.now();
    expectedDeliveryDate.value = dtService.now().add(const Duration(days: 7));
    orderDateController.text = _formatDate(orderDate.value);
    expectedDeliveryDateController.text = _formatDate(
      expectedDeliveryDate.value,
    );

    currencyController.text = 'COP';
    notesController.clear();
    internalNotesController.clear();

    deliveryAddressController.clear();
    contactPersonController.clear();
    contactPhoneController.clear();
    contactEmailController.clear();

    items.clear();
    activeItemIndex.value = -1;
    touchedItemIndex.value = -1;

    showDeliveryInfo.value = false;
    currentStep.value = 0;

    supplierError.value = false;
    orderDateError.value = false;
    expectedDeliveryDateError.value = false;
    itemsError.value = false;
  }

  // ==================== SNACKBARS ELEGANTES ====================
  // Unifica todos los Get.snackbar del feature con el sistema visual
  // ElegantLightTheme (gradientes + sombra elevada + iconos consistentes).
  // `type` controla el color: 'error' | 'success' | 'info' | 'warning'.

  void _elegantSnack(String title, String message, {String type = 'info'}) {
    final palette = _snackPalette(type);
    Get.snackbar(
      title,
      message,
      snackPosition: SnackPosition.TOP,
      backgroundColor: palette.bg,
      colorText: palette.fg,
      icon: Icon(palette.icon, color: palette.fg, size: 22),
      borderRadius: 14,
      margin: const EdgeInsets.all(12),
      duration: const Duration(milliseconds: 2800),
      boxShadows: ElegantLightTheme.elevatedShadow,
      animationDuration: const Duration(milliseconds: 250),
    );
  }

  _SnackPalette _snackPalette(String type) {
    switch (type) {
      case 'success':
        return _SnackPalette(
          bg: const Color(0xFFDCFCE7),
          fg: const Color(0xFF047857),
          icon: Icons.check_circle_rounded,
        );
      case 'error':
        return _SnackPalette(
          bg: const Color(0xFFFEE2E2),
          fg: const Color(0xFFB91C1C),
          icon: Icons.error_rounded,
        );
      case 'warning':
        return _SnackPalette(
          bg: const Color(0xFFFEF3C7),
          fg: const Color(0xFFB45309),
          icon: Icons.warning_rounded,
        );
      default:
        return _SnackPalette(
          bg: const Color(0xFFDBEAFE),
          fg: const Color(0xFF1D4ED8),
          icon: Icons.info_rounded,
        );
    }
  }

  String getStepTitle(int step) {
    switch (step) {
      case 0:
        return 'Información Básica';
      case 1:
        return 'Productos y Cantidades';
      case 2:
        return 'Información Adicional';
      default:
        return 'Paso ${step + 1}';
    }
  }

  String _formatDate(DateTime date) {
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  // ==================== COMPUTED PROPERTIES ====================

  bool get canProceed => isStepValid.value;

  bool get isLastStep => currentStep.value == 2;

  bool get isFirstStep => currentStep.value == 0;

  String get saveButtonText => isEditMode.value ? 'Actualizar' : 'Crear';

  String get titleText =>
      isEditMode.value ? 'Editar Orden de Compra' : 'Nueva Orden de Compra';

  String get formattedTotal =>
      'Total: \$${totalAmount.value.toStringAsFixed(2)}';

  // ==================== SEARCH METHODS ====================

  /// Búsqueda 100% offline contra ISAR. NUNCA golpea el server.
  /// Va directo al `SupplierOfflineRepository` para bypassear el
  /// `SupplierRepositoryImpl`, que prefiere API cuando hay red.
  Future<List<Supplier>> searchSuppliers(String query) async {
    if (query.trim().isEmpty) return <Supplier>[];
    try {
      List<Supplier> suppliers = const [];

      if (Get.isRegistered<SupplierOfflineRepository>()) {
        final result = await Get.find<SupplierOfflineRepository>()
            .searchSuppliers(query, limit: null);
        result.fold(
          (failure) {
          },
          (list) => suppliers = list,
        );
      }

      // Fallback defensivo si por algún motivo el offline repo no está.
      if (suppliers.isEmpty && !Get.isRegistered<SupplierOfflineRepository>()) {
        final params = SearchSuppliersParams(searchTerm: query, limit: null);
        final result = await searchSuppliersUseCase(params);
        result.fold(
          (failure) {
          },
          (list) => suppliers = list,
        );
      }

      // Solo proveedores activos: el servidor rechaza (409) órdenes a un
      // proveedor inactivo o bloqueado, y la orden quedaría atascada.
      return suppliers
          .where((s) => s.status == SupplierStatus.active)
          .toList();
    } catch (e) {
      return <Supplier>[];
    }
  }

  /// Búsqueda 100% offline contra ISAR. NUNCA golpea el server.
  ///
  /// Va directo al `ProductOfflineRepository` (que lee de ISAR nativo)
  /// para bypassear `ProductRepositoryImpl`, cuyo flujo prefiere API
  /// cuando hay red. Aquí queremos lista idéntica online/offline,
  /// resultados instantáneos y sin caps. Si el repo offline no está
  /// registrado, se cae elegantemente al use case (que también respeta
  /// `limit: null`). Solo retorna productos activos para evitar OCs con
  /// SKUs descontinuados.
  Future<List<Product>> searchProducts(String query) async {
    if (query.trim().isEmpty) return <Product>[];
    try {
      List<Product> products = const [];

      if (Get.isRegistered<ProductOfflineRepository>()) {
        final result = await Get.find<ProductOfflineRepository>()
            .searchProducts(query, limit: null);
        result.fold(
          (failure) {
          },
          (list) => products = list,
        );
      }

      // Fallback defensivo si por algún motivo el repo offline no está
      // disponible al momento del search.
      if (products.isEmpty && !Get.isRegistered<ProductOfflineRepository>()) {
        final params = SearchProductsParams(searchTerm: query, limit: null);
        final result = await searchProductsUseCase(params);
        result.fold(
          (failure) {
          },
          (list) => products = list,
        );
      }

      final activos =
          products.where((p) => p.status == ProductStatus.active).toList();
      return activos;
    } catch (e) {
      return <Product>[];
    }
  }

  void selectSupplier(Supplier supplier) {
    selectedSupplier.value = supplier;
    selectedSupplierId.value = supplier.id;
    selectedSupplierName.value = supplier.name;
    supplierController.text = supplier.name;
    _validateForm();
  }

  void clearSupplier() {
    selectedSupplier.value = null;
    selectedSupplierId.value = '';
    selectedSupplierName.value = '';
    supplierController.clear();
    _validateForm();
  }

  /// Producto de un código leído con la cámara: búsqueda EXACTA en el
  /// equipo (código de barras con y sin el cero adelante, o SKU), igual con
  /// o sin internet. `null` si no existe ningún producto activo con ese
  /// código.
  Future<Product?> findProductByScannedCode(String code) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return null;
    if (Get.isRegistered<ProductOfflineRepository>()) {
      try {
        final repo = Get.find<ProductOfflineRepository>();
        final found = <Product>[];
        for (final variant in barcodeVariants(trimmed)) {
          (await repo.getProductByBarcode(variant)).fold((_) {}, found.add);
        }
        (await repo.getProductBySku(trimmed)).fold((_) {}, found.add);
        final exact = pickScannedProduct(found, trimmed);
        if (exact != null) return exact;
      } catch (_) {
        // Problema con la base local: la búsqueda general de abajo.
      }
    }
    return pickScannedProduct(await searchProducts(trimmed), trimmed);
  }

  /// Aviso cuando el código leído no es de ningún producto.
  void notifyScannedCodeNotFound(String code) {
    _elegantSnack(
      'Producto no encontrado',
      'Ningún producto tiene el código "$code". Revísalo o créalo en Productos.',
      type: 'warning',
    );
  }

  /// Aviso si la cámara no se pudo abrir (igual que en la factura).
  void notifyScannerError() {
    _elegantSnack(
      'Error de escáner',
      'No se pudo abrir el escáner de códigos',
      type: 'error',
    );
  }

  void quantityFocusHandled() => quantityFocusIndex.value = -1;
}

// Helper class for form items
class PurchaseOrderItemForm {
  static int _nextLocalKey = 1;

  /// Id local estable del renglón (no se guarda): sirve de clave del widget,
  /// así insertar arriba no recrea los demás renglones.
  final int localKey;
  final String? id; // ID para items existentes
  final String productId;
  final String productName;
  final String productSku; // Código interno — usado para dedup y búsqueda
  final String productBarcode; // Código de barras — usado para dedup y búsqueda
  final int quantity;
  final double unitPrice; // SIEMPRE en moneda base (COP). Fuente de verdad.
  final double discountPercentage;
  final double taxPercentage;
  final String notes;
  // Precio unitario en la moneda extranjera seleccionada (runtime-only,
  // no se persiste). Cuando !=null, el usuario lo ingresó en la moneda
  // de compra y unitPrice = foreignUnitPrice * exchangeRate (en base).
  final double? foreignUnitPrice;

  PurchaseOrderItemForm({
    this.id,
    this.productId = '',
    this.productName = '',
    this.productSku = '',
    this.productBarcode = '',
    this.quantity = 1,
    this.unitPrice = 0.0,
    this.discountPercentage = 0.0,
    this.taxPercentage = 0.0,
    this.notes = '',
    this.foreignUnitPrice,
    int? localKey,
  }) : localKey = localKey ?? _nextLocalKey++;

  bool get isValid => productId.isNotEmpty && quantity > 0 && unitPrice > 0;

  PurchaseOrderItemForm copyWith({
    String? id,
    String? productId,
    String? productName,
    String? productSku,
    String? productBarcode,
    int? quantity,
    double? unitPrice,
    double? discountPercentage,
    double? taxPercentage,
    String? notes,
    double? foreignUnitPrice,
    bool clearForeignUnitPrice = false,
  }) {
    return PurchaseOrderItemForm(
      id: id ?? this.id,
      productId: productId ?? this.productId,
      productName: productName ?? this.productName,
      productSku: productSku ?? this.productSku,
      productBarcode: productBarcode ?? this.productBarcode,
      quantity: quantity ?? this.quantity,
      unitPrice: unitPrice ?? this.unitPrice,
      discountPercentage: discountPercentage ?? this.discountPercentage,
      taxPercentage: taxPercentage ?? this.taxPercentage,
      notes: notes ?? this.notes,
      foreignUnitPrice: clearForeignUnitPrice
          ? null
          : (foreignUnitPrice ?? this.foreignUnitPrice),
      localKey: localKey,
    );
  }

  factory PurchaseOrderItemForm.fromEntity(PurchaseOrderItem item) {
    return PurchaseOrderItemForm(
      id: item.id, // Incluir ID para items existentes
      productId: item.productId,
      productName: item.productName,
      productSku: item.productCode ?? '',
      productBarcode: '', // entity no persiste barcode
      quantity: item.quantity,
      unitPrice: item.unitPrice,
      discountPercentage: item.discountPercentage,
      taxPercentage: item.taxPercentage,
      notes: item.notes ?? '',
    );
  }

  CreatePurchaseOrderItemParams toCreateParams({int? lineNumber}) {
    return CreatePurchaseOrderItemParams(
      productId: productId,
      productName: productName.isNotEmpty ? productName : null,
      lineNumber: lineNumber,
      quantity: quantity,
      unitPrice: unitPrice,
      discountPercentage: discountPercentage,
      taxPercentage: taxPercentage,
      notes: notes.isNotEmpty ? notes : null,
    );
  }

  UpdatePurchaseOrderItemParams toUpdateParams() {
    return UpdatePurchaseOrderItemParams(
      id: id, // Incluir ID para items existentes (null para nuevos)
      productId: productId,
      productName: productName.isNotEmpty ? productName : null,
      quantity: quantity,
      unitPrice: unitPrice,
      discountPercentage: discountPercentage,
      taxPercentage: taxPercentage,
      notes: notes.isNotEmpty ? notes : null,
    );
  }
}

/// Paleta interna para snackbars elegantes (fondo, texto e icono).
class _SnackPalette {
  final Color bg;
  final Color fg;
  final IconData icon;
  const _SnackPalette({required this.bg, required this.fg, required this.icon});
}
