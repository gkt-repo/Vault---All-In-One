import 'package:campus_vault/features/registry.dart';
import 'package:campus_vault/features/task_reminder/task_reminder_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTaskReminderBackend implements TaskReminderBackend {
  final Map<String, TaskReminder> store = {};
  final List<({String title, String body, DateTime when, String idSeed})>
  scheduleCalls = [];
  final List<int?> cancelCalls = [];
  int permissionRequests = 0;
  bool permissionGranted = true;
  int _nextNotifId = 100;

  @override
  Future<List<TaskReminder>> loadAll() async => store.values.toList();

  @override
  Future<void> upsert(TaskReminder task) async {
    store[task.id] = TaskReminder.fromMap(task.toMap());
  }

  @override
  Future<void> delete(String id) async {
    store.remove(id);
  }

  @override
  Future<bool> requestPermissions() async {
    permissionRequests++;
    return permissionGranted;
  }

  @override
  Future<int?> schedule({
    required String title,
    required String body,
    required DateTime when,
    required String idSeed,
  }) async {
    scheduleCalls.add((title: title, body: body, when: when, idSeed: idSeed));
    if (!when.isAfter(DateTime.now())) return null;
    return _nextNotifId++;
  }

  @override
  Future<void> cancel(int? id) async {
    cancelCalls.add(id);
  }
}

void main() {
  group('TaskReminder model', () {
    test('isValidFutureTime accepts strictly future timestamps only', () {
      final now = DateTime(2026, 12, 12, 12, 30);
      expect(
        TaskReminder.isValidFutureTime(DateTime(2026, 12, 12, 12, 29), now),
        isFalse,
      );
      expect(
        TaskReminder.isValidFutureTime(DateTime(2026, 12, 12, 12, 30), now),
        isFalse,
      );
      expect(
        TaskReminder.isValidFutureTime(DateTime(2026, 12, 12, 12, 31), now),
        isTrue,
      );
    });

    test('defaultInitialDateTime rolls cleanly past midnight', () {
      final lateNight = DateTime(2026, 12, 12, 23, 30, 45);
      final initial = TaskReminder.defaultInitialDateTime(lateNight);
      expect(initial, DateTime(2026, 12, 13, 0, 30));
      expect(TaskReminder.isValidFutureTime(initial, lateNight), isTrue);
    });

    test('combineDateAndTime preserves calendar date and wall time', () {
      final combined = TaskReminder.combineDateAndTime(
        DateTime(2026, 12, 20, 23, 59),
        const TimeOfDay(hour: 8, minute: 15),
      );
      expect(combined, DateTime(2026, 12, 20, 8, 15));
    });

    test('toMap and fromMap round-trip all fields', () {
      final t = TaskReminder(
        id: 't1',
        title: 'Call advisor',
        notes: 'Ask about thesis',
        remindAt: 1797100000000,
        done: true,
        notifId: 42,
        createdAt: 1797000000000,
      );
      final decoded = TaskReminder.fromMap(t.toMap());
      expect(decoded.id, 't1');
      expect(decoded.title, 'Call advisor');
      expect(decoded.notes, 'Ask about thesis');
      expect(decoded.remindAt, 1797100000000);
      expect(decoded.done, isTrue);
      expect(decoded.notifId, 42);
      expect(decoded.createdAt, 1797000000000);
    });
  });

  group('FeatureRegistry cleanup', () {
    test(
      'keeps only PDF Tools hub and removes retired tools while adding Task Reminder',
      () {
        final pdfEntries = FeatureRegistry.all
            .where((f) => f.id.startsWith('pdf_'))
            .map((f) => f.id)
            .toList();
        expect(pdfEntries, ['pdf_tools']);

        for (final removed in [
          'pdf_text_editor',
          'pdf_organize',
          'pdf_merge_split',
          'pdf_convert',
          'pdf_compress_secure',
          'warranty',
          'receipt',
          'unit',
          'clipboard',
          'bill',
          'countdown',
          'expense',
          'password',
          'home_renters',
        ]) {
          expect(FeatureRegistry.byId.containsKey(removed), isFalse);
        }

        for (final kept in [
          'borrow_lend',
          'text_tools',
          'task_reminder',
        ]) {
          expect(FeatureRegistry.byId.containsKey(kept), isTrue);
        }
      },
    );
  });

  group('TaskReminderScreen', () {
    testWidgets('creates a task reminder and schedules notification', (
      tester,
    ) async {
      final backend = _FakeTaskReminderBackend();
      await tester.pumpWidget(
        MaterialApp(home: TaskReminderScreen(backend: backend)),
      );
      await tester.pumpAndSettle();

      expect(find.text('No task reminders'), findsOneWidget);

      await tester.tap(find.text('Add Task'));
      await tester.pumpAndSettle();

      // Empty title validation.
      await tester.tap(find.text('Save Reminder'));
      await tester.pump();
      expect(find.text('Enter a task title'), findsOneWidget);
      expect(backend.scheduleCalls, isEmpty);

      // Write task manually and save with the default future date & time.
      final textFields = find.byType(TextField);
      await tester.enterText(textFields.at(0), 'Submit assignment');
      await tester.enterText(textFields.at(1), 'Upload on portal');
      await tester.tap(find.text('Save Reminder'));
      await tester.pumpAndSettle();

      expect(backend.permissionRequests, 1);
      expect(backend.scheduleCalls, hasLength(1));
      expect(
        backend.scheduleCalls.single.title,
        'Task reminder: Submit assignment',
      );
      expect(backend.scheduleCalls.single.body, 'Upload on portal');
      expect(
        backend.scheduleCalls.single.when.isAfter(DateTime.now()),
        isTrue,
      );
      expect(find.text('Upcoming (1)'), findsOneWidget);
      expect(find.text('Submit assignment'), findsOneWidget);
    });

    testWidgets('rejects past reminder date/time when editing', (tester) async {
      final backend = _FakeTaskReminderBackend();
      final past = DateTime.now().subtract(const Duration(hours: 3));
      backend.store['past_1'] = TaskReminder(
        id: 'past_1',
        title: 'Old task',
        remindAt: past.millisecondsSinceEpoch,
      );

      await tester.pumpWidget(
        MaterialApp(home: TaskReminderScreen(backend: backend)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Old task'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save Reminder'));
      await tester.pump();

      expect(find.text('Please choose a future date and time'), findsOneWidget);
      expect(backend.scheduleCalls, isEmpty);
    });

    testWidgets(
      'completing cancels notification and swipe delete supports undo',
      (tester) async {
        final backend = _FakeTaskReminderBackend();
        final future = DateTime.now().add(const Duration(days: 1));
        backend.store['t_1'] = TaskReminder(
          id: 't_1',
          title: 'Pay hostel fee',
          remindAt: future.millisecondsSinceEpoch,
          notifId: 555,
        );

        await tester.pumpWidget(
          MaterialApp(home: TaskReminderScreen(backend: backend)),
        );
        await tester.pumpAndSettle();

        // Mark completed -> cancels alarm 555.
        await tester.tap(find.byType(Checkbox));
        await tester.pumpAndSettle();
        expect(backend.cancelCalls, contains(555));
        expect(find.text('Completed (1)'), findsOneWidget);
        expect(backend.store['t_1']!.done, isTrue);
        expect(backend.store['t_1']!.notifId, isNull);

        // Uncheck -> reschedules future reminder.
        await tester.tap(find.byType(Checkbox));
        await tester.pumpAndSettle();
        expect(backend.scheduleCalls, hasLength(1));
        expect(find.text('Upcoming (1)'), findsOneWidget);

        // Swipe to delete and undo -> restores and reschedules.
        await tester.drag(find.text('Pay hostel fee'), const Offset(-500, 0));
        await tester.pumpAndSettle();
        expect(backend.store, isEmpty);

        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(backend.store.containsKey('t_1'), isTrue);
        expect(backend.scheduleCalls, hasLength(2));
      },
    );
  });
}
