import 'package:flutter/material.dart';

import '../../core/db/dao.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';

/// A single task reminder persisted in the encrypted `task_reminder` table.
class TaskReminder {
  final String id;
  String title;
  String? notes;
  int remindAt;
  bool done;
  int? notifId;
  int createdAt;

  TaskReminder({
    String? id,
    required this.title,
    this.notes,
    required this.remindAt,
    this.done = false,
    this.notifId,
    int? createdAt,
  }) : id = id ?? newId(),
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  DateTime get remindDateTime => DateTime.fromMillisecondsSinceEpoch(remindAt);

  static String notificationSeed(String id) => 'task-reminder-$id';

  static String notificationTitle(String title) => 'Task reminder: $title';

  static String notificationBody(String? notes, DateTime when) {
    final clean = notes?.trim();
    if (clean != null && clean.isNotEmpty) return clean;
    return 'Scheduled for ${Fmt.dateTime(when)}';
  }

  /// Returns a sensible default reminder timestamp (1 hour from [now], zeroed
  /// to the minute) that is always strictly in the future.
  static DateTime defaultInitialDateTime([DateTime? now]) {
    final base = (now ?? DateTime.now()).add(const Duration(hours: 1));
    return DateTime(base.year, base.month, base.day, base.hour, base.minute);
  }

  /// Combines a calendar [date] and wall-clock [time] into a local [DateTime].
  static DateTime combineDateAndTime(DateTime date, TimeOfDay time) =>
      DateTime(date.year, date.month, date.day, time.hour, time.minute);

  /// True only when [when] is strictly in the future relative to [now].
  static bool isValidFutureTime(DateTime when, [DateTime? now]) =>
      when.isAfter(now ?? DateTime.now());

  Map<String, Object?> toMap() => {
    'id': id,
    'title': title,
    'notes': notes,
    'remindAt': remindAt,
    'done': done ? 1 : 0,
    'notifId': notifId,
    'createdAt': createdAt,
  };

  factory TaskReminder.fromMap(Map<String, Object?> m) => TaskReminder(
    id: m['id'] as String,
    title: m['title'] as String,
    notes: m['notes'] as String?,
    remindAt: m['remindAt'] as int,
    done: (m['done'] as int? ?? 0) == 1,
    notifId: m['notifId'] as int?,
    createdAt: m['createdAt'] as int,
  );
}

/// Persistence & alarm gateway so [TaskReminderScreen] stays unit/widget-testable.
abstract class TaskReminderBackend {
  Future<List<TaskReminder>> loadAll();
  Future<void> upsert(TaskReminder task);
  Future<void> delete(String id);
  Future<bool> requestPermissions();
  Future<int?> schedule({
    required String title,
    required String body,
    required DateTime when,
    required String idSeed,
  });
  Future<void> cancel(int? id);
}

class _DefaultTaskReminderBackend implements TaskReminderBackend {
  final _dao = Dao<TaskReminder>(
    'task_reminder',
    toMap: (t) => t.toMap(),
    fromMap: TaskReminder.fromMap,
  );

  @override
  Future<List<TaskReminder>> loadAll() => _dao.all(orderBy: 'remindAt ASC');

  @override
  Future<void> upsert(TaskReminder task) => _dao.upsert(task);

  @override
  Future<void> delete(String id) => _dao.delete(id);

  @override
  Future<bool> requestPermissions() =>
      NotificationService.instance.requestPermissions();

  @override
  Future<int?> schedule({
    required String title,
    required String body,
    required DateTime when,
    required String idSeed,
  }) => NotificationService.instance.schedule(
    title: title,
    body: body,
    when: when,
    idSeed: idSeed,
    exact: true,
  );

  @override
  Future<void> cancel(int? id) => NotificationService.instance.cancel(id);
}

class TaskReminderScreen extends StatefulWidget {
  final TaskReminderBackend? backend;

  const TaskReminderScreen({super.key, this.backend});

  @override
  State<TaskReminderScreen> createState() => _TaskReminderScreenState();
}

class _TaskReminderScreenState extends State<TaskReminderScreen> {
  late final TaskReminderBackend _backend =
      widget.backend ?? _DefaultTaskReminderBackend();
  List<TaskReminder> _tasks = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final loaded = await _backend.loadAll();
    loaded.sort((a, b) {
      if (a.done != b.done) return a.done ? 1 : -1;
      if (a.done) return b.remindAt.compareTo(a.remindAt);
      return a.remindAt.compareTo(b.remindAt);
    });
    _tasks = loaded;
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<bool> _scheduleReminder(TaskReminder task) async {
    await _backend.cancel(task.notifId);
    task.notifId = null;
    if (task.done) return true;

    final when = task.remindDateTime;
    if (!TaskReminder.isValidFutureTime(when)) return false;

    final granted = await _backend.requestPermissions();
    task.notifId = await _backend.schedule(
      title: TaskReminder.notificationTitle(task.title),
      body: TaskReminder.notificationBody(task.notes, when),
      when: when,
      idSeed: TaskReminder.notificationSeed(task.id),
    );
    return granted && task.notifId != null;
  }

  Future<void> _toggleDone(TaskReminder task, bool done) async {
    if (!done && !TaskReminder.isValidFutureTime(task.remindDateTime)) {
      // Past reminder cannot fire again without picking a new future slot.
      await _openEditor(task, forceReschedule: true);
      return;
    }
    task.done = done;
    if (done) {
      await _backend.cancel(task.notifId);
      task.notifId = null;
    } else {
      await _scheduleReminder(task);
    }
    await _backend.upsert(task);
    await _load();
  }

  Future<void> _deleteWithUndo(TaskReminder task) async {
    final messenger = ScaffoldMessenger.of(context);
    await _backend.cancel(task.notifId);
    await _backend.delete(task.id);
    await _load();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Deleted "${task.title}"'),
          duration: const Duration(seconds: 5),
          persist: false,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              await _scheduleReminder(task);
              await _backend.upsert(task);
              await _load();
            },
          ),
        ),
      );
  }

  Future<void> _confirmDelete(TaskReminder task) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete task reminder?'),
        content: Text('Delete "${task.title}"?'),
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
    if (ok != true || !mounted) return;
    await _backend.cancel(task.notifId);
    await _backend.delete(task.id);
    await _load();
  }

  Future<void> _openEditor(
    TaskReminder task, {
    bool forceReschedule = false,
  }) async {
    final isExisting = _tasks.any((t) => t.id == task.id);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _TaskReminderSheet(
        task: task,
        isExisting: isExisting,
        forceReschedule: forceReschedule,
        onDelete: isExisting ? () => _confirmDelete(task) : null,
        onSave: (saved) async {
          if (forceReschedule) saved.done = false;
          final scheduled = await _scheduleReminder(saved);
          await _backend.upsert(saved);
          await _load();
          if (!mounted) return;
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  scheduled
                      ? 'Reminder set for ${Fmt.dateTime(saved.remindDateTime)}'
                      : 'Task saved, but notifications could not be scheduled',
                ),
              ),
            );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final active = _tasks.where((t) => !t.done).toList();
    final completed = _tasks.where((t) => t.done).toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Task Reminder')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(
          TaskReminder(
            title: '',
            remindAt: TaskReminder.defaultInitialDateTime()
                .millisecondsSinceEpoch,
          ),
        ),
        icon: const Icon(Icons.add_alarm_rounded),
        label: const Text('Add Task'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _tasks.isEmpty
          ? const EmptyState(
              icon: Icons.alarm_add_rounded,
              title: 'No task reminders',
              subtitle:
                  'Write a task and pick a future date & time to receive a notification.',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 96),
              children: [
                if (active.isNotEmpty) ...[
                  _sectionLabel(context, 'Upcoming (${active.length})'),
                  ...active.map((t) => _taskTile(context, t)),
                ],
                if (completed.isNotEmpty) ...[
                  if (active.isNotEmpty) const SizedBox(height: 12),
                  _sectionLabel(context, 'Completed (${completed.length})'),
                  ...completed.map((t) => _taskTile(context, t)),
                ],
              ],
            ),
    );
  }

  Widget _sectionLabel(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _taskTile(BuildContext context, TaskReminder task) {
    final when = task.remindDateTime;
    final overdue = !task.done && !TaskReminder.isValidFutureTime(when);
    final scheme = Theme.of(context).colorScheme;
    final subtitleLines = <String>[
      if (overdue)
        'Overdue · ${Fmt.dateTime(when)}'
      else
        '${Fmt.dateTime(when)} · ${Fmt.relativeDays(when)}',
      if ((task.notes ?? '').trim().isNotEmpty) task.notes!.trim(),
    ];

    return Dismissible(
      key: ValueKey(task.id),
      direction: DismissDirection.endToStart,
      background: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: scheme.error,
          borderRadius: BorderRadius.circular(12),
        ),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: Icon(Icons.delete_outline, color: scheme.onError),
      ),
      onDismissed: (_) => _deleteWithUndo(task),
      child: Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        child: ListTile(
          leading: Checkbox(
            value: task.done,
            onChanged: (v) => _toggleDone(task, v ?? false),
          ),
          title: Text(
            task.title,
            style: TextStyle(
              decoration: task.done ? TextDecoration.lineThrough : null,
              color: task.done ? scheme.onSurfaceVariant : null,
            ),
          ),
          subtitle: Text(
            subtitleLines.join('\n'),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: overdue ? scheme.error : scheme.onSurfaceVariant,
            ),
          ),
          trailing: Icon(
            task.done
                ? Icons.notifications_off_outlined
                : (overdue
                      ? Icons.notification_important_rounded
                      : Icons.notifications_active_outlined),
            color: task.done
                ? scheme.onSurfaceVariant
                : (overdue ? scheme.error : scheme.primary),
          ),
          onTap: () => _openEditor(task),
        ),
      ),
    );
  }
}

class _TaskReminderSheet extends StatefulWidget {
  final TaskReminder task;
  final bool isExisting;
  final bool forceReschedule;
  final Future<void> Function(TaskReminder) onSave;
  final Future<void> Function()? onDelete;

  const _TaskReminderSheet({
    required this.task,
    required this.isExisting,
    required this.forceReschedule,
    required this.onSave,
    this.onDelete,
  });

  @override
  State<_TaskReminderSheet> createState() => _TaskReminderSheetState();
}

class _TaskReminderSheetState extends State<_TaskReminderSheet> {
  late final _title = TextEditingController(text: widget.task.title);
  late final _notes = TextEditingController(text: widget.task.notes ?? '');
  late DateTime _selectedDateTime;
  String? _titleError;
  String? _dateTimeError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.task.remindDateTime;
    _selectedDateTime =
        widget.forceReschedule && !TaskReminder.isValidFutureTime(initial)
        ? TaskReminder.defaultInitialDateTime()
        : initial;
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final currentDay = DateTime(
      _selectedDateTime.year,
      _selectedDateTime.month,
      _selectedDateTime.day,
    );
    final picked = await showDatePicker(
      context: context,
      initialDate: currentDay.isBefore(today) ? today : currentDay,
      firstDate: today,
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDateTime = TaskReminder.combineDateAndTime(
        picked,
        TimeOfDay.fromDateTime(_selectedDateTime),
      );
      _dateTimeError = null;
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_selectedDateTime),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDateTime = TaskReminder.combineDateAndTime(
        _selectedDateTime,
        picked,
      );
      _dateTimeError = null;
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    final title = _title.text.trim();
    final titleInvalid = title.isEmpty;
    final timeInvalid = !TaskReminder.isValidFutureTime(_selectedDateTime);

    if (titleInvalid || timeInvalid) {
      setState(() {
        _titleError = titleInvalid ? 'Enter a task title' : null;
        _dateTimeError = timeInvalid
            ? 'Please choose a future date and time'
            : null;
      });
      return;
    }

    setState(() => _saving = true);
    final cleanNotes = _notes.text.trim();
    widget.task
      ..title = title
      ..notes = cleanNotes.isEmpty ? null : cleanNotes
      ..remindAt = _selectedDateTime.millisecondsSinceEpoch;
    await widget.onSave(widget.task);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final timeText = TimeOfDay.fromDateTime(_selectedDateTime).format(context);
    final isFuture = TaskReminder.isValidFutureTime(_selectedDateTime);

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 8,
          bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.isExisting ? 'Edit Task Reminder' : 'New Task Reminder',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _title,
              autofocus: !widget.isExisting,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) {
                if (_titleError != null) setState(() => _titleError = null);
              },
              decoration: InputDecoration(
                labelText: 'Task',
                hintText: 'Write what you want to be reminded about',
                errorText: _titleError,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _notes,
              maxLines: 3,
              minLines: 1,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Notes (optional)',
                prefixIcon: Icon(Icons.notes_rounded),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.calendar_today_rounded),
                    title: const Text('Reminder date'),
                    subtitle: Text(Fmt.date(_selectedDateTime)),
                    trailing: TextButton(
                      onPressed: _pickDate,
                      child: const Text('Select'),
                    ),
                    onTap: _pickDate,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.access_time_rounded),
                    title: const Text('Reminder time'),
                    subtitle: Text(timeText),
                    trailing: TextButton(
                      onPressed: _pickTime,
                      child: const Text('Select'),
                    ),
                    onTap: _pickTime,
                  ),
                ],
              ),
            ),
            if (_dateTimeError != null) ...[
              const SizedBox(height: 8),
              Text(
                _dateTimeError!,
                style: TextStyle(color: scheme.error, fontSize: 13),
              ),
            ] else if (isFuture) ...[
              const SizedBox(height: 8),
              Text(
                'Notification scheduled for ${Fmt.dateTime(_selectedDateTime)} (${Fmt.relativeDays(_selectedDateTime)})',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.primary),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                if (widget.onDelete != null) ...[
                  OutlinedButton.icon(
                    onPressed: _saving
                        ? null
                        : () async {
                            Navigator.pop(context);
                            await widget.onDelete!();
                          },
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Delete'),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _submit,
                    icon: const Icon(Icons.notifications_active_outlined),
                    label: const Text('Save Reminder'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
