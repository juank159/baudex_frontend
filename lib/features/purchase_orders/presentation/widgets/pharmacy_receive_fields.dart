// lib/features/purchase_orders/presentation/widgets/pharmacy_receive_fields.dart
//
// Campos de farmacia del diálogo de recepción: factura del proveedor en la
// cabecera y lote, registro INVIMA y vencimiento por línea. Solo se muestran
// cuando el negocio es farmacia.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../app/core/theme/elegant_light_theme.dart';
import '../../../breb/presentation/widgets/breb_ui.dart';
import '../../../inventory/domain/rules/batch_expiry_rules.dart';
import '../../domain/services/pharmacy_receipt_rules.dart';

/// Lo que el diálogo necesita saber para mostrar los campos de farmacia.
class PharmacyReceiveConfig {
  /// Por id de producto.
  final Map<String, PharmacyProductInfo> products;

  /// Hoy, según el negocio.
  final DateTime today;

  const PharmacyReceiveConfig({required this.products, required this.today});

  PharmacyProductInfo infoFor(String productId) =>
      products[productId] ?? PharmacyProductInfo.none;
}

/// Cabecera de la recepción en farmacia.
class PharmacyReceiveHeader {
  String? supplierInvoiceNumber;
  DateTime? supplierInvoiceDate;
  DateTime receivedDate;

  PharmacyReceiveHeader({
    this.supplierInvoiceNumber,
    this.supplierInvoiceDate,
    required this.receivedDate,
  });
}

class _DateInputFormatter extends TextInputFormatter {
  final bool allowMonthYear;
  const _DateInputFormatter({this.allowMonthYear = false});

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text =
        formatTypedDate(newValue.text, allowMonthYear: allowMonthYear);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

InputDecoration _decoration({
  required String label,
  String? hint,
  String? error,
  IconData? icon,
  Widget? suffix,
}) =>
    brebInputDecoration(label: label, hint: hint, icon: icon).copyWith(
      isDense: true,
      errorText: error,
      errorMaxLines: 2,
      suffixIcon: suffix,
      fillColor: Colors.white,
    );

/// Fecha que se escribe (`DD/MM/AAAA`) o se elige en el calendario. Con
/// [allowMonthYear] también acepta `MM/AAAA` (último día de ese mes).
class PharmacyDateField extends StatefulWidget {
  final String label;
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  final String? errorText;
  final DateTime firstDate;
  final DateTime lastDate;
  final bool allowMonthYear;

  const PharmacyDateField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.firstDate,
    required this.lastDate,
    this.errorText,
    this.allowMonthYear = false,
  });

  @override
  State<PharmacyDateField> createState() => _PharmacyDateFieldState();
}

class _PharmacyDateFieldState extends State<PharmacyDateField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value == null ? '' : calendarDayLabel(widget.value!),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final initial = widget.value ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(widget.firstDate)
          ? widget.firstDate
          : (initial.isAfter(widget.lastDate) ? widget.lastDate : initial),
      firstDate: widget.firstDate,
      lastDate: widget.lastDate,
      helpText: widget.label,
      cancelText: 'Cancelar',
      confirmText: 'Aceptar',
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: ElegantLightTheme.primaryBlue,
            onPrimary: Colors.white,
            onSurface: ElegantLightTheme.textPrimary,
          ),
          dialogTheme: DialogThemeData(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        child: child!,
      ),
    );
    if (picked == null) return;
    _controller.text = calendarDayLabel(picked);
    widget.onChanged(DateTime(picked.year, picked.month, picked.day));
  }

  @override
  Widget build(BuildContext context) {
    final fromMonthYear = widget.allowMonthYear &&
        widget.value != null &&
        isMonthYearInput(_controller.text);
    return TextField(
      controller: _controller,
      keyboardType: TextInputType.number,
      inputFormatters: [
        _DateInputFormatter(allowMonthYear: widget.allowMonthYear),
      ],
      style: const TextStyle(
        color: ElegantLightTheme.textPrimary,
        fontSize: 14,
      ),
      decoration: _decoration(
        label: widget.label,
        hint: widget.allowMonthYear ? 'DD/MM/AAAA o MM/AAAA' : 'DD/MM/AAAA',
        error: widget.errorText,
        // Fuera del recorrido de Tab: del lote se pasa a la fecha y de la
        // fecha al INVIMA, sin parar en el botón. Con el ratón sigue igual.
        suffix: ExcludeFocus(
          child: IconButton(
            tooltip: 'Elegir en el calendario',
            icon: const Icon(
              Icons.calendar_month,
              size: 20,
              color: ElegantLightTheme.primaryBlue,
            ),
            onPressed: _pick,
          ),
        ),
      ).copyWith(
        // Se escribió solo mes y año: se dice qué día se tomó.
        helperText: fromMonthYear
            ? 'Vence el ${calendarDayLabel(widget.value!)} (fin de mes)'
            : null,
        helperMaxLines: 2,
      ),
      onChanged: (text) => widget.onChanged(
        widget.allowMonthYear
            ? parseExpiryDate(text)
            : parseDayMonthYear(text),
      ),
    );
  }
}

/// Tarjeta de cabecera: factura del proveedor y fecha de ingreso.
class PharmacyReceiveHeaderCard extends StatelessWidget {
  final PharmacyReceiveHeader header;
  final DateTime today;
  final VoidCallback onChanged;

  const PharmacyReceiveHeaderCard({
    super.key,
    required this.header,
    required this.today,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final first = DateTime(today.year - 5, today.month, today.day);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ElegantLightTheme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: ElegantLightTheme.primaryBlue.withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  gradient: ElegantLightTheme.primaryGradient,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.receipt_long,
                  color: Colors.white,
                  size: 16,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'Factura del proveedor',
                style: TextStyle(
                  color: ElegantLightTheme.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('pharmacy-invoice-number'),
            maxLength: 60,
            style: const TextStyle(
              color: ElegantLightTheme.textPrimary,
              fontSize: 14,
            ),
            decoration: _decoration(
              label: 'N.º de factura del proveedor',
              hint: 'Ej: FE-10234',
            ).copyWith(counterText: ''),
            onChanged: (text) {
              header.supplierInvoiceNumber = cleanText(text);
              onChanged();
            },
          ),
          const SizedBox(height: 10),
          _FieldPair(
            first: PharmacyDateField(
              key: const ValueKey('pharmacy-invoice-date'),
              label: 'Fecha de la factura',
              value: header.supplierInvoiceDate,
              firstDate: first,
              lastDate: today,
              onChanged: (date) {
                header.supplierInvoiceDate = date;
                onChanged();
              },
            ),
            second: PharmacyDateField(
              key: const ValueKey('pharmacy-received-date'),
              label: 'Fecha de ingreso',
              value: header.receivedDate,
              firstDate: first,
              lastDate: today,
              onChanged: (date) {
                header.receivedDate = date ?? today;
                onChanged();
              },
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            '* Obligatorio en los productos que tienen fecha de vencimiento.',
            key: ValueKey('pharmacy-required-note'),
            style: TextStyle(
              color: ElegantLightTheme.textSecondary,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

/// Lote, registro INVIMA y vencimiento de una línea.
class PharmacyLineFields extends StatelessWidget {
  final String itemId;
  final bool required;
  final String? lot;
  final String? sanitaryRegistry;
  final DateTime? expirationDate;
  final DateTime today;
  final PharmacyReceiptLineErrors? errors;
  final ValueChanged<String?> onLotChanged;
  final ValueChanged<String?> onSanitaryRegistryChanged;
  final ValueChanged<DateTime?> onExpirationChanged;

  const PharmacyLineFields({
    super.key,
    required this.itemId,
    required this.required,
    required this.lot,
    required this.sanitaryRegistry,
    required this.expirationDate,
    required this.today,
    required this.errors,
    required this.onLotChanged,
    required this.onSanitaryRegistryChanged,
    required this.onExpirationChanged,
  });

  @override
  Widget build(BuildContext context) {
    final mark = required ? ' *' : '';
    final alreadyExpired =
        expirationDate != null && isExpiredOn(expirationDate, today);
    const style = TextStyle(color: ElegantLightTheme.textPrimary, fontSize: 14);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        _FieldPair(
          first: TextFormField(
            key: ValueKey('pharmacy-lot-$itemId'),
            initialValue: lot,
            maxLength: 60,
            style: style,
            decoration: _decoration(
              label: 'Lote$mark',
              hint: 'Como viene en la caja',
              error: errors?.missingLot == true ? 'Escribe el lote' : null,
            ).copyWith(counterText: ''),
            onChanged: (text) => onLotChanged(cleanText(text)),
          ),
          second: PharmacyDateField(
            key: ValueKey('pharmacy-expiration-$itemId'),
            label: 'Fecha de vencimiento$mark',
            value: expirationDate,
            firstDate: DateTime(today.year - 5),
            lastDate: DateTime(today.year + 15, 12, 31),
            allowMonthYear: true,
            errorText: errors?.missingExpiration == true
                ? 'Escribe la fecha de vencimiento'
                : null,
            onChanged: onExpirationChanged,
          ),
        ),
        const SizedBox(height: 10),
        TextFormField(
          key: ValueKey('pharmacy-invima-$itemId'),
          initialValue: sanitaryRegistry,
          maxLength: 60,
          style: style,
          decoration: _decoration(
            label: 'Registro INVIMA',
            hint: 'Ej: INVIMA 2019M-0012345',
          ).copyWith(counterText: ''),
          onChanged: (text) => onSanitaryRegistryChanged(cleanText(text)),
        ),
        if (alreadyExpired) ...[
          const SizedBox(height: 8),
          BrebNotice.warning(
            'Esta fecha ya pasó (${calendarDayLabel(expirationDate!)}): el '
            'lote entra como vencido y no se podrá vender.',
          ),
        ],
      ],
    );
  }
}

/// Dos campos lado a lado; uno debajo del otro si no caben (celular).
class _FieldPair extends StatelessWidget {
  final Widget first;
  final Widget second;
  const _FieldPair({required this.first, required this.second});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 420) {
          return Column(
            children: [first, const SizedBox(height: 10), second],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: first),
            const SizedBox(width: 10),
            Expanded(child: second),
          ],
        );
      },
    );
  }
}
