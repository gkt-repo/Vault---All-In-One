import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

import '../../core/vault/biometric_key.dart';
import '../../core/vault/vault_manager.dart';
import '../../core/vault/vault_session.dart';
import '../home/home_screen.dart';

/// Root gate: shows the launch chooser (Login / Register / Skip) until a space
/// is unlocked, then reveals the app. Because it watches [VaultSession], locking
/// from anywhere in the app returns the user here automatically.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  bool _attemptedAutoUnlock = false;
  bool _autoUnlockInProgress = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_attemptedAutoUnlock) return;
    _attemptedAutoUnlock = true;
    // Wait until providers are available, then silently try the one space the
    // user explicitly configured for no startup authentication. A failure is
    // intentionally invisible: the normal Login screen remains usable.
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryAutoUnlock());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The root app locks a vault when backgrounded. In no-auth mode, returning
    // to the foreground should reopen the chosen encrypted space without a
    // prompt, just like a cold launch does.
    if (state == AppLifecycleState.resumed) _tryAutoUnlock();
  }

  Future<void> _tryAutoUnlock() async {
    if (!mounted ||
        _autoUnlockInProgress ||
        context.read<VaultSession>().isUnlocked) {
      return;
    }
    _autoUnlockInProgress = true;
    try {
      await context.read<VaultManager>().autoUnlock();
    } catch (_) {
      // The regular login UI remains available if secure storage is unavailable.
    } finally {
      _autoUnlockInProgress = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final unlocked = context.watch<VaultSession>().isUnlocked;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 600),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (Widget child, Animation<double> animation) {
        if (child.key == const ValueKey('home')) {
          return FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1.0).animate(animation),
              child: child,
            ),
          );
        }
        return FadeTransition(opacity: animation, child: child);
      },
      child: unlocked
          ? const HomeScreen(key: ValueKey('home'))
          : const _LaunchScreen(key: ValueKey('launch')),
    );
  }
}

class _LaunchScreen extends StatelessWidget {
  const _LaunchScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      body: Stack(
        children: [
          // Ambient gradient wash
          const _AmbientBackdrop(),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 8),
                      const Center(child: _LogoBadge()),
                      const SizedBox(height: 32),
                      Text(
                        'Vault',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.displaySmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.5,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 6),
                      ShaderMask(
                        shaderCallback: (bounds) => LinearGradient(
                          colors: [
                            scheme.primary,
                            Color.lerp(scheme.primary, scheme.tertiary, 0.6)!,
                          ],
                        ).createShader(bounds),
                        child: Text(
                          'ALL IN ONE',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 4.5,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Your private, fully‑encrypted space.\nUnlock it, or continue as a guest.',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                          height: 1.55,
                          letterSpacing: -0.1,
                        ),
                      ),
                      const SizedBox(height: 24),
                      const Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _TrustChip(
                            icon: Icons.lock_rounded,
                            label: 'Encrypted',
                          ),
                          _TrustChip(
                            icon: Icons.fingerprint_rounded,
                            label: 'Biometric',
                          ),
                          _TrustChip(
                            icon: Icons.cloud_off_rounded,
                            label: 'Offline',
                          ),
                        ],
                      ),
                      const SizedBox(height: 40),

                      // Login button
                      _GradientButton(
                        icon: Icons.fingerprint_rounded,
                        label: 'Login',
                        onPressed: () => _open(context, _CredentialMode.login),
                        scheme: scheme,
                      ),

                      const SizedBox(height: 12),

                      // Register button
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                          side: BorderSide(
                            color: scheme.outlineVariant.withValues(alpha: 1.5),
                            width: 1.2,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          textStyle: GoogleFonts.inter(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                        icon: const Icon(Icons.add_moderator_rounded),
                        label: const Text('Register new space'),
                        onPressed: () =>
                            _open(context, _CredentialMode.register),
                      ),

                      const SizedBox(height: 20),

                      // Guest button
                      Center(
                        child: TextButton.icon(
                          onPressed: () => _skip(context),
                          icon: Icon(
                            Icons.arrow_forward_rounded,
                            size: 16,
                            color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                          ),
                          label: Text(
                            'Continue as guest',
                            style: GoogleFonts.inter(
                              color: scheme.onSurfaceVariant
                                  .withValues(alpha: 0.7),
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                      Text(
                        'Guest data is wiped on exit',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant.withValues(
                            alpha: isDark ? 0.4 : 0.5,
                          ),
                          letterSpacing: 0.1,
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _open(BuildContext context, _CredentialMode mode) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => _CredentialScreen(mode: mode)),
    );
  }

  Future<void> _skip(BuildContext context) async {
    final manager = context.read<VaultManager>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await manager.skipGuest();
      // Session update rebuilds AuthGate into HomeScreen.
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not start guest session: $e')),
      );
    }
  }
}

// ─── Gradient action button ───────────────────────────────────────────────────

class _GradientButton extends StatelessWidget {
  const _GradientButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    required this.scheme,
  });
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            scheme.primary,
            Color.lerp(scheme.primary, scheme.tertiary, 0.4)!,
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onPressed,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: Colors.white, size: 20),
              const SizedBox(width: 10),
              Text(
                label,
                style: GoogleFonts.inter(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                  letterSpacing: 0.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Ambient backdrop ─────────────────────────────────────────────────────────

/// Layered radial gradients giving the launch screen depth.
class _AmbientBackdrop extends StatelessWidget {
  const _AmbientBackdrop();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.expand(
      child: CustomPaint(
        painter: _AmbientPainter(
          primaryColor: scheme.primary,
          tertiaryColor: scheme.tertiary,
          isDark: Theme.of(context).brightness == Brightness.dark,
        ),
      ),
    );
  }
}

class _AmbientPainter extends CustomPainter {
  final Color primaryColor;
  final Color tertiaryColor;
  final bool isDark;

  _AmbientPainter({
    required this.primaryColor,
    required this.tertiaryColor,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final alphaTop = isDark ? 0.20 : 0.14;
    final alphaBottom = isDark ? 0.08 : 0.06;

    // Top-center radial glow
    final topPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0, -0.8),
        radius: 0.9,
        colors: [
          primaryColor.withValues(alpha: alphaTop),
          primaryColor.withValues(alpha: 0.0),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, topPaint);

    // Bottom-right accent
    final bottomPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(1.0, 1.0),
        radius: 0.7,
        colors: [
          tertiaryColor.withValues(alpha: alphaBottom),
          tertiaryColor.withValues(alpha: 0.0),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bottomPaint);
  }

  @override
  bool shouldRepaint(_AmbientPainter old) =>
      old.primaryColor != primaryColor ||
      old.tertiaryColor != tertiaryColor ||
      old.isDark != isDark;
}

// ─── Logo badge with pulse ────────────────────────────────────────────────────

/// Hero logo with a gentle pulsing glow animation.
class _LogoBadge extends StatefulWidget {
  const _LogoBadge();

  @override
  State<_LogoBadge> createState() => _LogoBadgeState();
}

class _LogoBadgeState extends State<_LogoBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _glow;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    )..repeat(reverse: true);
    _glow = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _glow,
      builder: (context, child) {
        final glowAlpha = 0.35 + _glow.value * 0.25;
        final glowSpread = -4.0 + _glow.value * 6.0;
        return Stack(
          alignment: Alignment.center,
          children: [
            // Outer halo ring
            Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    scheme.primary.withValues(alpha: _glow.value * 0.14),
                    scheme.primary.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
            // Inner badge
            child!,
          ],
        );
      },
      child: Builder(
        builder: (context) {
          final scheme = Theme.of(context).colorScheme;
          return AnimatedBuilder(
            animation: _glow,
            builder: (context, child) {
              final glowAlpha = 0.38 + _glow.value * 0.22;
              return Container(
                width: 104,
                height: 104,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(30),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.lerp(scheme.primary, Colors.white, 0.20)!,
                      scheme.primary,
                      Color.lerp(scheme.primary, Colors.black, 0.25)!,
                    ],
                    stops: const [0.0, 0.5, 1.0],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: scheme.primary.withValues(alpha: glowAlpha),
                      blurRadius: 28 + _glow.value * 16,
                      spreadRadius: -4 + _glow.value * 4,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.shield_moon_rounded,
                  size: 50,
                  color: Colors.white,
                ),
              );
            },
          );
        },
      ),
    );
  }
}

// ─── Trust chip ───────────────────────────────────────────────────────────────

/// A small pill highlighting a security guarantee.
class _TrustChip extends StatelessWidget {
  const _TrustChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
      decoration: BoxDecoration(
        color: isDark
            ? scheme.primary.withValues(alpha: 0.10)
            : scheme.primary.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: scheme.primary.withValues(alpha: isDark ? 0.22 : 0.15),
          width: 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.primary),
          const SizedBox(width: 6),
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              color: scheme.primary,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Credential screen ────────────────────────────────────────────────────────

enum _CredentialMode { login, register }

class _CredentialScreen extends StatefulWidget {
  const _CredentialScreen({required this.mode});
  final _CredentialMode mode;

  @override
  State<_CredentialScreen> createState() => _CredentialScreenState();
}

class _CredentialScreenState extends State<_CredentialScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  bool get _isRegister => widget.mode == _CredentialMode.register;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final manager = context.read<VaultManager>();
    // Capture the navigator before any await so it is safe to use after
    // async gaps without triggering use_build_context_synchronously.
    final navigator = Navigator.of(context);
    final pw = _password.text;

    if (pw.isEmpty) {
      setState(() => _error = 'Enter a password');
      return;
    }
    if (_isRegister && pw != _confirm.text) {
      setState(() => _error = 'Passwords do not match');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_isRegister) {
        await manager.register(pw);
        // First-time space setup: offer to configure startup authentication
        // right now, while the password is still in scope, so the user
        // doesn't need to hunt for this in Settings → Security later.
        if (mounted) {
          await _showFirstTimeAuthSetup(context, manager, pw);
        }
      } else {
        await manager.login(pw);
      }
      // Success: pop back to the gate, which now shows HomeScreen.
      if (mounted) navigator.popUntil((r) => r.isFirst);
    } on BiometricException catch (e) {
      setState(() {
        _busy = false;
        _error = e.isInvalidated
            ? 'Fingerprints changed — protected spaces can no longer be opened.'
            : e.code == 'unavailable'
            ? 'No fingerprint available. Enrol one in system settings.'
            : 'Fingerprint check cancelled.';
      });
    } on VaultException catch (e) {
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e, st) {
      // Surface the full error + origin in logcat/`flutter logs` so the exact
      // throwing frame is visible (the snackbar truncates long messages).
      debugPrint('register/login failed: $e\n$st');
      setState(() {
        _busy = false;
        _error = 'Something went wrong: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      body: Stack(
        children: [
          const _AmbientBackdrop(),
          SafeArea(
            child: Column(
              children: [
                // Custom top bar
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Text(
                          _isRegister ? 'Register Space' : 'Login',
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
                    children: [
                      // Header card
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: isDark
                              ? scheme.primary.withValues(alpha: 0.08)
                              : scheme.primary.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: scheme.primary.withValues(alpha: 0.14),
                            width: 1.0,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color.lerp(
                                      scheme.primary,
                                      Colors.white,
                                      0.2,
                                    )!,
                                    scheme.primary,
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(14),
                                boxShadow: [
                                  BoxShadow(
                                    color: scheme.primary.withValues(alpha: 0.32),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Icon(
                                _isRegister
                                    ? Icons.add_moderator_rounded
                                    : Icons.fingerprint_rounded,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(
                                _isRegister
                                    ? 'Choose a strong password for a new, fully-encrypted space.'
                                    : 'Enter your space password to unlock with biometrics.',
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  color: scheme.onSurfaceVariant,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 28),
                      TextField(
                        controller: _password,
                        obscureText: _obscure,
                        enabled: !_busy,
                        autofocus: true,
                        style: GoogleFonts.inter(fontSize: 15),
                        decoration: InputDecoration(
                          labelText: 'Password',
                          errorText: _error,
                          prefixIcon: const Icon(Icons.lock_outline_rounded),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscure
                                  ? Icons.visibility_rounded
                                  : Icons.visibility_off_rounded,
                              size: 20,
                            ),
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                          ),
                        ),
                      ),
                      if (_isRegister) ...[
                        const SizedBox(height: 14),
                        TextField(
                          controller: _confirm,
                          obscureText: _obscure,
                          enabled: !_busy,
                          style: GoogleFonts.inter(fontSize: 15),
                          decoration: const InputDecoration(
                            labelText: 'Confirm password',
                            prefixIcon: Icon(Icons.lock_outline_rounded),
                          ),
                        ),
                        const SizedBox(height: 20),
                        // Warning box with left accent bar
                        IntrinsicHeight(
                          child: Row(
                            children: [
                              Container(
                                width: 4,
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.error,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.errorContainer
                                        .withValues(alpha: 0.55),
                                    borderRadius: const BorderRadius.horizontal(
                                      right: Radius.circular(14),
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Icon(
                                        Icons.warning_amber_rounded,
                                        color: theme.colorScheme.onErrorContainer,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          'There is NO recovery. If you forget this password, the '
                                          'space and its data are gone forever.\n\n'
                                          'Changing fingerprints in system settings permanently '
                                          'invalidates this space — even with the correct password.',
                                          style: GoogleFonts.inter(
                                            fontSize: 12.5,
                                            height: 1.55,
                                            color: theme.colorScheme
                                                .onErrorContainer,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 32),
                      // Submit button with gradient
                      _GradientButton(
                        icon: Icons.fingerprint_rounded,
                        label: _busy
                            ? 'Awaiting biometrics…'
                            : _isRegister
                            ? 'Create space'
                            : 'Unlock',
                        onPressed: _busy ? () {} : _submit,
                        scheme: scheme,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Shows a bottom sheet after first-time registration asking whether the user
  /// wants to skip startup authentication (auto-unlock). The [password] is
  /// passed in directly since it was just entered — no re-prompt needed.
  Future<void> _showFirstTimeAuthSetup(
    BuildContext context,
    VaultManager manager,
    String password,
  ) {
    return showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      showDragHandle: false,
      isScrollControlled: true,
      builder: (_) =>
          _FirstTimeAuthSheet(manager: manager, password: password),
    );
  }
}

// ─── First-time auth setup sheet ─────────────────────────────────────────────

/// Bottom sheet shown once after space creation to let the user choose whether
/// they want startup authentication on or off from the very first launch.
class _FirstTimeAuthSheet extends StatefulWidget {
  const _FirstTimeAuthSheet({
    required this.manager,
    required this.password,
  });

  final VaultManager manager;
  final String password;

  @override
  State<_FirstTimeAuthSheet> createState() => _FirstTimeAuthSheetState();
}

class _FirstTimeAuthSheetState extends State<_FirstTimeAuthSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _enableAutoOpen() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.manager.enableNoAuthentication(widget.password);
      if (mounted) Navigator.pop(context);
    } on BiometricException {
      setState(() {
        _busy = false;
        _error =
            'Fingerprint check failed. You can change this later in Settings → Security.';
      });
    } on VaultException catch (e) {
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _error = 'Could not update: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Icon badge
            Center(
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color.lerp(scheme.primary, Colors.white, 0.20)!,
                      scheme.primary,
                    ],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: scheme.primary.withValues(alpha: 0.35),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.lock_open_rounded,
                  color: Colors.white,
                  size: 30,
                ),
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'Require authentication on startup?',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Each time you open the app, do you want to verify with '
              'your password and fingerprint?',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 14,
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 22),
            // Security note
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: scheme.primaryContainer.withValues(
                  alpha: isDark ? 0.25 : 0.45,
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: scheme.primary.withValues(alpha: 0.16),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'You can change this anytime in Settings → Security.',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: scheme.error,
                ),
              ),
            ],
            const SizedBox(height: 24),
            // "Yes, require auth" — the secure default
            _GradientButton(
              icon: _busy
                  ? Icons.hourglass_top_rounded
                  : Icons.fingerprint_rounded,
              label: _busy ? 'Applying…' : 'Yes, require authentication',
              onPressed: _busy ? () {} : () => Navigator.pop(context),
              scheme: scheme,
            ),
            const SizedBox(height: 10),
            // "No, open automatically" — calls enableNoAuthentication
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                side: BorderSide(color: scheme.outlineVariant, width: 1.2),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: GoogleFonts.inter(
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.lock_open_rounded),
              label: const Text('No, open automatically'),
              onPressed: _busy ? null : _enableAutoOpen,
            ),
          ],
        ),
      ),
    );
  }
}
