import 'package:flutter/material.dart';

import '../../core/db/app_database.dart';
import '../../core/theme/app_theme.dart';
import 'attendance_models.dart';

/// Overall attendance percentage shown on the home tile. A singleton (not a
/// scoped provider like the feature screens use) because the badge lives on
/// the home grid, outside the Attendance screens' provider scope; the
/// [AttendanceProvider] pokes [reload] after every mutation so the tile stays
/// live while the app is open.
class AttendanceTileStats extends ChangeNotifier {
  AttendanceTileStats._();
  static final AttendanceTileStats instance = AttendanceTileStats._();

  double? percent;

  Future<void> reload() async {
    // Cleared synchronously (without notifying) so a badge building right
    // after a fresh unlock reads "no value" instead of flashing the previous
    // space's number while the query runs.
    percent = null;
    // Yield before any notify: reload() is called from a badge's initState,
    // i.e. mid-build, and a synchronous notifyListeners() would call
    // markNeedsBuild on other already-mounted badges during the build phase.
    await Future<void>.value();
    double? next;
    if (AppDatabase.instance.isOpen) {
      final db = await AppDatabase.instance.database;
      final rows = await db.rawQuery(
          'SELECT status, COUNT(*) AS n FROM att_entry GROUP BY status');
      var attended = 0, held = 0;
      for (final r in rows) {
        final n = r['n'] as int? ?? 0;
        switch (AttendanceStatus.fromDb(r['status'] as String)) {
          case AttendanceStatus.present:
          case AttendanceStatus.extra:
            attended += n;
            held += n;
          case AttendanceStatus.absent:
            held += n;
          case AttendanceStatus.cancelled:
            break;
        }
      }
      next = held == 0 ? null : attended / held * 100;
    }
    percent = next;
    notifyListeners();
  }
}

/// Small percentage pill rendered inside the Attendance home tile (the one
/// tile that carries live data). Hidden until at least one class is marked.
class AttendanceTileBadge extends StatefulWidget {
  const AttendanceTileBadge({super.key});

  @override
  State<AttendanceTileBadge> createState() => _AttendanceTileBadgeState();
}

class _AttendanceTileBadgeState extends State<AttendanceTileBadge> {
  @override
  void initState() {
    super.initState();
    AttendanceTileStats.instance.reload();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AttendanceTileStats.instance,
      builder: (context, _) {
        final percent = AttendanceTileStats.instance.percent;
        if (percent == null) return const SizedBox.shrink();
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final color = AttendanceStats.percentColor(percent, isDark: isDark);
        return Container(
          margin: const EdgeInsets.only(left: 6),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: color.withValues(alpha: isDark ? 0.16 : 0.10),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            '${percent.round()}%',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
              fontFeatures: AppTheme.tabular,
            ),
          ),
        );
      },
    );
  }
}
