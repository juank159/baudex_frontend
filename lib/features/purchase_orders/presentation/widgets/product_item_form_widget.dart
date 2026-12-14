import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../app/config/themes/app_colors.dart';
import '../../../../app/config/themes/app_dimensions.dart';
import '../../../../app/core/utils/formatters.dart';
import '../../../../app/core/theme/elegant_light_theme.dart';
import '../controllers/purchase_order_form_controller.dart';

/// Campos de un renglón abierto. Cerrado: tarjeta compacta (~60 px).
enum _ItemState { fullForm, completed }

/// Fondo azul claro con que se resalta el renglón recién agregado o sumado.
const Color _highlightColor = Color(0xFFDBEAFE);

class ProductItemFormWidget extends StatefulWidget {
  final PurchaseOrderItemForm item;
  final int index;
  final bool isActive;
  final Function(int) onQuantityChanged;
  final Function(double) onPriceChanged;
  final Function(double) onDiscountChanged;
  final VoidCallback? onRemove;
  final VoidCallback? onComplete;
  final VoidCallback? onEdit;

  /// Ya no se cambia el producto dentro del renglón (se quita y se agrega
  /// otro desde la barra); se conserva por compatibilidad.
  final Function(dynamic)? onProductSelected;

  /// Poner el foco en la cantidad (renglón recién agregado).
  final bool focusQuantity;
  final VoidCallback? onQuantityFocusHandled;

  /// Poner el foco en el costo (al llevar al usuario a uno sin costo).
  final bool focusCost;
  final VoidCallback? onCostFocusHandled;

  /// Número que se muestra (#): el orden de llegada, no la posición.
  final int? displayNumber;

  /// Resaltado breve (recién agregado o sumado).
  final bool isHighlighted;

  /// Esc: cierra el renglón sin perder lo escrito.
  final VoidCallback? onCollapse;

  /// Devolver el foco a la barra "Agregar producto" (tras Enter en el costo
  /// o Esc).
  final VoidCallback? onRequestSearchFocus;

  // Multi-moneda: cuando están seteados, el campo "Precio" acepta el valor
  // EN la moneda extranjera y se convierte a base internamente.
  final String? foreignCurrency; // código ej: "VES"
  final String baseCurrency; // código base de la organización, ej: "COP"
  final double? exchangeRate; // 1 foreign = rate base
  final Function(double)? onForeignPriceChanged;

  const ProductItemFormWidget({
    super.key,
    required this.item,
    required this.index,
    required this.isActive,
    required this.onQuantityChanged,
    required this.onPriceChanged,
    required this.onDiscountChanged,
    this.onRemove,
    this.onComplete,
    this.onEdit,
    this.onProductSelected,
    this.focusQuantity = false,
    this.onQuantityFocusHandled,
    this.focusCost = false,
    this.onCostFocusHandled,
    this.displayNumber,
    this.isHighlighted = false,
    this.onCollapse,
    this.onRequestSearchFocus,
    this.foreignCurrency,
    this.baseCurrency = 'COP',
    this.exchangeRate,
    this.onForeignPriceChanged,
  });

  /// True cuando el widget debe mostrar el precio en moneda extranjera.
  bool get isForeignMode =>
      foreignCurrency != null &&
      foreignCurrency != baseCurrency &&
      (exchangeRate ?? 0) > 0;

  /// Valor mostrado en el campo de precio según modo (base o foreign).
  /// En modo foreign prefiere `foreignUnitPrice`; si no existe, deriva de
  /// `unitPrice / rate` para que el usuario vea el equivalente de lo que ya
  /// estaba guardado.
  double displayPrice() {
    if (!isForeignMode) return item.unitPrice;
    final f = item.foreignUnitPrice;
    if (f != null) return f;
    final r = exchangeRate!;
    return item.unitPrice / r;
  }

  @override
  State<ProductItemFormWidget> createState() => _ProductItemFormWidgetState();
}

class _ProductItemFormWidgetState extends State<ProductItemFormWidget>
    with SingleTickerProviderStateMixin {
  late TextEditingController _quantityController;
  final FocusNode _quantityFocus = FocusNode();
  late TextEditingController _priceController;
  final FocusNode _priceFocus = FocusNode();
  late TextEditingController _discountController;
  bool _isUpdatingInternally = false;

  late AnimationController _fieldsAnimController;
  late Animation<double> _fieldsOpacity;
  late Animation<Offset> _fieldsSlide;

  _ItemState get _currentState =>
      widget.isActive ? _ItemState.fullForm : _ItemState.completed;

  String get _number => '#${widget.displayNumber ?? widget.index + 1}';

  /// ¿Cambió algún valor que muestran los campos? (`PurchaseOrderItemForm`
  /// no define `==`: comparar el objeto reescribiría los textos en cada
  /// redibujo.)
  static bool _valuesChanged(PurchaseOrderItemForm a, PurchaseOrderItemForm b) =>
      a.quantity != b.quantity ||
      a.unitPrice != b.unitPrice ||
      a.foreignUnitPrice != b.foreignUnitPrice ||
      a.discountPercentage != b.discountPercentage;

  /// Texto inicial del input de precio según modo (base o foreign).
  /// Usa el formato es_CO consistente con PriceInputFormatter:
  /// punto = miles, coma = decimal. Ej: 10000 → "10.000", 583.33 → "583,33".
  String _initialPriceText() {
    final displayed = widget.displayPrice();
    if (displayed <= 0) return '';
    return PriceFormat.format(displayed);
  }

  @override
  void initState() {
    super.initState();
    _quantityController = TextEditingController(
      text: widget.item.quantity > 0 ? widget.item.quantity.toString() : '1',
    );
    _priceController = TextEditingController(
      text: _initialPriceText(),
    );
    _discountController = TextEditingController(
      text: widget.item.discountPercentage > 0
          ? widget.item.discountPercentage.toStringAsFixed(0)
          : '',
    );

    _fieldsAnimController = AnimationController(
      duration: const Duration(milliseconds: 350),
      vsync: this,
    );
    _fieldsOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _fieldsAnimController, curve: Curves.easeOut),
    );
    _fieldsSlide = Tween<Offset>(
      begin: const Offset(0, 0.15),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(parent: _fieldsAnimController, curve: Curves.easeOut),
    );

    if (widget.isActive) {
      _fieldsAnimController.value = 1.0;
    }
    if (widget.focusQuantity) _focusSoon(cost: false);
    if (widget.focusCost) _focusSoon(cost: true);
  }

  /// Foco en la cantidad (o el costo), con el texto seleccionado para
  /// escribir encima, en cuanto el renglón está construido.
  void _focusSoon({required bool cost}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (cost) {
        widget.onCostFocusHandled?.call();
      } else {
        widget.onQuantityFocusHandled?.call();
      }
      if (_currentState != _ItemState.fullForm) return;
      final node = cost ? _priceFocus : _quantityFocus;
      final text = cost ? _priceController : _quantityController;
      node.requestFocus();
      text.selection =
          TextSelection(baseOffset: 0, extentOffset: text.text.length);
    });
  }

  /// Enter en el costo = "Agregar": cierra el renglón y el foco vuelve a la
  /// barra para leer el siguiente.
  void _submitRow() {
    if (!widget.item.isValid) return;
    widget.onComplete?.call();
    widget.onRequestSearchFocus?.call();
  }

  /// Esc: cierra sin perder lo escrito y devuelve el foco a la barra.
  void _collapse() {
    widget.onCollapse?.call();
    widget.onRequestSearchFocus?.call();
  }

  @override
  void didUpdateWidget(ProductItemFormWidget oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.focusQuantity && !oldWidget.focusQuantity) {
      _focusSoon(cost: false);
    }
    if (widget.focusCost && !oldWidget.focusCost) _focusSoon(cost: true);

    if (!oldWidget.isActive && widget.isActive) {
      _fieldsAnimController.forward(from: 0);
    }

    // Detectar cambios de contexto multi-moneda que exigen refrescar el
    // texto del input de precio (cambio de moneda, cambio de tasa).
    final currencyContextChanged =
        oldWidget.foreignCurrency != widget.foreignCurrency ||
            oldWidget.exchangeRate != widget.exchangeRate ||
            oldWidget.baseCurrency != widget.baseCurrency;

    // Actualizar los textos solo si un valor cambió desde fuera (p. ej. +1
    // al leer de nuevo el mismo código), no por lo que se está escribiendo.
    if ((_valuesChanged(oldWidget.item, widget.item) ||
            currencyContextChanged) &&
        !_isUpdatingInternally) {
      // Después del frame: cambiar el texto durante el build avisa al Form.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncTexts();
      });
    }
    if (_isUpdatingInternally) _isUpdatingInternally = false;
  }

  void _syncTexts() {
    {
      final qtyText = widget.item.quantity.toString();
      if (widget.item.quantity > 0 && _quantityController.text != qtyText) {
        _quantityController.text = qtyText;
      }
      final newPriceText = _initialPriceText();
      if (_priceController.text != newPriceText) {
        _priceController.text = newPriceText;
      }
      if (widget.item.discountPercentage > 0) {
        final d = widget.item.discountPercentage.toStringAsFixed(0);
        if (_discountController.text != d) _discountController.text = d;
      }
    }
  }

  @override
  void dispose() {
    _quantityController.dispose();
    _quantityFocus.dispose();
    _priceController.dispose();
    _priceFocus.dispose();
    _discountController.dispose();
    _fieldsAnimController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final switcher = AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) {
        return FadeTransition(
          opacity: animation,
          child: SizeTransition(
            sizeFactor: animation,
            axisAlignment: -1,
            child: child,
          ),
        );
      },
      child: _buildByState(),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _collapse,
        },
        child: switcher,
      ),
    );
  }

  Widget _buildByState() {
    switch (_currentState) {
      case _ItemState.fullForm:
        return _buildFullForm();
      case _ItemState.completed:
        return _buildCompletedCard();
    }
  }

  // ==================== ESTADO 2: Formulario completo ====================

  Widget _buildFullForm() {
    final subtotal = widget.item.quantity * widget.item.unitPrice;
    final discountAmt = subtotal * (widget.item.discountPercentage / 100);
    final total = subtotal - discountAmt;
    final isValid = widget.item.isValid;

    // Resaltado: solo el color de fondo (sin sombras con desenfoque).
    return AnimatedContainer(
      key: const ValueKey('full_form'),
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: widget.isHighlighted ? _highlightColor : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.primary, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header compacto con producto seleccionado
          _buildProductHeader(),

          // Campos animados
          SlideTransition(
            position: _fieldsSlide,
            child: FadeTransition(
              opacity: _fieldsOpacity,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Column(
                  children: [
                    _buildFieldsRow(),
                    const SizedBox(height: 10),
                    _buildTotalBar(total, isValid),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProductHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.primary.withOpacity(0.04),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(9),
          topRight: Radius.circular(9),
        ),
      ),
      child: Row(
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 26),
            height: 26,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              gradient: AppColors.primaryGradient,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Center(
              child: Text(
                _number,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.item.productName,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (widget.onRemove != null) ...[
            const SizedBox(width: 4),
            _actionIcon(Icons.close, AppColors.error, widget.onRemove!),
          ],
        ],
      ),
    );
  }

  Widget _buildFieldsRow() {
    // Celular: etiquetas cortas y sin íconos, para que se vean la cantidad
    // y un costo de 9 cifras completos.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Cantidad
        Expanded(
          flex: 2,
          child: _buildField(
            controller: _quantityController,
            focusNode: _quantityFocus,
            label: narrow ? 'Cant.' : 'Cantidad',
            icon: narrow ? null : Icons.numbers,
            keyboardType: TextInputType.number,
            formatters: [FilteringTextInputFormatter.digitsOnly],
            fieldKey: const ValueKey('po_item_quantity'),
            textInputAction: TextInputAction.next,
            onSubmitted: (_) => _priceFocus.requestFocus(),
            onChanged: (value) {
              final qty = int.tryParse(value) ?? 0;
              _isUpdatingInternally = true;
              widget.onQuantityChanged(qty);
            },
          ),
        ),
        const SizedBox(width: 10),
        // Precio unitario — label + conversor en modo moneda extranjera
        Expanded(
          flex: narrow ? 4 : 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildField(
                controller: _priceController,
                focusNode: _priceFocus,
                fieldKey: const ValueKey('po_item_cost'),
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submitRow(),
                label: widget.isForeignMode
                    ? (narrow
                        ? 'Costo ${widget.foreignCurrency}'
                        : 'Precio en ${widget.foreignCurrency}')
                    : (narrow ? 'Costo' : 'Precio Unitario'),
                icon: narrow ? null : Icons.attach_money,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                // DecimalPriceInputFormatter: convención es_CO estricta.
                //   - Punto = SIEMPRE miles (10.000, 1.000.000)
                //   - Coma = SIEMPRE decimal (10.000,50)
                // Evita el bug del RateInputFormatter donde "1.0000" se
                // interpretaba como 1.0 perdiendo los ceros.
                formatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[\d.,]')),
                  DecimalPriceInputFormatter(),
                ],
                onChanged: (value) {
                  final price = PriceFormat.parse(value) ?? 0.0;
                  _isUpdatingInternally = true;
                  if (widget.isForeignMode &&
                      widget.onForeignPriceChanged != null) {
                    widget.onForeignPriceChanged!(price);
                  } else {
                    widget.onPriceChanged(price);
                  }
                },
              ),
              if (widget.isForeignMode) _buildForeignEquivalent(),
            ],
          ),
        ),
        const SizedBox(width: 10),
        // Descuento
        Expanded(
          flex: 2,
          child: _buildField(
            controller: _discountController,
            label: narrow ? 'Desc.%' : 'Desc. %',
            icon: narrow ? null : Icons.percent,
            keyboardType: TextInputType.number,
            formatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.]'))],
            onChanged: (value) {
              final disc = double.tryParse(
                    value.replaceAll(RegExp(r'[^0-9.]'), ''),
                  ) ??
                  0.0;
              _isUpdatingInternally = true;
              widget.onDiscountChanged(disc);
            },
          ),
        ),
      ],
    );
  }

  /// Línea pequeña debajo del campo de precio en modo foreign que muestra
  /// el equivalente en moneda base actualizado en tiempo real.
  Widget _buildForeignEquivalent() {
    final rate = widget.exchangeRate ?? 0;
    final foreignValue = AppFormatters.parseNumber(_priceController.text) ?? 0;
    final baseEquivalent = foreignValue * rate;
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 4),
      child: Row(
        children: [
          Icon(Icons.sync_alt_rounded,
              size: 12, color: AppColors.textSecondary),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              baseEquivalent > 0
                  ? '≈ ${AppFormatters.formatCurrency(baseEquivalent)}'
                  : '1 ${widget.foreignCurrency} = ${AppFormatters.formatRate(rate)} ${widget.baseCurrency}',
              style: TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildField({
    required TextEditingController controller,
    required String label,
    required IconData? icon,
    required TextInputType keyboardType,
    required List<TextInputFormatter> formatters,
    required ValueChanged<String> onChanged,
    FocusNode? focusNode,
    Key? fieldKey,
    TextInputAction? textInputAction,
    ValueChanged<String>? onSubmitted,
  }) {
    return TextFormField(
      key: fieldKey,
      controller: controller,
      focusNode: focusNode,
      textInputAction: textInputAction,
      // Enter decide a dónde va el foco (onFieldSubmitted), no el sistema.
      onEditingComplete: onSubmitted == null ? null : () {},
      onFieldSubmitted: onSubmitted,
      // Si se edita un renglón de abajo, que el teclado no lo tape.
      scrollPadding: const EdgeInsets.only(bottom: 120),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(fontSize: 13, color: AppColors.textSecondary),
        prefixIcon:
            icon == null ? null : Icon(icon, size: 18, color: AppColors.primary),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppDimensions.radiusSmall),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppDimensions.radiusSmall),
          borderSide: BorderSide(color: AppColors.primary, width: 2),
        ),
        isDense: true,
        filled: true,
        fillColor: AppColors.grey50,
      ),
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      keyboardType: keyboardType,
      inputFormatters: formatters,
      onChanged: onChanged,
    );
  }

  Widget _buildTotalBar(double total, bool isValid) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isValid ? AppColors.success.withOpacity(0.08) : AppColors.grey100,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isValid ? AppColors.success.withOpacity(0.3) : AppColors.grey200,
        ),
      ),
      child: Row(
        children: [
          Text(
            AppFormatters.formatCurrency(total),
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.bold,
              color: isValid ? AppColors.success : AppColors.textPrimary,
            ),
          ),
          const Spacer(),
          SizedBox(
            height: 36,
            child: ElevatedButton.icon(
              onPressed: isValid ? _submitRow : null,
              icon: Icon(Icons.check_circle, size: 18),
              label: const Text('Agregar', style: TextStyle(fontSize: 13)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.success,
                foregroundColor: Colors.white,
                disabledBackgroundColor: AppColors.grey200,
                disabledForegroundColor: AppColors.textSecondary,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                elevation: isValid ? 1 : 0,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==================== ESTADO 3: Card completada ====================

  Widget _buildCompletedCard() {
    final subtotal = widget.item.quantity * widget.item.unitPrice;
    final discountAmt = subtotal * (widget.item.discountPercentage / 100);
    final total = subtotal - discountAmt;
    final hasDiscount = widget.item.discountPercentage > 0;
    final pending = !widget.item.isValid;
    final accent =
        pending ? ElegantLightTheme.warningOrange : AppColors.success;

    return AnimatedContainer(
      key: const ValueKey('completed'),
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: widget.isHighlighted ? _highlightColor : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accent.withOpacity(pending ? 0.6 : 0.3)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: [
            // Zona tappable para editar (todo excepto el botón eliminar)
            Expanded(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: widget.onEdit,
                  borderRadius: BorderRadius.circular(6),
                  child: Row(
                    children: [
                      Container(
                        constraints: const BoxConstraints(minWidth: 26),
                        height: 26,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          gradient: pending
                              ? ElegantLightTheme.warningGradient
                              : AppColors.successGradient,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Center(
                          child: Text(
                            _number,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.item.productName,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    '${widget.item.quantity} x ${AppFormatters.formatCurrency(widget.item.unitPrice)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                                  ),
                                ),
                                if (pending) ...[
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      widget.item.unitPrice <= 0
                                          ? 'Falta el costo'
                                          : 'Falta la cantidad',
                                      key: const ValueKey('po_item_pending'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFFB45309),
                                      ),
                                    ),
                                  ),
                                ],
                                if (hasDiscount) ...[
                                  const SizedBox(width: 6),
                                  Text(
                                    '-${widget.item.discountPercentage.toStringAsFixed(0)}%',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.warningDark),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        AppFormatters.formatCurrency(total),
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: pending ? ElegantLightTheme.textTertiary : AppColors.success),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Botón eliminar FUERA del InkWell de edición
            if (widget.onRemove != null) ...[
              const SizedBox(width: 4),
              _actionIcon(Icons.close, AppColors.error, widget.onRemove!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _actionIcon(IconData icon, Color color, VoidCallback onTap) {
    return IconButton(
      onPressed: onTap,
      icon: Icon(icon, size: 20, color: color),
      iconSize: 20,
      padding: const EdgeInsets.all(4),
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      splashRadius: 18,
      tooltip: icon == Icons.close ? 'Eliminar producto' : null,
    );
  }
}
