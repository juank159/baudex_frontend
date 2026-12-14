// Iniciar sesión cuando el arranque no alcanzó a registrar la sesión
// (antes: Get.find fallaba al construir y la pantalla quedaba en gris).
import 'package:baudex_desktop/app/core/errors/failures.dart';
import 'package:baudex_desktop/app/core/storage/secure_storage_service.dart';
import 'package:baudex_desktop/app/core/usecases/usecase.dart';
import 'package:baudex_desktop/core/storage/tenant_storage.dart';
import 'package:baudex_desktop/features/auth/presentation/controllers/auth_controller.dart';
import 'package:baudex_desktop/features/auth/presentation/screens/login_screen.dart';
import 'package:dartz/dartz.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Sin servidor (Wi-Fi bloqueado): ningún caso de uso responde bien.
class _None<T, P> implements UseCase<T, P> {
  @override
  Future<Either<Failure, T>> call(P params) async =>
      const Left(ConnectionFailure('sin conexión en la prueba'));
}

void main() {
  for (final (label, w, h) in [('celular', 360.0, 780.0), ('escritorio', 1280.0, 720.0)]) {
    testWidgets('sin AuthController registrado ($label): lo registra y muestra el login',
        (tester) async {
      tester.view.physicalSize = Size(w, h);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Get.reset();
      Get.testMode = true;
      SecureStorageService.debugSimulateRestart();
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform({});

      var registered = 0;
      final previous = LoginScreen.registerController;
      LoginScreen.registerController = () {
        registered++;
        final storage = SecureStorageService();
        Get.put<AuthController>(AuthController(
          loginUseCase: _None(),
          registerUseCase: _None(),
          registerWithOnboardingUseCase: _None(),
          getProfileUseCase: _None(),
          logoutUseCase: _None(),
          changePasswordUseCase: _None(),
          isAuthenticatedUseCase: _None(),
          verifyEmailUseCase: _None(),
          resendVerificationUseCase: _None(),
          forgotPasswordUseCase: _None(),
          resetPasswordUseCase: _None(),
          tenantStorage: TenantStorageImpl(storage),
          secureStorageService: storage,
        ));
      };
      addTearDown(() => LoginScreen.registerController = previous);
      expect(Get.isRegistered<AuthController>(), isFalse);

      // Sin el logo hay avisos de imagen: no son de esta prueba.
      final errors = <FlutterErrorDetails>[];
      final old = FlutterError.onError;
      FlutterError.onError = errors.add;
      await tester.pumpWidget(GetMaterialApp(
        debugShowCheckedModeBanner: false,
        home: const LoginScreen(),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(milliseconds: 400));
      FlutterError.onError = old;

      expect(registered, 1);
      expect(Get.isRegistered<AuthController>(), isTrue);
      // Solo errores al construir (los desbordes con la letra de prueba,
      // más ancha que la real, y los avisos de imagen no son de esta prueba).
      expect(
          errors
              .map((e) => e.exceptionAsString().split('\n').first)
              .where((m) => !m.contains('overflowed') && !m.contains('image')),
          isEmpty);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(find.byType(EditableText), findsWidgets);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 11));
      Get.reset();
    });
  }
}
