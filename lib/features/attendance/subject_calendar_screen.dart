import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/format.dart';
import 'attendance_models.dart';
import 'attendance_provider.dart';

const _weekdayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Month calendar for one subject: tap a day to mark Present / Absent /
/// Cancelled / Extra class (a day can hold several entries); the subject's
/// overall percentage and per-status counts live below the grid.
class SubjectCalendarScreen extends StatefulWidget {
  final String subjectId;
  const SubjectCalendarScreen({super.key, required this.subjectId});

  @override
  State<SubjectCalendarScreen> createState() => _SubjectCalendarScreenState();
}

class _SubjectCalendarScreenState extends State<SubjectCalendarScreen> {
  late DateTime _month; // always the 1st of the shown month

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AttendanceProvider>();
    final subject = p.subjectById(widget.subjectId);
    if (subject == null) {
      // Subject deleted while this screen was open.
      return const Scaffold(body: SizedBox.shrink());
    }
    return Scaffold(
      appBar: AppBar(title: Text(subject.name)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _monthHeader(context),
          const SizedBox(height: 8),
          _weekdayRow(context),
          const SizedBox(height: 4),
          _monthGrid(context, p),
          const SizedBox(height: 8),
          _legend(context),
          const SizedBox(height: 16),
          _statsCard(context, p),
        ],
      ),
    );
  }

  Widget _monthHeader(BuildContext context) {
    final now = DateTime.now();
    final isCurrentMonth =
        _month.year == now.year && _month.month == now.month;
    return Row(
      children: [
        IconButton(
          icon: const Icon(Icons.chevron_left_rounded),
          onPressed: () => setState(
              () => _month = DateTime(_month.year, _month.month - 1)),
        ),
        Expanded(
          child: Text(
            Fmt.monthLabel(_month),
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        if (!isCurrentMonth)
          IconButton(
            tooltip: 'Back to this month',
            icon: const Icon(Icons.today_rounded, size: 20),
            onPressed: () =>
                setState(() => _month = DateTime(now.year, now.month)),
          ),
        IconButton(
          icon: const Icon(Icons.chevron_right_rounded),
          onPressed: () => setState(
              () => _month = DateTime(_month.year, _month.month + 1)),
        ),
      ],
    );
  }

  Widget _weekdayRow(BuildContext context) {
    return Row(
      children: _weekdayLabels
          .map((d) => Expanded(
                child: Text(
                  d,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ))
          .toList(),
    );
  }

  Widget _monthGrid(BuildContext context, AttendanceProvider p) {
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final leadingBlanks = DateTime(_month.year, _month.month, 1).weekday - 1;
    final todayKey = dateKeyOf(DateTime.now());

    final cells = <Widget>[
      for (var i = 0; i < leadingBlanks; i++) const SizedBox.shrink(),
      for (var day = 1; day <= daysInMonth; day++)
        _dayCell(context, p, day, todayKey),
    ];
    return GridView.count(
      crossAxisCount: 7,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 4,
      crossAxisSpacing: 4,
      children: cells,
    );
  }

  Widget _dayCell(
      BuildContext context, AttendanceProvider p, int day, int todayKey) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dateKey =
        dateKeyOf(DateTime(_month.year, _month.month, day));
    final entries = p.entriesOn(widget.subjectId, dateKey);
    final isToday = dateKey == todayKey;
    final single = entries.length == 1 ? entries.first.status : null;

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _openDaySheet(context, p, dateKey),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: single?.colorFor(isDark) ??
                  (entries.length > 1
                      ? scheme.surfaceContainerHighest
                      : null),
              border: isToday && single == null
                  ? Border.all(color: scheme.primary, width: 1.5)
                  : null,
            ),
            child: Text(
              '$day',
              style: TextStyle(
                fontSize: 13,
                fontWeight:
                    isToday || entries.isNotEmpty ? FontWeight.w600 : null,
                fontFeatures: AppTheme.tabular,
                color: single != null
                    ? (isDark ? const Color(0xFF111110) : Colors.white)
                    : null,
              ),
            ),
          ),
          SizedBox(
            height: 6,
            child: entries.length > 1
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final e in entries.take(4))
                        Container(
                          width: 5,
                          height: 5,
                          margin:
                              const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: e.status.colorFor(isDark),
                          ),
                        ),
                    ],
                  )
                : null,
          ),
        ],
      ),
    );
  }

  Widget _legend(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Wrap(
      spacing: 14,
      runSpacing: 4,
      alignment: WrapAlignment.center,
      children: AttendanceStatus.values
          .map((s) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: s.colorFor(isDark),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(s.label,
                      style: Theme.of(context).textTheme.labelSmall),
                ],
              ))
          .toList(),
    );
  }

  Widget _statsCard(BuildContext context, AttendanceProvider p) {
    final stats = p.statsFor(widget.subjectId);
    final percent = stats.percent;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    Widget count(AttendanceStatus s, int n) => Column(
          children: [
            Text('$n',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    fontFeatures: AppTheme.tabular,
                    color: s.colorFor(isDark))),
            Text(s.label, style: theme.textTheme.labelSmall),
          ],
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Attendance',
                          style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        stats.held == 0
                            ? 'No classes marked yet'
                            : 'Attended ${stats.attended} of ${stats.held} classes',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                Text(
                  percent == null ? '—' : '${percent.toStringAsFixed(1)}%',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                    fontFeatures: AppTheme.tabular,
                    color: percent == null
                        ? scheme.onSurfaceVariant
                        : AttendanceStats.percentColor(percent, isDark: isDark),
                  ),
                ),
              ],
            ),
            if (percent != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: percent / 100,
                  minHeight: 5,
                  color: AttendanceStats.percentColor(percent, isDark: isDark),
                  backgroundColor: scheme.surfaceContainerHigh,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                count(AttendanceStatus.present, stats.present),
                count(AttendanceStatus.absent, stats.absent),
                count(AttendanceStatus.extra, stats.extra),
                count(AttendanceStatus.cancelled, stats.cancelled),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openDaySheet(
      BuildContext context, AttendanceProvider p, int dateKey) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => ChangeNotifierProvider.value(
        value: p,
        child: _DaySheet(subjectId: widget.subjectId, dateKey: dateKey),
      ),
    );
  }
}

/// Bottom sheet for one day: lists the day's entries (deletable) and offers
/// the four statuses to add — staying open so several classes can be marked.
class _DaySheet extends StatelessWidget {
  final String subjectId;
  final int dateKey;
  const _DaySheet({required this.subjectId, required this.dateKey});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AttendanceProvider>();
    final entries = p.entriesOn(subjectId, dateKey);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              Fmt.date(dateFromKey(dateKey)),
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            if (entries.isNotEmpty) ...[
              ...entries.map((e) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(e.status.icon, color: e.status.color),
                    title: Text(e.status.label),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline, size: 20),
                      onPressed: () => p.deleteEntry(e),
                    ),
                  )),
              const Divider(height: 16),
            ],
            Text('Mark class as',
                style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: AttendanceStatus.values
                  .map((s) => ActionChip(
                        avatar: Icon(s.icon, size: 18, color: s.color),
                        label: Text(s.label),
                        side: BorderSide(
                            color: s.color.withValues(alpha: 0.4)),
                        onPressed: () => p.addEntry(subjectId, dateKey, s),
                      ))
                  .toList(),
            ),
          ],
        ),
      ),
    );
  }
}
