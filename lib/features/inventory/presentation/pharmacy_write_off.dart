// lib/features/inventory/presentation/pharmacy_write_off.dart
//
// Farmacia, "Dar de baja" de un lote vencido: abre el Ajuste de Stock que ya
// existe con el producto y la bodega del lote ya elegidos. No es un flujo
// nuevo: el ajuste, su permiso (solo el administrador; a los demás esa
// pantalla les muestra su aviso) y su envío son los de siempre.
import 'package:get/get.dart';

import '../../../app/config/routes/app_routes.dart';
import '../../../app/core/theme/futuristic_notifications.dart';
import '../domain/rules/pharmacy_expiry_rows.dart';
import 'controllers/inventory_adjustments_controller.dart';

void openPharmacyWriteOff(PharmacyExpiryRow row) {
  // Un lote que aún no subió no existe en el servidor: darlo de baja "por
  // lote" no se podría cumplir. Se avisa y no se abre el ajuste.
  if (!isServerBatchId(row.batchId)) {
    FuturisticNotifications.showWarning(
      'Lote sin sincronizar',
      kWriteOffUnsyncedBatchMessage,
    );
    return;
  }
  final arguments = pharmacyWriteOffArguments(row);
  // Si el controlador del ajuste ya estaba creado (se entró antes a
  // inventario), su `onInit` no vuelve a correr: se le pasa aquí.
  final existing = Get.isRegistered<InventoryAdjustmentsController>()
      ? Get.find<InventoryAdjustmentsController>()
      : null;
  Get.toNamed(AppRoutes.inventoryAdjustmentsCreate, arguments: arguments);
  existing?.applyPreselection(arguments);
}
