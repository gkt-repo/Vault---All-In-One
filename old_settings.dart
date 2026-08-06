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
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text('Settings', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          SwitchListTile(
            title: const Text('Dark mode'),
            secondary: const Icon(Icons.dark_mode_rounded),
            value: settings.themeMode == ThemeMode.dark,
            onChanged: (_) => settings.toggleDark(),
          ),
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
          ListTile(
            leading: const Icon(Icons.attach_money_rounded),
            title: const Text('Currency symbol'),
            trailing: Text(settings.currency,
                style: Theme.of(context).textTheme.titleMedium),
            onTap: () => _pickCurrency(context, settings),
          ),
          const _AppLockSection(),
          Builder(
            builder: (context) {
              final session = context.watch<VaultSession>();
              return ListTile(
                leading: const Icon(Icons.logout_rounded),
                title: Text(session.isGuest
                    ? 'End guest session'
                    : 'Lock / switch space'),
                subtitle: Text(session.isGuest
                    ? 'End guest session (its data is wiped)'
                    : 'Lock this space and return to the login screen'),
                onTap: () => _lockSpace(context, session),
              );
            },
          ),
          const Divider(height: 32),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text('Backup & restore',
                style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          ListTile(
            leading: const Icon(Icons.ios_share_rounded),
            title: const Text('Export encrypted backup'),
            subtitle: const Text(
                'Save this space to a portable .aio file, locked with a passphrase'),
            onTap: () => _exportBackup(context),
          ),
          ListTile(
            leading: const Icon(Icons.download_rounded),
            title: const Text('Restore from backup'),
            subtitle: const Text('Merge an .aio file into this space'),
            onTap: () => _restoreBackup(context),
          ),
          Builder(
            builder: (context) {
              final session = context.watch<VaultSession>();
              if (session.isGuest) return const SizedBox.shrink();
              return Column(
                children: [
                  const Divider(height: 32),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: Text('This space',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                  ListTile(
                    leading: const Icon(Icons.password_rounded),
                    title: const Text('Change password'),
                    subtitle: const Text(
                        'Re-lock this space under a new password'),
                    onTap: () => _changePassword(context),
                  ),
                  ListTile(
                    leading: Icon(Icons.delete_forever_rounded,
                        color: Theme.of(context).colorScheme.error),
                    title: Text('Delete this space',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                    subtitle: const Text('Permanently wipe its data — no undo'),
                    onTap: () => _deleteSpace(context),
                  ),
                ],
              );
            },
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
              child: Text('Hidden tools', style: TextStyle(fontWeight: FontWeight.w600)),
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
          const SizedBox(height: 8),
          Center(
            child: Text('${FeatureRegistry.all.length} tools • v1.0.0',
                style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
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
              'Guest data is temporary and will be permanently wiped.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('End & wipe')),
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
          context, 'Encrypting backup…', () => BackupService.export(pass));
      if (file == null) return;
      // Guarded so the share sheet's pause doesn't lock the session mid-share.
      await PickerGuard.run(() => Share.shareXFiles([XFile(file.path)],
          subject: 'Vault - All in one backup'));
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
            'items are kept; matching items are overwritten by the backup.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue')),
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
          context, 'Restoring…', () => BackupService.restore(bytes, pass));
      if (result == null) return;
      messenger.showSnackBar(SnackBar(
          content: Text(
              'Restored: ${result.rowsMerged} items, ${result.mediaRestored} files')));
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
      await _withBusy(context, 'Updating…',
          () => manager.changePassword(result.current, result.next));
      messenger.showSnackBar(
          const SnackBar(content: Text('Password changed')));
    } on BiometricException {
      messenger.showSnackBar(const SnackBar(
          content: Text('Fingerprint check failed — password not changed')));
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
            'There is no recovery unless you have an exported backup.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error),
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
      BuildContext context, String label, Future<T> Function() task) async {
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
              decoration:
                  const InputDecoration(labelText: 'Confirm passphrase'),
            ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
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
                labelText: 'Current password', errorText: _error),
          ),
          TextField(
            controller: _next,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'New password'),
          ),
          TextField(
            controller: _confirm,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Confirm new password'),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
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
          subtitle: Text(hasPin
              ? 'Enabled — gates locked notes & documents'
              : 'Not set'),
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
      final result = await PinLock.instance.verify(_currentController.text.trim());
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
