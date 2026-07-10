import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App-wide, non-secret settings: theme mode and currency symbol.
///
/// The app PIN used to live here in plaintext; it now lives per-space in the
/// encrypted vault (see [PinLock]) and is migrated out of the old
/// `settings.pin` key on first unlock.
class SettingsProvider extends ChangeNotifier {
  static const _kTheme = 'settings.themeMode';
  static const _kCurrency = 'settings.currency';

  final SharedPreferences _prefs;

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

  String get currency => _prefs.getString(_kCurrency) ?? '\$';
  set currency(String value) {
    _prefs.setString(_kCurrency, value);
    notifyListeners();
  }
}
