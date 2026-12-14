// Imágenes (PNG) del aviso que reemplaza la zona gris cuando una pantalla
// falla al construirse. Solo corre si se indica dónde guardar:
//
//   BAUDEX_VISUAL_OUT=/ruta/de/salida flutter test test/visual/screen_error_visual_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:baudex_desktop/app/core/errors/app_error_log.dart';
import 'package:baudex_desktop/app/core/theme/elegant_light_theme.dart';
import 'package:baudex_desktop/app/ui/components/errors/screen_error_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

final _out = Platform.environment['BAUDEX_VISUAL_OUT'];
const _fonts = '/opt/homebrew/share/flutter/bin/cache/artifacts/material_fonts';

FlutterErrorDetails _details() => FlutterErrorDetails(
      exception: Exception("type 'Null' is not a subtype of type 'String' in type cast"),
      stack: StackTrace.current,
    );

void main() {
  if (_out == null) {
    test('imágenes del aviso de falla (omitida: falta BAUDEX_VISUAL_OUT)', () {},
        skip: 'Solo para revisión visual');
    return;
  }

  final boundaryKey = GlobalKey();

  setUpAll(() async {
    Future<void> load(String family, List<String> files) async {
      final loader = FontLoader(family);
      for (final file in files) {
        final bytes = File('$_fonts/$file').readAsBytesSync();
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
      }
      await loader.load();
    }

    await load('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']);
    await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
    AppErrorLog.instance.sender = (_, __, ___, ____) {};
  });

  setUp(() => Get.testMode = true);
  tearDown(Get.reset);

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.runAsync(() async {
      final boundary =
          boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  for (final (label, w, h) in [('celular', 360.0, 780.0), ('escritorio', 1280.0, 720.0)]) {
    testWidgets('aviso de falla ($label)', (tester) async {
      tester.view.physicalSize = Size(w, h);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      AppErrorLog.instance.clear();
      await tester.pumpWidget(RepaintBoundary(
        key: boundaryKey,
        child: GetMaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'Roboto', useMaterial3: true),
          home: Scaffold(
            appBar: AppBar(
              title: const Text('Dashboard', style: TextStyle(color: Colors.white)),
              flexibleSpace: Container(
                  decoration: const BoxDecoration(gradient: ElegantLightTheme.primaryGradient)),
            ),
            body: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: SizedBox(height: 56, child: buildScreenErrorWidget(_details())),
                ),
                Expanded(child: buildScreenErrorWidget(FlutterErrorDetails(
                  exception: Exception('Null check operator used on a null value'),
                  stack: StackTrace.current,
                ))),
              ],
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      await shot(tester, 'aviso-falla-$label');
    });
  }
}
