// Lo que se ve cuando un widget falla al construirse (en la app instalada
// antes era una zona gris sin texto).
import 'package:baudex_desktop/app/core/errors/app_error_log.dart';
import 'package:baudex_desktop/app/ui/components/errors/screen_error_view.dart';
import 'package:baudex_desktop/features/diagnostics/presentation/screens/sync_diagnostic_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _Boom extends StatelessWidget {
  const _Boom();
  @override
  Widget build(BuildContext context) =>
      throw StateError('dato viejo sin campo "estado"');
}

FlutterErrorDetails _details() => FlutterErrorDetails(
      exception: Exception('Null check operator used on a null value\nmás líneas'),
      stack: StackTrace.current,
      library: 'widgets library',
    );

void main() {
  late List<String> sent;
  late ErrorWidgetBuilder original;

  setUp(() {
    Get.testMode = true;
    original = ErrorWidget.builder;
    sent = [];
    AppErrorLog.instance
      ..clear()
      ..sender = (e, st, where, summary) => sent.add('$where|$summary');
  });

  tearDown(() {
    ErrorWidget.builder = original;
    Get.reset();
  });

  Future<void> size(WidgetTester tester, double w, double h) async {
    tester.view.physicalSize = Size(w, h);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  test('el tamaño depende del espacio que dejó el widget que falló', () {
    expect(screenErrorSizeFor(const BoxConstraints(maxWidth: 20, maxHeight: 20)),
        ScreenErrorSize.tiny);
    expect(screenErrorSizeFor(const BoxConstraints(maxWidth: 400, maxHeight: 40)),
        ScreenErrorSize.tiny);
    expect(screenErrorSizeFor(const BoxConstraints(maxWidth: 360, maxHeight: 80)),
        ScreenErrorSize.compact);
    expect(screenErrorSizeFor(const BoxConstraints(maxWidth: 250)),
        ScreenErrorSize.compact);
    expect(screenErrorSizeFor(const BoxConstraints(maxWidth: 360, maxHeight: 780)),
        ScreenErrorSize.full);
    expect(screenErrorSizeFor(const BoxConstraints(maxWidth: 1280)),
        ScreenErrorSize.full);
  });

  test('reporte: pantalla, error de una línea y pila', () {
    final text = screenErrorReport(_details(),
        route: '/dashboard', at: DateTime(2026, 12, 14, 9, 30));
    expect(text, contains('Pantalla: /dashboard'));
    expect(text, contains('Error: Null check operator used on a null value'));
    expect(text, isNot(contains('Exception:')));
    expect(text, isNot(contains('más líneas')));
    expect(text, contains('Pila:'));
  });

  for (final (label, w, h) in [('celular', 360.0, 780.0), ('escritorio', 1280.0, 720.0)]) {
    testWidgets('pantalla entera ($label): título, detalle y botones, sin desbordes',
        (tester) async {
      await size(tester, w, h);
      await tester.pumpWidget(GetMaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: buildScreenErrorWidget(_details())),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('screenErrorFull')), findsOneWidget);
      expect(find.text(ScreenErrorView.title), findsOneWidget);
      expect(find.text('Null check operator used on a null value'), findsOneWidget);
      expect(find.text('Copiar reporte'), findsOneWidget);
      expect(find.text('Volver al inicio'), findsOneWidget);
      // Queda en Diagnóstico y sale a la central de errores.
      expect(AppErrorLog.instance.entries, hasLength(1));
      expect(sent, hasLength(1));
    });
  }

  testWidgets('copiar reporte pone el texto en el portapapeles', (tester) async {
    await size(tester, 360, 780);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(body: buildScreenErrorWidget(_details())),
    ));
    await tester.tap(find.byKey(const Key('screenErrorCopy')));
    await tester.pump();
    expect(copied, contains('Baudex: algo falló al mostrar una pantalla'));
    expect(find.text('Reporte copiado'), findsOneWidget);
  });

  testWidgets('volver al inicio abre el arranque, que decide login o tablero',
      (tester) async {
    await size(tester, 360, 780);
    await tester.pumpWidget(GetMaterialApp(
      initialRoute: '/roto',
      getPages: [
        GetPage(name: '/roto', page: () => Scaffold(body: buildScreenErrorWidget(_details()))),
        GetPage(name: '/splash', page: () => const Scaffold(body: Text('arranque'))),
      ],
    ));
    await tester.tap(find.byKey(const Key('screenErrorRestart')));
    await tester.pumpAndSettle();
    expect(find.text('arranque'), findsOneWidget);
  });

  for (final (label, box) in [
    ('compacta 300x60', const Size(300, 60)),
    ('compacta angosta 200x300', const Size(200, 300)),
    ('mínima 24x24', const Size(24, 24)),
  ]) {
    testWidgets('zona pequeña: versión $label sin desbordar', (tester) async {
      await size(tester, 360, 780);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
                width: box.width,
                height: box.height,
                child: buildScreenErrorWidget(_details())),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('screenErrorFull')), findsNothing);
    });
  }

  testWidgets('dentro de una fila, una lista o un IntrinsicHeight no vuelve a fallar',
      (tester) async {
    await size(tester, 360, 780);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            SizedBox(height: 56, child: Row(children: [buildScreenErrorWidget(_details())])),
            IntrinsicHeight(child: Row(children: [
              Expanded(child: buildScreenErrorWidget(_details())),
            ])),
            buildScreenErrorWidget(_details()),
          ],
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('screenErrorCompact')), findsOneWidget);
    expect(find.byKey(const Key('screenErrorFull')), findsOneWidget);
  });

  testWidgets('un widget que lanza al construirse muestra el aviso, no gris',
      (tester) async {
    await size(tester, 360, 780);
    installScreenErrorWidget(force: true);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: _Boom())));
    expect(tester.takeException(), isA<StateError>());
    expect(find.text(ScreenErrorView.title), findsOneWidget);
    expect(find.textContaining('dato viejo sin campo'), findsOneWidget);
    expect(AppErrorLog.instance.entries.single.where, startsWith('pantalla'));
    ErrorWidget.builder = original;
  });

  testWidgets('la misma falla redibujada se anota una sola vez', (tester) async {
    await size(tester, 360, 780);
    for (var i = 0; i < 3; i++) {
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(i),
        home: Scaffold(body: buildScreenErrorWidget(_details())),
      ));
    }
    expect(AppErrorLog.instance.entries, hasLength(1));
    expect(sent, hasLength(1));
  });

  testWidgets('Diagnóstico cambia el builder mientras está abierto y lo devuelve',
      (tester) async {
    installScreenErrorWidget(force: true);
    await tester.pumpWidget(const MaterialApp(
      home: DiagnosticSectionGuard(child: SizedBox()),
    ));
    expect(ErrorWidget.builder, isNot(same(buildScreenErrorWidget)));
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect(ErrorWidget.builder, same(buildScreenErrorWidget));
    ErrorWidget.builder = original;
  });

  test('en debug no se instala (sigue la pantalla roja con el detalle)', () {
    final before = ErrorWidget.builder;
    installScreenErrorWidget();
    expect(ErrorWidget.builder, same(before));
  });
}
