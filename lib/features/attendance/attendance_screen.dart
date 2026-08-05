import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/widgets/empty_state.dart';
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

class AttendanceScreen extends StatelessWidget {
  const AttendanceScreen({super.key});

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
    return Scaffold(
      appBar: AppBar(title: const Text('Attendance Tracker')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _showAddMenu(context, p),
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: p.loading
          ? const Center(child: CircularProgressIndicator())
          : p.subjects.isEmpty
          ? const EmptyState(
              icon: Icons.fact_check_outlined,
              title: 'No subjects yet',
              subtitle:
                  'Add your subjects, then tap one to mark attendance on its calendar.',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                if (p.overallStats.held > 0) _overallCard(context, p),
                ...p.subjects.map((s) => _subjectCard(context, p, s)),
              ],
            ),
    );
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
              subtitle: const Text('Offline OCR • no image upload'),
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
    try {
      final image = await ImagePicker().pickImage(
        source: source,
        imageQuality: 92,
      );
      if (image == null || !context.mounted) return;
      _showScanning(context);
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
      await _reviewSuggestions(
        context,
        p,
        TimetableImporter.subjectSuggestions(text.text),
      );
    } catch (_) {
      if (!context.mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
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

  Widget _overallCard(BuildContext context, AttendanceProvider p) {
    final stats = p.overallStats;
    final percent = stats.percent!;
    final color = AttendanceStats.percentColor(percent);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Overall attendance',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Attended ${stats.attended} of ${stats.held} classes'
                    '${stats.cancelled > 0 ? ' • ${stats.cancelled} cancelled' : ''}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Text(
              '${percent.toStringAsFixed(1)}%',
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _subjectCard(
    BuildContext context,
    AttendanceProvider p,
    AttSubject s,
  ) {
    final stats = p.statsFor(s.id);
    final percent = stats.percent;
    final color = Color(s.color ?? _subjectColors.first);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ChangeNotifierProvider.value(
              value: p,
              child: SubjectCalendarScreen(subjectId: s.id),
            ),
          ),
        ),
        onLongPress: () => _showTodayAttendanceMenu(context, p, s),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(
            children: [
              CircleAvatar(
                backgroundColor: color,
                child: Text(
                  s.name.isEmpty ? '?' : s.name.characters.first.toUpperCase(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      stats.held == 0 && stats.cancelled == 0
                          ? 'Nothing marked yet'
                          : 'Attended ${stats.attended} of ${stats.held}'
                                '${stats.extra > 0 ? ' • ${stats.extra} extra' : ''}'
                                '${stats.cancelled > 0 ? ' • ${stats.cancelled} cancelled' : ''}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (percent != null) ...[
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: percent / 100,
                          minHeight: 5,
                          color: AttendanceStats.percentColor(percent),
                          backgroundColor: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerHighest,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                percent == null ? '—' : '${percent.toStringAsFixed(1)}%',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: percent == null
                      ? Theme.of(context).colorScheme.onSurfaceVariant
                      : AttendanceStats.percentColor(percent),
                ),
              ),
              if (p.entriesOn(s.id, dateKeyOf(DateTime.now())).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: Semantics(
                    label: 'Attendance marked today',
                    child: Tooltip(
                      message: 'Attendance marked today',
                      child: Icon(
                        Icons.check_circle_rounded,
                        color: Color(0xFF2E7D32),
                        size: 20,
                      ),
                    ),
                  ),
                ),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'edit') _editSubject(context, p, existing: s);
                  if (v == 'delete') _confirmDelete(context, p, s);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ],
          ),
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
                  leading: Icon(status.icon, color: status.color),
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

  Future<void> _editSubject(
    BuildContext context,
    AttendanceProvider p, {
    AttSubject? existing,
  }) async {
    final name = TextEditingController(text: existing?.name ?? '');
    var color = existing?.color ?? _subjectColors.first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, setD) => AlertDialog(
          title: Text(existing == null ? 'New subject' : 'Edit subject'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Subject name'),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: _subjectColors
                    .map(
                      (c) => GestureDetector(
                        onTap: () => setD(() => color = c),
                        child: CircleAvatar(
                          backgroundColor: Color(c),
                          radius: 14,
                          child: color == c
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
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(existing == null ? 'Add' : 'Save'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    if (existing == null) {
      await p.addSubject(AttSubject(name: name.text.trim(), color: color));
    } else {
      existing
        ..name = name.text.trim()
        ..color = color;
      await p.updateSubject(existing);
    }
  }

  Future<void> _confirmDelete(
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
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await p.deleteSubject(s);
  }
}
