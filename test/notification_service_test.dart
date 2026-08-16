import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:campus_vault/core/notifications/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final channelCalls = <MethodCall>[];

  setUpAll(() {
    AndroidFlutterLocalNotificationsPlugin.registerWith();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter_timezone'),
      (MethodCall methodCall) async {
        if (methodCall.method == 'getLocalTimezone') {
          return 'Asia/Kolkata';
        }
        return null;
      },
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      (MethodCall methodCall) async {
        channelCalls.add(methodCall);
        if (methodCall.method == 'initialize') {
          return true;
        }
        if (methodCall.method == 'requestNotificationsPermission' ||
            methodCall.method == 'requestExactAlarmsPermission') {
          return true;
        }
        if (methodCall.method == 'createNotificationChannel') {
          return null;
        }
        if (methodCall.method == 'zonedSchedule') {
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
  });

  test('NotificationService init initializes timezone, plugin and channels', () async {
    await NotificationService.instance.init();
    expect(channelCalls.any((c) => c.method == 'initialize'), isTrue);
    expect(
      channelCalls.any((c) =>
          c.method == 'createNotificationChannel' &&
          c.arguments['id'] == 'reminders'),
      isTrue,
    );
    expect(
      channelCalls.any((c) =>
          c.method == 'createNotificationChannel' &&
          c.arguments['id'] == 'attendance_reminder'),
      isTrue,
    );
  });

  test('NotificationService requestPermissions calls platform permission methods', () async {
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
  });

  test('NotificationService schedule past date on earlier day returns null', () async {
    final past = DateTime.now().subtract(const Duration(days: 5));
    final id = await NotificationService.instance.schedule(
      title: 'Test Reminder',
      body: 'Body',
      when: past,
      idSeed: 'seed1',
    );
    expect(id, isNull);
  });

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

  test('NotificationService scheduleAttendanceReminder schedules daily reminder', () async {
    await NotificationService.instance.scheduleAttendanceReminder();
    expect(channelCalls.any((c) => c.method == 'cancel'), isTrue);
    expect(channelCalls.any((c) => c.method == 'zonedSchedule'), isTrue);
  });

  test('NotificationService cancel cancels by id', () async {
    await NotificationService.instance.cancel(12345);
    expect(
      channelCalls.any((c) => c.method == 'cancel' && c.arguments['id'] == 12345),
      isTrue,
    );
  });
}
