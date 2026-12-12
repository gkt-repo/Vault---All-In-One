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
import 'core/notifications/notification_service.dart';
import 'core/settings/settings_provider.dart';
import 'core/shortcuts/feature_shortcut_controller.dart';
import 'core/theme/app_theme.dart';
import 'core/vault/lock_settings.dart';
import 'core/vault/picker_guard.dart';
import 'core/vault/vault_manager.dart';
import 'core/vault/vault_session.dart';
import 'features/auth/auth_gate.dart';
import 'features/home/home_order_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _applyHighRefreshRate();
  final prefs = await SharedPreferences.getInstance();
  final settings = SettingsProvider(prefs);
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
    ); // still init for task, rent, and borrow/lend reminders
  }
  runApp(AllInOneApp(prefs: prefs, settings: settings));
  unawaited(CloudBackupService.restoreSignIn());
  unawaited(AutoBackupManager.configure(settings));
  unawaited(settings.initializeScreenshotProtection());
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
  const AllInOneApp({super.key, required this.prefs, required this.settings});

  @override
  State<AllInOneApp> createState() => _AllInOneAppState();
}

class _AllInOneAppState extends State<AllInOneApp> with WidgetsBindingObserver {
  // Owned here (not in a provider `create`) so the lifecycle observer can lock
  // the session when the app is backgrounded.
  late final VaultSession _session;
  late final FeatureShortcutController _featureShortcuts;

  // Root navigator. On lock we pop every pushed feature screen (Notes, Vault,
  // Bills…) back to the auth gate — otherwise a screen opened with
  // Navigator.push stays stacked above the gate with its decrypted content
  // still in widget state, defeating the whole point of locking.
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  // Foreground idle auto-lock. Lock-on-background already covers a backgrounded
  // app; this covers an unlocked app left untouched in the foreground. The
  // per-space timeout is loaded on unlock; 0 disables the idle timer.
  Timer? _idleTimer;
  Timer? _backupTimer;
  DateTime _lastInteraction = DateTime.now();
  int _idleMinutes = 0;
  bool _playStoreUpdateCheckStarted = false;

  static const Duration _idleCheckInterval = Duration(seconds: 15);

  @override
  void initState() {
    super.initState();
    _session = VaultSession();
    _featureShortcuts = FeatureShortcutController();
    _session.addListener(_onSessionChanged);
    LockSettings.changes.addListener(_onLockSettingsChanged);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_featureShortcuts.initialize());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkForPlayStoreUpdate());
      unawaited(_applyHighRefreshRate());
    });
  }

  @override
  void dispose() {
    _idleTimer?.cancel();
    _backupTimer?.cancel();
    _session.removeListener(_onSessionChanged);
    LockSettings.changes.removeListener(_onLockSettingsChanged);
    _featureShortcuts.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onLockSettingsChanged() {
    if (_session.isUnlocked) {
      unawaited(_startIdleWatch());
    }
  }

  /// Start the idle watchdog when a space unlocks, stop it when it locks.
  void _onSessionChanged() {
    if (_session.isUnlocked) {
      _startIdleWatch();
      if (!_session.isGuest) {
        unawaited(_prepareBackup());
        _backupTimer?.cancel();
        _backupTimer = Timer.periodic(const Duration(minutes: 5), (_) {
          unawaited(_prepareBackup());
        });
      }
    } else {
      _backupTimer?.cancel();
      _backupTimer = null;
      widget.settings.activateBackupScope(null);
      _idleTimer?.cancel();
      _idleTimer = null;
      // Locked: unwind any pushed feature screens so the user lands on the auth
      // gate, not on a now-defunct screen still showing decrypted state (whose
      // DB access would throw StateError('No active space')).
      _navigatorKey.currentState?.popUntil((r) => r.isFirst);
    }
  }

  Future<void> _prepareBackup() async {
    if (!_session.isUnlocked || _session.isGuest) return;
    final key = _session.masterKey;
    bool isCurrent() =>
        mounted &&
        _session.isUnlocked &&
        !_session.isGuest &&
        identical(_session.masterKey, key);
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
      // Locking while a snapshot is being prepared invalidates the DB handle.
    }
  }

  Future<void> _startIdleWatch() async {
    _lastInteraction = DateTime.now();
    _idleMinutes = await LockSettings.idleMinutes();
    if (!mounted || !_session.isUnlocked) return;
    _idleTimer?.cancel();
    if (_idleMinutes <= 0) return; // "Only when backgrounded"
    _idleTimer = Timer.periodic(_idleCheckInterval, (_) {
      if (!_session.isUnlocked) return;
      final idleFor = DateTime.now().difference(_lastInteraction);
      if (idleFor >= Duration(minutes: _idleMinutes)) {
        _idleTimer?.cancel();
        _idleTimer = null;
        _session.lock();
      }
    });
  }

  void _recordInteraction([_]) => _lastInteraction = DateTime.now();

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
    // Lock-on-background: when the app leaves the foreground, tear down the
    // unlocked space (closes the DB, zeroes keys, wipes a guest space). The
    // user must re-authenticate on return. Guarded on isUnlocked so this never
    // interferes with the auth/biometric flow before a space is open.
    if (state == AppLifecycleState.paused &&
        _session.isUnlocked &&
        !PickerGuard.isActive) {
      _session.lock();
    }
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
        ChangeNotifierProvider<VaultSession>.value(value: _session),
        ChangeNotifierProvider<FeatureShortcutController>.value(
          value: _featureShortcuts,
        ),
        ChangeNotifierProvider(create: (_) => HomeOrderProvider(_session)),
        Provider(create: (_) => VaultManager(_session)),
      ],
      child: Consumer<SettingsProvider>(
        builder: (context, settings, _) => MaterialApp(
          title: 'CampusVault',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: settings.themeMode,
          navigatorKey: _navigatorKey,
          // Any pointer activity resets the idle countdown. Listener observes
          // without absorbing events, so it never interferes with the UI.
          builder: (context, child) => Listener(
            onPointerDown: _recordInteraction,
            onPointerMove: _recordInteraction,
            onPointerSignal: _recordInteraction,
            child: child,
          ),
          home: const AuthGate(),
        ),
      ),
    );
  }
}
