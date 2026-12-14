// Arranque con un registro que falla: los demás pasos se registran igual,
// la falla queda en Diagnóstico y sale a la central de errores.
import 'package:baudex_desktop/app/app_binding.dart';
import 'package:baudex_desktop/app/core/errors/app_error_log.dart';
import 'package:baudex_desktop/app/core/navigation/ensure_registered.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _A {}

class _B {}

void main() {
  late List<String> sent;

  setUp(() {
    Get.testMode = true;
    sent = [];
    AppErrorLog.instance
      ..clear()
      ..sender = (e, st, where, summary) => sent.add('$where|$summary');
  });
  tearDown(Get.reset);

  test('un paso que falla no deja sin registrar los siguientes', () {
    final ran = <String>[];
    final failed = runRegistrationSteps(
      [
        ('núcleo', () => ran.add('núcleo')),
        ('base local', () => throw StateError('ISAR database not initialized')),
        ('sesión', () {
          ran.add('sesión');
          Get.put(_A());
        }),
        ('sincronización', () => ran.add('sincronización')),
      ],
      onError: (step, e, st) => AppErrorLog.instance.record('registro: $step', e, st),
    );

    expect(failed, ['base local']);
    expect(ran, ['núcleo', 'sesión', 'sincronización']);
    expect(Get.isRegistered<_A>(), isTrue);
    expect(AppErrorLog.instance.entries.single.where, 'registro: base local');
    expect(sent.single, contains('ISAR database not initialized'));
    expect(AppErrorLog.instance.report(), contains('registro: base local'));
  });

  test('si el aviso de la falla también falla, se siguen los pasos', () {
    final ran = <String>[];
    final failed = runRegistrationSteps(
      [
        ('a', () => throw Exception('x')),
        ('b', () => ran.add('b')),
      ],
      onError: (_, __, ___) => throw Exception('sin central'),
    );
    expect(failed, ['a']);
    expect(ran, ['b']);
  });

  test('ensureRegistered registra lo que falta una sola vez', () {
    var calls = 0;
    final first = ensureRegistered<_A>(() {
      calls++;
      Get.put(_A());
    });
    final second = ensureRegistered<_A>(() => calls++);
    expect(calls, 1);
    expect(identical(first, second), isTrue);
  });

  test('si registrar falla, se anota y lanza como Get.find (aviso, no gris)', () {
    expect(() => ensureRegistered<_B>(() => throw StateError('sin secure storage')),
        throwsA(anything));
    expect(AppErrorLog.instance.entries.single.where, 'registro: _B');
  });

  test('el error corto quita "Exception: " y deja una sola línea', () {
    expect(shortError(Exception('a\nb')), 'a');
    expect(shortError(StateError('x')), 'Bad state: x');
    expect(shortError('y' * 300).length, 241);
  });

  test('el reporte sin fallas lo dice', () {
    expect(AppErrorLog.instance.report(), contains('(ninguna)'));
  });
}
