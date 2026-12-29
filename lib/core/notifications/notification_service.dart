import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter_timezone/flutter_timezone.dart';

import '../vault/picker_guard.dart';

/// Wrapper around flutter_local_notifications for scheduling reminders.
/// Everything is defensive: on platforms/where init fails, calls are no-ops so
/// the rest of the app keeps working.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  Future<void>? _initFuture;

  Future<void> init() async {
    if (_ready) return;
    final pending = _initFuture;
    if (pending != null) return pending;
    final future = _doInit();
    _initFuture = future;
    try {
      await future;
    } finally {
      if (identical(_initFuture, future)) {
        _initFuture = null;
      }
    }
  }

  Future<void> _doInit() async {
    if (_ready) return;
    try {
      tz.initializeTimeZones();
      try {
        final timeZoneInfo = await FlutterTimezone.getLocalTimezone();
        String id = timeZoneInfo.identifier;
        if (id == 'Asia/Calcutta') id = 'Asia/Kolkata';
        try {
          tz.setLocalLocation(tz.getLocation(id));
        } catch (_) {
          final offset = DateTime.now().timeZoneOffset;
          tz.Location? matched;
          for (final loc in tz.timeZoneDatabase.locations.values) {
            if (loc.currentTimeZone.offset == offset.inMilliseconds) {
              matched = loc;
              break;
            }
          }
          if (matched != null) {
            tz.setLocalLocation(matched);
          } else {
            tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
          }
        }
      } catch (e) {
        debugPrint('Timezone initialization fallback: $e');
        try {
          tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
        } catch (_) {
          tz.setLocalLocation(tz.getLocation('UTC'));
        }
      }

      // Use a dedicated non-adaptive monochrome small icon in drawable
      const android = AndroidInitializationSettings(
        '@drawable/ic_notification',
      );
      const settings = InitializationSettings(android: android);
      await _plugin.initialize(settings);

      final androidPlugin = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (androidPlugin != null) {
        await androidPlugin.createNotificationChannel(
          const AndroidNotificationChannel(
            'reminders',
            'Reminders',
            description: 'Task and borrow/lend reminders',
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
          ),
        );
        await androidPlugin.createNotificationChannel(
          const AndroidNotificationChannel(
            'attendance_reminder',
            'Attendance Reminder',
            description: 'Daily 5 PM reminder to mark & update your attendance',
            importance: Importance.max,
            playSound: true,
            enableVibration: true,
          ),
        );
      }
      _ready = true;
      // Previously scheduled Vehicle Log, Bill Reminder, and Home Renters
      // alarms survive app updates. Their titles identify them even while the
      // encrypted space is locked.
      try {
        for (final reminder in await _plugin.pendingNotificationRequests()) {
          final title = reminder.title;
          if (title != null &&
              (title.startsWith('Insurance expiring: ') ||
                  title.startsWith('Bill due: ') ||
                  title.startsWith('Rent due: '))) {
            await _plugin.cancel(reminder.id);
          }
        }
      } catch (e) {
        debugPrint('Legacy reminder cleanup failed: $e');
      }
    } catch (e) {
      debugPrint('Notifications unavailable: $e');
    }
  }

  /// Explicitly requests notification and exact alarm permissions on Android.
  Future<bool> requestPermissions() async {
    await init();
    try {
      final androidPlugin = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (androidPlugin != null) {
        final notif = await androidPlugin.requestNotificationsPermission();
        try {
          await PickerGuard.run(
            () => androidPlugin.requestExactAlarmsPermission(),
          );
        } catch (e) {
          debugPrint('Exact alarm permission unavailable: $e');
        }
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
      channelDescription: 'Task and borrow/lend reminders',
      importance: Importance.max,
      priority: Priority.max,
      icon: '@drawable/ic_notification',
      playSound: true,
      enableVibration: true,
    ),
    iOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    ),
    macOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    ),
  );

  static const _attendanceDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'attendance_reminder',
      'Attendance Reminder',
      channelDescription:
          'Daily 5 PM reminder to mark & update your attendance',
      importance: Importance.max,
      priority: Priority.max,
      icon: '@drawable/ic_notification',
      playSound: true,
      enableVibration: true,
    ),
    iOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    ),
    macOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    ),
  );

  /// Stable notification ID for the daily attendance reminder.
  static const int _attendanceReminderId = 0x41545400; // 'ATT\0'

  /// Displays an instant test notification so the user can verify notifications work.
  Future<void> showTestNotification({
    String title = '✅ CampusVault Notification',
    String body = 'Notifications are working properly on your device!',
  }) async {
    await init();
    if (!_ready) return;
    try {
      await _plugin.show(
        0x54455354, // 'TEST'
        title,
        body,
        _attendanceDetails,
      );
    } catch (e) {
      debugPrint('showTestNotification failed: $e');
    }
  }

  /// Schedules a test notification to fire in 5 seconds to verify background scheduling.
  Future<int?> scheduleTestNotification() async {
    await init();
    if (!_ready) return null;
    final when = DateTime.now().add(const Duration(seconds: 5));
    return schedule(
      title: '⏰ Scheduled Test (5s)',
      body:
          'Background scheduled notifications are working properly on your device!',
      when: when,
      idSeed: 'test_scheduled_5s',
      exact: true,
    );
  }

  /// Schedules a future one-off reminder at its requested time. Returns the
  /// notification id used (or null). Missed reminders are never moved to now.
  ///
  /// [idSeed] must be a stable, per-record identifier (e.g. the bill's id) so
  /// that the notification id is unique per record. Deriving it from [when]
  /// alone would collide when two records are scheduled for the same instant.
  Future<int?> schedule({
    required String title,
    required String body,
    required DateTime when,
    required String idSeed,
    bool exact = true,
  }) async {
    await init();
    if (!_ready) return null;

    if (!when.isAfter(DateTime.now())) return null;

    final id = idSeed.hashCode & 0x7fffffff;
    try {
      await _zonedSchedule(
        id,
        title,
        body,
        tz.TZDateTime.from(when, tz.local),
        _details,
        exact: exact,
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
      if (!scheduled.isAfter(now)) {
        scheduled = tz.TZDateTime(
          tz.local,
          now.year,
          now.month,
          now.day + 1,
          hour,
          minute,
        );
      }

      await _zonedSchedule(
        _attendanceReminderId,
        title,
        body,
        scheduled,
        _attendanceDetails,
        exact: true,
        matchDateTimeComponents: DateTimeComponents.time, // repeat daily
      );
    } catch (e) {
      debugPrint('scheduleAttendanceReminder failed: $e');
    }
  }

  Future<void> _zonedSchedule(
    int id,
    String title,
    String body,
    tz.TZDateTime when,
    NotificationDetails details, {
    required bool exact,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    var mode = AndroidScheduleMode.inexactAllowWhileIdle;
    if (exact) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (await android?.canScheduleExactNotifications() == true) {
        mode = AndroidScheduleMode.exactAllowWhileIdle;
      }
    }
    Future<void> scheduleWith(AndroidScheduleMode mode) =>
        _plugin.zonedSchedule(
          id,
          title,
          body,
          when,
          details,
          androidScheduleMode: mode,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          matchDateTimeComponents: matchDateTimeComponents,
        );
    try {
      await scheduleWith(mode);
    } on PlatformException catch (e) {
      // Permission may be revoked between the check and the native call.
      if (mode != AndroidScheduleMode.exactAllowWhileIdle ||
          e.code != 'exact_alarms_not_permitted') {
        rethrow;
      }
      await scheduleWith(AndroidScheduleMode.inexactAllowWhileIdle);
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
