// lib/app/ui/components/errors/screen_error_view.dart
//
// Lo que se ve cuando un widget falla al construirse. Sin esto, en la app
// instalada (release) Flutter pinta una zona gris sin texto: el cajero ve
// la pantalla "en gris" y nadie sabe qué pasó. Aquí se dice que algo falló,
// se muestra el error corto, se puede copiar el reporte y volver al inicio.
// Funciona sin internet.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../../config/routes/app_routes.dart';
import '../../../core/errors/app_error_log.dart';
import '../../../core/theme/elegant_light_theme.dart';

/// Pone [buildScreenErrorWidget] como `ErrorWidget.builder` fuera de debug
/// (en debug sigue la pantalla roja con todo el detalle para quien
/// programa). La pantalla de Diagnóstico cambia el builder mientras está
/// abierta y luego lo devuelve: no se pisa con esto.
void installScreenErrorWidget({bool force = false}) {
  if (kDebugMode && !force) return;
  ErrorWidget.builder = buildScreenErrorWidget;
}

/// El `ErrorWidget.builder` de la app: anota la falla y devuelve la vista.
Widget buildScreenErrorWidget(FlutterErrorDetails details) {
  final route = _currentRoute();
  AppErrorLog.instance.record(
    'pantalla${route == null ? '' : ': $route'}',
    details.exception,
    details.stack,
  );
  return ScreenErrorView(details: details, route: route);
}

String? _currentRoute() {
  try {
    final r = Get.currentRoute;
    return r.isEmpty ? null : r;
  } catch (_) {
    return null;
  }
}

/// Texto que se copia con "Copiar reporte".
String screenErrorReport(FlutterErrorDetails details,
    {String? route, DateTime? at}) {
  final when = (at ?? DateTime.now()).toIso8601String();
  final b = StringBuffer()
    ..writeln('Baudex: algo falló al mostrar una pantalla')
    ..writeln('Fecha: $when')
    ..writeln('Pantalla: ${route ?? 'desconocida'}')
    ..writeln('Error: ${shortError(details.exception, max: 600)}');
  if (details.library != null) b.writeln('Origen: ${details.library}');
  final stack = details.stack?.toString().split('\n').where((l) => l.trim().isNotEmpty).take(12);
  if (stack != null && stack.isNotEmpty) {
    b.writeln('Pila:');
    for (final l in stack) {
      b.writeln('  $l');
    }
  }
  return b.toString();
}

/// Tamaño de la vista según el espacio que dejó el widget que falló.
enum ScreenErrorSize { tiny, compact, full }

ScreenErrorSize screenErrorSizeFor(BoxConstraints c) {
  if (c.maxHeight < 56 || c.maxWidth < 140) return ScreenErrorSize.tiny;
  if (c.maxHeight < 240 || c.maxWidth < 300) return ScreenErrorSize.compact;
  return ScreenErrorSize.full;
}

class ScreenErrorView extends StatefulWidget {
  const ScreenErrorView({super.key, required this.details, this.route});

  final FlutterErrorDetails details;
  final String? route;

  static const String title = 'Algo falló al mostrar esta pantalla';

  @override
  State<ScreenErrorView> createState() => _ScreenErrorViewState();
}

class _ScreenErrorViewState extends State<ScreenErrorView> {
  bool _copied = false;

  String get _detail => shortError(widget.details.exception, max: 200);

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(
          text: screenErrorReport(widget.details, route: widget.route)));
      if (mounted) setState(() => _copied = true);
    } catch (_) {}
  }

  void _restart() {
    try {
      Get.offAllNamed(AppRoutes.splash);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    Widget content = _NoIntrinsics(
      child: LayoutBuilder(builder: (context, c) {
        switch (screenErrorSizeFor(c)) {
          case ScreenErrorSize.tiny:
            return _bounded(c, _tiny(), 40, 40);
          case ScreenErrorSize.compact:
            return _bounded(c, _compact(), 280, 48);
          case ScreenErrorSize.full:
            return _full(c);
        }
      }),
    );
    // Puede fallar algo por encima del MaterialApp: sin dirección de texto
    // ni Material no se pinta nada.
    content = Material(type: MaterialType.transparency, child: content);
    if (Directionality.maybeOf(context) == null) {
      content = Directionality(textDirection: TextDirection.ltr, child: content);
    }
    return content;
  }

  static const _titleStyle = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w700,
    color: ElegantLightTheme.textPrimary,
    decoration: TextDecoration.none,
  );

  static const _detailStyle = TextStyle(
    fontSize: 12.5,
    height: 1.35,
    color: ElegantLightTheme.textSecondary,
    decoration: TextDecoration.none,
    fontWeight: FontWeight.w400,
  );

  /// Dentro de una fila o lista el espacio puede no tener tope: se le da
  /// un tamaño fijo en ese sentido para no pedir "infinito".
  Widget _bounded(BoxConstraints c, Widget child, double w, double h) {
    if (c.hasBoundedWidth && c.hasBoundedHeight) return child;
    return SizedBox(
      width: c.hasBoundedWidth ? null : w,
      height: c.hasBoundedHeight ? null : h,
      child: child,
    );
  }

  Widget _tiny() => Semantics(
        label: '${ScreenErrorView.title}: $_detail',
        child: Container(
          color: ElegantLightTheme.errorRed.withValues(alpha: 0.08),
          alignment: Alignment.center,
          child: const FittedBox(
            child: Padding(
              padding: EdgeInsets.all(2),
              child: Icon(Icons.error_outline_rounded,
                  color: ElegantLightTheme.errorRed, size: 18),
            ),
          ),
        ),
      );

  Widget _compact() => ClipRect(
        child: Container(
          key: const Key('screenErrorCompact'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: ElegantLightTheme.surfaceColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: ElegantLightTheme.errorRed.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              const Icon(Icons.error_outline_rounded,
                  color: ElegantLightTheme.errorRed, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Algo falló al mostrar esto',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: ElegantLightTheme.textPrimary,
                          decoration: TextDecoration.none,
                        )),
                    Text(_detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _detailStyle.copyWith(fontSize: 11)),
                  ],
                ),
              ),
              IconButton(
                key: const Key('screenErrorCopy'),
                onPressed: _copy,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                icon: Icon(
                  _copied ? Icons.check_rounded : Icons.copy_rounded,
                  size: 16,
                  color: ElegantLightTheme.primaryBlue,
                ),
              ),
            ],
          ),
        ),
      );

  Widget _full(BoxConstraints c) {
    final card = Container(
      key: const Key('screenErrorFull'),
      constraints: const BoxConstraints(maxWidth: 520),
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: ElegantLightTheme.surfaceColor,
        borderRadius: BorderRadius.circular(16),
        boxShadow: ElegantLightTheme.elevatedShadow,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  gradient: ElegantLightTheme.errorGradient,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.report_problem_rounded,
                    color: Colors.white, size: 22),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(ScreenErrorView.title, style: _titleStyle),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text(
            'Tus datos están a salvo. Copia el reporte y envíalo a soporte, '
            'o vuelve al inicio para seguir trabajando.',
            style: _detailStyle,
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: ElegantLightTheme.cardColor,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _detail,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: _detailStyle.copyWith(
                  fontSize: 12, color: ElegantLightTheme.textPrimary),
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              OutlinedButton.icon(
                key: const Key('screenErrorCopy'),
                onPressed: _copy,
                style: OutlinedButton.styleFrom(
                  foregroundColor: ElegantLightTheme.primaryBlue,
                  side: const BorderSide(color: ElegantLightTheme.primaryBlue),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                icon: Icon(
                    _copied ? Icons.check_rounded : Icons.copy_rounded,
                    size: 18),
                label: Text(_copied ? 'Reporte copiado' : 'Copiar reporte'),
              ),
              ElevatedButton.icon(
                key: const Key('screenErrorRestart'),
                onPressed: _restart,
                style: ElevatedButton.styleFrom(
                  backgroundColor: ElegantLightTheme.primaryBlue,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Volver al inicio'),
              ),
            ],
          ),
        ],
      ),
    );
    // Con alto acotado (pantalla entera) se centra y, si no cabe, se
    // desplaza; con alto libre (dentro de una lista) toma lo que necesita.
    if (c.hasBoundedHeight) {
      return ColoredBox(
        color: ElegantLightTheme.backgroundColor,
        child: Center(child: SingleChildScrollView(child: card)),
      );
    }
    return Align(alignment: Alignment.topCenter, child: card);
  }
}

/// El widget que falló pudo estar dentro de un `IntrinsicHeight` o similar:
/// `LayoutBuilder` no responde medidas intrínsecas y fallaría otra vez. Esta
/// caja responde "cero" sin preguntarle al hijo.
class _NoIntrinsics extends SingleChildRenderObjectWidget {
  const _NoIntrinsics({required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderNoIntrinsics();
}

class _RenderNoIntrinsics extends RenderProxyBox {
  @override
  double computeMinIntrinsicWidth(double height) => 0;
  @override
  double computeMaxIntrinsicWidth(double height) => 0;
  @override
  double computeMinIntrinsicHeight(double width) => 0;
  @override
  double computeMaxIntrinsicHeight(double width) => 0;
  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.smallest;
  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline baseline) => null;
}
