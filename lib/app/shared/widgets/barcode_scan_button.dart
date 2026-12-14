// lib/app/shared/widgets/barcode_scan_button.dart
//
// Lector de códigos de barras con la cámara: el mismo botón y la misma
// pantalla de escaneo para la factura y para la orden de compra.
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/elegant_light_theme.dart';
import '../../core/utils/responsive.dart';
import '../screens/barcode_scanner_screen.dart';

/// ¿Se ofrece la cámara para leer códigos? Solo en pantallas de celular o
/// tableta (en escritorio se usa el lector USB, que escribe en la caja).
bool canScanWithCamera(BuildContext context) =>
    context.isMobile || Responsive.isTablet(context);

/// Abre la pantalla de escaneo y devuelve el código leído (o `null` si se
/// cerró sin leer nada).
Future<String?> scanBarcodeWithCamera() async {
  final code = await Get.to<String>(() => const BarcodeScannerScreen());
  final trimmed = code?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

/// Botón del lector (va dentro de la caja de búsqueda, a la derecha).
/// Con [onTap] en `null` se ve pero no hace nada (escritorio).
class BarcodeScanButton extends StatelessWidget {
  const BarcodeScanButton({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              gradient: ElegantLightTheme.primaryGradient,
              borderRadius: BorderRadius.circular(10),
              boxShadow: ElegantLightTheme.glowShadow,
            ),
            child: const Icon(
              Icons.qr_code_scanner,
              color: Colors.white,
              size: 20,
            ),
          ),
        ),
      ),
    );
  }
}
