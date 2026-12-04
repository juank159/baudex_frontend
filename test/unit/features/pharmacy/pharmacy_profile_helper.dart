// Enciende o apaga el perfil de farmacia en una prueba, sin base local.
import 'package:baudex_desktop/app/core/services/business_profile_service.dart';
import 'package:get/get.dart';
import 'package:isar/isar.dart';
import 'package:mocktail/mocktail.dart';

class _NoIsar extends Mock implements Isar {}

class FakeBusinessProfile extends BusinessProfileService {
  FakeBusinessProfile() : super(_NoIsar());
}

/// Registra el servicio con el perfil indicado (`'pharmacy'`, `'general'`).
FakeBusinessProfile useBusinessProfile(String? profile, {int? days}) {
  if (Get.isRegistered<BusinessProfileService>()) {
    Get.delete<BusinessProfileService>(force: true);
  }
  final service = FakeBusinessProfile()..apply(profile, days);
  Get.put<BusinessProfileService>(service);
  return service;
}
