import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/backup/backup_service.dart';
import '../../core/settings/settings_provider.dart';
import '../../core/vault/biometric_key.dart';
import '../../core/vault/lock_settings.dart';
import '../../core/vault/picker_guard.dart';
import '../../core/vault/pin_lock.dart';
import '../../core/vault/vault_manager.dart';
import '../../core/vault/vault_session.dart';
import '../registry.dart';
import 'home_order_provider.dart';

Future<void> showSettingsSheet(BuildContext context) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    isDismissible: true,
    enableDrag: true,
    showDragHandle: true,
    builder: (_) => const _SettingsSheet(),
  );
}

class _SettingsSheet extends StatelessWidget {
  const _SettingsSheet();

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final order = context.watch<HomeOrderProvider>();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .82,
        child: DefaultTabController(
          length: 3,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Settings',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
              const TabBar(
                tabs: [
                  Tab(text: 'General'),
                  Tab(text: 'Security'),
                  Tab(text: 'Data'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _generalTab(context, settings, order),
                    _securityTab(context, settings),
                    _dataTab(context),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _generalTab(
    BuildContext context,
    SettingsProvider settings,
    HomeOrderProvider order,
  ) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        SwitchListTile(
          title: const Text('Dark mode'),
          secondary: const Icon(Icons.dark_mode_rounded),
          value: settings.themeMode == ThemeMode.dark,
          onChanged: (_) => settings.toggleDark(),
        ),
        ListTile(
          leading: const Icon(Icons.attach_money_rounded),
          title: const Text('Currency symbol'),
          trailing: Text(
            settings.currency,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          onTap: () => _pickCurrency(context, settings),
        ),
        const Divider(height: 32),
        ListTile(
          leading: const Icon(Icons.restart_alt_rounded),
          title: const Text('Reset tile layout'),
          subtitle: const Text('Restore default order & show all tools'),
          onTap: () {
            order.resetOrder();
            Navigator.pop(context);
          },
        ),
        if (order.hiddenFeatures.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Hidden tools',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          for (final f in order.hiddenFeatures)
            ListTile(
              leading: Icon(f.icon, color: f.color),
              title: Text(f.title),
              trailing: TextButton(
                onPressed: () => order.setHidden(f.id, false),
                child: const Text('Show'),
              ),
            ),
        ],
        const SizedBox(height: 24),
        Center(
          child: Text(
            '${FeatureRegistry.all.length} tools • v1.0.0',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }

  Widget _securityTab(BuildContext context, SettingsProvider settings) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          decoration: BoxDecoration(
            color: scheme.primaryContainer.withValues(alpha: .42),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: scheme.primary.withValues(alpha: .18)),
          ),
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Screenshot protection'),
                subtitle: Text(
                  settings.screenshotProtection
                      ? 'Prevent screenshots and screen recording'
                      : 'Screenshots allowed',
                ),
                secondary: const Icon(Icons.shield_rounded),
                value: settings.screenshotProtection,
                onChanged: (value) => settings.screenshotProtection = value,
              ),
              const _AppLockSection(),
              Builder(
                builder: (context) {
                  final session = context.watch<VaultSession>();
                  if (session.isGuest) return const SizedBox.shrink();
                  final manager = context.read<VaultManager>();
                  return FutureBuilder<bool>(
                    future: manager.noAuthenticationEnabled(),
                    builder: (context, snapshot) {
                      final noAuth = snapshot.data ?? false;
                      return ListTile(
                        leading: Icon(
                          noAuth
                              ? Icons.lock_open_rounded
                              : Icons.fingerprint_rounded,
                        ),
                        title: const Text('Startup authentication'),
                        subtitle: Text(
                          noAuth
                              ? 'No authentication — this space opens automatically'
                              : 'Password + fingerprint required',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () =>
                            _configureStartupAuthentication(context, noAuth),
                      );
                    },
                  );
                },
              ),
              Builder(
                builder: (context) {
                  final session = context.watch<VaultSession>();
                  if (session.isGuest) return const SizedBox.shrink();
                  return ListTile(
                    leading: const Icon(Icons.password_rounded),
                    title: const Text('Change password'),
                    subtitle: const Text(
                      'Re-lock this space under a new password',
                    ),
                    onTap: () => _changePassword(context),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Builder(
          builder: (context) {
            final session = context.watch<VaultSession>();
            return ListTile(
              leading: const Icon(Icons.logout_rounded),
              title: Text(
                session.isGuest ? 'End guest session' : 'Lock / switch space',
              ),
              subtitle: Text(
                session.isGuest
                    ? 'End guest session (its data is wiped)'
                    : 'Lock this space and return to the login screen',
              ),
              onTap: () => _lockSpace(context, session),
            );
          },
        ),
        Builder(
          builder: (context) {
            final session = context.watch<VaultSession>();
            if (session.isGuest) return const SizedBox.shrink();
            return Container(
              margin: const EdgeInsets.only(top: 8),
              decoration: BoxDecoration(
                color: scheme.errorContainer.withValues(alpha: .52),
                borderRadius: BorderRadius.circular(16),
              ),
              child: ListTile(
                leading: Icon(
                  Icons.delete_forever_rounded,
                  color: scheme.error,
                ),
                title: Text(
                  'Delete this space',
                  style: TextStyle(color: scheme.error),
                ),
                subtitle: const Text('Permanently wipe its data — no undo'),
                onTap: () => _deleteSpace(context),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _dataTab(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        ListTile(
          leading: const Icon(Icons.ios_share_rounded),
          title: const Text('Export encrypted backup'),
          subtitle: const Text(
            'Save this space to a portable .aio file, locked with a passphrase',
          ),
          onTap: () => _exportBackup(context),
        ),
        ListTile(
          leading: const Icon(Icons.download_rounded),
          title: const Text('Restore from backup'),
          subtitle: const Text('Merge an .aio file into this space'),
          onTap: () => _restoreBackup(context),
        ),
      ],
    );
  }

  void _pickCurrency(BuildContext context, SettingsProvider settings) {
    const options = ['\$', '€', '£', '₹', '¥', '₩', 'A\$', 'R\$'];
    showDialog(
      context: context,
      builder: (_) => SimpleDialog(
        title: const Text('Currency symbol'),
        children: [
          for (final s in options)
            SimpleDialogOption(
              onPressed: () {
                settings.currency = s;
                Navigator.pop(context);
              },
              child: Text(s, style: const TextStyle(fontSize: 18)),
            ),
        ],
      ),
    );
  }

  Future<void> _lockSpace(BuildContext context, VaultSession session) async {
    final guest = session.isGuest;
    if (guest) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('End guest session?'),
          content: const Text(
            'Guest data is temporary and will be permanently wiped.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('End & wipe'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }
    if (!context.mounted) return;
    // Close the settings sheet first, then lock — locking rebuilds the root
    // AuthGate into the login screen.
    Navigator.pop(context);
    await session.lock();
  }

  Future<void> _configureStartupAuthentication(
    BuildContext context,
    bool noAuthEnabled,
  ) async {
    final enable = !noAuthEnabled;
    if (enable) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Turn off startup authentication?'),
          content: const Text(
            'This space will open automatically whenever the app starts. '
            'Anyone who can open this app on this device can view its data.\n\n'
            'The database and files stay encrypted on disk.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (confirm != true || !context.mounted) return;
    }

    final password = await showDialog<String>(
      context: context,
      builder: (_) => _CurrentPasswordDialog(enable: enable),
    );
    if (password == null || !context.mounted) return;

    final manager = context.read<VaultManager>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _withBusy(
        context,
        enable ? 'Updating protection…' : 'Restoring protection…',
        () => enable
            ? manager.enableNoAuthentication(password)
            : manager.disableNoAuthentication(password),
      );
      if (!context.mounted) return;
      // Re-open Settings to refresh the mode from secure storage.
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            enable
                ? 'This space will now open automatically'
                : 'Password + fingerprint are required again',
          ),
        ),
      );
    } on BiometricException {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Fingerprint check failed — protection was not changed',
          ),
        ),
      );
    } on VaultException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not update protection: $e')),
      );
    }
  }

  // ---- Backup / restore ---------------------------------------------------

  Future<void> _exportBackup(BuildContext context) async {
    final pass = await showDialog<String>(
      context: context,
      builder: (_) => const _PassphraseDialog(
        title: 'Backup passphrase',
        message:
            'This passphrase encrypts the backup file and is the ONLY way to '
            'restore it. It is independent of your space password and your '
            'fingerprint, so the backup works on any device — but there is no '
            'recovery if you forget it.',
        confirm: true,
      ),
    );
    if (pass == null || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      final file = await _withBusy(
        context,
        'Encrypting backup…',
        () => BackupService.export(pass),
      );
      if (file == null) return;
      // Guarded so the share sheet's pause doesn't lock the session mid-share.
      await PickerGuard.run(
        () => Share.shareXFiles([
          XFile(file.path),
        ], subject: 'Vault - All in one backup'),
      );
    } on BackupException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Backup failed: $e')));
    }
  }

  Future<void> _restoreBackup(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final picked = await PickerGuard.run(() => FilePicker.platform.pickFiles());
    final path = picked?.files.single.path;
    if (path == null) return;
    final bytes = await File(path).readAsBytes();
    if (!context.mounted) return;

    final proceed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Restore into this space?'),
        content: const Text(
          'The backup is merged into the space that is open now. Existing '
          'items are kept; matching items are overwritten by the backup.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (proceed != true || !context.mounted) return;

    final pass = await showDialog<String>(
      context: context,
      builder: (_) => const _PassphraseDialog(
        title: 'Backup passphrase',
        message: 'Enter the passphrase this backup was exported with.',
      ),
    );
    if (pass == null || !context.mounted) return;

    try {
      final result = await _withBusy(
        context,
        'Restoring…',
        () => BackupService.restore(bytes, pass),
      );
      if (result == null) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Restored: ${result.rowsMerged} items, ${result.mediaRestored} files',
          ),
        ),
      );
    } on BackupException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Restore failed: $e')));
    }
  }

  // ---- Space management ---------------------------------------------------

  Future<void> _changePassword(BuildContext context) async {
    final result = await showDialog<_ChangePwResult>(
      context: context,
      builder: (_) => const _ChangePasswordDialog(),
    );
    if (result == null || !context.mounted) return;

    final manager = context.read<VaultManager>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _withBusy(
        context,
        'Updating…',
        () => manager.changePassword(result.current, result.next),
      );
      messenger.showSnackBar(const SnackBar(content: Text('Password changed')));
    } on BiometricException {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Fingerprint check failed — password not changed'),
        ),
      );
    } on VaultException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Could not change: $e')));
    }
  }

  Future<void> _deleteSpace(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete this space?'),
        content: const Text(
          'This permanently wipes this space, its database and all its media. '
          'There is no recovery unless you have an exported backup.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete forever'),
          ),
        ],
      ),
    );
    if (confirm != true || !context.mounted) return;

    final manager = context.read<VaultManager>();
    final messenger = ScaffoldMessenger.of(context);
    // Close the sheet before deleting — deletion locks the session, which
    // rebuilds the root gate back to the login screen.
    Navigator.pop(context);
    try {
      await manager.deleteCurrentSpace();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Delete failed: $e')));
    }
  }

  /// Show a blocking progress dialog while [task] runs, tearing it down after.
  Future<T?> _withBusy<T>(
    BuildContext context,
    String label,
    Future<T> Function() task,
  ) async {
    final nav = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BusyDialog(label: label),
    );
    try {
      return await task();
    } finally {
      if (nav.canPop()) nav.pop();
    }
  }
}

class _BusyDialog extends StatelessWidget {
  const _BusyDialog({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      content: Row(
        children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 20),
          Expanded(child: Text(label)),
        ],
      ),
    );
  }
}

/// Collects the existing space password before a startup-protection change.
/// The manager separately requests a fresh fingerprint and verifies both
/// factors against the slot, so this dialog never treats the open session as
/// sufficient proof to weaken protection.
class _CurrentPasswordDialog extends StatefulWidget {
  const _CurrentPasswordDialog({required this.enable});
  final bool enable;

  @override
  State<_CurrentPasswordDialog> createState() => _CurrentPasswordDialogState();
}

class _CurrentPasswordDialogState extends State<_CurrentPasswordDialog> {
  final _password = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _submit() {
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter your current password');
      return;
    }
    Navigator.pop(context, _password.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.enable
            ? 'Confirm password + fingerprint'
            : 'Restore password + fingerprint',
      ),
      content: TextField(
        controller: _password,
        autofocus: true,
        obscureText: true,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: 'Current password',
          errorText: _error,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Continue')),
      ],
    );
  }
}

/// Prompt for a passphrase, optionally requiring a matching confirmation.
class _PassphraseDialog extends StatefulWidget {
  const _PassphraseDialog({
    required this.title,
    required this.message,
    this.confirm = false,
  });
  final String title;
  final String message;
  final bool confirm;

  @override
  State<_PassphraseDialog> createState() => _PassphraseDialogState();
}

class _PassphraseDialogState extends State<_PassphraseDialog> {
  final _pass = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _pass.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final pass = _pass.text;
    if (pass.isEmpty) {
      setState(() => _error = 'Enter a passphrase');
      return;
    }
    if (widget.confirm && pass != _confirm.text) {
      setState(() => _error = 'Passphrases do not match');
      return;
    }
    Navigator.pop(context, pass);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.message, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          TextField(
            controller: _pass,
            obscureText: _obscure,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Passphrase',
              errorText: _error,
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          if (widget.confirm)
            TextField(
              controller: _confirm,
              obscureText: _obscure,
              decoration: const InputDecoration(
                labelText: 'Confirm passphrase',
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('OK')),
      ],
    );
  }
}

class _ChangePwResult {
  _ChangePwResult(this.current, this.next);
  final String current;
  final String next;
}

/// Collects the current + new password for a space password change.
class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog();

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    if (_next.text.isEmpty) {
      setState(() => _error = 'Enter a new password');
      return;
    }
    if (_next.text != _confirm.text) {
      setState(() => _error = 'New passwords do not match');
      return;
    }
    Navigator.pop(context, _ChangePwResult(_current.text, _next.text));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Change password'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Your fingerprint will be requested. Only this password changes — '
            'your data is not re-encrypted.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _current,
            obscureText: true,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Current password',
              errorText: _error,
            ),
          ),
          TextField(
            controller: _next,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'New password'),
          ),
          TextField(
            controller: _confirm,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Confirm new password',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Change')),
      ],
    );
  }
}

/// The App Lock rows in Settings: the PIN (set/change/disable) and the idle
/// auto-lock timeout. Both live in the currently-unlocked space's encrypted
/// prefs, so their state is read asynchronously and refreshed after each edit.
class _AppLockSection extends StatefulWidget {
  const _AppLockSection();

  @override
  State<_AppLockSection> createState() => _AppLockSectionState();
}

class _AppLockSectionState extends State<_AppLockSection> {
  bool? _hasPin;
  int _idleMinutes = LockSettings.defaultIdleMinutes;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final hasPin = await PinLock.instance.isSet();
    final idle = await LockSettings.idleMinutes();
    if (!mounted) return;
    setState(() {
      _hasPin = hasPin;
      _idleMinutes = idle;
    });
  }

  Future<void> _editPin() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _PinDialog(hasPin: _hasPin ?? false),
    );
    if (changed == true) await _reload();
  }

  Future<void> _editIdle() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Auto-lock after inactivity'),
            ),
            for (final m in LockSettings.choices)
              ListTile(
                title: Text(LockSettings.label(m)),
                trailing: m == _idleMinutes
                    ? const Icon(Icons.check, color: Colors.green)
                    : null,
                onTap: () => Navigator.pop(context, m),
              ),
          ],
        ),
      ),
    );
    if (picked != null) {
      await LockSettings.setIdleMinutes(picked);
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasPin = _hasPin ?? false;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.lock_rounded),
          title: const Text('App Lock (PIN)'),
          subtitle: Text(
            hasPin ? 'Enabled — gates locked notes & documents' : 'Not set',
          ),
          trailing: Icon(hasPin ? Icons.check_circle : Icons.chevron_right),
          onTap: _editPin,
        ),
        ListTile(
          leading: const Icon(Icons.timer_outlined),
          title: const Text('Auto-lock'),
          subtitle: Text(LockSettings.label(_idleMinutes)),
          trailing: const Icon(Icons.chevron_right),
          onTap: _editIdle,
        ),
      ],
    );
  }
}

/// Dialog for setting, changing, or disabling the app PIN.
///
/// When a PIN is already set, the current PIN must be entered correctly
/// (subject to the same rate-limited lockout as the unlock gates) before a new
/// one can be saved or the PIN disabled — otherwise anyone could clear it
/// without knowing it. Pops `true` when the PIN was changed.
class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.hasPin});

  final bool hasPin;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _currentController = TextEditingController();
  final _newController = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _currentController.dispose();
    _newController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    if (widget.hasPin) {
      final result = await PinLock.instance.verify(
        _currentController.text.trim(),
      );
      if (!result.isOk) {
        setState(() {
          _busy = false;
          _error = result.status == PinStatus.lockedOut
              ? 'Too many attempts — try again later'
              : 'Incorrect current PIN';
        });
        return;
      }
    }

    final next = _newController.text.trim();
    if (next.isNotEmpty && next.length < 4) {
      setState(() {
        _busy = false;
        _error = 'PIN must be at least 4 digits';
      });
      return;
    }

    if (next.isEmpty) {
      await PinLock.instance.disable();
    } else {
      await PinLock.instance.setPin(next);
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final hasPin = widget.hasPin;
    return AlertDialog(
      title: const Text('App PIN'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasPin)
            TextField(
              controller: _currentController,
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 6,
              autofocus: true,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: 'Current PIN',
                errorText: _error,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
          TextField(
            controller: _newController,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            autofocus: !hasPin,
            enabled: !_busy,
            decoration: InputDecoration(
              labelText: hasPin ? 'New PIN' : 'PIN',
              hintText: 'Leave empty to disable',
              errorText: hasPin ? null : _error,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
