// lib/features/dashboard/presentation/widgets/stock_alerts_strip.dart
//
// Tablero: avisos de "Stock bajo" (todos los negocios) y "Vencimientos"
// (solo farmacia). Cada aviso lleva a su pantalla: Productos con el filtro
// de stock bajo puesto, o la lista de vencimientos.
//
// Solo aparece cuando hay algo que atender (conteo > 0).
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../../app/config/routes/app_routes.dart';
import '../../../../app/core/services/business_profile_service.dart';
import '../../../../app/core/theme/elegant_light_theme.dart';
import '../../../breb/presentation/widgets/breb_ui.dart';
import '../../../inventory/presentation/controllers/pharmacy_expiry_counter.dart';
import '../controllers/dashboard_controller.dart';

/// Texto del aviso de stock bajo.
String lowStockAlertTitle(int count) => count == 1
    ? '1 producto con stock bajo'
    : '$count productos con stock bajo';

/// Texto del aviso de vencimientos.
String expiryAlertTitle(int expired, int quarantine) {
  final parts = <String>[
    if (expired > 0) '$expired ${expired == 1 ? 'lote vencido' : 'lotes vencidos'}',
    if (quarantine > 0) '$quarantine por vencer',
  ];
  return parts.join(' y ');
}

/// Vista pura (sin controladores): para el tablero y para las pruebas.
class StockAlertsStrip extends StatelessWidget {
  final int lowStockCount;

  /// `null` = no es farmacia (no se muestra el aviso de vencimientos).
  final ({int expired, int quarantine})? expiry;
  final VoidCallback onOpenLowStock;
  final VoidCallback onOpenExpiry;

  const StockAlertsStrip({
    super.key,
    required this.lowStockCount,
    required this.onOpenLowStock,
    required this.onOpenExpiry,
    this.expiry,
  });

  @override
  Widget build(BuildContext context) {
    final tiles = <Widget>[
      if (lowStockCount > 0)
        _AlertTile(
          key: const ValueKey('dashboard-low-stock-alert'),
          label: 'Stock bajo',
          title: lowStockAlertTitle(lowStockCount),
          subtitle: 'Están en su mínimo o por debajo. Toca para verlos.',
          icon: Icons.inventory_2_outlined,
          gradient: ElegantLightTheme.warningGradient,
          count: lowStockCount,
          onTap: onOpenLowStock,
        ),
      if (expiry != null && (expiry!.expired + expiry!.quarantine) > 0)
        _AlertTile(
          key: const ValueKey('dashboard-expiry-alert'),
          label: 'Vencimientos',
          title: expiryAlertTitle(expiry!.expired, expiry!.quarantine),
          subtitle: expiry!.expired > 0
              ? 'Lo vencido no se puede vender: hay que darlo de baja.'
              : 'Véndelos primero.',
          icon: Icons.event_busy_outlined,
          gradient: expiry!.expired > 0
              ? ElegantLightTheme.errorGradient
              : ElegantLightTheme.warningGradient,
          count: expiry!.expired + expiry!.quarantine,
          onTap: onOpenExpiry,
        ),
    ];
    if (tiles.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: LayoutBuilder(builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720 && tiles.length > 1;
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < tiles.length; i++) ...[
                if (i > 0) const SizedBox(width: 16),
                Expanded(child: tiles[i]),
              ],
            ],
          );
        }
        return Column(
          children: [
            for (var i = 0; i < tiles.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              tiles[i],
            ],
          ],
        );
      }),
    );
  }
}

class _AlertTile extends StatelessWidget {
  final String label;
  final String title;
  final String subtitle;
  final IconData icon;
  final LinearGradient gradient;
  final int count;
  final VoidCallback onTap;

  const _AlertTile({
    super.key,
    required this.label,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.gradient,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = gradient.colors.first;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        hoverColor: accent.withValues(alpha: 0.06),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
            boxShadow: ElegantLightTheme.elevatedShadow,
          ),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  BrebIconBadge(
                    icon: icon,
                    gradient: gradient,
                    size: 22,
                    glow: false,
                  ),
                  Positioned(
                    right: -6,
                    top: -6,
                    child: Container(
                      constraints:
                          const BoxConstraints(minWidth: 20, minHeight: 20),
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      decoration: BoxDecoration(
                        color: ElegantLightTheme.errorRed,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white, width: 1.5),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        count > 99 ? '99+' : '$count',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        color: ElegantLightTheme.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: ElegantLightTheme.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: ElegantLightTheme.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right_rounded, color: accent),
            ],
          ),
        ),
      ),
    );
  }
}

/// Versión conectada para el tablero.
class DashboardStockAlerts extends StatefulWidget {
  const DashboardStockAlerts({super.key});

  @override
  State<DashboardStockAlerts> createState() => _DashboardStockAlertsState();
}

class _DashboardStockAlertsState extends State<DashboardStockAlerts> {
  PharmacyExpiryCounter? _expiry;

  @override
  void initState() {
    super.initState();
    if (BusinessProfileService.isPharmacy) {
      try {
        _expiry = PharmacyExpiryCounter.instance();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _expiry?.refreshCounts();
        });
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<DashboardController>()) {
      return const SizedBox.shrink();
    }
    final controller = Get.find<DashboardController>();
    return Obx(() {
      final low = controller.lowStockProducts;
      final counter = _expiry;
      final expired = counter?.expired.value ?? 0;
      final quarantine = counter?.quarantine.value ?? 0;
      final pharmacy = counter != null && BusinessProfileService.isPharmacy;
      return StockAlertsStrip(
        lowStockCount: low,
        expiry: pharmacy ? (expired: expired, quarantine: quarantine) : null,
        onOpenLowStock: () => Get.toNamed(AppRoutes.productsLowStock),
        onOpenExpiry: () => Get.toNamed(AppRoutes.inventoryExpiry),
      );
    });
  }
}
