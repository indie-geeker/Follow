import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:follow/core/l10n/l10n.dart';
import 'package:follow/core/config/app_config.dart';
import 'package:follow/core/theme/follow_theme_tokens.dart';
import 'package:follow/core/utils/snackbar_helper.dart';
import 'package:follow/data/providers/auth_provider.dart';
import 'package:follow/data/services/auth/remembered_identifier_store.dart';
import 'package:follow/features/auth/invitation_join_page.dart';
import 'package:follow/router/app_router.dart';
import 'package:follow/shared/widgets/surfaces/aurora_background.dart';
import 'package:follow/shared/widgets/surfaces/glass_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

@RoutePage()
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage>
    with TickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _identifierController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _rememberIdentifier = false;

  // Animation controllers
  late AnimationController _logoController;
  late AnimationController _cardController;
  late AnimationController _shakeController;

  // Animations
  late Animation<double> _logoAnimation;
  late Animation<double> _cardAnimation;
  late Animation<double> _shakeAnimation;

  @override
  void initState() {
    super.initState();
    _initAnimations();
    _loadRememberedIdentifier();
  }

  Future<void> _configureServer(AppLocalizations l10n) async {
    final auth = ref.read(authProvider.notifier);
    var address = AppConfig.apiBaseUrl;
    var busy = false;
    String? error;
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) {
          return PopScope(
            canPop: !busy,
            child: AlertDialog(
              title: Text(l10n.get('serverAddress')),
              content: TextFormField(
                initialValue: address,
                enabled: !busy,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(
                  hintText: 'https://music.example.com',
                  errorText: error,
                  errorMaxLines: 3,
                ),
                onChanged: (value) => address = value,
              ),
              actions: [
                TextButton(
                  onPressed: busy ? null : () => Navigator.pop(dialog),
                  child: Text(l10n.get('cancel')),
                ),
                FilledButton(
                  onPressed: busy
                      ? null
                      : () async {
                          try {
                            AppConfig.validateServerOrigin(address);
                          } on StateError {
                            update(
                              () => error = l10n.get('invalidServerAddress'),
                            );
                            return;
                          }
                          update(() {
                            busy = true;
                            error = null;
                          });
                          try {
                            final switched = await auth.changeServer(address);
                            if (dialog.mounted) Navigator.pop(dialog, switched);
                          } catch (_) {
                            if (dialog.mounted) {
                              update(() {
                                busy = false;
                                error = l10n.get('saveServerFailed');
                              });
                            }
                          }
                        },
                  child: Text(l10n.get('save')),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (!mounted || changed != true) return;
    _identifierController.clear();
    _passwordController.clear();
    setState(() {
      _rememberIdentifier = false;
    });
  }

  Future<void> _openInvitationJoin() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const InvitationJoinPage()),
    );
  }

  void _initAnimations() {
    // Logo breathing animation (started in didChangeDependencies when animations enabled)
    _logoController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    );
    _logoAnimation = Tween<double>(begin: 1.0, end: 1.08).animate(
      CurvedAnimation(parent: _logoController, curve: Curves.easeInOut),
    );

    // Card entrance animation
    _cardController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _cardAnimation = CurvedAnimation(
      parent: _cardController,
      curve: Curves.easeOutBack,
    );

    // Shake animation for validation errors
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _shakeAnimation = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _shakeController, curve: Curves.elasticIn),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      _logoController.stop();
      _logoController.value = 0;
      _cardController.value = 1;
    } else {
      if (!_logoController.isAnimating) {
        _logoController.repeat(reverse: true);
      }
      if (_cardController.status == AnimationStatus.dismissed) {
        _cardController.forward();
      }
    }
  }

  Future<void> _loadRememberedIdentifier() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = RememberedIdentifierStore(prefs);
      await store.migrateLegacyCredentials();
      final identifier = await store.read();
      if (!mounted || identifier == null) return;
      setState(() {
        _rememberIdentifier = true;
        _identifierController.text = identifier;
      });
    } catch (_) {
      // Safe fallback when SharedPreferences is unavailable in isolated tests.
    }
  }

  Future<void> _saveRememberedIdentifier() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = RememberedIdentifierStore(prefs);
      if (_rememberIdentifier) {
        await store.save(_identifierController.text);
      } else {
        await store.clear();
      }
    } catch (_) {
      // Ignore persistence failures when platform channels are unavailable.
    }
  }

  void _triggerShake() {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _shakeController.reset();
    _shakeController.forward();
  }

  @override
  void dispose() {
    _identifierController.dispose();
    _passwordController.dispose();
    _logoController.dispose();
    _cardController.dispose();
    _shakeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final authState = ref.watch(authProvider);

    // Listen for auth state changes
    ref.listen(authProvider, (prev, next) {
      if (next is AuthStateAuthenticated) {
        TextInput.finishAutofillContext();
        context.router.replaceAll([const MainShellRoute()]);
      } else if (next is AuthStateError) {
        _triggerShake();
        SnackBarHelper.showError(context, next.message);
      }
    });

    final isLoading = authState is AuthStateLoading;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: AuroraBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: AnimatedBuilder(
                animation: _cardAnimation,
                builder: (context, child) {
                  // Clamp opacity to valid range (easeOutBack can overshoot)
                  final opacity = _cardAnimation.value.clamp(0.0, 1.0);
                  return Transform.translate(
                    offset: Offset(0, 30 * (1 - _cardAnimation.value)),
                    child: Opacity(opacity: opacity, child: child),
                  );
                },
                child: _buildLoginCard(l10n, isLoading),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoginCard(AppLocalizations l10n, bool isLoading) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: GlassPanel(
        tier: GlassTier.strong,
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 48),
        child: AutofillGroup(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Animated logo
                _buildAnimatedLogo(),
                const SizedBox(height: 20),

                // Title
                Text(
                  'Follow Music',
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: context.followTokens.textPrimary,
                    letterSpacing: 1,
                    shadows: const [
                      Shadow(
                        color: Colors.black26,
                        blurRadius: 10,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),

                // Subtitle
                Text(
                  l10n.get('welcomeBack'),
                  style: TextStyle(
                    fontSize: 15,
                    color: context.followTokens.textSecondary,
                    letterSpacing: 2,
                  ),
                ),
                const SizedBox(height: 36),

                _buildShakeableTextField(
                  controller: _identifierController,
                  label: l10n.get('loginIdentifier'),
                  icon: Icons.person_outline,
                  textInputAction: TextInputAction.next,
                  autofillHints: const [
                    AutofillHints.username,
                    AutofillHints.email,
                  ],
                  validator: (v) => v == null || v.trim().isEmpty
                      ? l10n.get('identifierRequiredError')
                      : null,
                ),
                const SizedBox(height: 20),

                // Password
                _buildShakeableTextField(
                  controller: _passwordController,
                  label: l10n.get('password'),
                  icon: Icons.lock_outline,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.done,
                  autofillHints: const [AutofillHints.password],
                  onFieldSubmitted: (_) {
                    if (!isLoading) _submit();
                  },
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      color: context.followTokens.textSecondary,
                    ),
                    onPressed: () {
                      setState(() => _obscurePassword = !_obscurePassword);
                    },
                  ),
                  validator: (v) {
                    if (v == null || v.length < 6) {
                      return l10n.get('passwordMinError');
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 8),

                // Remember account identifier checkbox
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    setState(
                      () => _rememberIdentifier = !_rememberIdentifier,
                    );
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      children: [
                        Checkbox(
                          value: _rememberIdentifier,
                          materialTapTargetSize: MaterialTapTargetSize.padded,
                          onChanged: (value) {
                            setState(
                              () => _rememberIdentifier = value ?? false,
                            );
                          },
                          side: BorderSide(
                            color: context.followTokens.textSecondary,
                            width: 1.5,
                          ),
                          checkColor: context.followTokens.onBrandPrimary,
                          activeColor: context.followTokens.brandPrimary,
                        ),
                        Expanded(
                          child: Text(
                            l10n.get('rememberIdentifier'),
                            style: TextStyle(
                              color: context.followTokens.textSecondary,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                // Login button
                _buildGradientButton(
                  label: l10n.login,
                  isLoading: isLoading,
                  onPressed: _submit,
                ),
                const SizedBox(height: 16),

                OutlinedButton.icon(
                  key: const ValueKey('login-join-with-invitation'),
                  onPressed: isLoading ? null : _openInvitationJoin,
                  icon: const Icon(Icons.qr_code_2_rounded),
                  label: Text(l10n.get('joinWithInvitation')),
                ),
                const SizedBox(height: 16),

                TextButton.icon(
                  onPressed: isLoading ? null : () => _configureServer(l10n),
                  icon: const Icon(Icons.dns_outlined),
                  label: Text(l10n.get('serverAddress')),
                ),

                // Footer
                Text(
                  '© 2026 Follow Music. All rights reserved.',
                  style: TextStyle(
                    color: context.followTokens.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAnimatedLogo() {
    return AnimatedBuilder(
      animation: _logoAnimation,
      builder: (context, child) {
        return Transform.scale(
          scale: _logoAnimation.value,
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  context.followTokens.brandPrimary,
                  context.followTokens.brandSecondary,
                ],
              ),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: context.followTokens.brandPrimary.withValues(
                    alpha: 0.4,
                  ),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Icon(
              Icons.music_note_rounded,
              size: 40,
              color: context.followTokens.onBrandPrimary,
            ),
          ),
        );
      },
    );
  }

  /// Wraps a text field with shake animation
  Widget _buildShakeableTextField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    Iterable<String>? autofillHints,
    ValueChanged<String>? onFieldSubmitted,
    bool obscureText = false,
    Widget? suffixIcon,
    String? Function(String?)? validator,
  }) {
    return AnimatedBuilder(
      animation: _shakeAnimation,
      builder: (context, child) {
        final shake = math.sin(_shakeAnimation.value * math.pi * 4) * 8;
        return Transform.translate(offset: Offset(shake, 0), child: child);
      },
      child: _buildTextField(
        controller: controller,
        label: label,
        icon: icon,
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        autofillHints: autofillHints,
        onFieldSubmitted: onFieldSubmitted,
        obscureText: obscureText,
        suffixIcon: suffixIcon,
        validator: validator,
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    Iterable<String>? autofillHints,
    ValueChanged<String>? onFieldSubmitted,
    bool obscureText = false,
    Widget? suffixIcon,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      autofillHints: autofillHints,
      onFieldSubmitted: onFieldSubmitted,
      obscureText: obscureText,
      style: TextStyle(color: context.followTokens.textPrimary, fontSize: 15),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: context.followTokens.textSecondary),
        prefixIcon: Icon(icon, color: context.followTokens.textSecondary),
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: context.followTokens.surfaceElevated,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: context.followTokens.glassStandard.border,
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: context.followTokens.glassStandard.border,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: context.followTokens.brandPrimary,
            width: 2,
          ),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.red.shade400),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.red.shade400, width: 2),
        ),
        errorStyle: TextStyle(color: Colors.red.shade300),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
      ),
      validator: validator,
    );
  }

  Widget _buildGradientButton({
    required String label,
    required bool isLoading,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              context.followTokens.brandPrimary,
              context.followTokens.brandSecondary,
            ],
          ),
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: context.followTokens.brandPrimary.withValues(alpha: 0.4),
              blurRadius: 20,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ElevatedButton(
          onPressed: isLoading ? null : onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: isLoading
              ? SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      context.followTokens.onBrandPrimary,
                    ),
                  ),
                )
              : Text(
                  label,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: context.followTokens.onBrandPrimary,
                    letterSpacing: 4,
                  ),
                ),
        ),
      ),
    );
  }

  void _submit() async {
    if (!_formKey.currentState!.validate()) {
      _triggerShake();
      return;
    }

    await _saveRememberedIdentifier();
    await ref
        .read(authProvider.notifier)
        .login(_identifierController.text.trim(), _passwordController.text);
  }
}
