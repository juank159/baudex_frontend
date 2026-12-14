// Intentos de romper el aviso de falla de pantalla (1.0.35): un error cuyo
// texto también falla, muchos renglones rotos en una lista larga, una falla
// dentro de un diálogo, "Volver al inicio" sin GetX y una falla por encima
// del MaterialApp.
import 'package:baudex_desktop/app/core/errors/app_error_log.dart';
import 'package:baudex_desktop/app/ui/components/errors/screen_error_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _ToStringBoom implements Exception {
  @override
  String toString() => throw StateError('toString también falla');
}

class _Throws extends StatelessWidget {
  const _Throws(this.error);
  final Object error;
  @override
  Widget build(BuildContext context) => throw error;
}

void main() {
  late ErrorWidgetBuilder original;
  late List<FlutterErrorDetails> reported;

  setUp(() {
    Get.testMode = true;
    original = ErrorWidget.builder;
    reported = [];
    AppErrorLog.instance
      ..clear()
      ..sender = (_, __, ___, ____) {};
    installScreenErrorWidget(force: true);
  });

  tearDown(() {
    ErrorWidget.builder = original;
    Get.reset();
  });

  // El marco de pruebas pone su propio FlutterError.onError al empezar cada
  // prueba y exige que siga igual al terminar: se cambia y se devuelve aquí.
  void Function() capture() {
    final prev = FlutterError.onError;
    FlutterError.onError = reported.add;
    return () => FlutterError.onError = prev;
  }

  Future<void> size(WidgetTester tester, double w, double h) async {
    tester.view.physicalSize = Size(w, h);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets('un error cuyo texto también falla no entra en bucle', (tester) async {
    await size(tester, 1280, 800);
    final restore = capture();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: _Throws(_ToStringBoom()))));
    await tester.pump();
    // Terminó (sin bucle) y algo se ve: el aviso del error secundario.
    expect(find.byType(ScreenErrorView), findsWidgets);
    expect(reported.length, lessThan(10), reason: 'demasiados errores: posible cascada');
    restore();
  });

  testWidgets('lista de 100 renglones con 1 de cada 3 roto: se desplaza, se anota una vez',
      (tester) async {
    await size(tester, 1280, 800);
    final restore = capture();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView.builder(
          itemCount: 100,
          itemBuilder: (_, i) => i % 3 == 0
              ? _Throws(StateError('renglón roto'))
              : ListTile(key: ValueKey('fila$i'), title: Text('fila $i')),
        ),
      ),
    ));
    expect(find.byType(ScreenErrorView), findsWidgets);
    await tester.drag(find.byType(ListView), const Offset(0, -100000));
    await tester.pumpAndSettle();
    expect(find.text('fila 98'), findsOneWidget);
    // Solo errores de construcción del renglón, ninguno de diseño (desborde).
    final nonBuild = reported
        .where((d) => d.exception is! StateError)
        .map((d) => d.exceptionAsString().split('\n').first)
        .toList();
    expect(nonBuild, isEmpty);
    expect(AppErrorLog.instance.entries, hasLength(1));
    restore();
  });

  testWidgets('falla dentro de un diálogo: el aviso queda en el diálogo y se puede cerrar',
      (tester) async {
    await size(tester, 1280, 800);
    final restore = capture();
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Column(children: [
            const Text('pantalla de fondo'),
            ElevatedButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AlertDialog(
                  title: const Text('Cobrar'),
                  content: SizedBox(
                      width: 400, height: 300, child: _Throws(StateError('diálogo roto'))),
                  actions: [
                    Builder(
                      builder: (c) => TextButton(
                          onPressed: () => Navigator.of(c).pop(),
                          child: const Text('Cerrar')),
                    ),
                  ],
                ),
              ),
              child: const Text('abrir'),
            ),
          ]),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Cobrar'), findsOneWidget);
    expect(find.byType(ScreenErrorView), findsOneWidget);
    expect(
        find.descendant(of: find.byType(AlertDialog), matching: find.byType(ScreenErrorView)),
        findsOneWidget);
    await tester.tap(find.text('Cerrar'));
    await tester.pumpAndSettle();
    expect(find.text('Cobrar'), findsNothing);
    expect(find.text('pantalla de fondo'), findsOneWidget);
    expect(reported.where((d) => d.exception is! StateError), isEmpty);
    restore();
  });

  testWidgets('"Volver al inicio" sin GetMaterialApp (MaterialApp simple) no lanza',
      (tester) async {
    await size(tester, 1280, 800);
    final restore = capture();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: _Throws(StateError('x')))));
    await tester.tap(find.byKey(const Key('screenErrorRestart')));
    await tester.pumpAndSettle();
    expect(reported.where((d) => d.exception is! StateError), isEmpty);
    expect(tester.takeException(), isNull);
    restore();
  });

  testWidgets('falla por encima del MaterialApp: se pinta y "Volver al inicio" no lanza',
      (tester) async {
    await size(tester, 1280, 800);
    final restore = capture();
    await tester.pumpWidget(_Throws(StateError('raíz rota')));
    expect(find.text(ScreenErrorView.title), findsOneWidget);
    await tester.tap(find.byKey(const Key('screenErrorRestart')));
    await tester.pump();
    expect(reported.where((d) => d.exception is! StateError), isEmpty);
    expect(tester.takeException(), isNull);
    restore();
  });
}
