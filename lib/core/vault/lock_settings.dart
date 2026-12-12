import 'package:flutter/foundation.dart';

import '../db/app_database.dart';

/// Per-space idle auto-lock preference, stored (encrypted) in the space's
/// `space_pref` table. The value is a number of minutes of inactivity after
/// which the session locks itself; `0` means "don't lock on idle" (the app is
/// still locked whenever it is backgrounded — that is enforced separately).
class LockSettings {
  LockSettings._();

  static const String idleMinutesKey = 'lock.idleMinutes';

  /// Default idle timeout for a space that has never configured one.
  static const int defaultIdleMinutes = 5;

  /// Selectable idle timeouts (minutes). `0` disables the idle timer.
  static const List<int> choices = [0, 1, 5, 15, 30];

  /// Incremented whenever the active space's idle timeout preference changes.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static Future<int> idleMinutes() async {
    final v = await AppDatabase.instance.getPref(idleMinutesKey);
    final parsed = int.tryParse(v ?? '');
    if (parsed == null || !choices.contains(parsed)) {
      return defaultIdleMinutes;
    }
    return parsed;
  }

  static Future<void> setIdleMinutes(int minutes) async {
    await AppDatabase.instance.setPref(idleMinutesKey, '$minutes');
    changes.value++;
  }

  /// Human label for a timeout value.
  static String label(int minutes) =>
      minutes == 0 ? 'Only when backgrounded' : '$minutes min';
}
