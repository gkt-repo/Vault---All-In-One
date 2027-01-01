import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-wide, non-secret settings: theme mode and currency symbol.
///
/// The app PIN used to live here in plaintext; it now lives per-space in the
/// encrypted vault (see [PinLock]) and is migrated out of the old
/// `settings.pin` key on first unlock.
class SettingsProvider extends ChangeNotifier {
  static const _kTheme = 'settings.themeMode';
  static const _kCurrency = 'settings.currency';
  static const _kScreenshotProtection = 'settings.screenshotProtection';
  static const _kAttendanceReminder = 'settings.attendanceReminder';
  static const _kFestiveWishes = 'settings.festiveWishes';
  static const _kCloudBackupSchedule = 'backup.cloudSchedule';
  static const _kLastCloudBackupMs = 'backup.lastCloudBackupMs';
  static const MethodChannel _screenChannel = MethodChannel(
    'com.gulshan.allinone/screen_security',
  );

  final SharedPreferences _prefs;
  String? _backupScope;

  /// An opaque ID stored inside the open vault. The legacy global timestamp
  /// cannot identify which vault was exported, so it is not migrated.
  void activateBackupScope(String? scope) {
    _backupScope = scope;
    notifyListeners();
  }

  String? get backupScope => _backupScope;

  Future<void> reload() async {
    await _prefs.reload();
    notifyListeners();
  }

  SettingsProvider(this._prefs);

  static Future<SettingsProvider> create() async {
    final prefs = await SharedPreferences.getInstance();
    return SettingsProvider(prefs);
  }

  ThemeMode get themeMode {
    switch (_prefs.getString(_kTheme)) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  set themeMode(ThemeMode mode) {
    _prefs.setString(_kTheme, mode.name);
    notifyListeners();
  }

  void toggleDark() {
    themeMode = themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
  }

  String get currency => _prefs.getString(_kCurrency) ?? '₹';
  set currency(String value) {
    _prefs.setString(_kCurrency, value);
    notifyListeners();
  }

  bool get screenshotProtection =>
      _prefs.getBool(_kScreenshotProtection) ?? false;
  set screenshotProtection(bool value) {
    _prefs.setBool(_kScreenshotProtection, value);
    unawaited(_applyScreenshotProtection(value));
    notifyListeners();
  }

  Future<void> initializeScreenshotProtection() async {
    await _applyScreenshotProtection(screenshotProtection);
  }

  Future<void> _applyScreenshotProtection(bool enabled) async {
    try {
      await _screenChannel.invokeMethod<void>('setScreenshotProtection', {
        'enabled': enabled,
      });
    } catch (_) {
      // Ignore native-channel failures during startup before the engine is ready.
    }
  }

  /// Whether the daily 5 PM attendance reminder is enabled.
  bool get attendanceReminder => _prefs.getBool(_kAttendanceReminder) ?? true;

  set attendanceReminder(bool value) {
    _prefs.setBool(_kAttendanceReminder, value);
    notifyListeners();
  }

  /// Whether non-blocking festive wish animations play on special days (IST).
  bool get festiveWishes => _prefs.getBool(_kFestiveWishes) ?? true;

  set festiveWishes(bool value) {
    _prefs.setBool(_kFestiveWishes, value);
    notifyListeners();
  }

  // ---- Cloud backup schedule -----------------------------------------------

  /// One of: 'none', 'daily', 'weekly', 'monthly'.
  String get cloudBackupSchedule =>
      _prefs.getString(_kCloudBackupSchedule) ?? 'none';

  set cloudBackupSchedule(String value) {
    _prefs.setString(_kCloudBackupSchedule, value);
    notifyListeners();
  }

  /// Timestamp of the last successful cloud backup, or null if never backed up.
  DateTime? get lastCloudBackupTime {
    return lastCloudBackupTimeFor(_backupScope);
  }

  DateTime? lastCloudBackupTimeFor(String? scope) {
    if (scope == null) return null;
    final ms = _prefs.getInt('$_kLastCloudBackupMs.$scope');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> recordCloudBackup(String scope, DateTime value) async {
    await _prefs.setInt(
      '$_kLastCloudBackupMs.$scope',
      value.millisecondsSinceEpoch,
    );
    notifyListeners();
  }

  Future<void> clearCloudBackup(String scope) async {
    await _prefs.remove('$_kLastCloudBackupMs.$scope');
    notifyListeners();
  }

  static Future<void> removeCloudBackup(String scope) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_kLastCloudBackupMs.$scope');
  }

  /// Returns true if a scheduled cloud backup is due.
  bool get isCloudBackupDue => isCloudBackupDueFor(_backupScope);

  bool isCloudBackupDueFor(String? scope) {
    if (scope == null) return false;
    final schedule = cloudBackupSchedule;
    if (schedule == 'none') return false;
    final last = lastCloudBackupTimeFor(scope);
    if (last == null) return true; // Never backed up — always due.
    final now = DateTime.now();
    final diff = now.difference(last);
    return switch (schedule) {
      'daily' => diff.inHours >= 24,
      'weekly' => diff.inDays >= 7,
      'monthly' => diff.inDays >= 30,
      _ => false,
    };
  }
}
