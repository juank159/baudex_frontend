// lib/features/inventory/presentation/widgets/pharmacy_expiry_widgets.dart
//
// Farmacia: aviso de vencimientos para la pantalla de inventario y lista de
// lotes por vencer (cuarentena) y vencidos. Solo se muestran si el negocio
// es farmacia.
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../../app/core/services/business_profile_service.dart';
import '../../../../app/core/theme/elegant_light_theme.dart';
import '../../../breb/presentation/widgets/breb_ui.dart';
import '../../domain/rules/batch_expiry_rules.dart';
import '../../domain/rules/pharmacy_expiry_rows.dart';
import '../controllers/inventory_batches_controller.dart';
import '../pharmacy_write_off.dart';

String _quantity(double value) => value == value.roundToDouble()
    ? value.toInt().toString()
    : value
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst('.', ',');

String _lots(int count) => count == 1 ? '1 lote' : '$count lotes';

/// Tarjeta de aviso con el conteo, para la pantalla de inventario.
/// En un negocio que no es farmacia no ocupa espacio ni lee nada.
class PharmacyExpiryAlertCard extends StatefulWidget {
  final VoidCallback onOpen;

  /// Para pruebas: controlador ya preparado.
  final InventoryBatchesController? controller;

  const PharmacyExpiryAlertCard({
    super.key,
    required this.onOpen,
    this.controller,
  });

  @override
  State<PharmacyExpiryAlertCard> createState() =>
      _PharmacyExpiryAlertCardState();
}

class _PharmacyExpiryAlertCardState extends State<PharmacyExpiryAlertCard> {
  InventoryBatchesController? _controller;

  @override
  void initState() {
    super.initState();
    if (!BusinessProfileService.isPharmacy) return;
    try {
      _controller =
          widget.controller ?? InventoryBatchesController.pharmacyInstance();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _controller?.loadPharmacyExpiry();
      });
    } catch (_) {
      // Sin el módulo de inventario cargado no se muestra el aviso.
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return const SizedBox.shrink();
    return Obx(() {
      // Se leen primero: un Obx siempre debe observar algo.
      final expired = controller.pharmacyExpiredCount.value;
      final quarantine = controller.pharmacyQuarantineCount.value;
      if (!BusinessProfileService.isPharmacy) return const SizedBox.shrink();
      final days = BusinessProfileService.quarantineDays;
      final clean = expired == 0 && quarantine == 0;
      final gradient = expired > 0
          ? ElegantLightTheme.errorGradient
          : (quarantine > 0
              ? ElegantLightTheme.warningGradient
              : ElegantLightTheme.successGradient);
      final String title;
      if (clean) {
        title = 'Sin lotes vencidos ni por vencer';
      } else if (expired > 0 && quarantine > 0) {
        title = '${_lots(expired)} ${expired == 1 ? 'vencido' : 'vencidos'} y '
            '$quarantine por vencer';
      } else if (expired > 0) {
        title = '${_lots(expired)} ${expired == 1 ? 'vencido' : 'vencidos'}';
      } else {
        title = '${_lots(quarantine)} por vencer';
      }
      final subtitle = clean
          ? 'Ningún lote vence en los próximos $days días.'
          : (expired > 0
              ? 'Lo vencido no se puede vender: hay que darlo de baja.'
              : 'Vencen en $days días o menos. Véndelos primero.');
      return Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const ValueKey('pharmacy-expiry-alert'),
            borderRadius: BorderRadius.circular(16),
            onTap: widget.onOpen,
            child: Ink(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: gradient.colors.first.withValues(alpha: 0.35),
                ),
                boxShadow: ElegantLightTheme.elevatedShadow,
              ),
              child: Row(
                children: [
                  BrebIconBadge(
                    icon: clean
                        ? Icons.verified_outlined
                        : Icons.event_busy_outlined,
                    gradient: gradient,
                    size: 22,
                    glow: false,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Vencimientos',
                          style: TextStyle(
                            color: ElegantLightTheme.textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          title,
                          style: const TextStyle(
                            color: ElegantLightTheme.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: const TextStyle(
                            color: ElegantLightTheme.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.chevron_right,
                    color: ElegantLightTheme.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
}

/// Lista de lotes por vencer (cuarentena) y vencidos, con el botón del
/// reporte de auditoría.
class PharmacyExpiryView extends StatelessWidget {
  final InventoryBatchesController controller;

  /// "Dar de baja" de un lote vencido. Por defecto abre el Ajuste de Stock
  /// que ya existe con el producto y la bodega elegidos.
  final void Function(PharmacyExpiryRow row) onWriteOff;

  const PharmacyExpiryView({
    super.key,
    required this.controller,
    this.onWriteOff = openPharmacyWriteOff,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: ElegantLightTheme.backgroundColor,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 720;
          return SingleChildScrollView(
            padding: EdgeInsets.all(wide ? 24 : 12),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 980),
                child: Obx(() => _content(wide)),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _content(bool wide) {
    final days = controller.pharmacyQuarantineDays;
    final filter = controller.pharmacyFilter.value;
    final rows = controller.pharmacyVisibleRows;
    final loading = controller.pharmacyLoading.value;
    final exporting = controller.pharmacyExporting.value;
    final isExpired = filter == PharmacyExpiryFilter.expired;

    return BrebSectionCard(
      icon: Icons.event_busy_outlined,
      gradient: isExpired
          ? ElegantLightTheme.errorGradient
          : ElegantLightTheme.warningGradient,
      title: 'Vencimientos',
      subtitle: 'Por vencer: lotes que vencen en $days días o menos. '
          'Datos de este equipo; funciona sin internet.',
      children: [
        // Un reloj mal puesto cambia qué se ve vencido: que se note.
        Text(
          'Calculado con la fecha de este equipo: '
          '${calendarDayLabel(controller.pharmacyToday)}',
          key: const ValueKey('pharmacy-today'),
          style: const TextStyle(
            color: ElegantLightTheme.textSecondary,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _FilterButton(
              key: const ValueKey('pharmacy-filter-quarantine'),
              label: 'Por vencer (cuarentena)',
              count: controller.pharmacyQuarantineCount.value,
              color: ElegantLightTheme.warningOrange,
              selected: !isExpired,
              onTap: () =>
                  controller.setPharmacyFilter(PharmacyExpiryFilter.quarantine),
            ),
            _FilterButton(
              key: const ValueKey('pharmacy-filter-expired'),
              label: 'Vencidos',
              count: controller.pharmacyExpiredCount.value,
              color: ElegantLightTheme.errorRed,
              selected: isExpired,
              onTap: () =>
                  controller.setPharmacyFilter(PharmacyExpiryFilter.expired),
            ),
            ElevatedButton.icon(
              key: const ValueKey('pharmacy-audit-export'),
              style: brebPrimaryButtonStyle(),
              onPressed: exporting || loading
                  ? null
                  : () => controller.exportPharmacyAudit(),
              icon: exporting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.download_outlined, size: 18),
              label: Text(
                exporting ? 'Generando…' : 'Reporte de auditoría (Excel)',
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (controller.pharmacyError.value.isNotEmpty) ...[
          BrebNotice.error(controller.pharmacyError.value),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              style: brebSecondaryButtonStyle(),
              onPressed: controller.loadPharmacyExpiry,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Intentar de nuevo'),
            ),
          ),
        ] else if (loading && controller.pharmacyRows.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(
                    color: ElegantLightTheme.primaryBlue,
                  ),
                  SizedBox(height: 12),
                  Text(
                    'Leyendo los lotes de este equipo…',
                    style: TextStyle(color: ElegantLightTheme.textSecondary),
                  ),
                ],
              ),
            ),
          )
        else if (rows.isEmpty)
          BrebEmptyState(
            icon: Icons.verified_outlined,
            message: isExpired
                ? 'No hay lotes vencidos con existencias.'
                : 'Ningún lote vence en los próximos $days días.',
          )
        else ...[
          if (isExpired) ...[
            const BrebNotice.warning(
              'Estos lotes ya no se pueden vender. Dalos de baja para que '
              'salgan del inventario; lo hace el administrador.',
            ),
            const SizedBox(height: 10),
          ] else ...[
            const BrebNotice.info(
              'Véndelos primero; la caja los ofrece de primeros. Si no '
              'alcanzas, pregúntale al proveedor si te los recibe de vuelta.',
            ),
            const SizedBox(height: 10),
          ],
          for (final row in rows)
            _ExpiryRowTile(
              row: row,
              today: controller.pharmacyToday,
              expired: isExpired,
              onWriteOff: isExpired ? () => onWriteOff(row) : null,
            ),
        ],
      ],
    );
  }
}

class _FilterButton extends StatelessWidget {
  final String label;
  final int count;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  const _FilterButton({
    super.key,
    required this.label,
    required this.count,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.12) : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? color
                  : ElegantLightTheme.textTertiary.withValues(alpha: 0.5),
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: selected
                      ? ElegantLightTheme.textPrimary
                      : ElegantLightTheme.textSecondary,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  fontSize: 14,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$count',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExpiryRowTile extends StatelessWidget {
  final PharmacyExpiryRow row;
  final DateTime today;
  final bool expired;
  final VoidCallback? onWriteOff;

  const _ExpiryRowTile({
    required this.row,
    required this.today,
    required this.expired,
    this.onWriteOff,
  });

  @override
  Widget build(BuildContext context) {
    final color =
        expired ? ElegantLightTheme.errorRed : ElegantLightTheme.warningOrange;
    final details = [
      'Lote ${row.lotLabel}',
      if (row.expirationDate != null)
        'Vence ${calendarDayLabel(row.expirationDate!)}',
      '${_quantity(row.currentQuantity)} '
          '${row.currentQuantity == 1 ? 'unidad' : 'unidades'}',
      if (row.supplierName != null) row.supplierName!,
    ].join(' · ');
    final chip = BrebChip(
      label: expiryDaysLabel(row.expirationDate, today),
      color: color,
    );
    return BrebRowTile(
      leading: BrebIconBadge(
        icon: expired ? Icons.dangerous_outlined : Icons.schedule,
        gradient: expired
            ? ElegantLightTheme.errorGradient
            : ElegantLightTheme.warningGradient,
        size: 18,
        glow: false,
      ),
      title: row.productName,
      subtitle: details,
      trailing: onWriteOff == null
          ? chip
          : Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                chip,
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  key: ValueKey('pharmacy-write-off-${row.batchId}'),
                  style: brebSecondaryButtonStyle(
                    color: ElegantLightTheme.errorRed,
                  ).copyWith(
                    visualDensity: VisualDensity.compact,
                    padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                  ),
                  onPressed: onWriteOff,
                  icon: const Icon(Icons.remove_circle_outline, size: 16),
                  label: const Text('Dar de baja'),
                ),
              ],
            ),
    );
  }
}
