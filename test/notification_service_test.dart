import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:campus_vault/core/notifications/notification_service.dart';
import 'package:timezone/timezone.dart' as tz;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final channelCalls = <MethodCall>[];
  var exactAllowed = true;
  var revokeOnSchedule = false;

  setUpAll(() {
    AndroidFlutterLocalNotificationsPlugin.registerWith();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_timezone'), (
          MethodCall methodCall,
        ) async {
          if (methodCall.method == 'getLocalTimezone') {
            return 'Asia/Kolkata';
          }
          return null;
        });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dexterous.com/flutter/local_notifications'),
          (MethodCall methodCall) async {
            channelCalls.add(methodCall);
            if (methodCall.method == 'initialize') {
              return true;
            }
            if (methodCall.method == 'pendingNotificationRequests') {
              return [
                {'id': 101, 'title': 'Insurance expiring: Car'},
                {'id': 102, 'title': 'Bill due: Electricity'},
                {'id': 103, 'title': '✅ Attendance check'},
                {'id': 104, 'title': 'Rent due: Room 2'},
                {'id': 105, 'title': 'Task reminder: Submit lab'},
              ];
            }
            if (methodCall.method == 'canScheduleExactNotifications') {
              return exactAllowed;
            }
            if (methodCall.method == 'requestNotificationsPermission' ||
                methodCall.method == 'requestExactAlarmsPermission') {
              return true;
            }
            if (methodCall.method == 'createNotificationChannel') {
              return null;
            }
            if (methodCall.method == 'zonedSchedule') {
              if (revokeOnSchedule &&
                  methodCall.arguments['platformSpecifics']['scheduleMode'] ==
                      'exactAllowWhileIdle') {
                throw PlatformException(code: 'exact_alarms_not_permitted');
              }
              return null;
            }
            if (methodCall.method == 'cancel') {
              return null;
            }
            return null;
          },
        );
  });

  setUp(() {
    channelCalls.clear();
    exactAllowed = true;
    revokeOnSchedule = false;
  });

  test(
    'NotificationService init initializes timezone, plugin and channels',
    () async {
      await NotificationService.instance.init();
      expect(channelCalls.any((c) => c.method == 'initialize'), isTrue);
      expect(
        channelCalls.any(
          (c) =>
              c.method == 'createNotificationChannel' &&
              c.arguments['id'] == 'reminders',
        ),
        isTrue,
      );
      expect(
        channelCalls.any(
          (c) =>
              c.method == 'createNotificationChannel' &&
              c.arguments['id'] == 'attendance_reminder',
        ),
        isTrue,
      );
      expect(
        channelCalls
            .where((c) => c.method == 'cancel')
            .map((c) => c.arguments['id']),
        [101, 102, 104],
      );
    },
  );

  test(
    'NotificationService requestPermissions calls platform permission methods',
    () async {
      final granted = await NotificationService.instance.requestPermissions();
      expect(granted, isTrue);
      expect(
        channelCalls.any((c) => c.method == 'requestNotificationsPermission'),
        isTrue,
      );
      expect(
        channelCalls.any((c) => c.method == 'requestExactAlarmsPermission'),
        isTrue,
      );
    },
  );

  test(
    'NotificationService schedule past date on earlier day returns null',
    () async {
      final past = DateTime.now().subtract(const Duration(days: 5));
      final id = await NotificationService.instance.schedule(
        title: 'Test Reminder',
        body: 'Body',
        when: past,
        idSeed: 'seed1',
      );
      expect(id, isNull);
    },
  );

  test('NotificationService schedule future date succeeds', () async {
    final future = DateTime.now().add(const Duration(days: 2));
    final id = await NotificationService.instance.schedule(
      title: 'Future Bill Reminder',
      body: 'Electricity bill due',
      when: future,
      idSeed: 'bill_123',
    );
    expect(id, isNotNull);
    expect(channelCalls.any((c) => c.method == 'zonedSchedule'), isTrue);
  });

  test(
    'a missed reminder from today is not moved to two minutes later',
    () async {
      final missed = DateTime.now().subtract(const Duration(milliseconds: 1));
      final id = await NotificationService.instance.schedule(
        title: 'Missed reminder',
        body: 'Body',
        when: missed,
        idSeed: 'missed_today',
      );
      expect(id, isNull);
      expect(
        channelCalls.where(
          (c) => c.method == 'zonedSchedule' || c.method == 'show',
        ),
        isEmpty,
      );
    },
  );

  test(
    'a future reminder keeps its selected time and uses exact scheduling',
    () async {
      final day = DateTime.now().add(const Duration(days: 2));
      final selected = DateTime(day.year, day.month, day.day, 9);
      await NotificationService.instance.schedule(
        title: 'Bill',
        body: 'Due',
        when: selected,
        idSeed: 'bill_selected_time',
      );
      final call = channelCalls.singleWhere((c) => c.method == 'zonedSchedule');
      expect(
        DateTime.parse(call.arguments['scheduledDateTime'] as String),
        selected,
      );
      expect(
        call.arguments['platformSpecifics']['scheduleMode'],
        'exactAllowWhileIdle',
      );
      expect(channelCalls.where((c) => c.method == 'show'), isEmpty);
    },
  );

  test(
    'enabling attendance schedules the next 5 PM without an instant alert',
    () async {
      final now = tz.TZDateTime.now(tz.local);
      final today = DateTime(now.year, now.month, now.day, 17);
      final wallClockNow = DateTime(
        now.year,
        now.month,
        now.day,
        now.hour,
        now.minute,
        now.second,
      );
      final expected = today.isAfter(wallClockNow)
          ? today
          : DateTime(now.year, now.month, now.day + 1, 17);
      await NotificationService.instance.scheduleAttendanceReminder();
      final call = channelCalls.singleWhere((c) => c.method == 'zonedSchedule');
      expect(
        DateTime.parse(call.arguments['scheduledDateTime'] as String),
        expected,
      );
      expect(channelCalls.where((c) => c.method == 'show'), isEmpty);
    },
  );

  test(
    'NotificationService scheduleAttendanceReminder schedules daily reminder',
    () async {
      await NotificationService.instance.scheduleAttendanceReminder();
      expect(channelCalls.any((c) => c.method == 'cancel'), isTrue);
      expect(channelCalls.any((c) => c.method == 'zonedSchedule'), isTrue);
    },
  );

  test(
    'NotificationService showTestNotification calls show on plugin',
    () async {
      await NotificationService.instance.showTestNotification();
      expect(channelCalls.any((c) => c.method == 'show'), isTrue);
    },
  );

  test('attendance uses exact alarms when permission is available', () async {
    await NotificationService.instance.scheduleAttendanceReminder();
    final call = channelCalls.singleWhere((c) => c.method == 'zonedSchedule');
    expect(
      call.arguments['platformSpecifics']['scheduleMode'],
      'exactAllowWhileIdle',
    );
    expect(call.arguments['matchDateTimeComponents'], isNotNull);
  });

  test('attendance falls back when exact permission is denied', () async {
    exactAllowed = false;
    await NotificationService.instance.scheduleAttendanceReminder();
    final call = channelCalls.singleWhere((c) => c.method == 'zonedSchedule');
    expect(
      call.arguments['platformSpecifics']['scheduleMode'],
      'inexactAllowWhileIdle',
    );
  });

  test(
    'revoking exact permission during scheduling preserves the reminder',
    () async {
      revokeOnSchedule = true;
      await NotificationService.instance.scheduleAttendanceReminder();
      final calls = channelCalls
          .where((c) => c.method == 'zonedSchedule')
          .toList();
      expect(calls, hasLength(2));
      expect(
        calls.last.arguments['platformSpecifics']['scheduleMode'],
        'inexactAllowWhileIdle',
      );
    },
  );

  test('five-second test uses exact scheduling', () async {
    expect(
      await NotificationService.instance.scheduleTestNotification(),
      isNotNull,
    );
    final call = channelCalls.singleWhere((c) => c.method == 'zonedSchedule');
    expect(
      call.arguments['platformSpecifics']['scheduleMode'],
      'exactAllowWhileIdle',
    );
  });

  test('NotificationService cancel cancels by id', () async {
    await NotificationService.instance.cancel(12345);
    expect(
      channelCalls.any(
        (c) => c.method == 'cancel' && c.arguments['id'] == 12345,
      ),
      isTrue,
    );
  });
}
