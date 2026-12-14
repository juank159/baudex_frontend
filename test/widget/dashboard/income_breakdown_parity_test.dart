// El bloque "De dónde viene tu dinero" (1.0.35) debe mostrar exactamente las
// mismas cifras y etiquetas que antes (4e9f21a), en escritorio 1280/1920 y
// celular 360, con cifras grandes, negativas, notas de crédito y muchos
// medios de pago. Además, la versión nueva no puede desbordar.
import 'package:baudex_desktop/features/dashboard/domain/entities/dashboard_stats.dart';
import 'package:baudex_desktop/features/dashboard/presentation/widgets/income_breakdown_widget.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../../fixtures/dashboard_fixtures.dart';
import 'income_breakdown_antes.dart';

DashboardStats _stats({
  required IncomeTypeBreakdown income,
  required List<PaymentMethodStats> methods,
  double collected = 0,
  double creditNotes = 0,
  int creditNotesCount = 0,
  double net = 0,
}) =>
    DashboardStats(
      sales: DashboardFixtures.createSalesStatsModel(),
      invoices: DashboardFixtures.createInvoiceStatsModel(),
      products: DashboardFixtures.createProductStatsModel(),
      customers: DashboardFixtures.createCustomerStatsModel(),
      expenses: DashboardFixtures.createExpenseStatsModel(),
      profitability: DashboardFixtures.createProfitabilityStatsModel(),
      paymentMethodsBreakdown: methods,
      incomeTypeBreakdown: income,
      totalCollected: collected,
      creditNotesTotal: creditNotes,
      creditNotesCount: creditNotesCount,
      netRevenue: net,
    );

final _cases = <String, DashboardStats>{
  'normal (fixtures)': _stats(
    income: DashboardFixtures.createIncomeTypeBreakdown(),
    methods: DashboardFixtures.createPaymentMethodsBreakdown(),
  ),
  'cifras enormes + NC + cobrado distinto': _stats(
    income: const IncomeTypeBreakdown(
      invoices: 9876543210987,
      newInvoices: 8765432109876,
      paymentsOnOldInvoices: 1111111101111,
      credits: 123456789012,
      total: 9999999999999,
    ),
    methods: const [
      PaymentMethodStats(
          method: 'Efectivo', count: 123456, totalAmount: 4567890123456, percentage: 45.67),
      PaymentMethodStats(
          method: 'Transferencia Bancolombia Ahorros Empresarial',
          count: 98765,
          totalAmount: 3210987654321,
          percentage: 32.1),
      PaymentMethodStats(
          method: 'Tarjeta de crédito', count: 4321, totalAmount: 987654321098, percentage: 9.88),
      PaymentMethodStats(method: 'Bre-B', count: 1, totalAmount: 0.5, percentage: 0.01),
      PaymentMethodStats(method: 'credit', count: 77, totalAmount: 765432109876, percentage: 7.65),
      PaymentMethodStats(method: 'Nequi', count: 12, totalAmount: 437890123456, percentage: 4.38),
    ],
    collected: 7777777777777,
    creditNotes: 123456789012,
    creditNotesCount: 9999,
    net: 7654320988765,
  ),
  'ingreso real negativo': _stats(
    income: const IncomeTypeBreakdown(
      invoices: 100000, newInvoices: 100000, paymentsOnOldInvoices: 0, credits: 0, total: 100000),
    methods: const [
      PaymentMethodStats(method: 'Efectivo', count: 1, totalAmount: 100000, percentage: 100),
    ],
    collected: 50000,
    creditNotes: 250000000,
    creditNotesCount: 3,
    net: -249950000,
  ),
  'vacío': _stats(
    income: const IncomeTypeBreakdown(
      invoices: 0, newInvoices: 0, paymentsOnOldInvoices: 0, credits: 0, total: 0),
    methods: const [],
  ),
};

final _out = Platform.environment['BAUDEX_VISUAL_OUT'];
const _fonts = '/opt/homebrew/share/flutter/bin/cache/artifacts/material_fonts';

Future<(List<String>, List<String>)> _render(
    WidgetTester tester, Widget w, double width, {String? shot}) async {
  tester.view.physicalSize = Size(width, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final errors = <String>[];
  final prev = FlutterError.onError;
  FlutterError.onError = (d) {
    final where = RegExp(r'income_breakdown_\w+\.dart:(\d+)')
        .firstMatch(d.toString());
    errors.add('${d.exceptionAsString().split('\n').first}'
        '${where == null ? '' : ' (línea ${where.group(1)})'}');
  };
  final key = GlobalKey();
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: SingleChildScrollView(
        child: RepaintBoundary(
          key: key,
          child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: w),
        ),
      ),
    ),
  ));
  await tester.pump();
  if (_out != null && shot != null) {
    await tester.runAsync(() async {
      final b = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: 1);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$shot.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(data!.buffer.asUint8List());
    });
  }
  FlutterError.onError = prev;
  final texts = <String>[
    for (final t in tester.widgetList<Text>(find.byType(Text)))
      t.data ?? t.textSpan?.toPlainText() ?? '',
    for (final t in tester.widgetList<Tooltip>(find.byType(Tooltip)))
      'tooltip:${t.message}',
  ];
  return (texts, errors);
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('es_CO');
    // Fuentes reales (si están): con la fuente de prueba cada letra mide lo
    // mismo que su tamaño y los anchos no se parecen a los de la app.
    if (Directory(_fonts).existsSync()) {
      Future<void> load(String family, List<String> files) async {
        final loader = FontLoader(family);
        for (final f in files) {
          final bytes = File('$_fonts/$f').readAsBytesSync();
          loader.addFont(Future.value(ByteData.view(bytes.buffer)));
        }
        await loader.load();
      }

      await load('Roboto',
          ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'Roboto-Black.ttf']);
      await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
    }
  });

  for (final width in [1280.0, 1920.0, 360.0]) {
    for (final entry in _cases.entries) {
      testWidgets('${width.toInt()} px, ${entry.key}: mismas cifras y etiquetas, sin desbordes',
          (tester) async {
        final name = '${width.toInt()}_${entry.key.replaceAll(RegExp(r'[^a-z0-9]+'), '_')}';
        final (before, errorsBefore) = await _render(
            tester, IncomeBreakdownWidgetAntes(stats: entry.value), width,
            shot: '${name}_antes');
        final (after, errorsAfter) = await _render(
            tester, IncomeBreakdownWidget(stats: entry.value), width,
            shot: '${name}_ahora');
        // ignore: avoid_print
        if (errorsBefore.isNotEmpty || errorsAfter.isNotEmpty) {
          // ignore: avoid_print
          print('[$name] antes: $errorsBefore\n[$name] ahora: $errorsAfter');
        }

        expect(after, before, reason: 'cambió el texto mostrado');
        expect(errorsAfter, isEmpty, reason: 'la versión nueva desborda');

        // Ninguna cifra queda tan reducida que no se lea (FittedBox).
        for (final box in tester.renderObjectList<RenderFittedBox>(find.byType(FittedBox))) {
          final child = box.child;
          if (child == null || !child.hasSize || child.size.width == 0) continue;
          final scale = box.size.width / child.size.width;
          expect(scale, greaterThanOrEqualTo(0.5),
              reason: 'cifra reducida a ${(scale * 100).round()} % en ${width.toInt()} px');
        }
      });
    }
  }
}
