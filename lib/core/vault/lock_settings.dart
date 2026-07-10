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

  static Future<int> idleMinutes() async {
    final v = await AppDatabase.instance.getPref(idleMinutesKey);
    return int.tryParse(v ?? '') ?? defaultIdleMinutes;
  }

  static Future<void> setIdleMinutes(int minutes) =>
      AppDatabase.instance.setPref(idleMinutesKey, '$minutes');

  /// Human label for a timeout value.
  static String label(int minutes) =>
      minutes == 0 ? 'Only when backgrounded' : '$minutes min';
}
