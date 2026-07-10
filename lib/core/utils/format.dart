import 'package:intl/intl.dart';

/// Shared formatting helpers used across features.
class Fmt {
  static final _date = DateFormat('MMM d, yyyy');
  static final _dateTime = DateFormat('MMM d, yyyy • h:mm a');
  static final _monthKey = DateFormat('yyyy-MM');
  static final _monthLabel = DateFormat('MMMM yyyy');
  static final _num = NumberFormat('#,##0.##');

  static String date(DateTime d) => _date.format(d);
  static String dateTime(DateTime d) => _dateTime.format(d);
  static String monthKey(DateTime d) => _monthKey.format(d);
  static String monthLabel(DateTime d) => _monthLabel.format(d);

  static String money(num value, [String symbol = '\$']) =>
      '$symbol${_num.format(value)}';

  static String qty(num value) => _num.format(value);

  /// Human friendly "in 3 days" / "2 days ago".
  static String relativeDays(DateTime target) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final t = DateTime(target.year, target.month, target.day);
    final diff = t.difference(today).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    if (diff == -1) return 'Yesterday';
    if (diff > 1) return 'in $diff days';
    return '${-diff} days ago';
  }
}
