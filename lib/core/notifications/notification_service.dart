import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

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
}
