// lib/features/products/presentation/widgets/pharmacy_product_fields.dart
//
// Campos de farmacia del formulario de producto: registro INVIMA y si el
// producto maneja vencimiento. Solo se muestran si el negocio es farmacia.
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../../app/core/services/business_profile_service.dart';
import '../../../../app/core/theme/elegant_light_theme.dart';
import '../../../breb/presentation/widgets/breb_ui.dart';

class PharmacyProductFields extends StatelessWidget {
  final RxBool tracksExpiry;
  final TextEditingController sanitaryRegistryController;

  const PharmacyProductFields({
    super.key,
    required this.tracksExpiry,
    required this.sanitaryRegistryController,
  });

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // Se lee primero: un Obx siempre debe observar algo, también cuando
      // el servicio de perfil no está registrado.
      final tracks = tracksExpiry.value;
      if (!BusinessProfileService.isPharmacy) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: ElegantLightTheme.surfaceColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: ElegantLightTheme.primaryBlue.withValues(alpha: 0.25),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  BrebIconBadge(
                    icon: Icons.medication_outlined,
                    size: 16,
                    glow: false,
                  ),
                  SizedBox(width: 10),
                  Text(
                    'Farmacia',
                    style: TextStyle(
                      color: ElegantLightTheme.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('product-sanitary-registry'),
                controller: sanitaryRegistryController,
                maxLength: 60,
                decoration: brebInputDecoration(
                  label: 'Registro INVIMA',
                  hint: 'Ej: INVIMA 2019M-0012345',
                  helper: 'Se propone al recibir la mercancía.',
                  icon: Icons.verified_outlined,
                ).copyWith(counterText: '', fillColor: Colors.white),
              ),
              const SizedBox(height: 8),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  key: const ValueKey('product-tracks-expiry'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => tracksExpiry.value = !tracks,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Este producto tiene fecha de vencimiento',
                                style: TextStyle(
                                  color: ElegantLightTheme.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                tracks
                                    ? 'Al recibirlo se pedirá el lote y la '
                                        'fecha de vencimiento.'
                                    : 'Al recibirlo no se exigirá lote ni '
                                        'vencimiento.',
                                style: const TextStyle(
                                  color: ElegantLightTheme.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: tracks,
                          activeThumbColor: Colors.white,
                          activeTrackColor: ElegantLightTheme.primaryBlue,
                          onChanged: (value) => tracksExpiry.value = value,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}
