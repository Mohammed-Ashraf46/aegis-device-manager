import 'package:aegis_domain/aegis_domain.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';
import '../../theme/admin_palette.dart';
import '../../theme/glass.dart';
import '../../widgets/admin_widgets.dart';
import '../../widgets/decorative_terminal.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();

  bool _busy = false;
  bool _signUpMode = false;
  bool _obscurePassword = true;
  String? _error;

  /// Accepts either a full email address or a bare username. A bare username
  /// is mapped to `<username>@aegis.app`, keeping the existing auth flow.
  static String _identifierToEmail(String input) {
    final text = input.trim();
    if (text.contains('@')) return text.toLowerCase();
    return '${text.toLowerCase()}@aegis.app';
  }

  static String? _validateIdentifier(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return 'Enter your username or email';
    if (text.contains('@')) return Validators.email(text);
    if (text.length < 3) return 'Username must be at least 3 characters';
    return null;
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final auth = ref.read(authControllerProvider.notifier);
      final email = _identifierToEmail(_email.text);
      if (_signUpMode) {
        await auth.signUp(email, _password.text);
      } else {
        await auth.signIn(email, _password.text);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = _signUpMode
            ? (e.toString().contains('confirm-email-required')
                ? 'Account created. Confirm your email address, then sign in here.'
                : 'Unable to create account. Try another email or a stronger password.')
            : 'Authentication failed. Verify your credentials and try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final configured = ref.watch(supabaseClientProvider) != null;

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 880;
            return Center(
              child: SingleChildScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.symmetric(
                  horizontal: wide ? 40 : 22,
                  vertical: 24,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: wide ? 960 : 440),
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              flex: 5,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const FadeSlideIn(child: _HeroBrand(centered: false)),
                                  const SizedBox(height: 28),
                                  const FadeSlideIn(
                                    delay: Duration(milliseconds: 120),
                                    child: DecorativeTerminal(
                                      title: 'SYS://AEGIS.CORE · AUTH GATEWAY',
                                      height: 172,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 40),
                            Expanded(
                              flex: 5,
                              child: FadeSlideIn(
                                delay: const Duration(milliseconds: 80),
                                child: _buildAuthPanel(configured),
                              ),
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const FadeSlideIn(child: _HeroBrand(centered: true)),
                            const SizedBox(height: 24),
                            FadeSlideIn(
                              delay: const Duration(milliseconds: 70),
                              child: _buildAuthPanel(configured),
                            ),
                            const SizedBox(height: 20),
                            const FadeSlideIn(
                              delay: Duration(milliseconds: 130),
                              child: DecorativeTerminal(
                                title: 'SYS://AEGIS.CORE · AUTH GATEWAY',
                                height: 152,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildAuthPanel(bool configured) {
    if (!configured) {
      return const GlassPanel(
        useBlur: true,
        glow: true,
        borderColor: AdminPalette.glassRedBorder,
        child: AdminStatePlaceholder(
          icon: Icons.cloud_off_outlined,
          title: 'Backend not configured',
          message:
              'Build with --dart-define=SUPABASE_URL=… and --dart-define=SUPABASE_ANON_KEY=…',
          isError: true,
        ),
      );
    }

    return GlassPanel(
      useBlur: false,
      glow: true,
      padding: const EdgeInsets.all(22),
      borderColor: AdminPalette.glassRedBorder,
      child: AutofillGroup(
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    _signUpMode ? 'REGISTER OPERATOR' : 'OPERATOR SIGN IN',
                    style: AdminMono.code(
                      context,
                      color: AdminPalette.neonRed,
                      size: 11,
                      weight: FontWeight.w700,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const Spacer(),
                  const AdminStatusChip(
                    label: 'ENCRYPTED',
                    tone: AdminTone.info,
                    icon: Icons.verified_user_outlined,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _AnimatedFocusField(
                focusNode: _emailFocus,
                child: TextFormField(
                  controller: _email,
                  focusNode: _emailFocus,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                  autofillHints: const [AutofillHints.username, AutofillHints.email],
                  decoration: const InputDecoration(
                    labelText: 'Username or email',
                    hintText: 'operator or admin@domain.com',
                    prefixIcon: Icon(Icons.person_outline, size: 20),
                  ),
                  validator: _validateIdentifier,
                  onFieldSubmitted: (_) => _passwordFocus.requestFocus(),
                ),
              ),
              const SizedBox(height: 14),
              _AnimatedFocusField(
                focusNode: _passwordFocus,
                child: TextFormField(
                  controller: _password,
                  focusNode: _passwordFocus,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.done,
                  autocorrect: false,
                  enableSuggestions: false,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock_outline, size: 20),
                    suffixIcon: IconButton(
                      tooltip: _obscurePassword ? 'Show password' : 'Hide password',
                      onPressed: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 20,
                      ),
                    ),
                  ),
                  validator: Validators.password,
                  onFieldSubmitted: (_) => _submit(),
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: _error == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: AdminBannerNote(
                          message: _error!,
                          tone: AdminTone.danger,
                          icon: Icons.error_outline,
                        ),
                      ),
              ),
              const SizedBox(height: 20),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: _busy ? null : AdminPalette.redGradient,
                  borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
                  boxShadow: _busy
                      ? null
                      : [
                          BoxShadow(
                            color: AdminPalette.neonRed.withValues(alpha: 0.28),
                            blurRadius: 16,
                            offset: const Offset(0, 6),
                          ),
                        ],
                ),
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _busy ? AdminPalette.bgElevated : Colors.transparent,
                    shadowColor: Colors.transparent,
                  ),
                  onPressed: _busy ? null : _submit,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: _busy
                        ? Row(
                            key: const ValueKey('busy'),
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AdminPalette.neonRed,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'AUTHENTICATING…',
                                style: AdminMono.code(
                                  context,
                                  color: AdminPalette.textPrimary,
                                  size: 13,
                                  weight: FontWeight.w700,
                                  letterSpacing: 1.2,
                                ),
                              ),
                            ],
                          )
                        : Text(
                            _signUpMode ? 'CREATE ADMIN ACCOUNT' : 'SIGN IN TO CONSOLE',
                            key: ValueKey('idle-$_signUpMode'),
                            style: const TextStyle(
                              letterSpacing: 1.0,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _signUpMode = !_signUpMode;
                          _error = null;
                        }),
                child: Text(
                  _signUpMode
                      ? 'Already have an operator account? Sign in'
                      : 'First time setup? Create admin account',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnimatedFocusField extends StatelessWidget {
  const _AnimatedFocusField({required this.focusNode, required this.child});

  final FocusNode focusNode;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: focusNode,
      builder: (context, child) {
        final focused = focusNode.hasFocus;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AdminPalette.radiusMd),
            boxShadow: focused
                ? [
                    BoxShadow(
                      color: AdminPalette.neonRed.withValues(alpha: 0.14),
                      blurRadius: 12,
                    ),
                  ]
                : const [],
          ),
          child: child,
        );
      },
      child: child,
    );
  }
}

class _HeroBrand extends StatelessWidget {
  const _HeroBrand({required this.centered});

  final bool centered;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        _GeometricEmblem(),
        const SizedBox(height: 16),
        Text(
          'Aegis Admin',
          style: AdminMono.code(
            context,
            color: AdminPalette.textMuted,
            size: 11,
            weight: FontWeight.w700,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: AdminPalette.neonRed.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: AdminPalette.neonRed.withValues(alpha: 0.32)),
          ),
          child: Text(
            'AEGIS // COMMAND CONSOLE',
            style: AdminMono.code(
              context,
              color: AdminPalette.neonRed,
              size: 10.5,
              weight: FontWeight.w700,
              letterSpacing: 1.3,
            ),
          ),
        ),
        const SizedBox(height: 12),
        ShaderMask(
          shaderCallback: (bounds) => AdminPalette.heroTextGradient.createShader(bounds),
          child: Text(
            'Unified Device Control',
            textAlign: centered ? TextAlign.center : TextAlign.start,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: -0.8,
              height: 1.15,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Monitor enrolled endpoints, dispatch commands, and audit shared files from a hardened operator interface.',
          textAlign: centered ? TextAlign.center : TextAlign.start,
          style: const TextStyle(
            color: AdminPalette.textMuted,
            fontSize: 13.5,
            height: 1.5,
          ),
        ),
      ],
    );
  }
}

/// Geometric red cyberpunk reticle surrounding the security emblem.
class _GeometricEmblem extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 76,
      height: 76,
      child: CustomPaint(
        painter: _ReticlePainter(),
        child: Center(
          child: Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  AdminPalette.neonRed.withValues(alpha: 0.24),
                  AdminPalette.electricRed.withValues(alpha: 0.08),
                  Colors.transparent,
                ],
              ),
              border: Border.all(
                color: AdminPalette.neonRed.withValues(alpha: 0.55),
                width: 1.4,
              ),
            ),
            child: const Icon(
              Icons.shield_outlined,
              size: 26,
              color: AdminPalette.neonRed,
            ),
          ),
        ),
      ),
    );
  }
}

class _ReticlePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AdminPalette.neonRed.withValues(alpha: 0.45)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke;

    const len = 12.0;
    final w = size.width;
    final h = size.height;

    // Top-left bracket
    canvas.drawPath(
      Path()
        ..moveTo(0, len)
        ..lineTo(0, 0)
        ..lineTo(len, 0),
      paint,
    );
    // Top-right bracket
    canvas.drawPath(
      Path()
        ..moveTo(w - len, 0)
        ..lineTo(w, 0)
        ..lineTo(w, len),
      paint,
    );
    // Bottom-left bracket
    canvas.drawPath(
      Path()
        ..moveTo(0, h - len)
        ..lineTo(0, h)
        ..lineTo(len, h),
      paint,
    );
    // Bottom-right bracket
    canvas.drawPath(
      Path()
        ..moveTo(w - len, h)
        ..lineTo(w, h)
        ..lineTo(w, h - len),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _ReticlePainter oldDelegate) => false;
}
