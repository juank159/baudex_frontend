// ignore_for_file: must_call_super
// test/helpers/receipt_capture.dart
//
// Saca los bytes reales que el controlador de impresión manda a la
// impresora, sin impresora: por red (a un puerto local de mentira) y por
// USB (los bytes que se generarían). Sirve para las pruebas golden de 80 mm
// y para las del recibo de 58 mm.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:baudex_desktop/app/core/printing/receipt_line.dart';
import 'package:baudex_desktop/app/data/local/app_data_location.dart';
import 'package:baudex_desktop/features/cash_register/domain/entities/cash_register.dart';
import 'package:baudex_desktop/features/cash_register/domain/services/cash_register_receipt.dart';
import 'package:baudex_desktop/features/invoices/domain/entities/invoice.dart';
import 'package:baudex_desktop/features/invoices/presentation/controllers/thermal_printer_controller.dart';
import 'package:baudex_desktop/features/settings/domain/entities/organization.dart';
import 'package:baudex_desktop/features/settings/domain/repositories/organization_repository.dart';
import 'package:baudex_desktop/features/settings/domain/entities/printer_settings.dart';
import 'package:baudex_desktop/features/settings/presentation/controllers/organization_controller.dart';
import 'package:get/get.dart';

/// OrganizationController de mentira: solo entrega el negocio.
class FakeOrganizationController extends OrganizationController {
  FakeOrganizationController(this.org) : super(_NoRepository());
  final Organization? org;

  @override
  Organization? get currentOrganization => org;

  // Sin cargas ni sincronización: solo entrega el negocio.
  @override
  void onInit() {}
  @override
  void onReady() {}
  @override
  void onClose() {}
}

class _NoRepository implements OrganizationRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// La hora de impresión cambia en cada tiquete: se deja fija para comparar.
final _printedAt = RegExp(r'Impreso: \d\d/\d\d/\d{4} \d\d:\d\d:\d\d');

Uint8List normalizePrintedAt(List<int> bytes) {
  final text = String.fromCharCodes(bytes);
  return Uint8List.fromList(
    text.replaceAll(_printedAt, 'Impreso: 14/12/2026 11:29:41').codeUnits,
  );
}

String toHex(List<int> bytes) {
  final out = StringBuffer();
  for (var i = 0; i < bytes.length; i++) {
    out.write(bytes[i].toRadixString(16).padLeft(2, '0'));
    out.write((i + 1) % 32 == 0 ? '\n' : ' ');
  }
  return '${out.toString().trimRight()}\n';
}

/// Impresora de red de mentira en un puerto local.
class FakeNetworkPrinter {
  late ServerSocket _server;
  final _jobs = <Uint8List>[];
  final _arrived = StreamController<void>.broadcast();

  int get port => _server.port;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((client) {
      final data = BytesBuilder();
      client.listen(
        data.add,
        onDone: () {
          _jobs.add(data.toBytes());
          _arrived.add(null);
          client.destroy();
        },
        onError: (_) {},
      );
    });
  }

  Future<Uint8List> next() async {
    while (_jobs.isEmpty) {
      await _arrived.stream.first.timeout(const Duration(seconds: 5));
    }
    return _jobs.removeAt(0);
  }

  Future<void> stop() async {
    await _server.close();
    await _arrived.close();
  }
}

PrinterSettings printerFor({
  required PaperSize paper,
  required PrinterConnectionType type,
  int port = 9100,
}) =>
    PrinterSettings(
      id: 'p-${paper.name}-${type.name}',
      name: 'Caja',
      connectionType: type,
      ipAddress: type == PrinterConnectionType.network ? '127.0.0.1' : null,
      port: type == PrinterConnectionType.network ? port : null,
      usbPath: type == PrinterConnectionType.usb ? 'POS-58' : null,
      paperSize: paper,
      autoCut: true,
      isDefault: true,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

/// Prepara GetX con el negocio y un directorio de datos temporal (sin
/// tocar los datos reales de la app). Devuelve el controlador.
Future<ThermalPrinterController> setUpPrinterController(
  Organization? org,
  Directory dataDir,
) async {
  Get.testMode = true;
  AppDataLocation.debugOverride(dataDir.path);
  Get.put<OrganizationController>(FakeOrganizationController(org));
  return Get.put(ThermalPrinterController());
}

/// Bytes de la factura por red (lo que llega a la impresora).
Future<Uint8List> captureNetworkInvoice(
  ThermalPrinterController controller,
  FakeNetworkPrinter printer,
  PaperSize paper,
  Invoice invoice,
) async {
  await controller.setTempPrinterConfig(printerFor(
    paper: paper,
    type: PrinterConnectionType.network,
    port: printer.port,
  ));
  final ok = await controller.printInvoice(invoice);
  if (!ok) throw StateError('no imprimió: ${controller.lastError}');
  return normalizePrintedAt(await printer.next());
}

/// Bytes de la factura por USB (lo que se mandaría a la impresora).
Future<Uint8List> captureUsbInvoice(
  ThermalPrinterController controller,
  PaperSize paper,
  Invoice invoice,
) async {
  await controller.setTempPrinterConfig(
      printerFor(paper: paper, type: PrinterConnectionType.usb));
  return normalizePrintedAt(await controller.debugUsbInvoiceBytes(invoice));
}

/// Bytes de un recibo genérico (cierre de caja) por red.
Future<Uint8List> captureNetworkReceiptLines(
  ThermalPrinterController controller,
  FakeNetworkPrinter printer,
  PaperSize paper,
  List<ReceiptLine> lines,
) async {
  await controller.setTempPrinterConfig(printerFor(
    paper: paper,
    type: PrinterConnectionType.network,
    port: printer.port,
  ));
  final ok = await controller.printReceiptLines('Cierre de caja', lines);
  if (!ok) throw StateError('no imprimió: ${controller.lastError}');
  return await printer.next();
}

const cashSummaryFixture = CashRegisterSummary(
  cashSales: 150000,
  cashSalesCount: 7,
  cashExpenses: 20000,
  cashExpensesCount: 1,
  cashFromSales: 120000,
  cashFromSalesCount: 5,
  cashFromCreditPayments: 30000,
  cashFromCreditPaymentsCount: 2,
  otherMethods: [
    OtherMethodTotal(method: 'breb', label: 'Bre-B · Nequi tienda', total: 39999, count: 2),
    OtherMethodTotal(method: 'bank_transfer', label: 'Bancolombia', total: 50000, count: 1),
    OtherMethodTotal(method: 'credit_card', label: 'credit_card', total: 10000, count: 1),
  ],
  otherMethodsTotal: 99999,
  otherMethodsCount: 4,
  totalCollected: 249999,
  creditSalesTotal: 45000,
  creditSalesCount: 1,
  brebTotal: 39999,
  brebCount: 2,
  brebAdjustmentsTotal: 1,
  brebAdjustmentsCount: 1,
);

/// Cierre de caja de prueba (con faltante, notas, otros medios y Bre-B).
List<ReceiptLine> cashCloseReceiptFixture() {
  final register = CashRegister(
    id: 'c1',
    status: CashRegisterStatus.closed,
    openingAmount: 100000,
    closingExpectedAmount: 230000,
    closingActualAmount: 1225000,
    closingDifference: 995000,
    closingSummary: cashSummaryFixture,
    openedAt: DateTime(2026, 11, 12, 7, 0),
    openedById: 'u1',
    openedByName: 'María Fernanda Peña Gutiérrez',
    closedAt: DateTime(2026, 11, 12, 19, 30),
    closedByName: 'María Fernanda Peña Gutiérrez',
    closingNotes:
        'Se entregó la base a la dueña y quedó pendiente el recibo de la luz de diciembre',
    organizationId: 'o1',
    createdAt: DateTime(2026, 11, 12, 7, 0),
    updatedAt: DateTime(2026, 11, 12, 7, 0),
  );
  return buildCashRegisterReceipt(
    register: register,
    businessName: 'Papelería y Miscelánea La Ñapa',
    printedAt: DateTime(2026, 11, 12, 19, 31),
  );
}
