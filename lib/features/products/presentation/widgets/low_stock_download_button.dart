// lib/features/products/presentation/widgets/low_stock_download_button.dart
//
// Botón "Descargar stock bajo" de la barra de Productos: abre un menú con
// PDF y Excel. Va junto al ícono de advertencia de stock bajo.
import 'package:flutter/material.dart';

import '../../../../app/core/theme/elegant_light_theme.dart';

class LowStockDownloadButton extends StatelessWidget {
  /// `pdf == true` → PDF; `false` → Excel.
  final void Function(bool pdf) onSelected;
  final bool busy;

  const LowStockDownloadButton({
    super.key,
    required this.onSelected,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 14),
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
          ),
        ),
      );
    }
    return PopupMenuButton<bool>(
      key: const Key('lowStockDownloadButton'),
      tooltip: 'Descargar stock bajo',
      icon: const Icon(Icons.file_download_outlined, color: Colors.white),
      color: ElegantLightTheme.surfaceColor,
      elevation: 6,
      offset: const Offset(0, 44),
      constraints: const BoxConstraints(minWidth: 240, maxWidth: 300),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: onSelected,
      itemBuilder:
          (context) => [
            PopupMenuItem<bool>(
              enabled: false,
              height: 34,
              child: Text(
                'Descargar stock bajo',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: ElegantLightTheme.textSecondary,
                ),
              ),
            ),
            PopupMenuItem<bool>(
              key: const Key('lowStockDownloadPdf'),
              value: true,
              child: _item(
                icon: Icons.picture_as_pdf_outlined,
                gradient: ElegantLightTheme.errorGradient,
                title: 'PDF',
                subtitle: 'Para imprimir o enviar',
              ),
            ),
            PopupMenuItem<bool>(
              key: const Key('lowStockDownloadExcel'),
              value: false,
              child: _item(
                icon: Icons.table_chart_outlined,
                gradient: ElegantLightTheme.successGradient,
                title: 'Excel',
                subtitle: 'Para hacer el pedido',
              ),
            ),
          ],
    );
  }

  Widget _item({
    required IconData icon,
    required LinearGradient gradient,
    required String title,
    required String subtitle,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: ElegantLightTheme.textPrimary,
                ),
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: ElegantLightTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
