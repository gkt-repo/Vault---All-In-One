import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/ids.dart';

/// One class occurrence's outcome. A subject may have several entries on the
/// same day (two lectures, or a regular class plus an extra one).
enum AttendanceStatus {
  present('present', 'Present', Icons.check_circle_rounded, Color(0xFF2E7D32)),
  absent('absent', 'Absent', Icons.cancel_rounded, Color(0xFFC62828)),
  cancelled(
      'cancelled', 'Cancelled', Icons.remove_circle_rounded, Color(0xFF757575)),
  extra('extra', 'Extra class', Icons.add_circle_rounded, Color(0xFF1565C0));

  final String dbValue;
  final String label;
  final IconData icon;
  final Color color;
  const AttendanceStatus(this.dbValue, this.label, this.icon, this.color);

  Color colorFor(bool isDark) {
    switch (this) {
      case AttendanceStatus.present:
        return AppTheme.success(isDark);
      case AttendanceStatus.absent:
        return AppTheme.danger(isDark);
      case AttendanceStatus.cancelled:
        return isDark ? const Color(0xFFA39E93) : const Color(0xFF6B685F);
      case AttendanceStatus.extra:
        return AppTheme.info(isDark);
    }
  }

  static AttendanceStatus fromDb(String v) =>
      values.firstWhere((s) => s.dbValue == v, orElse: () => present);
}

/// Local calendar day as yyyyMMdd (e.g. 20260714) — timezone-proof day identity.
int dateKeyOf(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

DateTime dateFromKey(int key) =>
    DateTime(key ~/ 10000, (key ~/ 100) % 100, key % 100);

class AttSubject {
  final String id;
  String name;
  int? color;
  final int createdAt;

  /// Weekdays this subject is scheduled on (1=Monday … 7=Sunday).
  /// An empty list means the subject appears every day (no restriction).
  List<int> scheduledDays;

  AttSubject({
    String? id,
    required this.name,
    this.color,
    int? createdAt,
    List<int>? scheduledDays,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch,
        scheduledDays = scheduledDays ?? [];

  /// Returns true when this subject should appear on [weekday] (1=Mon…7=Sun).
  bool isScheduledOn(int weekday) =>
      scheduledDays.isEmpty || scheduledDays.contains(weekday);

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'color': color,
        'createdAt': createdAt,
        'scheduledDays':
            scheduledDays.isEmpty ? '' : scheduledDays.join(','),
      };

  factory AttSubject.fromMap(Map<String, Object?> m) {
    final raw = m['scheduledDays'] as String? ?? '';
    final days = raw.isEmpty
        ? <int>[]
        : raw.split(',').map(int.parse).toList();
    return AttSubject(
      id: m['id'] as String,
      name: m['name'] as String,
      color: m['color'] as int?,
      createdAt: m['createdAt'] as int? ?? 0,
      scheduledDays: days,
    );
  }
}

class AttEntry {
  final String id;
  final String subjectId;
  final int dateKey;
  final AttendanceStatus status;
  final int createdAt;

  AttEntry({
    String? id,
    required this.subjectId,
    required this.dateKey,
    required this.status,
    int? createdAt,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, Object?> toMap() => {
        'id': id,
        'subjectId': subjectId,
        'dateKey': dateKey,
        'status': status.dbValue,
        'createdAt': createdAt,
      };

  factory AttEntry.fromMap(Map<String, Object?> m) => AttEntry(
        id: m['id'] as String,
        subjectId: m['subjectId'] as String,
        dateKey: m['dateKey'] as int,
        status: AttendanceStatus.fromDb(m['status'] as String),
        createdAt: m['createdAt'] as int? ?? 0,
      );
}

/// Attendance maths for one subject (or a whole space). Cancelled classes are
/// excluded entirely: % = (present + extra) / (present + extra + absent).
class AttendanceStats {
  final int present;
  final int absent;
  final int cancelled;
  final int extra;

  const AttendanceStats({
    this.present = 0,
    this.absent = 0,
    this.cancelled = 0,
    this.extra = 0,
  });

  factory AttendanceStats.of(Iterable<AttEntry> entries) {
    var p = 0, a = 0, c = 0, x = 0;
    for (final e in entries) {
      switch (e.status) {
        case AttendanceStatus.present:
          p++;
        case AttendanceStatus.absent:
          a++;
        case AttendanceStatus.cancelled:
          c++;
        case AttendanceStatus.extra:
          x++;
      }
    }
    return AttendanceStats(present: p, absent: a, cancelled: c, extra: x);
  }

  int get attended => present + extra;
  int get held => present + extra + absent;

  /// null when no countable class has been marked yet.
  double? get percent => held == 0 ? null : attended / held * 100;

  /// Traffic-light colour for a percentage (75% is the usual requirement).
  static Color percentColor(double percent, {bool isDark = false}) =>
      percent >= 75
      ? AppTheme.success(isDark)
      : percent >= 60
      ? AppTheme.warning(isDark)
      : AppTheme.danger(isDark);
}
