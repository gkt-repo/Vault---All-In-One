import 'package:campus_vault/core/notifications/reminder_reconciler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final calls = <MethodCall>[];
  late Database db;
  setUpAll(() {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_timezone'),
          (_) async => 'Asia/Kolkata',
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dexterous.com/flutter/local_notifications'),
          (call) async {
            calls.add(call);
            return call.method == 'initialize' ? true : null;
          },
        );
  });
  setUp(() async {
    calls.clear();
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute(
      'CREATE TABLE bill(id TEXT PRIMARY KEY, name TEXT, type TEXT, dueDate INTEGER, reminderDate INTEGER, paid INTEGER, notifId INTEGER)',
    );
    await db.execute(
      'CREATE TABLE vehicle(id TEXT PRIMARY KEY, name TEXT, insuranceExpiry INTEGER)',
    );
  });
  tearDown(() => db.close());

  test(
    'rebuild restores future alarms and clears paid or expired bill IDs',
    () async {
      final future = DateTime.now().add(const Duration(days: 30));
      final past = DateTime.now().subtract(const Duration(days: 3));
      for (final (id, type, paid, date) in [
        ('bill', 'Water', 0, future),
        ('rent', 'Renter', 0, future),
        ('borrow', 'Borrow', 0, future),
        ('lend', 'Amount Receivable', 0, future),
        ('paid', 'Water', 1, future),
        ('past', 'Water', 0, past),
      ]) {
        await db.insert('bill', {
          'id': id,
          'name': id,
          'type': type,
          'paid': paid,
          'dueDate': date.millisecondsSinceEpoch,
          'notifId': 123,
        });
      }
      await db.insert('vehicle', {
        'id': 'car',
        'name': 'Car',
        'insuranceExpiry': future.millisecondsSinceEpoch,
      });
      await ReminderReconciler.rebuild(db);
      final alarms = calls.where((c) => c.method == 'zonedSchedule').toList();
      expect(alarms, hasLength(5));
      expect(
        alarms.map((c) => c.arguments['title']),
        containsAll([
          'Bill due: bill',
          'Rent due: rent',
          'Repayment due: borrow',
          'Amount due: lend',
          'Insurance expiring: Car',
        ]),
      );
      final rows = await db.query('bill');
      expect(
        rows
            .where((r) => r['id'] == 'paid' || r['id'] == 'past')
            .every((r) => r['notifId'] == null),
        isTrue,
      );
      expect(
        rows
            .where((r) => r['id'] != 'paid' && r['id'] != 'past')
            .every((r) => r['notifId'] != null),
        isTrue,
      );
    },
  );

  test('custom reminder dates are preserved during restoration', () async {
    final due = DateTime.now().add(const Duration(days: 30));
    final reminder = DateTime(due.year, due.month, due.day - 2);
    await db.insert('bill', {
      'id': 'bill',
      'name': 'Bill',
      'paid': 0,
      'dueDate': due.millisecondsSinceEpoch,
      'reminderDate': reminder.millisecondsSinceEpoch,
    });
    await ReminderReconciler.rebuild(db);
    final call = calls.singleWhere((c) => c.method == 'zonedSchedule');
    final scheduled = DateTime.parse(
      call.arguments['scheduledDateTime'] as String,
    );
    expect(scheduled, DateTime(reminder.year, reminder.month, reminder.day, 9));
  });
}
