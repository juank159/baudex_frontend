// lib/app/core/errors/app_error_log.dart
//
// Fallas que el usuario sí nota o que dejan la app a medias: una pantalla
// que no se pudo mostrar (antes quedaba gris en release) y un paso del
// arranque que falló (antes se tragaba sin rastro). Quedan en memoria para
// el reporte de Diagnóstico y se mandan a la central de errores, que las
// guarda en cola si no hay internet.
import '../ops/ops_reporter.dart';

class AppErrorEntry {
  const AppErrorEntry({
    required this.at,
    required this.where,
    required this.summary,
  });

  final DateTime at;

  /// Dónde pasó: "arranque", "registro: sincronización", "pantalla: /dashboard".
  final String where;

  /// Primera línea del error, corta.
  final String summary;

  String get line => '[${at.toIso8601String()}] $where: $summary';
}

class AppErrorLog {
  AppErrorLog({this.capacity = 40, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  static final AppErrorLog instance = AppErrorLog();

  final int capacity;
  final DateTime Function() _now;
  final List<AppErrorEntry> _entries = [];

  /// Envío a la central de errores. Reemplazable en pruebas.
  void Function(Object error, StackTrace? stack, String where, String summary)
      sender = _sendToOps;

  List<AppErrorEntry> get entries => List.unmodifiable(_entries);

  /// Anota la falla y la reporta. Una misma falla repetida seguida (una
  /// pantalla que se redibuja con el mismo error) se anota una sola vez
  /// cada 30 s. Nunca lanza.
  void record(String where, Object error, [StackTrace? stack]) {
    try {
      final summary = shortError(error);
      final now = _now();
      final repeated = _entries.any((e) =>
          e.where == where &&
          e.summary == summary &&
          now.difference(e.at) < const Duration(seconds: 30));
      if (repeated) return;
      _entries.add(AppErrorEntry(at: now, where: where, summary: summary));
      if (_entries.length > capacity) _entries.removeAt(0);
      try {
        sender(error, stack, where, summary);
      } catch (_) {}
    } catch (_) {/* nunca romper la app */}
  }

  void clear() => _entries.clear();

  /// Texto para el reporte de Diagnóstico.
  String report({int last = 30}) {
    final b = StringBuffer()
      ..writeln('Pantallas que no se pudieron mostrar y pasos del arranque '
          'que fallaron (desde que se abrió la app):');
    if (_entries.isEmpty) {
      b.writeln('  (ninguna)');
      return b.toString();
    }
    for (final e in _entries.reversed.take(last)) {
      b.writeln('  ${e.line}');
    }
    return b.toString();
  }

  static void _sendToOps(
      Object error, StackTrace? stack, String where, String summary) {
    OpsReporter.capture(
      error,
      stack,
      errorType: 'AppError',
      fingerprint: 'app_error|$where|$summary',
      context: {'where': where},
    );
  }
}

/// Primera línea del error, sin el prefijo "Exception: ", con tope de largo.
String shortError(Object error, {int max = 240}) {
  var text = error.toString().trim();
  if (text.startsWith('Exception: ')) text = text.substring(11);
  final firstLine = text.split('\n').firstWhere(
        (l) => l.trim().isNotEmpty,
        orElse: () => text,
      );
  final line = firstLine.trim();
  if (line.isEmpty) return error.runtimeType.toString();
  return line.length > max ? '${line.substring(0, max)}…' : line;
}
