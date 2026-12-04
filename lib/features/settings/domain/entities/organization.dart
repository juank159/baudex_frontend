// lib/features/settings/domain/entities/organization.dart
import 'package:equatable/equatable.dart';

enum SubscriptionPlan {
  trial('trial'),
  basic('basic'),
  premium('premium'),
  enterprise('enterprise');

  const SubscriptionPlan(this.value);
  final String value;

  static SubscriptionPlan fromString(String value) {
    return SubscriptionPlan.values.firstWhere(
      (plan) => plan.value == value,
      orElse: () => SubscriptionPlan.trial,
    );
  }

  String get displayName {
    switch (this) {
      case SubscriptionPlan.trial:
        return 'Prueba';
      case SubscriptionPlan.basic:
        return 'Básico';
      case SubscriptionPlan.premium:
        return 'Premium';
      case SubscriptionPlan.enterprise:
        return 'Empresarial';
    }
  }
}

enum SubscriptionStatus {
  active('active'),
  expired('expired'),
  cancelled('cancelled'),
  suspended('suspended');

  const SubscriptionStatus(this.value);
  final String value;

  static SubscriptionStatus fromString(String value) {
    return SubscriptionStatus.values.firstWhere(
      (status) => status.value == value,
      orElse: () => SubscriptionStatus.active,
    );
  }

  String get displayName {
    switch (this) {
      case SubscriptionStatus.active:
        return 'Activa';
      case SubscriptionStatus.expired:
        return 'Expirada';
      case SubscriptionStatus.cancelled:
        return 'Cancelada';
      case SubscriptionStatus.suspended:
        return 'Suspendida';
    }
  }
}

class Organization extends Equatable {
  final String id;
  final String name;
  final String slug;
  final String? domain;
  final String? logo;
  final Map<String, dynamic>? settings;
  final SubscriptionPlan subscriptionPlan;
  final SubscriptionStatus subscriptionStatus;
  final bool isActive;
  final String currency;
  final String locale;
  final String timezone;
  final DateTime createdAt;
  final DateTime updatedAt;
  
  // Margen de ganancia para productos temporales
  final double? defaultProfitMarginPercentage;

  // Multi-moneda
  final bool multiCurrencyEnabled;

  // Caja registradora — por default `true` (módulo activo). Cuando el
  // admin lo apaga desde Settings, todo el flujo de caja desaparece:
  // banners del dashboard, badge del AppBar, guard de facturas, opción
  // "Caja del día" en gastos. Para clientes que no usan caja del día
  // como concepto (servicios profesionales, software, etc.).
  final bool cashRegisterEnabled;

  // Campos de suscripción
  final DateTime? subscriptionStartDate;
  final DateTime? subscriptionEndDate;
  final DateTime? trialStartDate;
  final DateTime? trialEndDate;
  final bool? hasValidSubscription;
  final bool? isTrialExpired;
  final int? daysUntilExpiration;
  final bool? isActivePlan;

  /// Perfil del negocio tal como lo devuelve el servidor en el primer nivel
  /// de la respuesta (`'general'` o `'pharmacy'`). `null` = el servidor no lo
  /// envió (versión anterior): el negocio se trata como general. Solo lo
  /// cambia Baudity; la app nunca lo envía.
  final String? businessProfile;

  /// Días de cuarentena antes del vencimiento (farmacia). `null` = 90.
  final int? expiryQuarantineDays;

  const Organization({
    required this.id,
    required this.name,
    required this.slug,
    this.domain,
    this.logo,
    this.settings,
    required this.subscriptionPlan,
    required this.subscriptionStatus,
    required this.isActive,
    required this.currency,
    required this.locale,
    required this.timezone,
    required this.createdAt,
    required this.updatedAt,
    this.defaultProfitMarginPercentage,
    this.multiCurrencyEnabled = false,
    this.cashRegisterEnabled = true,
    this.subscriptionStartDate,
    this.subscriptionEndDate,
    this.trialStartDate,
    this.trialEndDate,
    this.hasValidSubscription,
    this.isTrialExpired,
    this.daysUntilExpiration,
    this.isActivePlan,
    this.businessProfile,
    this.expiryQuarantineDays,
  });

  // Computed properties
  bool get isTrialPlan => subscriptionPlan == SubscriptionPlan.trial;

  // ✅ NUEVO: Obtener margen de ganancia (por defecto 20% si no está configurado)
  double get profitMargin => defaultProfitMarginPercentage ?? 20.0;

  // Getters para datos de facturación (desde settings map)
  String get businessName => settings?['businessName'] as String? ?? name;
  String get taxId => settings?['taxId'] as String? ?? '';
  String get address => settings?['address'] as String? ?? '';
  String get phone => settings?['phone'] as String? ?? '';
  String get email => settings?['email'] as String? ?? '';
  String get footerMessage => settings?['footerMessage'] as String? ?? 'Gracias por su compra';

  // Getter para monedas aceptadas (desde settings map)
  List<Map<String, dynamic>> get acceptedCurrencies {
    final currencies = settings?['acceptedCurrencies'];
    if (currencies is List) {
      // Tolerante: un elemento que no sea un objeto no tumba la lista.
      return [
        for (final c in currencies)
          if (c is Map)
            {for (final e in c.entries) e.key.toString(): e.value},
      ];
    }
    return [];
  }
  
  double get subscriptionProgress {
    if (subscriptionPlan == SubscriptionPlan.trial) {
      if (trialStartDate == null || trialEndDate == null) return 0.0;
      
      final now = DateTime.now();
      final totalDays = trialEndDate!.difference(trialStartDate!).inDays;
      final elapsedDays = now.difference(trialStartDate!).inDays;
      
      if (totalDays <= 0) return 1.0;
      return (elapsedDays / totalDays).clamp(0.0, 1.0);
    } else {
      if (subscriptionStartDate == null || subscriptionEndDate == null) return 0.0;
      
      final now = DateTime.now();
      final totalDays = subscriptionEndDate!.difference(subscriptionStartDate!).inDays;
      final elapsedDays = now.difference(subscriptionStartDate!).inDays;
      
      if (totalDays <= 0) return 1.0;
      return (elapsedDays / totalDays).clamp(0.0, 1.0);
    }
  }
  
  int get remainingDays {
    final now = DateTime.now();
    final expirationDate = subscriptionPlan == SubscriptionPlan.trial
        ? trialEndDate
        : subscriptionEndDate;
    
    if (expirationDate == null) return 0;
    
    final diffDays = expirationDate.difference(now).inDays;
    return diffDays > 0 ? diffDays : 0;
  }

  Organization copyWith({
    String? id,
    String? name,
    String? slug,
    String? domain,
    String? logo,
    Map<String, dynamic>? settings,
    SubscriptionPlan? subscriptionPlan,
    SubscriptionStatus? subscriptionStatus,
    bool? isActive,
    String? currency,
    String? locale,
    String? timezone,
    DateTime? createdAt,
    DateTime? updatedAt,
    double? defaultProfitMarginPercentage,
    bool? multiCurrencyEnabled,
    bool? cashRegisterEnabled,
    DateTime? subscriptionStartDate,
    DateTime? subscriptionEndDate,
    DateTime? trialStartDate,
    DateTime? trialEndDate,
    bool? hasValidSubscription,
    bool? isTrialExpired,
    int? daysUntilExpiration,
    bool? isActivePlan,
    String? businessProfile,
    int? expiryQuarantineDays,
  }) {
    return Organization(
      businessProfile: businessProfile ?? this.businessProfile,
      expiryQuarantineDays: expiryQuarantineDays ?? this.expiryQuarantineDays,
      id: id ?? this.id,
      name: name ?? this.name,
      slug: slug ?? this.slug,
      domain: domain ?? this.domain,
      logo: logo ?? this.logo,
      settings: settings ?? this.settings,
      subscriptionPlan: subscriptionPlan ?? this.subscriptionPlan,
      subscriptionStatus: subscriptionStatus ?? this.subscriptionStatus,
      isActive: isActive ?? this.isActive,
      currency: currency ?? this.currency,
      locale: locale ?? this.locale,
      timezone: timezone ?? this.timezone,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      defaultProfitMarginPercentage: defaultProfitMarginPercentage ?? this.defaultProfitMarginPercentage,
      multiCurrencyEnabled: multiCurrencyEnabled ?? this.multiCurrencyEnabled,
      cashRegisterEnabled: cashRegisterEnabled ?? this.cashRegisterEnabled,
      subscriptionStartDate: subscriptionStartDate ?? this.subscriptionStartDate,
      subscriptionEndDate: subscriptionEndDate ?? this.subscriptionEndDate,
      trialStartDate: trialStartDate ?? this.trialStartDate,
      trialEndDate: trialEndDate ?? this.trialEndDate,
      hasValidSubscription: hasValidSubscription ?? this.hasValidSubscription,
      isTrialExpired: isTrialExpired ?? this.isTrialExpired,
      daysUntilExpiration: daysUntilExpiration ?? this.daysUntilExpiration,
      isActivePlan: isActivePlan ?? this.isActivePlan,
    );
  }

  @override
  List<Object?> get props => [
        businessProfile,
        expiryQuarantineDays,
        id,
        name,
        slug,
        domain,
        logo,
        settings,
        subscriptionPlan,
        subscriptionStatus,
        isActive,
        currency,
        locale,
        timezone,
        createdAt,
        updatedAt,
        defaultProfitMarginPercentage,
        multiCurrencyEnabled,
        cashRegisterEnabled,
        subscriptionStartDate,
        subscriptionEndDate,
        trialStartDate,
        trialEndDate,
        hasValidSubscription,
        isTrialExpired,
        daysUntilExpiration,
        isActivePlan,
      ];
}