import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter_timezone/flutter_timezone.dart';

/// Thin wrapper around flutter_local_notifications for scheduling reminders.
/// Everything is defensive: on platforms/where init fails, calls are no-ops so
/// the rest of the app keeps working.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<void> init() async {
    if (_ready) return;
    try {
      tz.initializeTimeZones();
      try {
        final timeZoneName = await FlutterTimezone.getLocalTimezone();
        tz.setLocalLocation(tz.getLocation(timeZoneName.identifier));
      } catch (e) {
        // Fix 3: Fall back to IST instead of UTC so the 5 PM reminder fires
        // at the correct local time even when timezone detection fails.
        debugPrint('Could not detect local timezone, falling back to IST: $e');
        try {
          tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
        } catch (_) {}
      }
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      const settings = InitializationSettings(android: android);
      await _plugin.initialize(settings);
      await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      _ready = true;
    } catch (e) {
      debugPrint('Notifications unavailable: $e');
    }
  }

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'reminders',
      'Reminders',
      channelDescription: 'Bill, event and expiry reminders',
      importance: Importance.high,
      priority: Priority.high,
    ),
  );

  static const _attendanceDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'attendance_reminder',
      'Attendance Reminder',
      channelDescription: 'Daily 5 PM reminder to mark & update your attendance',
      importance: Importance.high,
      priority: Priority.high,
    ),
  );

  /// Stable notification ID for the daily attendance reminder.
  static const int _attendanceReminderId = 0x41545400; // 'ATT\0'

  /// Schedules a one-off reminder. Returns the notification id used (or null).
  ///
  /// [idSeed] must be a stable, per-record identifier (e.g. the bill's id) so
  /// that the notification id is unique per record. Deriving it from [when]
  /// alone would collide when two records are scheduled for the same instant.
  Future<int?> schedule({
    required String title,
    required String body,
    required DateTime when,
    required String idSeed,
  }) async {
    await init();
    if (!_ready || when.isBefore(DateTime.now())) return null;
    final id = idSeed.hashCode & 0x7fffffff;
    try {
      await _plugin.zonedSchedule(
        id,
        title,
        body,
        tz.TZDateTime.from(when, tz.local),
        _details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
      );
      return id;
    } catch (e) {
      debugPrint('Schedule failed: $e');
      return null;
    }
  }

  Future<void> cancel(int? id) async {
    if (id == null) return;
    await init();
    if (!_ready) return;
    try {
      await _plugin.cancel(id);
    } catch (_) {}
  }

  /// Schedules (or re-schedules) a **daily** notification that fires at
  /// [hour]:[minute] every day. Replaces any previously scheduled daily
  /// attendance reminder. Safe to call repeatedly — it cancels the old
  /// notification before creating the new one.
  Future<void> scheduleAttendanceReminder({
    int hour = 17,
    int minute = 0,
    String title = '✅ Attendance check',
    String body = 'Did you mark / update everything for today?',
  }) async {
    await init();
    if (!_ready) return;
    try {
      // Cancel any existing reminder first so we never accumulate duplicates.
      await _plugin.cancel(_attendanceReminderId);

      final now = tz.TZDateTime.now(tz.local);
      // Build the next occurrence at the requested time.
      var scheduled = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        now.day,
        hour,
        minute,
      );
      // If that time has already passed today, start from tomorrow.
      if (scheduled.isBefore(now)) {
        scheduled = scheduled.add(const Duration(days: 1));
      }

      await _plugin.zonedSchedule(
        _attendanceReminderId,
        title,
        body,
        scheduled,
        _attendanceDetails,
        // Fix 2: exactAllowWhileIdle guarantees delivery at exactly 5 PM
        // even when the device is in Doze / battery-saver mode.
        // Requires SCHEDULE_EXACT_ALARM in AndroidManifest.xml.
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.time, // repeat daily
      );
    } catch (e) {
      debugPrint('scheduleAttendanceReminder failed: $e');
    }
  }

  /// Cancels the daily attendance reminder (called when the user disables it).
  Future<void> cancelAttendanceReminder() async {
    await init();
    if (!_ready) return;
    try {
      await _plugin.cancel(_attendanceReminderId);
    } catch (_) {}
  }
}
