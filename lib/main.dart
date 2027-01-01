import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/backup/auto_backup_manager.dart';
import 'core/backup/cloud_backup_service.dart';
import 'core/celebrations/celebration_overlay.dart';
import 'core/notifications/notification_service.dart';
import 'core/settings/settings_provider.dart';
import 'core/shortcuts/feature_shortcut_controller.dart';
import 'core/theme/app_theme.dart';
import 'core/vault/vault_manager.dart';
import 'core/vault/vault_session.dart';
import 'features/college/nith_batch_prefetcher.dart';
import 'features/home/home_order_provider.dart';
import 'features/home/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _applyHighRefreshRate();
  final prefs = await SharedPreferences.getInstance();
  NithBatchPrefetcher.configurePersistence(prefs);
  final settings = SettingsProvider(prefs);
  final session = VaultSession();
  final vaultManager = VaultManager(session);
  try {
    await vaultManager.openDefaultSpace();
  } catch (e, st) {
    debugPrint('Failed to open local workspace: $e\n$st');
  }
  // Fix 1: Schedule the daily 5 PM attendance reminder at startup so it fires
  // even on days the user never opens the Attendance screen.
  // scheduleAttendanceReminder() calls init() internally, so no separate init()
  // is needed here. When the reminder is off, init() runs lazily on the first
  // bill notification usage — that's fine.
  if (settings.attendanceReminder) {
    unawaited(
      NotificationService.instance.requestPermissions().then((_) {
        if (settings.attendanceReminder) {
          return NotificationService.instance.scheduleAttendanceReminder();
        }
        return NotificationService.instance.cancelAttendanceReminder();
      }),
    );
  } else {
    unawaited(
      NotificationService.instance.init(),
    ); // still init for task and borrow/lend reminders
  }
  runApp(
    AllInOneApp(
      prefs: prefs,
      settings: settings,
      session: session,
      vaultManager: vaultManager,
    ),
  );
  unawaited(CloudBackupService.restoreSignIn());
  unawaited(AutoBackupManager.configure(settings));
  unawaited(settings.initializeScreenshotProtection());
  unawaited(NithBatchPrefetcher.resumePersistedQueue());
}

/// Forces the display to its highest available refresh rate (e.g. 120 Hz) on
/// Android. No-op on other platforms and on devices that only support 60 Hz.
Future<void> _applyHighRefreshRate() async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    await FlutterDisplayMode.setHighRefreshRate();
  } catch (_) {
    // Display mode control is unsupported on some devices; ignore silently.
  }
}

class AllInOneApp extends StatefulWidget {
  final SharedPreferences prefs;
  final SettingsProvider settings;
  final VaultSession session;
  final VaultManager vaultManager;
  const AllInOneApp({
    super.key,
    required this.prefs,
    required this.settings,
    required this.session,
    required this.vaultManager,
  });

  @override
  State<AllInOneApp> createState() => _AllInOneAppState();
}

class _AllInOneAppState extends State<AllInOneApp> with WidgetsBindingObserver {
  late final FeatureShortcutController _featureShortcuts;
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  Timer? _backupTimer;
  bool _playStoreUpdateCheckStarted = false;

  @override
  void initState() {
    super.initState();
    _featureShortcuts = FeatureShortcutController();
    widget.session.addListener(_onSessionChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_featureShortcuts.initialize());
    if (widget.session.isUnlocked) {
      _startBackupLoop();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkForPlayStoreUpdate());
      unawaited(_applyHighRefreshRate());
    });
  }

  @override
  void dispose() {
    _backupTimer?.cancel();
    widget.session.removeListener(_onSessionChanged);
    _featureShortcuts.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onSessionChanged() {
    if (widget.session.isUnlocked) {
      _startBackupLoop();
    } else {
      _backupTimer?.cancel();
      _backupTimer = null;
      widget.settings.activateBackupScope(null);
    }
  }

  void _startBackupLoop() {
    if (!widget.session.isUnlocked) return;
    unawaited(_prepareBackup());
    _backupTimer?.cancel();
    _backupTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      unawaited(_prepareBackup());
    });
  }

  Future<void> _prepareBackup() async {
    if (!widget.session.isUnlocked) return;
    final key = widget.session.masterKey;
    bool isCurrent() =>
        mounted &&
        widget.session.isUnlocked &&
        identical(widget.session.masterKey, key);
    try {
      final scope = await AutoBackupManager.backupId();
      if (!isCurrent()) return;
      widget.settings.activateBackupScope(scope);
      await AutoBackupManager.checkAndRun(
        widget.settings,
        scope: scope,
        isSessionCurrent: isCurrent,
      );
    } catch (_) {
      // Ignore snapshot failures while the workspace is closing or unavailable.
    }
  }

  Future<void> _checkForPlayStoreUpdate() async {
    if (_playStoreUpdateCheckStarted || kIsWeb || !Platform.isAndroid) return;
    _playStoreUpdateCheckStarted = true;
    try {
      final updateInfo = await InAppUpdate.checkForUpdate();
      final updateAvailable =
          updateInfo.updateAvailability == UpdateAvailability.updateAvailable ||
          updateInfo.updateAvailability ==
              UpdateAvailability.developerTriggeredUpdateInProgress;
      if (!updateAvailable) return;
      if (updateInfo.immediateUpdateAllowed) {
        await InAppUpdate.performImmediateUpdate();
      } else if (updateInfo.flexibleUpdateAllowed) {
        final result = await InAppUpdate.startFlexibleUpdate();
        if (result == AppUpdateResult.success) {
          await InAppUpdate.completeFlexibleUpdate();
        }
      }
    } catch (_) {
      // Google Play in-app updates are unavailable in debug builds, sideloaded
      // installs, and devices without Play Store support. Startup should remain
      // unaffected in those cases.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_applyHighRefreshRate());
      unawaited(widget.settings.reload());
      unawaited(_prepareBackup());
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: widget.settings),
        ChangeNotifierProvider<VaultSession>.value(value: widget.session),
        ChangeNotifierProvider<FeatureShortcutController>.value(
          value: _featureShortcuts,
        ),
        ChangeNotifierProvider(create: (_) => HomeOrderProvider(widget.session)),
        Provider<VaultManager>.value(value: widget.vaultManager),
      ],
      child: Consumer<SettingsProvider>(
        builder: (context, settings, _) => MaterialApp(
          title: 'CampusVault',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: settings.themeMode,
          navigatorKey: _navigatorKey,
          builder: (context, child) => CelebrationOverlay(
            enabled: settings.festiveWishes,
            child: child ?? const SizedBox.shrink(),
          ),
          home: const HomeScreen(),
        ),
      ),
    );
  }
}
