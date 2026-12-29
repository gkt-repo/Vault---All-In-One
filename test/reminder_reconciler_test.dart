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
      'CREATE TABLE task_reminder(id TEXT PRIMARY KEY, title TEXT NOT NULL, notes TEXT, remindAt INTEGER NOT NULL, done INTEGER NOT NULL DEFAULT 0, notifId INTEGER, createdAt INTEGER NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE vehicle(id TEXT PRIMARY KEY, name TEXT, insuranceExpiry INTEGER)',
    );
  });

  tearDown(() => db.close());

  test(
    'rebuild restores active borrow/lend alarms and cancels retired bill, renter & vehicle reminders',
    () async {
      final future = DateTime.now().add(const Duration(days: 30));
      final past = DateTime.now().subtract(const Duration(days: 3));
      for (final (id, type, paid, date) in [
        ('bill', 'Water', 0, future),
        ('rent', 'Renter', 0, future),
        ('borrow', 'Borrow', 0, future),
        ('lend', 'Amount Receivable', 0, future),
        ('paid', 'Borrow', 1, future),
        ('past', 'Renter', 0, past),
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
      expect(alarms, hasLength(2));
      expect(
        alarms.map((c) => c.arguments['title']),
        containsAll([
          'Repayment due: borrow',
          'Amount due: lend',
        ]),
      );
      expect(
        alarms.map((c) => c.arguments['title']),
        isNot(contains('Bill due: bill')),
      );
      expect(
        alarms.map((c) => c.arguments['title']),
        isNot(contains('Rent due: rent')),
      );
      expect(
        calls.where((c) => c.method == 'cancel').map((c) => c.arguments['id']),
        contains('vehicle-ins-car'.hashCode & 0x7fffffff),
      );
      final rows = await db.query('bill');
      expect(
        rows
            .where(
              (r) =>
                  r['id'] == 'bill' ||
                  r['id'] == 'rent' ||
                  r['id'] == 'paid' ||
                  r['id'] == 'past',
            )
            .every((r) => r['notifId'] == null),
        isTrue,
      );
      expect(
        rows
            .where(
              (r) =>
                  r['id'] != 'bill' &&
                  r['id'] != 'rent' &&
                  r['id'] != 'paid' &&
                  r['id'] != 'past',
            )
            .every((r) => r['notifId'] != null),
        isTrue,
      );
    },
  );

  test('custom reminder dates are preserved during restoration', () async {
    final due = DateTime.now().add(const Duration(days: 30));
    final reminder = DateTime(due.year, due.month, due.day - 2);
    await db.insert('bill', {
      'id': 'borrow_entry',
      'name': 'Alex',
      'type': 'Borrow',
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

  test(
    'rebuild restores active future task reminders and clears past or completed ones',
    () async {
      final now = DateTime.now();
      final future = DateTime(now.year, now.month, now.day + 2, 14, 30);
      final past = DateTime(now.year, now.month, now.day - 1, 9, 0);

      await db.insert('task_reminder', {
        'id': 't_active',
        'title': 'Submit project',
        'notes': 'Upload PDF',
        'remindAt': future.millisecondsSinceEpoch,
        'done': 0,
        'notifId': 901,
        'createdAt': now.millisecondsSinceEpoch,
      });
      await db.insert('task_reminder', {
        'id': 't_done',
        'title': 'Completed task',
        'notes': null,
        'remindAt': future.millisecondsSinceEpoch,
        'done': 1,
        'notifId': 902,
        'createdAt': now.millisecondsSinceEpoch,
      });
      await db.insert('task_reminder', {
        'id': 't_past',
        'title': 'Missed task',
        'notes': null,
        'remindAt': past.millisecondsSinceEpoch,
        'done': 0,
        'notifId': 903,
        'createdAt': now.millisecondsSinceEpoch,
      });

      await ReminderReconciler.rebuild(db);

      final alarms = calls.where((c) => c.method == 'zonedSchedule').toList();
      expect(alarms, hasLength(1));
      expect(alarms.single.arguments['title'], 'Task reminder: Submit project');
      expect(alarms.single.arguments['body'], 'Upload PDF');
      expect(
        DateTime.parse(alarms.single.arguments['scheduledDateTime'] as String),
        future,
      );

      final cancelled = calls
          .where((c) => c.method == 'cancel')
          .map((c) => c.arguments['id']);
      expect(cancelled, containsAll([901, 902, 903]));

      final rows = await db.query('task_reminder');
      final byId = {for (final r in rows) r['id'] as String: r};
      expect(byId['t_active']!['notifId'], isNotNull);
      expect(byId['t_done']!['notifId'], isNull);
      expect(byId['t_past']!['notifId'], isNull);
    },
  );
}
