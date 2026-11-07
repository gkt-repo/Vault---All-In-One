import 'package:sqflite_sqlcipher/sqflite.dart';

import '../utils/format.dart';
import 'notification_service.dart';

/// Restored database IDs describe records, not alarms on this installation.
/// Recreate reminders from the merged data and persist the new alarm IDs.
class ReminderReconciler {
  static Future<void> rebuild(Database db) async {
    final notifications = NotificationService.instance;
    for (final bill in await db.query('bill')) {
      final id = bill['id'] as String;
      await notifications.cancel(bill['notifId'] as int?);
      int? notificationId;
      if (bill['paid'] != 1) {
        final date = DateTime.fromMillisecondsSinceEpoch(
          (bill['reminderDate'] ?? bill['dueDate']) as int,
        );
        final type = bill['type'] as String?;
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
          'Borrow' => (
            'Repayment due: $name',
            'Your borrowed amount is due to be repaid today.',
          ),
          _ => ('Bill due: $name', 'Your ${type ?? 'bill'} is due today.'),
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
    for (final vehicle in await db.query('vehicle')) {
      final seed = 'vehicle-ins-${vehicle['id']}';
      await notifications.cancel(seed.hashCode & 0x7fffffff);
      final ms = vehicle['insuranceExpiry'] as int?;
      if (ms == null) continue;
      final expiry = DateTime.fromMillisecondsSinceEpoch(ms);
      await notifications.schedule(
        title: 'Insurance expiring: ${vehicle['name']}',
        body:
            'Insurance for ${vehicle['name']} expires on ${Fmt.date(expiry)}.',
        when: DateTime(expiry.year, expiry.month, expiry.day - 7, 9),
        idSeed: seed,
      );
    }
  }
}
