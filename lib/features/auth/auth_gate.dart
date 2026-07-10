import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/vault/biometric_key.dart';
import '../../core/vault/vault_manager.dart';
import '../../core/vault/vault_session.dart';
import '../home/home_screen.dart';

/// Root gate: shows the launch chooser (Login / Register / Skip) until a space
/// is unlocked, then reveals the app. Because it watches [VaultSession], locking
/// from anywhere in the app returns the user here automatically.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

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
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(Icons.shield_moon_rounded,
                      size: 72, color: theme.colorScheme.primary),
                  const SizedBox(height: 16),
                  Text('All In One',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  Text(
                    'Unlock your private space, or continue as a guest.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.outline),
                  ),
                  const SizedBox(height: 32),
                  FilledButton.icon(
                    icon: const Icon(Icons.fingerprint_rounded),
                    label: const Text('Login'),
                    onPressed: () => _open(context, _CredentialMode.login),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.add_moderator_rounded),
                    label: const Text('Register new space'),
                    onPressed: () => _open(context, _CredentialMode.register),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: () => _skip(context),
                    child: const Text('Skip (guest — wiped on exit)'),
                  ),
                ],
              ),
            ),
          ),
        ),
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
      appBar: AppBar(
        title: Text(_isRegister ? 'Register space' : 'Login'),
      ),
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
                      _obscure ? Icons.visibility : Icons.visibility_off),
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
                decoration:
                    const InputDecoration(labelText: 'Confirm password'),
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
                    Icon(Icons.warning_amber_rounded,
                        color: theme.colorScheme.onErrorContainer),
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
                            color: theme.colorScheme.onErrorContainer),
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
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.fingerprint_rounded),
              label: Text(_busy
                  ? 'Working…'
                  : _isRegister
                      ? 'Create space'
                      : 'Unlock'),
              onPressed: _busy ? null : _submit,
            ),
          ],
        ),
      ),
    );
  }
}
