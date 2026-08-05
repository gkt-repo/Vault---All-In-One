import 'package:flutter/material.dart';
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
    if (unlocked) return const HomeScreen();
    return const _LaunchScreen();
  }
}

class _LaunchScreen extends StatelessWidget {
  const _LaunchScreen();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      body: Stack(
        children: [
          // Ambient gradient wash behind everything, anchored to the top so the
          // hero logo feels lit from above.
          const _AmbientBackdrop(),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 12),
                      const Center(child: _LogoBadge()),
                      const SizedBox(height: 28),
                      Text(
                        'Vault',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.displaySmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Vault - All in one',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 3,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Your private, fully-encrypted space.\nUnlock it, or continue as a guest.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 20),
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
                      const SizedBox(height: 36),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(54),
                          textStyle: theme.textTheme.titleMedium,
                        ),
                        icon: const Icon(Icons.fingerprint_rounded),
                        label: const Text('Login'),
                        onPressed: () => _open(context, _CredentialMode.login),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(54),
                          side: BorderSide(color: scheme.outlineVariant),
                        ),
                        icon: const Icon(Icons.add_moderator_rounded),
                        label: const Text('Register new space'),
                        onPressed: () =>
                            _open(context, _CredentialMode.register),
                      ),
                      const SizedBox(height: 16),
                      TextButton.icon(
                        onPressed: () => _skip(context),
                        icon: Icon(
                          Icons.arrow_forward_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                        label: Text(
                          'Continue as guest',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ),
                      Text(
                        'Guest data is wiped on exit',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant.withValues(
                            alpha: isDark ? 0.5 : 0.6,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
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
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => _CredentialScreen(mode: mode)));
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

/// Soft radial gradient that tints the top of the screen with the brand colour,
/// giving the launch screen depth without any heavy imagery.
class _AmbientBackdrop extends StatelessWidget {
  const _AmbientBackdrop();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0, -0.85),
          radius: 1.1,
          colors: [
            scheme.primary.withValues(alpha: 0.18),
            scheme.surfaceContainerLowest.withValues(alpha: 0.0),
          ],
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}

/// The hero logo: a rounded, gradient-filled tile with a subtle glow.
class _LogoBadge extends StatelessWidget {
  const _LogoBadge();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 96,
      height: 96,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(scheme.primary, Colors.white, 0.18)!,
            scheme.primary,
            Color.lerp(scheme.primary, Colors.black, 0.22)!,
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.45),
            blurRadius: 32,
            spreadRadius: -6,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: const Icon(
        Icons.shield_moon_rounded,
        size: 48,
        color: Colors.white,
      ),
    );
  }
}

/// A small pill highlighting a security guarantee.
class _TrustChip extends StatelessWidget {
  const _TrustChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.16)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: scheme.primary),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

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
      } else {
        await manager.login(pw);
      }
      // Success: pop back to the gate, which now shows HomeScreen.
      navigator.popUntil((r) => r.isFirst);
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
    return Scaffold(
      appBar: AppBar(title: Text(_isRegister ? 'Register space' : 'Login')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              _isRegister
                  ? 'Choose a password for a brand-new, fully-encrypted space. '
                        'Your fingerprint is required alongside it every time.'
                  : 'Enter your space password. Your fingerprint will be '
                        'requested to unlock.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _password,
              obscureText: _obscure,
              enabled: !_busy,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Password',
                errorText: _error,
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscure ? Icons.visibility : Icons.visibility_off,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            if (_isRegister) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _confirm,
                obscureText: _obscure,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Confirm password',
                ),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: theme.colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'There is NO recovery. If you forget this password, the '
                        'space and its data are gone forever.\n\n'
                        'Your fingerprint is part of the key. Adding or removing '
                        'a fingerprint in system settings invalidates it, and '
                        'every protected space becomes permanently unopenable — '
                        'even with the correct password. Keep your enrolled '
                        'fingerprints unchanged.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 28),
            FilledButton.icon(
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.fingerprint_rounded),
              label: Text(
                _busy
                    ? 'Working…'
                    : _isRegister
                    ? 'Create space'
                    : 'Unlock',
              ),
              onPressed: _busy ? null : _submit,
            ),
          ],
        ),
      ),
    );
  }
}
