// lib/features/inventory/presentation/screens/pharmacy_expiry_screen.dart
import 'package:flutter/material.dart';

import '../../../../app/ui/layouts/main_layout.dart';
import '../controllers/inventory_batches_controller.dart';
import '../widgets/pharmacy_expiry_widgets.dart';

/// Farmacia: lotes por vencer (cuarentena) y vencidos de todo el negocio.
class PharmacyExpiryScreen extends StatefulWidget {
  const PharmacyExpiryScreen({super.key});

  @override
  State<PharmacyExpiryScreen> createState() => _PharmacyExpiryScreenState();
}

class _PharmacyExpiryScreenState extends State<PharmacyExpiryScreen> {
  late final InventoryBatchesController controller =
      InventoryBatchesController.pharmacyInstance();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      controller.loadPharmacyExpiry();
    });
  }

  @override
  Widget build(BuildContext context) {
    return MainLayout(
      title: 'Vencimientos',
      showBackButton: true,
      body: SafeArea(child: PharmacyExpiryView(controller: controller)),
    );
  }
}
