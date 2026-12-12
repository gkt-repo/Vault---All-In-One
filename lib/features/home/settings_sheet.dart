import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/backup/auto_backup_manager.dart';
import '../../core/backup/backup_service.dart';
import '../../core/backup/cloud_backup_service.dart';
import '../../core/settings/settings_provider.dart';
import '../../core/vault/biometric_key.dart';
import '../../core/vault/lock_settings.dart';
import '../../core/vault/picker_guard.dart';
import '../../core/vault/pin_lock.dart';
import '../../core/vault/vault_manager.dart';
import '../../core/vault/vault_session.dart';
import '../../core/widgets/pin_prompt.dart';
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

class _SettingsSheet extends StatefulWidget {
  const _SettingsSheet();

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final order = context.watch<HomeOrderProvider>();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .88,
        child: DefaultTabController(
          length: 3,
          child: Column(
            children: [
              // Header with gradient strip
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Settings',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontSize: 22,
                          letterSpacing: -0.5,
                        ),
                      ),
                    ),
                    Container(
                      height: 36,
                      width: 36,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                  ],
                ),
              ),

              // Custom TabBar
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Container(
                  height: 46,
                  decoration: BoxDecoration(
                    color: isDark
                        ? scheme.surfaceContainerHigh
                        : scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: TabBar(
                    indicator: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      color: scheme.surface,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isDark ? 0.2 : 0.05,
                          ),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: Colors.transparent,
                    labelColor: scheme.primary,
                    unselectedLabelColor: scheme.onSurfaceVariant,
                    labelStyle: GoogleFonts.inter(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                    unselectedLabelStyle: GoogleFonts.inter(
                      fontWeight: FontWeight.w500,
                      fontSize: 14,
                    ),
                    padding: const EdgeInsets.all(4),
                    tabs: const [
                      Tab(text: 'General'),
                      Tab(text: 'Security'),
                      Tab(text: 'Data'),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),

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

  // ─── Shared Components ────────────────────────────────────────────────────────

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        title.toUpperCase(),
        style: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: Theme.of(context).colorScheme.primary,
          letterSpacing: 1.0,
        ),
      ),
    );
  }

  Widget _settingsGroup({required List<Widget> children}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: isDark
            ? []
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Material(
        color: isDark ? scheme.surfaceContainerLow : scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    );
  }

  Widget _settingsDivider() {
    return Divider(
      height: 1,
      indent: 52,
      endIndent: 16,
      color: Theme.of(
        context,
      ).colorScheme.outlineVariant.withValues(alpha: 0.5),
    );
  }

  // ─── General Tab ──────────────────────────────────────────────────────────────

  Widget _generalTab(
    BuildContext context,
    SettingsProvider settings,
    HomeOrderProvider order,
  ) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _sectionHeader('Appearance & Preferences'),
        _settingsGroup(
          children: [
            ListTile(
              leading: const Icon(Icons.brightness_medium_rounded),
              title: const Text('Theme'),
              trailing: DropdownButton<ThemeMode>(
                value: settings.themeMode,
                underline: const SizedBox(),
                focusColor: Colors.transparent,
                items: const [
                  DropdownMenuItem(
                    value: ThemeMode.system,
                    child: Text('System'),
                  ),
                  DropdownMenuItem(
                    value: ThemeMode.light,
                    child: Text('Light'),
                  ),
                  DropdownMenuItem(value: ThemeMode.dark, child: Text('Dark')),
                ],
                onChanged: (mode) {
                  if (mode != null) settings.themeMode = mode;
                },
              ),
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
            ),
            _settingsDivider(),
            ListTile(
              leading: const Icon(Icons.attach_money_rounded),
              title: const Text('Currency symbol'),
              trailing: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.primaryContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  settings.currency,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
              onTap: () => _pickCurrency(context, settings),
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(20),
                ),
              ),
            ),
          ],
        ),

        _sectionHeader('Home Screen'),
        _settingsGroup(
          children: [
            ListTile(
              leading: const Icon(Icons.restart_alt_rounded),
              title: const Text('Reset tile layout'),
              subtitle: const Text('Restore default order & show all tools'),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () {
                order.resetOrder();
                Navigator.pop(context);
              },
              shape: RoundedRectangleBorder(
                borderRadius: order.hiddenFeatures.isEmpty
                    ? BorderRadius.circular(20)
                    : const BorderRadius.vertical(top: Radius.circular(20)),
              ),
            ),
            if (order.hiddenFeatures.isNotEmpty) ...[
              _settingsDivider(),
              ListTile(
                title: Text(
                  'Hidden tools (${order.hiddenFeatures.length})',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                dense: true,
              ),
              for (var i = 0; i < order.hiddenFeatures.length; i++) ...[
                if (i > 0) _settingsDivider(),
                ListTile(
                  leading: Icon(
                    order.hiddenFeatures[i].icon,
                    color: order.hiddenFeatures[i].color,
                    size: 20,
                  ),
                  title: Text(order.hiddenFeatures[i].title),
                  trailing: TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: () =>
                        order.setHidden(order.hiddenFeatures[i].id, false),
                    child: const Text('Show'),
                  ),
                  shape: i == order.hiddenFeatures.length - 1
                      ? const RoundedRectangleBorder(
                          borderRadius: BorderRadius.vertical(
                            bottom: Radius.circular(20),
                          ),
                        )
                      : null,
                ),
              ],
            ],
          ],
        ),

        const SizedBox(height: 32),
        Center(
          child: Column(
            children: [
              Text(
                'CampusVault',
                style: GoogleFonts.inter(
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${FeatureRegistry.all.length} tools • Version 3.0.0',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ─── Security Tab ─────────────────────────────────────────────────────────────

  Widget _securityTab(BuildContext context, SettingsProvider settings) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _sectionHeader('Privacy & Access'),
        _settingsGroup(
          children: [
            SwitchListTile(
              title: const Text('Screenshot protection'),
              subtitle: Text(
                settings.screenshotProtection
                    ? 'Prevent screenshots and screen recording'
                    : 'Screenshots allowed',
              ),
              secondary: Icon(
                Icons.shield_rounded,
                color: settings.screenshotProtection ? scheme.primary : null,
              ),
              value: settings.screenshotProtection,
              onChanged: (value) => settings.screenshotProtection = value,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
            ),
            _settingsDivider(),
            const _AppLockSection(),
            _settingsDivider(),
            const _AppPinSection(),

            Builder(
              builder: (context) {
                final session = context.watch<VaultSession>();
                if (session.isGuest) return const SizedBox.shrink();
                final manager = context.read<VaultManager>();
                return FutureBuilder<bool>(
                  future: manager.noAuthenticationEnabled(),
                  builder: (context, snapshot) {
                    final noAuth = snapshot.data ?? false;
                    return Column(
                      children: [
                        _settingsDivider(),
                        ListTile(
                          leading: Icon(
                            noAuth
                                ? Icons.lock_open_rounded
                                : Icons.fingerprint_rounded,
                          ),
                          title: const Text('Startup authentication'),
                          subtitle: Text(
                            noAuth
                                ? 'Space opens automatically'
                                : 'Password + fingerprint required',
                          ),
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                          ),
                          onTap: () =>
                              _configureStartupAuthentication(context, noAuth),
                        ),
                      ],
                    );
                  },
                );
              },
            ),

            Builder(
              builder: (context) {
                final session = context.watch<VaultSession>();
                if (session.isGuest) return const SizedBox.shrink();
                return Column(
                  children: [
                    _settingsDivider(),
                    ListTile(
                      leading: const Icon(Icons.password_rounded),
                      title: const Text('Change password'),
                      subtitle: const Text('Re-lock with a new password'),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                      ),
                      onTap: () => _changePassword(context),
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(
                          bottom: Radius.circular(20),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),

        _sectionHeader('Session'),
        Builder(
          builder: (context) {
            final session = context.watch<VaultSession>();
            return _settingsGroup(
              children: [
                ListTile(
                  leading: const Icon(Icons.logout_rounded),
                  title: Text(
                    session.isGuest ? 'End guest session' : 'Lock space',
                  ),
                  subtitle: Text(
                    session.isGuest
                        ? 'End guest session (wipes data)'
                        : 'Return to the login screen',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  onTap: () => _lockSpace(context, session),
                ),
              ],
            );
          },
        ),

        Builder(
          builder: (context) {
            final session = context.watch<VaultSession>();
            if (session.isGuest) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionHeader('Danger Zone'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Material(
                    color: isDark
                        ? scheme.errorContainer.withValues(alpha: 0.2)
                        : scheme.errorContainer.withValues(alpha: 0.5),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                      side: BorderSide(
                        color: scheme.error.withValues(alpha: 0.3),
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: Icon(
                        Icons.delete_forever_rounded,
                        color: scheme.error,
                      ),
                      title: Text(
                        'Delete this space permanently',
                        style: TextStyle(
                          color: scheme.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      onTap: () => _deleteSpace(context),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  // ─── Data Tab ─────────────────────────────────────────────────────────────────

  Widget _dataTab(BuildContext context) {
    final session = context.watch<VaultSession>();
    final settings = context.watch<SettingsProvider>();
    final scheme = Theme.of(context).colorScheme;

    if (session.isGuest) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_rounded,
              size: 48,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 16),
            Text(
              'Backup unavailable in guest mode',
              style: GoogleFonts.inter(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        _sectionHeader('Local Backup'),
        _settingsGroup(
          children: [
            ListTile(
              leading: const Icon(Icons.file_download_rounded),
              title: const Text('Export backup'),
              subtitle: const Text('Save encrypted vault data to a file'),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => _exportLocalBackup(context),
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
            ),
            _settingsDivider(),
            ListTile(
              leading: const Icon(Icons.file_upload_rounded),
              title: const Text('Import backup'),
              subtitle: const Text('Restore from a previous backup file'),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onTap: () => _importLocalBackup(context),
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(20),
                ),
              ),
            ),
          ],
        ),

        _sectionHeader('Cloud Backup (Google Drive)'),
        _settingsGroup(
          children: [
            StreamBuilder<GoogleSignInAccount?>(
              initialData: CloudBackupService.currentAccount,
              stream: CloudBackupService.userStream,
              builder: (context, snapshot) {
                final user = snapshot.data;
                if (user == null) {
                  return ListTile(
                    leading: const Icon(Icons.cloud_queue_rounded),
                    title: const Text('Sign in to Google Drive'),
                    subtitle: const Text('Enable automatic cloud backups'),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                    onTap: () async {
                      try {
                        await PickerGuard.run(
                          () => CloudBackupService.signIn(),
                        );
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(e.toString()),
                              duration: const Duration(seconds: 5),
                            ),
                          );
                        }
                      }
                    },
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  );
                }

                return Column(
                  children: [
                    ListTile(
                      leading: CircleAvatar(
                        radius: 16,
                        backgroundImage: user.photoUrl != null
                            ? NetworkImage(user.photoUrl!)
                            : null,
                        child: user.photoUrl == null
                            ? const Icon(Icons.person, size: 20)
                            : null,
                      ),
                      title: Text(user.email),
                      subtitle: const Text('Connected to Google Drive'),
                      trailing: TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: () => CloudBackupService.signOut(),
                        child: const Text('Sign out'),
                      ),
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(20),
                        ),
                      ),
                    ),
                    _settingsDivider(),
                    ListTile(
                      leading: const Icon(Icons.cloud_upload_rounded),
                      title: const Text('Back up now'),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                      ),
                      onTap: () => _runCloudBackup(context, settings),
                    ),
                    _settingsDivider(),
                    ListTile(
                      leading: const Icon(Icons.cloud_download_rounded),
                      title: const Text('Restore from cloud'),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                      ),
                      onTap: () => _runCloudRestore(context),
                    ),
                    _settingsDivider(),
                    ListTile(
                      leading: const Icon(Icons.schedule_rounded),
                      title: const Text('Backup schedule'),
                      subtitle: Text(
                        settings.cloudBackupSchedule == 'none'
                            ? 'Off'
                            : '${settings.cloudBackupSchedule[0].toUpperCase()}${settings.cloudBackupSchedule.substring(1)} · prepares while unlocked, uploads in background',
                      ),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                      ),
                      onTap: () => _pickBackupSchedule(context, settings),
                    ),
                    if (settings.lastCloudBackupTime != null) ...[
                      _settingsDivider(),
                      ListTile(
                        leading: const Icon(Icons.history_rounded),
                        title: const Text('Last backup'),
                        subtitle: Text(
                          DateFormat(
                            'MMM d, y, h:mm a',
                          ).format(settings.lastCloudBackupTime!),
                        ),
                      ),
                    ],
                    _settingsDivider(),
                    ListTile(
                      leading: const Icon(Icons.delete_outline_rounded),
                      title: const Text('Delete cloud backup'),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                      ),
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(
                          bottom: Radius.circular(20),
                        ),
                      ),
                      onTap: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        final confirm = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('Delete Cloud Backup?'),
                            content: const Text(
                              'This will permanently delete the backup file '
                              'from your Google Drive. Your local data will '
                              'not be affected.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context, false),
                                child: const Text('Cancel'),
                              ),
                              FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: Theme.of(
                                    context,
                                  ).colorScheme.error,
                                ),
                                onPressed: () => Navigator.pop(context, true),
                                child: const Text('Delete'),
                              ),
                            ],
                          ),
                        );
                        if (confirm != true) return;
                        try {
                          final scope = await AutoBackupManager.backupId();
                          await CloudBackupService.deleteOldBackups(
                            keepCount: 0,
                            backupId: scope,
                          );
                          await settings.clearCloudBackup(scope);
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text('Cloud backup deleted'),
                            ),
                          );
                        } catch (e) {
                          messenger.showSnackBar(
                            SnackBar(content: Text('Deletion failed: $e')),
                          );
                        }
                      },
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ],
    );
  }

  // ─── Settings Actions ─────────────────────────────────────────────────────────

  Future<void> _pickCurrency(
    BuildContext context,
    SettingsProvider settings,
  ) async {
    final currencies = [
      'USD',
      'EUR',
      'GBP',
      'JPY',
      'INR',
      'AUD',
      'CAD',
      'CHF',
      'CNY',
      'RUB',
      'KRW',
      'BRL',
      'MXN',
      'ZAR',
      'SGD',
      'NZD',
    ]..sort();
    final current = settings.currency;

    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.6,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scrollController) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Select Currency',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: scrollController,
                itemCount: currencies.length,
                itemBuilder: (context, index) {
                  final code = currencies[index];
                  final sym = NumberFormat.simpleCurrency(
                    name: code,
                  ).currencySymbol;
                  return ListTile(
                    leading: Text(
                      sym,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    title: Text(code),
                    trailing: current == sym
                        ? const Icon(Icons.check_rounded)
                        : null,
                    onTap: () => Navigator.pop(context, sym),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );

    if (selected != null) {
      settings.currency = selected;
    }
  }

  Future<void> _pickBackupSchedule(
    BuildContext context,
    SettingsProvider settings,
  ) async {
    final schedule = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Backup Schedule'),
        children: [
          RadioGroup<String>(
            groupValue: settings.cloudBackupSchedule,
            onChanged: (val) => Navigator.pop(context, val),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<String>(
                  title: Text('Off'),
                  value: 'none',
                ),
                RadioListTile<String>(
                  title: Text('Daily'),
                  value: 'daily',
                ),
                RadioListTile<String>(
                  title: Text('Weekly'),
                  value: 'weekly',
                ),
                RadioListTile<String>(
                  title: Text('Monthly'),
                  value: 'monthly',
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (schedule == null || schedule == settings.cloudBackupSchedule) return;

    try {
      if (schedule == 'none') {
        await CloudBackupService.setAutoBackupPassword(null);
        settings.cloudBackupSchedule = schedule;
        await AutoBackupManager.configure(settings);
        return;
      }

      if (!context.mounted) return;

      final password = await _promptForBackupPassword(
        context,
        'Auto Backup Setup',
        'Enter a password to encrypt your automatic cloud backups. This will be stored securely on this device.',
      );

      if (password != null && password.isNotEmpty) {
        await CloudBackupService.setAutoBackupPassword(password);
        settings.cloudBackupSchedule = schedule;
        await AutoBackupManager.configure(settings);
        // Refresh the encrypted snapshot even when the next upload is not due.
        if (context.mounted) {
          final session = context.read<VaultSession>();
          if (!session.isGuest) {
            final key = session.masterKey;
            final scope = await AutoBackupManager.backupId();
            if (!session.isUnlocked || !identical(session.masterKey, key)) {
              return;
            }
            settings.activateBackupScope(scope);
            await AutoBackupManager.checkAndRun(
              settings,
              scope: scope,
              force: true,
              isSessionCurrent: () =>
                  session.isUnlocked &&
                  !session.isGuest &&
                  identical(session.masterKey, key),
            );
          }
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update automatic backup: $e')),
        );
      }
    }
  }

  Future<void> _configureStartupAuthentication(
    BuildContext context,
    bool currentlyNoAuth,
  ) async {
    final manager = context.read<VaultManager>();
    final messenger = ScaffoldMessenger.of(context);
    final theme = Theme.of(context);

    final result = await showDialog<Object?>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PasswordConfirmDialog(
        title: currentlyNoAuth
            ? 'Require Authentication'
            : 'Skip Authentication',
        labelText: currentlyNoAuth ? 'Password' : 'Enter password to confirm',
        confirmLabel: currentlyNoAuth ? 'Confirm' : 'Enable',
        body: currentlyNoAuth
            ? const Text(
                'You will need your password and fingerprint to open this space next time.\n\n'
                'Enter your password now to confirm you remember it.',
              )
            : Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer.withValues(
                    alpha: 0.5,
                  ),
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
                        'Anyone with access to this device will be able to open this space without a password or fingerprint.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
        onConfirm: (pw) => currentlyNoAuth
            ? manager.disableNoAuthentication(pw)
            : manager.enableNoAuthentication(pw),
      ),
    );
    if (!context.mounted) return;
    if (result == true) {
      if (mounted) setState(() {});
      return;
    }
    if (result is BiometricException) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Fingerprint check failed. Check your system security settings.',
          ),
        ),
      );
    } else if (result != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            currentlyNoAuth
                ? 'Could not disable auto-unlock: $result'
                : 'Could not enable auto-unlock: $result',
          ),
        ),
      );
    }
  }

  Future<void> _changePassword(BuildContext context) async {
    final manager = context.read<VaultManager>();
    final messenger = ScaffoldMessenger.of(context);

    final result = await showDialog<Object?>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ChangePasswordDialog(manager: manager),
    );
    if (!context.mounted || result == null) return;
    if (result == true) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Password changed successfully')),
      );
    } else {
      messenger.showSnackBar(
        SnackBar(content: Text('Failed to change password: $result')),
      );
    }
  }

  void _lockSpace(BuildContext context, VaultSession session) {
    Navigator.pop(context); // Close sheet
    session.lock();
  }

  Future<void> _deleteSpace(BuildContext context) async {
    final manager = context.read<VaultManager>();
    final messenger = ScaffoldMessenger.of(context);
    final theme = Theme.of(context);

    final result = await showDialog<Object?>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PasswordConfirmDialog(
        title: 'Delete Space?',
        labelText: 'Enter password to confirm',
        confirmLabel: 'Delete Permanently',
        confirmColor: theme.colorScheme.error,
        body: Text(
          'This will permanently delete the current space and ALL its data '
          '(notes, expenses, passwords, etc.). This cannot be undone.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
        onConfirm: (pw) async {
          if (!await manager.verifyPassword(pw)) {
            throw VaultException('Incorrect password');
          }
        },
      ),
    );

    if (result != true || !context.mounted) {
      if (result != null && result != true && context.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Could not verify space: $result')),
        );
      }
      return;
    }

    try {
      await manager.deleteCurrentSpace();
      // Navigation back to AuthGate is handled automatically because
      // deleteCurrentSpace calls session.lock(), which triggers the root listener.
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not delete space: $e')),
      );
    }
  }

  // Backup actions (unchanged logic)

  Future<String?> _promptForBackupPassword(
    BuildContext context,
    String title,
    String message,
  ) {
    return showDialog<String>(
      context: context,
      builder: (_) => _BackupPasswordDialog(title: title, message: message),
    );
  }

  Future<void> _exportLocalBackup(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final password = await _promptForBackupPassword(
      context,
      'Export Backup',
      'Enter a strong password to encrypt this backup file.',
    );
    if (password == null) return;
    try {
      final file = await BackupService.export(password);
      final date = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final result = await PickerGuard.run(
        () => Share.shareXFiles(
          [XFile(file.path, mimeType: 'application/octet-stream')],
          subject: 'CampusVault_Backup_$date.aio',
          text: 'Encrypted Vault Backup',
        ),
      );
      if (result.status == ShareResultStatus.success) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Backup exported successfully')),
        );
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
  }

  Future<void> _importLocalBackup(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await PickerGuard.run(
        () => FilePicker.platform.pickFiles(type: FileType.any),
      );
      if (result == null || result.files.single.path == null) return;
      if (!context.mounted) return;
      final file = File(result.files.single.path!);
      await _promptAndRestoreBackup(context, file);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Import failed: $e')));
    }
  }

  Future<void> _runCloudBackup(
    BuildContext context,
    SettingsProvider settings,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final password = await _promptForBackupPassword(
      context,
      'Cloud Backup',
      'Enter a password to encrypt this cloud backup.',
    );
    if (password == null) return;
    if (!context.mounted) return;
    final session = context.read<VaultSession>();
    final key = session.masterKey;
    File? file;
    try {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );
      final scope = await AutoBackupManager.backupId();
      file = await BackupService.export(password);
      if (!session.isUnlocked || !identical(session.masterKey, key)) {
        throw BackupException(
          'Vault locked during backup. Please unlock and try again.',
        );
      }
      await CloudBackupService.upload(
        await file.readAsBytes(),
        backupId: scope,
      );
      await settings.recordCloudBackup(scope, DateTime.now());
      if (context.mounted) Navigator.pop(context); // pop loading
      messenger.showSnackBar(
        const SnackBar(content: Text('Cloud backup completed successfully')),
      );
    } catch (e) {
      if (context.mounted) Navigator.pop(context); // pop loading
      messenger.showSnackBar(
        SnackBar(content: Text('Cloud backup failed: $e')),
      );
    } finally {
      if (file != null && await file.exists()) await file.delete();
    }
  }

  Future<void> _runCloudRestore(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    File? tempFile;
    var loadingVisible = false;
    try {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );
      loadingVisible = true;
      final backups = await CloudBackupService.listBackups();
      if (backups.isEmpty) {
        if (context.mounted && loadingVisible) {
          loadingVisible = false;
          Navigator.pop(context);
        }
        messenger.showSnackBar(
          const SnackBar(content: Text('No cloud backup found to restore')),
        );
        return;
      }
      final bytes = await CloudBackupService.download(backups.first.fileId);
      if (context.mounted && loadingVisible) {
        loadingVisible = false;
        Navigator.pop(context); // pop loading
      }

      final tempDir = await getTemporaryDirectory();
      tempFile = File('${tempDir.path}/cloud_restore.aio');
      await tempFile.writeAsBytes(bytes);

      if (context.mounted) {
        await _promptAndRestoreBackup(context, tempFile);
      }
    } catch (e) {
      if (context.mounted && loadingVisible) Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text('Restore failed: $e')));
    } finally {
      if (tempFile != null && await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _promptAndRestoreBackup(BuildContext context, File file) async {
    final messenger = ScaffoldMessenger.of(context);
    final res = await showDialog<RestoreResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RestoreBackupDialog(file: file),
    );
    if (res != null && context.mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Restored ${res.rowsMerged} records and ${res.mediaRestored} media files successfully',
          ),
        ),
      );
    }
  }
}

class _PasswordConfirmDialog extends StatefulWidget {
  const _PasswordConfirmDialog({
    required this.title,
    required this.labelText,
    required this.confirmLabel,
    required this.body,
    required this.onConfirm,
    this.confirmColor,
  });

  final String title;
  final String labelText;
  final String confirmLabel;
  final Widget body;
  final Color? confirmColor;
  final Future<void> Function(String password) onConfirm;

  @override
  State<_PasswordConfirmDialog> createState() => _PasswordConfirmDialogState();
}

class _PasswordConfirmDialogState extends State<_PasswordConfirmDialog> {
  final _ctrl = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final pw = _ctrl.text;
    if (pw.isEmpty) {
      setState(() => _error = 'Enter your password');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onConfirm(pw);
      if (mounted) Navigator.pop(context, true);
    } on VaultException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e) {
      if (mounted) Navigator.pop(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            widget.body,
            const SizedBox(height: 16),
            TextField(
              controller: _ctrl,
              obscureText: true,
              autofocus: true,
              enabled: !_busy,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: widget.labelText,
                errorText: _error,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: widget.confirmColor == null
              ? null
              : FilledButton.styleFrom(backgroundColor: widget.confirmColor),
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog({required this.manager});
  final VaultManager manager;

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _oldCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _oldCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final oldPw = _oldCtrl.text;
    final newPw = _newCtrl.text;
    if (oldPw.isEmpty || newPw.isEmpty) {
      setState(() => _error = 'Enter all fields');
      return;
    }
    if (newPw != _confirmCtrl.text) {
      setState(() => _error = 'New passwords do not match');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.manager.changePassword(oldPw, newPw);
      if (mounted) Navigator.pop(context, true);
    } on VaultException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e) {
      if (mounted) Navigator.pop(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Change Password'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _oldCtrl,
              obscureText: true,
              autofocus: true,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Current password'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _newCtrl,
              obscureText: true,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'New password'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _confirmCtrl,
              obscureText: true,
              enabled: !_busy,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                labelText: 'Confirm new password',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(
                _error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Change'),
        ),
      ],
    );
  }
}

class _BackupPasswordDialog extends StatefulWidget {
  const _BackupPasswordDialog({required this.title, required this.message});
  final String title;
  final String message;

  @override
  State<_BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<_BackupPasswordDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.message),
          const SizedBox(height: 16),
          TextField(
            controller: _ctrl,
            obscureText: true,
            autofocus: true,
            onSubmitted: (_) {
              if (_ctrl.text.isNotEmpty) Navigator.pop(context, _ctrl.text);
            },
            decoration: const InputDecoration(labelText: 'Password'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (_ctrl.text.isNotEmpty) Navigator.pop(context, _ctrl.text);
          },
          child: const Text('OK'),
        ),
      ],
    );
  }
}

class _RestoreBackupDialog extends StatefulWidget {
  const _RestoreBackupDialog({required this.file});
  final File file;

  @override
  State<_RestoreBackupDialog> createState() => _RestoreBackupDialogState();
}

class _RestoreBackupDialogState extends State<_RestoreBackupDialog> {
  final _ctrl = TextEditingController();
  String? _errorText;
  bool _isRestoring = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final pw = _ctrl.text;
    if (pw.isEmpty || _isRestoring) return;
    setState(() {
      _isRestoring = true;
      _errorText = null;
    });
    try {
      final bytes = await widget.file.readAsBytes();
      final res = await BackupService.restore(bytes, pw);
      if (mounted) Navigator.pop(context, res);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRestoring = false;
        if (e is BackupException && e.message.contains('Wrong passphrase')) {
          _errorText = 'Incorrect password, please try again';
        } else {
          _errorText = e.toString();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Restore Backup'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Restoring will merge the backup into your current space.\n\n'
            'Enter the password that was used when this backup was created.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _ctrl,
            obscureText: true,
            autofocus: true,
            enabled: !_isRestoring,
            onSubmitted: (_) => _restore(),
            decoration: InputDecoration(
              labelText: 'Backup password',
              errorText: _errorText,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _isRestoring ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isRestoring ? null : _restore,
          child: _isRestoring
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Restore'),
        ),
      ],
    );
  }
}

class _AppPinSection extends StatefulWidget {
  const _AppPinSection();

  @override
  State<_AppPinSection> createState() => _AppPinSectionState();
}

class _AppPinSectionState extends State<_AppPinSection> {
  Future<void> _configurePin() async {
    final isSet = await PinLock.instance.isSet();
    if (!mounted) return;
    if (isSet) {
      final verified = await promptForPin(context, title: 'Enter current PIN');
      if (!verified || !mounted) return;
    }
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SetAppPinDialog(hasExisting: isSet),
    );
    if (changed == true && mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: PinLock.instance.isSet(),
      builder: (context, snapshot) {
        final isSet = snapshot.data ?? false;
        return ListTile(
          leading: Icon(isSet ? Icons.pin_rounded : Icons.pin_outlined),
          title: const Text('App PIN'),
          subtitle: Text(
            isSet
                ? 'Set for locked notes & Private Vault'
                : 'Required to lock notes or Private Vault',
          ),
          trailing: const Icon(Icons.chevron_right_rounded, size: 20),
          onTap: _configurePin,
        );
      },
    );
  }
}

class _SetAppPinDialog extends StatefulWidget {
  const _SetAppPinDialog({required this.hasExisting});
  final bool hasExisting;

  @override
  State<_SetAppPinDialog> createState() => _SetAppPinDialogState();
}

class _SetAppPinDialogState extends State<_SetAppPinDialog> {
  final _pinCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _pinCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final pin = _pinCtrl.text.trim();
    if (pin.length < 4) {
      setState(() => _error = 'Enter at least 4 digits');
      return;
    }
    if (pin != _confirmCtrl.text.trim()) {
      setState(() => _error = 'PINs do not match');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await PinLock.instance.setPin(pin);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not save PIN: $e';
      });
    }
  }

  Future<void> _remove() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await PinLock.instance.disable();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not remove PIN: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.hasExisting ? 'Update App PIN' : 'Set App PIN'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _pinCtrl,
              obscureText: true,
              keyboardType: TextInputType.number,
              autofocus: true,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'New PIN'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _confirmCtrl,
              obscureText: true,
              keyboardType: TextInputType.number,
              enabled: !_busy,
              onSubmitted: (_) => _save(),
              decoration: const InputDecoration(labelText: 'Confirm PIN'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(
                _error!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (widget.hasExisting)
          TextButton(
            onPressed: _busy ? null : _remove,
            child: Text(
              'Remove PIN',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save'),
        ),
      ],
    );
  }
}

// ─── App Lock Settings Component ──────────────────────────────────────────────

class _AppLockSection extends StatefulWidget {
  const _AppLockSection();

  @override
  State<_AppLockSection> createState() => _AppLockSectionState();
}

class _AppLockSectionState extends State<_AppLockSection> {
  @override
  Widget build(BuildContext context) {
    return FutureBuilder<int>(
      future: LockSettings.idleMinutes(),
      builder: (context, snapshot) {
        final minutes = snapshot.data ?? LockSettings.defaultIdleMinutes;
        return ListTile(
          leading: const Icon(Icons.timer_rounded),
          title: const Text('Auto-lock timer'),
          subtitle: Text(
            minutes == 0
                ? 'Only when backgrounded'
                : 'After $minutes minute${minutes == 1 ? '' : 's'} of inactivity',
          ),
          trailing: const Icon(Icons.chevron_right_rounded, size: 20),
          onTap: () => _pickTimeout(context, minutes),
        );
      },
    );
  }

  Future<void> _pickTimeout(BuildContext context, int current) async {
    const options = {
      0: 'Only when backgrounded',
      1: 'After 1 minute',
      5: 'After 5 minutes',
      15: 'After 15 minutes',
      30: 'After 30 minutes',
    };

    final selected = await showModalBottomSheet<int>(
      context: context,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Auto-lock timeout',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              for (final entry in options.entries)
                ListTile(
                  title: Text(entry.value),
                  trailing: current == entry.key
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.pop(context, entry.key),
                ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );

    if (selected != null && mounted) {
      await LockSettings.setIdleMinutes(selected);
      setState(() {});
    }
  }
}
