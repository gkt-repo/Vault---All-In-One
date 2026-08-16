import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter_timezone/flutter_timezone.dart';

/// Wrapper around flutter_local_notifications for scheduling reminders.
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
        debugPrint('Could not detect local timezone, falling back to IST / Asia/Kolkata: $e');
        try {
          tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
        } catch (_) {
          try {
            tz.setLocalLocation(tz.getLocation('UTC'));
          } catch (_) {}
        }
      }

      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      const settings = InitializationSettings(android: android);
      await _plugin.initialize(settings);

      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin != null) {
        await androidPlugin.createNotificationChannel(
          const AndroidNotificationChannel(
            'reminders',
            'Reminders',
            description: 'Bill, event and expiry reminders',
            importance: Importance.high,
            playSound: true,
            enableVibration: true,
          ),
        );
        await androidPlugin.createNotificationChannel(
          const AndroidNotificationChannel(
            'attendance_reminder',
            'Attendance Reminder',
            description: 'Daily 5 PM reminder to mark & update your attendance',
            importance: Importance.high,
            playSound: true,
            enableVibration: true,
          ),
        );
      }
      _ready = true;
    } catch (e) {
      debugPrint('Notifications unavailable: $e');
    }
  }

  /// Explicitly requests notification and exact alarm permissions on Android.
  Future<bool> requestPermissions() async {
    await init();
    try {
      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin != null) {
        final notif = await androidPlugin.requestNotificationsPermission();
        await androidPlugin.requestExactAlarmsPermission();
        return notif ?? true;
      }
    } catch (e) {
      debugPrint('requestPermissions failed: $e');
    }
    return false;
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
    if (!_ready) return null;

    var targetWhen = when;
    final now = DateTime.now();
    if (targetWhen.isBefore(now)) {
      final isToday = targetWhen.year == now.year &&
          targetWhen.month == now.month &&
          targetWhen.day == now.day;
      if (isToday) {
        // If scheduled for earlier today (e.g. 9 AM default), fire in 2 minutes
        targetWhen = now.add(const Duration(minutes: 2));
      } else {
        return null;
      }
    }

    final id = idSeed.hashCode & 0x7fffffff;
    try {
      try {
        await _plugin.zonedSchedule(
          id,
          title,
          body,
          tz.TZDateTime.from(targetWhen, tz.local),
          _details,
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
        );
      } catch (e) {
        debugPrint('exactAllowWhileIdle failed, falling back to inexact: $e');
        await _plugin.zonedSchedule(
          id,
          title,
          body,
          tz.TZDateTime.from(targetWhen, tz.local),
          _details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
        );
      }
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

      try {
        await _plugin.zonedSchedule(
          _attendanceReminderId,
          title,
          body,
          scheduled,
          _attendanceDetails,
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: DateTimeComponents.time, // repeat daily
        );
      } catch (e) {
        debugPrint('exactAllowWhileIdle failed in attendance reminder, falling back to inexact: $e');
        await _plugin.zonedSchedule(
          _attendanceReminderId,
          title,
          body,
          scheduled,
          _attendanceDetails,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: DateTimeComponents.time, // repeat daily
        );
      }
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
