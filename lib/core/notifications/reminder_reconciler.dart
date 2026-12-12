import 'package:sqflite_sqlcipher/sqflite.dart';

import '../../features/task_reminder/task_reminder_screen.dart';
import 'notification_service.dart';

/// Restored database IDs describe records, not alarms on this installation.
/// Recreate reminders from the merged data and persist the new alarm IDs.
class ReminderReconciler {
  static Future<void> rebuild(Database db) async {
    final notifications = NotificationService.instance;
    for (final bill in await db.query('bill')) {
      final id = bill['id'] as String;
      await notifications.cancel(bill['notifId'] as int?);
      final type = bill['type'] as String?;
      final isActiveEntry =
          type == 'Renter' ||
          type == 'Lend' ||
          type == 'Amount Receivable' ||
          type == 'Borrow';
      int? notificationId;
      // Bill Reminder was removed. Retain legacy bill rows for backup
      // compatibility, but only reschedule active Borrow/Lend and Renter alarms.
      if (isActiveEntry && bill['paid'] != 1) {
        final date = DateTime.fromMillisecondsSinceEpoch(
          (bill['reminderDate'] ?? bill['dueDate']) as int,
        );
        final name = bill['name'];
        final (title, body) = switch (type) {
          'Renter' => (
            'Rent due: $name',
            'Monthly rent is due to be received today.',
          ),
          'Lend' || 'Amount Receivable' => (
            'Amount due: $name',
            'Your lent amount is due to be received today.',
          ),
          _ => (
            'Repayment due: $name',
            'Your borrowed amount is due to be repaid today.',
          ),
        };
        notificationId = await notifications.schedule(
          title: title,
          body: body,
          when: DateTime(date.year, date.month, date.day, 9),
          idSeed: id,
        );
      }
      await db.update(
        'bill',
        {'notifId': notificationId},
        where: 'id = ?',
        whereArgs: [id],
      );
    }

    for (final task in await db.query('task_reminder')) {
      final id = task['id'] as String;
      await notifications.cancel(task['notifId'] as int?);
      int? notificationId;
      if (task['done'] != 1) {
        final when = DateTime.fromMillisecondsSinceEpoch(
          task['remindAt'] as int,
        );
        notificationId = await notifications.schedule(
          title: TaskReminder.notificationTitle(task['title'] as String),
          body: TaskReminder.notificationBody(task['notes'] as String?, when),
          when: when,
          idSeed: TaskReminder.notificationSeed(id),
        );
      }
      await db.update(
        'task_reminder',
        {'notifId': notificationId},
        where: 'id = ?',
        whereArgs: [id],
      );
    }

    // Vehicle Log was removed. Retain legacy rows for backup compatibility,
    // but cancel its old alarms rather than recreating them after a restore.
    for (final vehicle in await db.query('vehicle', columns: ['id'])) {
      final seed = 'vehicle-ins-${vehicle['id']}';
      await notifications.cancel(seed.hashCode & 0x7fffffff);
    }
  }
}
