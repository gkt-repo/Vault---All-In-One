import 'package:flutter_test/flutter_test.dart';

import 'package:campus_vault/features/attendance/attendance_models.dart';

AttEntry _entry(AttendanceStatus status) =>
    AttEntry(subjectId: 's1', dateKey: 20260714, status: status);

void main() {
  group('AttendanceStats', () {
    test('percent is null until a countable class is marked', () {
      expect(const AttendanceStats().percent, isNull);
      // Cancelled classes alone still yield no percentage.
      expect(
        AttendanceStats.of([_entry(AttendanceStatus.cancelled)]).percent,
        isNull,
      );
    });

    test('present and extra count as attended; cancelled is excluded', () {
      final stats = AttendanceStats.of([
        _entry(AttendanceStatus.present),
        _entry(AttendanceStatus.present),
        _entry(AttendanceStatus.extra),
        _entry(AttendanceStatus.absent),
        _entry(AttendanceStatus.cancelled),
        _entry(AttendanceStatus.cancelled),
      ]);
      expect(stats.attended, 3); // 2 present + 1 extra
      expect(stats.held, 4); // attended + 1 absent; cancelled ignored
      expect(stats.percent, closeTo(75.0, 0.0001));
      expect(stats.cancelled, 2);
    });

    test('all absent gives 0%, all attended gives 100%', () {
      expect(
        AttendanceStats.of([_entry(AttendanceStatus.absent)]).percent,
        0,
      );
      expect(
        AttendanceStats.of([
          _entry(AttendanceStatus.present),
          _entry(AttendanceStatus.extra),
        ]).percent,
        100,
      );
    });
  });

  group('date keys', () {
    test('round-trip through yyyyMMdd', () {
      final d = DateTime(2026, 7, 14);
      expect(dateKeyOf(d), 20260714);
      expect(dateFromKey(20260714), d);
      // Single-digit month/day pad correctly.
      expect(dateKeyOf(DateTime(2026, 1, 5)), 20260105);
      expect(dateFromKey(20260105), DateTime(2026, 1, 5));
    });

    test('status db round-trip', () {
      for (final s in AttendanceStatus.values) {
        expect(AttendanceStatus.fromDb(s.dbValue), s);
      }
    });
  });
}
