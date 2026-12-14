// lib/features/auth/presentation/screens/login_screen.dart
import 'package:baudex_desktop/app/core/theme/performance_mode.dart';
import '../../../../app/core/utils/app_version.dart';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../../app/config/routes/app_routes.dart';
import '../../../../app/core/utils/responsive.dart';
import '../../../../app/core/theme/elegant_light_theme.dart';
import '../../../../app/shared/widgets/custom_text_field.dart';
import '../../../breb/presentation/widgets/breb_ui.dart';
import '../../../diagnostics/presentation/widgets/speed_test_dialog.dart';
import '../../../../app/core/navigation/ensure_registered.dart';
import '../bindings/auth_binding_stub.dart';
import '../controllers/auth_controller.dart';
import '../widgets/auth_header_widget.dart';
import '../widgets/email_autocomplete_field.dart';

/// Solo en pruebas: veces que se ha pintado el fondo animado del panel
/// izquierdo (no debe pintarse mientras se teclea).
int debugLoginBackgroundPaints = 0;

class LoginScreen extends GetView<AuthController> {
  const LoginScreen({super.key});

  /// Cómo se registra el controlador si falta. Reemplazable en pruebas.
  static void Function() registerController =
      () => AuthBindingStub().dependencies();

  /// Si el arranque no alcanzó a registrar la sesión, se registra aquí en
  /// vez de lanzar (antes la pantalla quedaba en gris).
  @override
  AuthController get controller =>
      ensureRegistered<AuthController>(registerController);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ElegantLightTheme.backgroundColor,
      body: ResponsiveLayout(
        mobile: _buildMobileLayout(context),
        tablet: _buildTabletLayout(context),
        desktop: _buildDesktopLayout(context),
      ),
    );
  }

  Widget _buildMobileLayout(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: context.responsivePadding,
        child: Column(
          children: [
            SizedBox(height: context.verticalSpacing),
            Obx(() => AuthHeaderWidget(
                  title: controller.hasRememberedBusiness
                      ? '¡Bienvenido de vuelta!'
                      : 'Iniciar Sesión',
                  subtitle: controller.hasRememberedBusiness
                      ? 'Entra a ${controller.loginBusinessController.text}'
                      : 'Accede a tu cuenta',
                )),
            SizedBox(height: context.verticalSpacing * 2),
            _buildLoginForm(context),
            SizedBox(height: context.verticalSpacing),
            _buildFooter(context),
          ],
        ),
      ),
    );
  }

  Widget _buildTabletLayout(BuildContext context) {
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          child: AdaptiveContainer(
            maxWidth: 500,
            child: Column(
              children: [
                SizedBox(height: context.verticalSpacing),
                Obx(() => AuthHeaderWidget(
                      title: controller.hasRememberedBusiness
                          ? '¡Bienvenido de vuelta!'
                          : 'Iniciar Sesión',
                      subtitle: controller.hasRememberedBusiness
                          ? 'Entra a ${controller.loginBusinessController.text}'
                          : 'Bienvenido de vuelta',
                    )),
                SizedBox(height: context.verticalSpacing * 2),
                RepaintBoundary(
                  child: GlassCard(
                    backdropBlur: false,
                    child: _buildLoginForm(context),
                  ),
                ),
                SizedBox(height: context.verticalSpacing),
                _buildFooter(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopLayout(BuildContext context) {
    return SafeArea(
      child: Row(
        children: [
          // Panel izquierdo con branding elegante
          Expanded(
            flex: 3,
            child: _LeftBrandingPanel(),
          ),
          // Panel derecho con formulario
          Expanded(
            flex: 2,
            child: Container(
              color: ElegantLightTheme.backgroundColor,
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(48.0),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Column(
                      children: [
                        Obx(() => AuthHeaderWidget(
                              title: controller.hasRememberedBusiness
                                  ? '¡Bienvenido de vuelta!'
                                  : 'Iniciar Sesión',
                              subtitle: controller.hasRememberedBusiness
                                  ? 'Entra a ${controller.loginBusinessController.text}'
                                  : 'Accede a tu cuenta',
                            )),
                        SizedBox(height: context.verticalSpacing * 2),
                        RepaintBoundary(
                          child: GlassCard(
                            backdropBlur: false,
                            child: _buildLoginForm(context),
                          ),
                        ),
                        SizedBox(height: context.verticalSpacing),
                        _buildFooter(context),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoginForm(BuildContext context) {
    return Form(
      key: controller.loginFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Phase 3 — Campo "Negocio" estilo POS profesional, OBLIGATORIO.
          // Es el primer campo del form: al llegar a su terminal el cajero
          // declara a qué negocio entra. Si no coincide con la organization
          // del email, el login se aborta con un error claro.
          Obx(() => _BusinessField(
                controller: controller.loginBusinessController,
                isRemembered: controller.hasRememberedBusiness,
                onClearRemembered:
                    controller.clearRememberedBusiness,
                validator: _validateBusiness,
              )),
          SizedBox(height: context.verticalSpacing),
          EmailAutocompleteField(
            controller: controller.loginEmailController,
            label: 'Correo Electrónico',
            hint: 'ejemplo@correo.com',
            validator: _validateEmail,
          ),
          SizedBox(height: context.verticalSpacing),
          Obx(
            () => CustomTextField(
              controller: controller.loginPasswordController,
              label: 'Contraseña',
              hint: 'Ingresa tu contraseña',
              prefixIcon: Icons.lock_outline,
              suffixIcon:
                  controller.isLoginPasswordVisible
                      ? Icons.visibility_off
                      : Icons.visibility,
              onSuffixIconPressed: controller.toggleLoginPasswordVisibility,
              obscureText: !controller.isLoginPasswordVisible,
              validator: _validatePassword,
            ),
          ),
          SizedBox(height: context.verticalSpacing / 2),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _onForgotPassword,
              child: Text(
                '¿Olvidaste tu contraseña?',
                style: TextStyle(
                  fontSize: Responsive.getFontSize(
                    context,
                    mobile: 14,
                    tablet: 15,
                    desktop: 16,
                  ),
                  color: ElegantLightTheme.primaryBlue,
                ),
              ),
            ),
          ),
          SizedBox(height: context.verticalSpacing),
          Obx(
            () => ElegantButton(
              text: 'Iniciar Sesión',
              onPressed: controller.isLoginLoading ? null : controller.login,
              isLoading: controller.isLoginLoading,
              width: double.infinity,
              height: 50,
              icon: Icons.login,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '¿No tienes cuenta? ',
              style: TextStyle(
                fontSize: Responsive.getFontSize(
                  context,
                  mobile: 14,
                  tablet: 15,
                  desktop: 16,
                ),
                color: ElegantLightTheme.textSecondary,
              ),
            ),
            TextButton(
              onPressed: controller.goToRegister,
              child: Text(
                'Regístrate',
                style: TextStyle(
                  fontSize: Responsive.getFontSize(
                    context,
                    mobile: 14,
                    tablet: 15,
                    desktop: 16,
                  ),
                  fontWeight: FontWeight.w600,
                  color: ElegantLightTheme.primaryBlue,
                ),
              ),
            ),
          ],
        ),
        // Sin sesión: para saber por qué la app va lenta en este equipo.
        // Justo debajo de "Regístrate" para que se vea sin bajar, también
        // en ventanas bajas y en celular.
        TextButton.icon(
          style: brebTextButtonStyle(color: ElegantLightTheme.textSecondary),
          onPressed: () => showSpeedTestDialog(context),
          icon: const Icon(Icons.speed, size: 16),
          label: const Text(
            '¿La app va lenta? Probar la velocidad de este equipo',
            style: TextStyle(fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ),
        if (context.isDesktop) ...[
          SizedBox(height: context.verticalSpacing),
          const Text(
            '© 2026 Baudex. Todos los derechos reservados.',
            style: TextStyle(
              fontSize: 12,
              color: ElegantLightTheme.textTertiary,
            ),
            textAlign: TextAlign.center,
          ),
        ],
        const SizedBox(height: 6),
        const AppVersionLabel(),
      ],
    );
  }

  // ==================== VALIDACIONES ====================

  String? _validateBusiness(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'El nombre del negocio es requerido';
    }
    if (value.trim().length < 2) {
      return 'Ingresa el nombre completo del negocio';
    }
    return null;
  }

  String? _validateEmail(String? value) {
    if (value == null || value.isEmpty) {
      return 'El correo electrónico es requerido';
    }

    const emailRegex = r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$';
    if (!RegExp(emailRegex).hasMatch(value)) {
      return 'Ingresa un correo electrónico válido';
    }

    return null;
  }

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) {
      return 'La contraseña es requerida';
    }

    if (value.length < 6) {
      return 'La contraseña debe tener al menos 6 caracteres';
    }

    return null;
  }

  // ==================== ACCIONES ====================

  void _onForgotPassword() {
    Get.toNamed(AppRoutes.forgotPassword);
  }
}

// Panel izquierdo de branding con diseño elegante
class _LeftBrandingPanel extends StatefulWidget {
  @override
  State<_LeftBrandingPanel> createState() => _LeftBrandingPanelState();
}

class _LeftBrandingPanelState extends State<_LeftBrandingPanel>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late AnimationController _bgController;
  late Animation<double> _bgAnimation;

  @override
  void initState() {
    super.initState();
    _bgController = AnimationController(
      duration: const Duration(seconds: 20),
      vsync: this,
    );
    _bgAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _bgController, curve: Curves.linear),
    );
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_syncAnimation);
    _syncAnimation();
  }

  bool _appInFront = true;

  /// El fondo solo se mueve cuando nadie está escribiendo y la ventana está
  /// al frente: mientras se teclea, cada cuadro debe ser para la tecla.
  void _syncAnimation() {
    if (!mounted) return;
    final typing = _focusIsOnTextField();
    final shouldRun = _appInFront && !typing && !PerformanceMode.isLight;
    if (shouldRun && !_bgController.isAnimating) {
      _bgController.repeat();
    } else if (!shouldRun && _bgController.isAnimating) {
      _bgController.stop();
    }
  }

  /// ¿El cursor está en una caja de texto? (la caja puede ser el foco, su
  /// ancestro o estar dentro de quien tiene el foco).
  bool _focusIsOnTextField() {
    final node = FocusManager.instance.primaryFocus;
    final focused = node?.context;
    // Un ámbito de foco (la página entera) no es una caja de texto.
    if (node == null || focused == null || node is FocusScopeNode) return false;
    if (focused.widget is EditableText ||
        focused.findAncestorWidgetOfExactType<EditableText>() != null) {
      return true;
    }
    var found = false;
    void visit(Element element) {
      if (found) return;
      if (element.widget is EditableText) {
        found = true;
        return;
      }
      element.visitChildren(visit);
    }

    (focused as Element).visitChildren(visit);
    return found;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appInFront = state == AppLifecycleState.resumed;
    _syncAnimation();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_syncAnimation);
    _bgController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Fondo con gradiente
        // En su propia capa: su movimiento no obliga a repintar el resto
        // de la pantalla (ni el formulario).
        RepaintBoundary(
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF2563EB), // Blue 600
                  Color(0xFF1D4ED8), // Blue 700
                  Color(0xFF1E40AF), // Blue 800
                ],
                stops: [0.0, 0.5, 1.0],
              ),
            ),
            child: CustomPaint(
              painter: _LoginPatternPainter(animation: _bgAnimation),
              child: const SizedBox.expand(),
            ),
          ),
        ),
        // Contenido sobre el fondo
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 48),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Logo con glassmorfismo
                Container(
                  width: 100,
                  height: 100,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    // Sin desenfoque detrás (se recalculaba en cada cuadro
                    // por el fondo animado): un blanco translúcido algo más
                    // denso da el mismo vidrio esmerilado.
                    color: Colors.white.withOpacity(0.2),
                    border: Border.all(
                      color: Colors.white.withOpacity(0.3),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF3B82F6).withOpacity(0.3),
                        blurRadius: 30,
                        spreadRadius: 5,
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Image.asset(
                        'assets/images/baudex_logo.png',
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 32),
                const Text(
                  'Baudex',
                  style: TextStyle(
                    fontSize: 42,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 2,
                    shadows: [
                      Shadow(
                        color: Colors.black26,
                        blurRadius: 8,
                        offset: Offset(0, 3),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: 50,
                  height: 3,
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.5),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Gestiona tu negocio desde el escritorio',
                  style: TextStyle(
                    fontSize: 18,
                    color: Colors.white.withOpacity(0.85),
                    letterSpacing: 0.3,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 48),
                // Features list
                _buildFeatureItem(Icons.inventory_2_outlined, 'Inventario inteligente'),
                const SizedBox(height: 16),
                _buildFeatureItem(Icons.receipt_long_outlined, 'Facturación rápida'),
                const SizedBox(height: 16),
                _buildFeatureItem(Icons.analytics_outlined, 'Análisis en tiempo real'),
                const SizedBox(height: 16),
                _buildFeatureItem(Icons.cloud_sync_outlined, 'Sincronización offline'),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFeatureItem(IconData icon, String text) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.15),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: Colors.white, size: 20),
        ),
        const SizedBox(width: 14),
        Text(
          text,
          style: TextStyle(
            fontSize: 15,
            color: Colors.white.withOpacity(0.9),
            fontWeight: FontWeight.w400,
            letterSpacing: 0.3,
          ),
        ),
      ],
    );
  }
}

// Painter para patrón decorativo del panel izquierdo del login
class _LoginPatternPainter extends CustomPainter {
  final Animation<double> animation;

  _LoginPatternPainter({required this.animation}) : super(repaint: animation);

  @override
  void paint(Canvas canvas, Size size) {
    assert(() {
      debugLoginBackgroundPaints++;
      return true;
    }());
    final paint = Paint()..style = PaintingStyle.fill;
    final time = animation.value * 2 * math.pi;

    final circles = [
      _CircleData(0.9, 0.1, 200, 0.06, 0),
      _CircleData(0.05, 0.85, 250, 0.05, math.pi / 3),
      _CircleData(0.75, 0.75, 160, 0.04, math.pi / 2),
      _CircleData(0.2, 0.2, 120, 0.05, math.pi),
      _CircleData(0.5, 0.5, 100, 0.03, math.pi * 1.5),
    ];

    for (final c in circles) {
      final ox = math.sin(time + c.phase) * 12;
      final oy = math.cos(time + c.phase) * 8;
      paint.color = Colors.white.withOpacity(c.opacity);
      canvas.drawCircle(
        Offset(size.width * c.cx + ox, size.height * c.cy + oy),
        c.radius,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LoginPatternPainter oldDelegate) =>
      oldDelegate.animation != animation;
}

class _CircleData {
  final double cx, cy, radius, opacity, phase;
  _CircleData(this.cx, this.cy, this.radius, this.opacity, this.phase);
}

/// Phase 3 — Campo "Negocio" usando el mismo `CustomTextField` que
/// el resto del formulario para consistencia visual total. Cuando el
/// dispositivo recuerda el negocio, agrega una pequeña leyenda debajo
/// + un icono de cerrar para olvidarlo.
class _BusinessField extends StatelessWidget {
  final TextEditingController controller;
  final bool isRemembered;
  final VoidCallback onClearRemembered;
  final String? Function(String?)? validator;

  const _BusinessField({
    required this.controller,
    required this.isRemembered,
    required this.onClearRemembered,
    this.validator,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CustomTextField(
          controller: controller,
          label: 'Negocio',
          hint: 'Nombre exacto de tu negocio',
          prefixIcon: Icons.store_rounded,
          suffixIcon: isRemembered ? Icons.close_rounded : null,
          onSuffixIconPressed: isRemembered ? onClearRemembered : null,
          validator: validator,
        ),
        if (isRemembered) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Row(
              children: [
                Icon(Icons.devices_rounded,
                    size: 12, color: ElegantLightTheme.primaryBlue),
                const SizedBox(width: 4),
                Text(
                  'Recordado en este dispositivo',
                  style: TextStyle(
                    fontSize: 11,
                    color: ElegantLightTheme.primaryBlue,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
