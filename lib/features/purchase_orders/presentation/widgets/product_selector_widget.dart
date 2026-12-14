// lib/features/purchase_orders/presentation/widgets/product_selector_widget.dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import '../../../products/domain/entities/product.dart';
import '../../domain/services/scanned_product_rules.dart';
import '../controllers/purchase_order_form_controller.dart';
import '../../../../app/core/theme/elegant_light_theme.dart';
import '../../../../app/core/utils/formatters.dart';
import '../../../../app/shared/widgets/barcode_scan_button.dart';

/// Agrega [product] a la orden desde la barra. Devuelve `true` si entró
/// como renglón nuevo (el foco pasa a su cantidad) y `false` si ya estaba
/// (se sumó 1 y el foco se queda en la barra).
typedef AddProductToOrder = bool Function(Product product, bool fromScan);

class ProductSelectorWidget extends StatefulWidget {
  final Product? selectedProduct;
  final Function(Product) onProductSelected;
  final VoidCallback? onClearProduct;
  final PurchaseOrderFormController? controller;
  final String? hint;
  final bool activateOnTextFieldTap;
  final bool autoActivate;

  /// Barra fija "Agregar producto" de la orden: el campo siempre abierto,
  /// los resultados flotan debajo (tapan la lista, no la empujan) y después
  /// de elegir se limpia para leer el siguiente.
  final bool asBar;

  /// En modo barra: ¿el producto ya está en la orden? ("Ya en la orden").
  final bool Function(Product product)? isInOrder;

  /// En modo barra: agrega el producto (ver [AddProductToOrder]).
  final AddProductToOrder? onAddProduct;

  /// Cómo se lee el código con la cámara (en pruebas se cambia; en la app
  /// es la misma pantalla de escaneo de la factura).
  final Future<String?> Function() scanCode;

  const ProductSelectorWidget({
    super.key,
    this.selectedProduct,
    required this.onProductSelected,
    this.onClearProduct,
    this.controller,
    this.hint,
    this.activateOnTextFieldTap = false,
    this.autoActivate = false,
    this.asBar = false,
    this.isInOrder,
    this.onAddProduct,
    this.scanCode = scanBarcodeWithCamera,
  });

  @override
  State<ProductSelectorWidget> createState() => ProductSelectorWidgetState();
}

class ProductSelectorWidgetState extends State<ProductSelectorWidget> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final List<Product> _searchResults = [];
  bool _isSearching = false;
  bool _showSearchField = false;
  String _lastSearchTerm = '';
  Timer? _debounceTimer;
  int _selectedIndex = -1; // Para navegación con teclas
  final FocusNode _keysFocus = FocusNode(skipTraversal: true);
  final OverlayPortalController _resultsOverlay = OverlayPortalController();
  final LayerLink _barLink = LayerLink();
  double _barWidth = 0;
  bool _scanning = false;

  /// Pone el foco en el campo (la barra lo recupera tras sumar un repetido
  /// o al cerrar un renglón).
  void requestFocus() {
    if (!mounted) return;
    if (!_showSearchField) setState(() => _showSearchField = true);
    _focusNode.requestFocus();
  }

  PurchaseOrderFormController? get _purchaseOrderController {
    if (widget.controller != null) {
      return widget.controller;
    }

    try {
      return Get.find<PurchaseOrderFormController>();
    } catch (e) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _focusNode.addListener(_onFocusChanged);
    if (widget.asBar) {
      _showSearchField = true;
    } else if (widget.autoActivate) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _showSearchField = true;
        });
        _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    try {
      _debounceTimer?.cancel();
      _searchController.removeListener(_onSearchChanged);
      _searchController.dispose();
      _focusNode.removeListener(_onFocusChanged);
      _focusNode.dispose();
      _keysFocus.dispose();
    } catch (e) {
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _purchaseOrderController;

    if (controller == null) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.red.shade50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.red.shade300),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.error, color: Colors.red.shade600, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Error de Controlador',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.red.shade800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'No se encontró el controlador para gestionar productos',
              style: TextStyle(fontSize: 12, color: Colors.red.shade700),
            ),
          ],
        ),
      );
    }

    if (widget.asBar) return _buildBar(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSimpleProductDisplay(context, widget.selectedProduct),

        // Campo de búsqueda
        if (_showSearchField) ...[
          const SizedBox(height: 4),
          _buildSearchField(context),
        ],

        // Resultados de búsqueda
        if (_showSearchField && _searchResults.isNotEmpty) ...[
          const SizedBox(height: 2),
          _buildSearchResults(context),
        ],

        // Mensaje cuando no hay resultados
        if (_showSearchField &&
            _searchResults.isEmpty &&
            !_isSearching &&
            _searchController.text.isNotEmpty) ...[
          const SizedBox(height: 2),
          _buildNoResultsMessage(),
        ],
      ],
    );
  }

  // ==================== MODO BARRA ====================

  bool get _hasPopup =>
      _searchResults.isNotEmpty ||
      (!_isSearching && _searchController.text.trim().length >= 2 &&
          _lastSearchTerm == _searchController.text.trim());

  void _syncOverlay() {
    final show = widget.asBar && _focusNode.hasFocus && _hasPopup;
    if (show && !_resultsOverlay.isShowing) {
      _resultsOverlay.show();
    } else if (!show && _resultsOverlay.isShowing) {
      _resultsOverlay.hide();
    }
  }

  void _onFocusChanged() {
    if (!mounted || !widget.asBar) return;
    setState(_syncOverlay);
  }

  Widget _buildBar(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncOverlay();
    });
    final maxHeight = canScanWithCamera(context)
        ? MediaQuery.sizeOf(context).height * 0.4
        : 300.0;
    return LayoutBuilder(builder: (context, constraints) {
      _barWidth = constraints.maxWidth;
      return CompositedTransformTarget(
        link: _barLink,
        child: OverlayPortal(
          controller: _resultsOverlay,
          overlayChildBuilder: (_) => Positioned(
            width: _barWidth,
            child: CompositedTransformFollower(
              link: _barLink,
              showWhenUnlinked: false,
              targetAnchor: Alignment.bottomLeft,
              offset: const Offset(0, 4),
              // Tocar un resultado no le quita el foco a la barra.
              child: TextFieldTapRegion(
                child: Material(
                  color: Colors.transparent,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxHeight),
                    child: _searchResults.isNotEmpty
                        ? _buildSearchResults(context, maxHeight: maxHeight)
                        : _buildNoResultsMessage(),
                  ),
                ),
              ),
            ),
          ),
          child: _buildSearchField(context),
        ),
      );
    });
  }

  Widget _buildSimpleProductDisplay(BuildContext context, Product? product) {
    final productName = product?.name ?? widget.hint ?? 'Seleccionar producto';
    final hasProduct = product != null;

    return GestureDetector(
      onTap:
          widget.activateOnTextFieldTap
              ? () {
                setState(() {
                  _showSearchField = true;
                });
                _focusNode.requestFocus();
              }
              : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: hasProduct ? Colors.blue.shade300 : Colors.grey.shade300,
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.05),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            // Icono del producto
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color:
                    hasProduct
                        ? Colors.blue.shade100
                        : Theme.of(context).primaryColor.withOpacity(0.1),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(
                Icons.inventory_2,
                color:
                    hasProduct
                        ? Colors.blue.shade600
                        : Theme.of(context).primaryColor,
                size: 16,
              ),
            ),

            const SizedBox(width: 12),

            // Nombre del producto
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    productName,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: hasProduct ? Colors.black87 : Colors.grey.shade600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (hasProduct && product.sku.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      'SKU: ${product.sku}',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade600,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // Botón de búsqueda
            Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _toggleSearch,
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).primaryColor,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    _showSearchField ? Icons.close : Icons.search,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
              ),
            ),

            // Botón de limpiar
            if (hasProduct && widget.onClearProduct != null) ...[
              const SizedBox(width: 8),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    widget.onClearProduct!();
                    _closeSearch();
                  },
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade500,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.refresh,
                      color: Colors.white,
                      size: 18,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: ElegantLightTheme.cardGradient,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: ElegantLightTheme.primaryBlue.withOpacity(0.35),
          width: 1.5,
        ),
        boxShadow: ElegantLightTheme.elevatedShadow,
      ),
      child: KeyboardListener(
        focusNode: _keysFocus,
        onKeyEvent: _handleKeyEvent,
        child: TextField(
          controller: _searchController,
          focusNode: _focusNode,
          // La barra no pierde el foco con Enter: así una ráfaga del lector
          // sigue escribiendo aquí.
          onEditingComplete: widget.asBar ? () {} : null,
          onTapOutside: widget.asBar
              ? (_) {
                  if (_focusNode.hasFocus) _focusNode.unfocus();
                }
              : null,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: ElegantLightTheme.textPrimary,
          ),
          decoration: InputDecoration(
            // Un solo campo: nombre, SKU o el código (cámara en celular,
            // lector USB en escritorio). ↑↓ y Enter siguen funcionando.
            // En celular, corto para que quepa junto al botón del lector.
            hintText: widget.asBar
                ? (canScanWithCamera(context)
                    ? 'Agregar: nombre, SKU o código'
                    : 'Agregar producto: nombre, SKU o leer código')
                : canScanWithCamera(context)
                    ? 'Nombre, SKU o leer código'
                    : 'Buscar por nombre, SKU o leer código',
            hintStyle: const TextStyle(
              color: ElegantLightTheme.textTertiary,
              fontSize: 13,
            ),
            hintMaxLines: 1,
            prefixIcon:
                _isSearching
                    ? Container(
                      padding: const EdgeInsets.all(12),
                      child: const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: ElegantLightTheme.primaryBlue,
                        ),
                      ),
                    )
                    : const Icon(Icons.search,
                        color: ElegantLightTheme.primaryBlue),
            suffixIcon: _buildSuffix(context),
            border: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 12,
            ),
          ),
          onSubmitted: (value) => _handleEnterKey(),
        ),
      ),
    );
  }

  /// Borrar lo escrito y, en celular o tableta, el lector de códigos con la
  /// cámara (el mismo botón de la factura). En escritorio no aparece: ahí
  /// se usa el lector USB, que escribe en esta caja.
  Widget? _buildSuffix(BuildContext context) {
    final clear = _searchController.text.isNotEmpty
        ? IconButton(
          icon: const Icon(Icons.clear),
          onPressed: () {
            _searchController.clear();
            _focusNode.requestFocus();
            _resetSelection();
          },
        )
        : null;
    if (!canScanWithCamera(context)) return clear;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (clear != null) clear,
        BarcodeScanButton(
          key: const ValueKey('po_barcode_scan_button'),
          onTap: _openCameraScanner,
        ),
      ],
    );
  }

  /// Lee un código con la cámara: si el producto existe se agrega a la
  /// orden (o suma 1 si ya estaba); si no, aviso claro. La búsqueda es en el
  /// equipo: sirve sin internet. Un segundo toque mientras la cámara está
  /// abierta no hace nada.
  Future<void> _openCameraScanner() async {
    final controller = _purchaseOrderController;
    if (controller == null || _scanning) return;
    _scanning = true;
    try {
      String? code;
      try {
        code = await widget.scanCode();
      } catch (_) {
        controller.notifyScannerError();
        return;
      }
      if (code == null || !mounted) return;
      final product = await controller.findProductByScannedCode(code);
      if (!mounted) return;
      if (product == null) {
        controller.notifyScannedCodeNotFound(code);
        _focusNode.requestFocus();
        return;
      }
      // Cámara (celular): como elegirlo de la lista, el foco pasa a la
      // cantidad del renglón nuevo.
      _selectProduct(product);
    } finally {
      _scanning = false;
    }
  }

  Widget _buildSearchResults(BuildContext context, {double maxHeight = 300}) {
    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade300),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.1),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListView.builder(
        shrinkWrap: true,
        itemCount: _searchResults.length,
        itemBuilder: (context, index) {
          final product = _searchResults[index];
          final isKeyboardSelected = _selectedIndex == index;
          return _buildProductTile(context, product, isKeyboardSelected);
        },
      ),
    );
  }

  Widget _buildProductTile(
    BuildContext context,
    Product product,
    bool isKeyboardSelected,
  ) {
    final isSelected = widget.selectedProduct?.id == product.id;
    final inOrder = widget.isInOrder?.call(product) ?? false;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _selectProduct(product),
        child: Container(
          padding: EdgeInsets.all(widget.asBar ? 12 : 16),
          decoration: BoxDecoration(
            color:
                isKeyboardSelected
                    ? Theme.of(context).primaryColor.withOpacity(0.2)
                    : isSelected
                    ? Theme.of(context).primaryColor.withOpacity(0.1)
                    : Colors.transparent,
            border: Border(
              bottom: BorderSide(color: Colors.grey.shade200, width: 0.5),
            ),
          ),
          child: Row(
            children: [
              // Avatar
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Theme.of(context).primaryColor.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(
                  Icons.inventory_2,
                  color: Theme.of(context).primaryColor,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),

              // Nombre del producto
              Expanded(
                child: Text(
                  product.name,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                    color: isSelected
                        ? Theme.of(context).primaryColor
                        : Colors.black87,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),

              // Precio
              if (product.sellingPrice != null) const SizedBox(width: 8),
              if (product.sellingPrice != null)
                Text(
                  AppFormatters.formatCurrency(product.sellingPrice!),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Colors.green.shade600,
                  ),
                ),

              if (inOrder) ...[
                const SizedBox(width: 8),
                Container(
                  key: const ValueKey('po_in_order_tag'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: ElegantLightTheme.primaryBlue.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Text(
                    'Ya en la orden',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: ElegantLightTheme.primaryBlueDark,
                    ),
                  ),
                ),
              ],

              // Indicador de selección
              const SizedBox(width: 8),
              if (isSelected)
                Icon(
                  Icons.check_circle,
                  color: Theme.of(context).primaryColor,
                  size: 20,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNoResultsMessage() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.orange.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.orange.shade200),
      ),
      child: Row(
        children: [
          Icon(Icons.search_off, color: Colors.orange.shade600, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'No se encontraron productos con ese criterio',
              style: TextStyle(fontSize: 14, color: Colors.orange.shade800),
            ),
          ),
        ],
      ),
    );
  }

  // ==================== NAVEGACIÓN CON TECLAS ====================

  void _handleKeyEvent(KeyEvent event) {
    if (event is KeyDownEvent && _searchResults.isNotEmpty) {
      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
        setState(() {
          _selectedIndex = (_selectedIndex + 1) % _searchResults.length;
        });
      } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        setState(() {
          _selectedIndex =
              _selectedIndex <= 0
                  ? _searchResults.length - 1
                  : _selectedIndex - 1;
        });
      } else if (event.logicalKey == LogicalKeyboardKey.escape) {
        _closeSearch();
      }
    }
    // Enter también sin resultados: el lector USB escribe el código y da
    // Enter antes de que termine la búsqueda.
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      _handleEnterKey();
    }
  }

  void _handleEnterKey() {
    final text = _searchController.text.trim();
    // Hay lecturas en cola: esta va detrás, para respetar el orden.
    if (widget.asBar && _processingReads) {
      if (text.isNotEmpty) _enterBeforeResults(text);
      return;
    }
    final resultsAreFor = _searchResults.isNotEmpty &&
        !_isSearching &&
        _lastSearchTerm == text;
    if (resultsAreFor || (!widget.asBar && _searchResults.isNotEmpty)) {
      // Si lo escrito es exactamente el código de un resultado, ese; si no,
      // el marcado con las flechas (o el primero).
      final exact = pickScannedProduct(_searchResults, text);
      final pick = exact ??
          (_selectedIndex >= 0 && _selectedIndex < _searchResults.length
              ? _searchResults[_selectedIndex]
              : _searchResults.first);
      _selectProduct(pick, fromScan: exact != null);
      return;
    }
    if (widget.asBar && text.isNotEmpty) _enterBeforeResults(text);
  }

  /// Lecturas del lector USB (código + Enter) que esperan su búsqueda, en
  /// el orden en que llegaron.
  final List<String> _pendingReads = [];
  bool _processingReads = false;

  /// Código no encontrado que quedó en la barra, seleccionado, para que la
  /// siguiente lectura lo reemplace.
  String? _staleCode;

  /// ¿Parece un código (de barras o SKU) y no un nombre? Sin espacios y con
  /// algún dígito.
  static bool _looksLikeCode(String text) =>
      !text.contains(RegExp(r'\s')) && text.contains(RegExp(r'\d'));

  /// Enter con un texto cuya búsqueda aún no terminó (lector USB). El campo
  /// se limpia de una vez para que la siguiente lectura no se mezcle con
  /// esta, y las lecturas se procesan en cola, en orden: si la búsqueda en
  /// el equipo tarda y llega otra lectura, no se pierde ninguna ni se borra
  /// la barra mientras se escribe la siguiente.
  void _enterBeforeResults(String text) {
    _debounceTimer?.cancel();
    _staleCode = null;
    _searchController.clear();
    _pendingReads.add(text);
    if (!_processingReads) _processReads();
  }

  Future<void> _processReads() async {
    final controller = _purchaseOrderController;
    if (controller == null) return;
    _processingReads = true;
    try {
      while (_pendingReads.isNotEmpty && mounted) {
        final text = _pendingReads.removeAt(0);
        final product = await controller.findProductByScannedCode(text);
        if (!mounted) return;
        if (product != null) {
          // Sin tocar el texto: puede estar llegando la siguiente lectura.
          final isNew = widget.onAddProduct?.call(product, true) ??
              (widget.onProductSelected(product) != false);
          if (isNew || _focusNode.hasFocus == false) _focusNode.requestFocus();
          continue;
        }
        _notFound(controller, text);
      }
    } finally {
      _processingReads = false;
    }
  }

  /// La lectura no es de ningún producto. Si es un código: aviso con el
  /// código (sin quitarle el foco a la barra) y, si la barra sigue vacía,
  /// el código queda seleccionado para que la siguiente lectura lo
  /// reemplace (como en la factura). Si es un nombre: vuelve el texto y se
  /// muestran los resultados.
  void _notFound(PurchaseOrderFormController controller, String text) {
    final barFree = _searchController.text.isEmpty && _pendingReads.isEmpty;
    if (_looksLikeCode(text)) {
      controller.notifyScannedCodeNotFound(text);
      if (barFree) {
        _searchController.value = TextEditingValue(
          text: text,
          selection: TextSelection(baseOffset: 0, extentOffset: text.length),
        );
        _debounceTimer?.cancel();
        _staleCode = text;
      }
      if (!_focusNode.hasFocus) _focusNode.requestFocus();
      return;
    }
    if (barFree) {
      _searchController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      _debounceTimer?.cancel();
      _performSearch(text);
    }
  }

  void _resetSelection() {
    setState(() {
      _selectedIndex = -1;
    });
  }

  // ==================== LÓGICA DE BÚSQUEDA ====================

  void _toggleSearch() {
    setState(() {
      _showSearchField = !_showSearchField;
      if (_showSearchField) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _focusNode.requestFocus();
        });
      } else {
        _closeSearch();
      }
    });
  }

  void _closeSearch() {
    _debounceTimer?.cancel();
    setState(() {
      _showSearchField = widget.asBar;
      _searchController.clear();
      _searchResults.clear();
      _isSearching = false;
      _selectedIndex = -1;
      _lastSearchTerm = '';
      _syncOverlay();
    });
  }

  void _onSearchChanged() {
    if (!mounted) {
      return;
    }

    // Código no encontrado que estaba seleccionado: lo que llegue lo
    // reemplaza. Si el primer cambio llega como "código viejo + nuevo" (un
    // lector que pega todo de una vez sin respetar la selección), se deja
    // solo lo nuevo. Al escribir tecla a tecla, la selección ya se reemplazó.
    final stale = _staleCode;
    if (stale != null && _searchController.text != stale) {
      _staleCode = null;
      final now = _searchController.text;
      if (now.length > stale.length && now.startsWith(stale)) {
        final rest = now.substring(stale.length);
        _searchController.value = TextEditingValue(
          text: rest,
          selection: TextSelection.collapsed(offset: rest.length),
        );
        return; // el cambio de arriba vuelve a llamar a este método
      }
    }

    final query = _searchController.text.trim();

    // Cancelar timer anterior si existe
    _debounceTimer?.cancel();

    // Limpiar resultados si la consulta está vacía
    if (query.isEmpty) {
      setState(() {
        _searchResults.clear();
        _isSearching = false;
      });
      return;
    }

    // Evitar búsquedas duplicadas
    if (query == _lastSearchTerm) return;

    // Limpiar resultados si la consulta es muy corta
    if (query.length < 2) {
      setState(() {
        _searchResults.clear();
        _isSearching = false;
      });
      return;
    }

    // Mostrar estado de carga inmediatamente
    setState(() {
      _isSearching = true;
    });

    // Configurar debounce de 500ms
    _debounceTimer = Timer(const Duration(milliseconds: 500), () {
      _performSearch(query);
    });
  }

  Future<void> _performSearch(String query) async {
    if (!mounted) return;

    try {
      _lastSearchTerm = query;

      List<Product> results = [];

      if (_purchaseOrderController != null) {
        results = await _purchaseOrderController!.searchProducts(query);
      }

      // Llegó tarde: ya se escribió otra cosa (o se limpió).
      if (mounted && _searchController.text.trim() != query) {
        setState(() => _isSearching = false);
        return;
      }

      if (mounted) {
        setState(() {
          _searchResults.clear();
          // Sin cap: mostramos TODOS los matches que devuelve el
          // controller (búsqueda 100% offline contra ISAR). El contenedor
          // ya limita la altura visual a 300px con `ListView.builder`
          // virtualizado, así que la lista escala sin lag.
          _searchResults.addAll(results);
          _isSearching = false;
          _selectedIndex =
              _searchResults.isNotEmpty ? 0 : -1; // Auto-seleccionar el primero
          _syncOverlay();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _searchResults.clear();
          _isSearching = false;
        });
      }
    }
  }

  void _selectProduct(Product product, {bool fromScan = false}) {
    if (widget.asBar) {
      _closeSearch();
      final isNew =
          widget.onAddProduct?.call(product, fromScan) ??
              (widget.onProductSelected(product) != false);
      // Ya estaba en la orden (se sumó 1) o llegó del lector USB: el foco
      // se queda aquí para la siguiente lectura. Sin aviso flotante: el
      // renglón resaltado basta.
      if (!isNew || fromScan) _focusNode.requestFocus();
      return;
    }
    widget.onProductSelected(product);
    _closeSearch();

    Get.snackbar(
      'Producto agregado',
      product.name,
      snackPosition: SnackPosition.TOP,
      backgroundColor: const Color(0xFFDBEAFE),
      colorText: const Color(0xFF1D4ED8),
      icon: const Icon(Icons.inventory_2_rounded, color: Color(0xFF1D4ED8), size: 22),
      duration: const Duration(milliseconds: 2200),
      margin: const EdgeInsets.all(12),
      borderRadius: 14,
      boxShadows: const [
        BoxShadow(color: Color(0x22000000), blurRadius: 20, offset: Offset(0, 4)),
      ],
    );
  }
}
