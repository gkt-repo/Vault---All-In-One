import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/notifications/notification_service.dart';
import '../../core/settings/settings_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/vault/picker_guard.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/keep_alive_page.dart';
import 'attendance_models.dart';
import 'attendance_provider.dart';
import 'subject_calendar_screen.dart';
import 'timetable_importer.dart';

const _subjectColors = [
  0xFF0288D1,
  0xFF2E7D32,
  0xFFEF6C00,
  0xFFC2185B,
  0xFF6A1B9A,
  0xFF00838F,
];

const _dayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  @override
  void initState() {
    super.initState();
    // Schedule (or cancel) the 5 PM reminder based on the saved preference.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final settings = context.read<SettingsProvider>();
      if (settings.attendanceReminder) {
        NotificationService.instance.scheduleAttendanceReminder();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AttendanceProvider()..load(),
      child: const _AttendanceView(),
    );
  }
}

class _AttendanceView extends StatelessWidget {
  const _AttendanceView();

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AttendanceProvider>();
    final settings = context.watch<SettingsProvider>();
    final reminderOn = settings.attendanceReminder;
    final today = DateTime.now().weekday; // 1=Monday…7=Sunday
    final todaySubjects = p.subjectsForDay(today);

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Attendance Tracker'),
          actions: [
            IconButton(
              tooltip: reminderOn
                  ? 'Daily 5 PM reminder is ON'
                  : 'Daily 5 PM reminder is OFF',
              icon: Icon(
                reminderOn
                    ? Icons.notifications_active_rounded
                    : Icons.notifications_off_outlined,
                color: reminderOn
                    ? Theme.of(context).colorScheme.primary
                    : null,
              ),
              onPressed: () => _toggleReminder(context, settings, reminderOn),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Today'),
              Tab(text: 'All Subjects'),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _showAddMenu(context, p),
          icon: const Icon(Icons.add),
          label: const Text('Add'),
        ),
        body: p.loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  // ─── TODAY tab ─────────────────────────────────────────────
                  KeepAlivePage(
                    child: _SubjectList(
                      subjects: todaySubjects,
                      provider: p,
                      emptyIcon: Icons.today_outlined,
                      emptyTitle: 'No classes today',
                      emptySubtitle:
                          'No subjects are scheduled for ${_dayLabels[today - 1]}. '
                          'Edit a subject to add this day, or check All Subjects.',
                      showOverall: false,
                      showQuickMark: true,
                    ),
                  ),
                  // ─── ALL SUBJECTS tab ──────────────────────────────────────
                  KeepAlivePage(
                    child: _SubjectList(
                      subjects: p.subjects,
                      provider: p,
                      emptyIcon: Icons.fact_check_outlined,
                      emptyTitle: 'No subjects yet',
                      emptySubtitle:
                          'Add your subjects, then tap one to mark attendance on its calendar.',
                      showOverall: true,
                      showQuickMark: false,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Future<void> _toggleReminder(
    BuildContext context,
    SettingsProvider settings,
    bool current,
  ) async {
    final newVal = !current;
    settings.attendanceReminder = newVal;
    if (newVal) {
      final granted = await NotificationService.instance.requestPermissions();
      if (!settings.attendanceReminder) return;
      await NotificationService.instance.scheduleAttendanceReminder();
      if (!settings.attendanceReminder) {
        await NotificationService.instance.cancelAttendanceReminder();
        return;
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              granted
                  ? 'Daily 5 PM attendance reminder enabled'
                  : 'Enable notification permissions in system settings',
            ),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } else {
      await NotificationService.instance.cancelAttendanceReminder();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Daily 5 PM attendance reminder disabled'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<void> _showAddMenu(BuildContext context, AttendanceProvider p) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.document_scanner_outlined),
              title: const Text('Scan privately on this device'),
              subtitle: const Text('Offline OCR · no image upload'),
              onTap: () => Navigator.pop(sheetContext, 'device'),
            ),
            ListTile(
              leading: const Icon(Icons.add_circle_outline_rounded),
              title: const Text('Add subject manually'),
              onTap: () => Navigator.pop(sheetContext, 'manual'),
            ),
          ],
        ),
      ),
    );
    if (choice == 'device' && context.mounted) {
      await _scanTimetable(context, p);
    }
    if (choice == 'manual' && context.mounted) await _editSubject(context, p);
  }

  Future<void> _scanTimetable(
    BuildContext context,
    AttendanceProvider p,
  ) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    var scanningOpen = false;
    try {
      final image = await PickerGuard.run(
        () => ImagePicker().pickImage(
          source: source,
          imageQuality: 92,
        ),
      );
      if (image == null || !context.mounted) return;
      _showScanning(context);
      scanningOpen = true;
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      final RecognizedText text;
      try {
        text = await recognizer.processImage(
          InputImage.fromFilePath(image.path),
        );
      } finally {
        await recognizer.close();
      }
      if (!context.mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      scanningOpen = false;
      await _reviewSuggestions(
        context,
        p,
        TimetableImporter.subjectSuggestions(text.text),
      );
    } catch (_) {
      if (!context.mounted) return;
      if (scanningOpen) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not read that timetable. Try a clearer, well-lit image.',
          ),
        ),
      );
    }
  }

  void _showScanning(
    BuildContext context, {
    String message = 'Reading your timetable…',
  }) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 18),
              Expanded(child: Text(message)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _reviewSuggestions(
    BuildContext context,
    AttendanceProvider p,
    List<String> suggestions,
  ) async {
    if (suggestions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No subject names found. Try a sharper image or add them manually.',
          ),
        ),
      );
      return;
    }
    final selected = suggestions.toSet();
    final imported = await showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Review subjects'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Select the subjects to add. You can edit or remove any incorrect OCR result later.',
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: suggestions
                        .map(
                          (name) => CheckboxListTile(
                            value: selected.contains(name),
                            contentPadding: EdgeInsets.zero,
                            title: Text(name),
                            onChanged: (checked) => setDialogState(
                              () => checked == true
                                  ? selected.add(name)
                                  : selected.remove(name),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, selected.toList()),
              child: const Text('Add selected'),
            ),
          ],
        ),
      ),
    );
    if (imported == null || imported.isEmpty) return;
    final count = await p.addSubjectsFromTimetable(imported);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count == 0
                ? 'Those subjects are already in your list.'
                : '$count subject${count == 1 ? '' : 's'} added from timetable.',
          ),
        ),
      );
    }
  }

  Future<void> _editSubject(
    BuildContext context,
    AttendanceProvider p, {
    AttSubject? existing,
  }) =>
      _AttendanceViewHelper.editSubject(context, p, existing: existing);
}

// ─────────────────────────────────────────────────────────────────────────────
// Shared subject list widget used by both tabs
// ─────────────────────────────────────────────────────────────────────────────

class _SubjectList extends StatelessWidget {
  const _SubjectList({
    required this.subjects,
    required this.provider,
    required this.emptyIcon,
    required this.emptyTitle,
    required this.emptySubtitle,
    required this.showOverall,
    required this.showQuickMark,
  });

  final List<AttSubject> subjects;
  final AttendanceProvider provider;
  final IconData emptyIcon;
  final String emptyTitle;
  final String emptySubtitle;
  final bool showOverall;
  final bool showQuickMark;

  @override
  Widget build(BuildContext context) {
    if (subjects.isEmpty) {
      return EmptyState(
        icon: emptyIcon,
        title: emptyTitle,
        subtitle: emptySubtitle,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final hasOverall = showOverall && provider.overallStats.held > 0;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 96),
      children: [
        if (hasOverall) ...[
          _overallCard(context, provider),
          const SizedBox(height: 12),
        ],
        Material(
          color: scheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < subjects.length; i++) ...[
                if (i > 0)
                  Divider(height: 1, color: scheme.outlineVariant),
                _subjectRow(context, provider, subjects[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _overallCard(BuildContext context, AttendanceProvider p) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final stats = p.overallStats;
    final percent = stats.percent!;
    final color = AttendanceStats.percentColor(percent, isDark: isDark);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Overall',
                        style: theme.textTheme.labelMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${stats.attended} of ${stats.held} classes'
                        '${stats.cancelled > 0 ? ' · ${stats.cancelled} cancelled' : ''}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                Text(
                  '${percent.toStringAsFixed(1)}%',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: color,
                    fontFeatures: AppTheme.tabular,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: percent / 100,
                minHeight: 5,
                color: color,
                backgroundColor: theme.colorScheme.surfaceContainerHigh,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _subjectRow(
    BuildContext context,
    AttendanceProvider p,
    AttSubject s,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final stats = p.statsFor(s.id);
    final percent = stats.percent;
    final subjectColor = Color(s.color ?? _subjectColors.first);
    final pctColor = percent == null
        ? scheme.onSurfaceVariant
        : AttendanceStats.percentColor(percent, isDark: isDark);
    final todayKey = dateKeyOf(DateTime.now());
    final markedToday = p.entriesOn(s.id, todayKey).isNotEmpty;

    final dayBadge = s.scheduledDays.isEmpty
        ? 'Every day'
        : s.scheduledDays.map((d) => _dayLabels[d - 1]).join(' · ');

    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ChangeNotifierProvider.value(
            value: p,
            child: SubjectCalendarScreen(subjectId: s.id),
          ),
        ),
      ),
      onLongPress: () => _showTodayAttendanceMenu(context, p, s),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 3, color: subjectColor),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(13, 12, 6, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w500,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          percent == null
                              ? '—'
                              : '${percent.toStringAsFixed(1)}%',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: pctColor,
                            fontFeatures: AppTheme.tabular,
                          ),
                        ),
                        if (markedToday && !showQuickMark)
                          Padding(
                            padding: const EdgeInsets.only(left: 5),
                            child: Semantics(
                              label: 'Attendance marked today',
                              child: Tooltip(
                                message: 'Attendance marked today',
                                child: Icon(
                                  Icons.check_circle_outline,
                                  color: AppTheme.success(isDark),
                                  size: 16,
                                ),
                              ),
                            ),
                          ),
                        PopupMenuButton<String>(
                          padding: EdgeInsets.zero,
                          iconSize: 19,
                          onSelected: (v) {
                            if (v == 'edit') {
                              _AttendanceViewHelper.editSubject(
                                context,
                                p,
                                existing: s,
                              );
                            }
                            if (v == 'delete') {
                              _AttendanceViewHelper.confirmDelete(
                                context,
                                p,
                                s,
                              );
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'edit', child: Text('Edit')),
                            PopupMenuItem(
                              value: 'delete',
                              child: Text('Delete'),
                            ),
                          ],
                        ),
                      ],
                    ),
                    Text(
                      stats.held == 0 && stats.cancelled == 0
                          ? '$dayBadge · nothing marked'
                          : '$dayBadge · ${stats.attended}/${stats.held}'
                                '${stats.extra > 0 ? ' · ${stats.extra} extra' : ''}'
                                '${stats.cancelled > 0 ? ' · ${stats.cancelled} cancelled' : ''}',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (percent != null) ...[
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: percent / 100,
                            minHeight: 4,
                            color: pctColor,
                            backgroundColor: scheme.surfaceContainerHigh,
                          ),
                        ),
                      ),
                    ],
                    if (showQuickMark) ...[
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _quickMarkButton(
                              context,
                              label: 'Present',
                              color: AppTheme.success(isDark),
                              onTap: () => _quickMark(
                                context,
                                p,
                                s,
                                todayKey,
                                AttendanceStatus.present,
                              ),
                            ),
                            _quickMarkButton(
                              context,
                              label: 'Absent',
                              color: AppTheme.danger(isDark),
                              onTap: () => _quickMark(
                                context,
                                p,
                                s,
                                todayKey,
                                AttendanceStatus.absent,
                              ),
                            ),
                            _quickMarkButton(
                              context,
                              label: 'Cancelled',
                              color: scheme.onSurfaceVariant,
                              onTap: () => _quickMark(
                                context,
                                p,
                                s,
                                todayKey,
                                AttendanceStatus.cancelled,
                              ),
                            ),
                            if (markedToday)
                              Icon(
                                Icons.check,
                                size: 15,
                                color: AppTheme.success(isDark),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _quickMarkButton(
    BuildContext context, {
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: color.withValues(alpha: 0.35),
          ),
          color: color.withValues(alpha: 0.06),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: color,
          ),
        ),
      ),
    );
  }

  Future<void> _quickMark(
    BuildContext context,
    AttendanceProvider p,
    AttSubject s,
    int dateKey,
    AttendanceStatus status,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final entry = await p.addEntry(s.id, dateKey, status);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Marked ${s.name} as ${status.label.toLowerCase()}',
          ),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => p.deleteEntry(entry),
          ),
        ),
      );
  }

  /// Opens a quick, today-only attendance menu from a subject card long press.
  Future<void> _showTodayAttendanceMenu(
    BuildContext context,
    AttendanceProvider p,
    AttSubject subject,
  ) async {
    final status = await showModalBottomSheet<AttendanceStatus>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                subject.name,
                textAlign: TextAlign.center,
                style: Theme.of(
                  sheetContext,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                'Mark attendance for today',
                textAlign: TextAlign.center,
                style: Theme.of(sheetContext).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              ...AttendanceStatus.values.map(
                (status) => ListTile(
                  leading: Icon(
                    status.icon,
                    color: status.colorFor(
                      Theme.of(sheetContext).brightness == Brightness.dark,
                    ),
                  ),
                  title: Text(status.label),
                  onTap: () => Navigator.pop(sheetContext, status),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (status != null) {
      await p.addEntry(subject.id, dateKeyOf(DateTime.now()), status);
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Static helpers so _SubjectList can invoke dialogs defined in _AttendanceView
// ─────────────────────────────────────────────────────────────────────────────

abstract class _AttendanceViewHelper {
  static Future<void> editSubject(
    BuildContext context,
    AttendanceProvider p, {
    AttSubject? existing,
  }) async {
    final result = await showDialog<({String name, int color, List<int> days})>(
      context: context,
      builder: (_) => _SubjectEditorDialog(existing: existing),
    );
    if (result == null || result.name.isEmpty) return;
    if (existing == null) {
      await p.addSubject(
        AttSubject(
          name: result.name,
          color: result.color,
          scheduledDays: result.days,
        ),
      );
    } else {
      existing
        ..name = result.name
        ..color = result.color
        ..scheduledDays = result.days;
      await p.updateSubject(existing);
    }
  }

  static Future<void> confirmDelete(
    BuildContext context,
    AttendanceProvider p,
    AttSubject s,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete subject?'),
        content: Text(
          '"${s.name}" and its entire attendance history will be permanently deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await p.deleteSubject(s);
  }
}

class _SubjectEditorDialog extends StatefulWidget {
  const _SubjectEditorDialog({this.existing});
  final AttSubject? existing;

  @override
  State<_SubjectEditorDialog> createState() => _SubjectEditorDialogState();
}

class _SubjectEditorDialogState extends State<_SubjectEditorDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.existing?.name ?? '',
  );
  late int _color = widget.existing?.color ?? _subjectColors.first;
  late final List<int> _selectedDays = List<int>.from(
    widget.existing?.scheduledDays ?? [],
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    Navigator.pop(
      context,
      (name: _name.text.trim(), color: _color, days: _selectedDays),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? 'New subject' : 'Edit subject'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Subject name'),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              children: _subjectColors
                  .map(
                    (c) => GestureDetector(
                      onTap: () => setState(() => _color = c),
                      child: CircleAvatar(
                        backgroundColor: Color(c),
                        radius: 14,
                        child: _color == c
                            ? const Icon(
                                Icons.check,
                                size: 16,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 20),
            Text(
              'Schedule days',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 4),
            Text(
              _selectedDays.isEmpty
                  ? 'Shown every day'
                  : 'Only on selected days',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                  ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: List.generate(7, (i) {
                final day = i + 1;
                final isSelected = _selectedDays.contains(day);
                return FilterChip(
                  label: Text(_dayLabels[i]),
                  selected: isSelected,
                  onSelected: (on) => setState(() {
                    if (on) {
                      _selectedDays.add(day);
                    } else {
                      _selectedDays.remove(day);
                    }
                  }),
                );
              }),
            ),
            const SizedBox(height: 4),
            if (_selectedDays.isNotEmpty)
              TextButton.icon(
                onPressed: () => setState(() => _selectedDays.clear()),
                icon: const Icon(Icons.clear_all, size: 16),
                label: const Text('Show every day'),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(widget.existing == null ? 'Add' : 'Save'),
        ),
      ],
    );
  }
}
