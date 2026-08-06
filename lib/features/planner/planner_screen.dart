import 'package:flutter/material.dart';

import '../../core/db/dao.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/keep_alive_page.dart';

class Task {
  final String id;
  String title;
  String? notes;
  bool done;
  int priority; // 0 low, 1 normal, 2 high
  int? due;
  int createdAt;

  Task({
    String? id,
    required this.title,
    this.notes,
    this.done = false,
    this.priority = 1,
    this.due,
    int? createdAt,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, Object?> toMap() => {
        'id': id,
        'title': title,
        'notes': notes,
        'done': done ? 1 : 0,
        'priority': priority,
        'due': due,
        'createdAt': createdAt,
      };

  factory Task.fromMap(Map<String, Object?> m) => Task(
        id: m['id'] as String,
        title: m['title'] as String,
        notes: m['notes'] as String?,
        done: (m['done'] as int? ?? 0) == 1,
        priority: (m['priority'] as int?) ?? 1,
        due: m['due'] as int?,
        createdAt: m['createdAt'] as int,
      );
}

class Goal {
  final String id;
  String title;
  bool done;
  int date;
  Goal({String? id, required this.title, this.done = false, required this.date})
      : id = id ?? newId();
  Map<String, Object?> toMap() =>
      {'id': id, 'title': title, 'done': done ? 1 : 0, 'date': date};
  factory Goal.fromMap(Map<String, Object?> m) => Goal(
        id: m['id'] as String,
        title: m['title'] as String,
        done: (m['done'] as int? ?? 0) == 1,
        date: m['date'] as int,
      );
}

class PlannerScreen extends StatefulWidget {
  const PlannerScreen({super.key});

  @override
  State<PlannerScreen> createState() => _PlannerScreenState();
}

class _PlannerScreenState extends State<PlannerScreen> {
  final _taskDao =
      Dao<Task>('task', toMap: (t) => t.toMap(), fromMap: Task.fromMap);
  final _goalDao =
      Dao<Goal>('daily_goal', toMap: (g) => g.toMap(), fromMap: Goal.fromMap);
  List<Task> _tasks = [];
  List<Goal> _goals = [];
  bool _loading = true;

  static const _priorityColors = [Colors.grey, Colors.blue, Colors.red];
  static const _priorityLabels = ['Low', 'Normal', 'High'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _tasks = await _taskDao.all();
    _goals = await _goalDao.all(orderBy: 'date DESC');
    _tasks.sort((a, b) {
      if (a.done != b.done) return a.done ? 1 : -1;
      if (a.priority != b.priority) return b.priority - a.priority;
      return (a.due ?? 1 << 62).compareTo(b.due ?? 1 << 62);
    });
    if (!mounted) return;
    setState(() => _loading = false);
  }

  bool _isToday(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final n = DateTime.now();
    return d.year == n.year && d.month == n.month && d.day == n.day;
  }

  @override
  Widget build(BuildContext context) {
    final todayGoals = _goals.where((g) => _isToday(g.date)).toList();
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Daily Planner'),
          bottom: const TabBar(tabs: [
            Tab(text: 'Tasks', icon: Icon(Icons.check_circle_outline)),
            Tab(text: 'Goals', icon: Icon(Icons.flag_outlined)),
          ]),
        ),
        floatingActionButton: Builder(
          builder: (context) => FloatingActionButton(
            onPressed: () {
              final tab = DefaultTabController.of(context).index;
              if (tab == 0) {
                _editTask(Task(title: ''));
              } else {
                _addGoal();
              }
            },
            child: const Icon(Icons.add),
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                children: [
                  KeepAlivePage(child: _taskList()),
                  KeepAlivePage(child: _goalList(todayGoals)),
                ],
              ),
      ),
    );
  }

  Widget _taskList() {
    if (_tasks.isEmpty) {
      return const EmptyState(
          icon: Icons.task_alt,
          title: 'No tasks',
          subtitle: 'Add tasks with priorities and due dates.');
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
      children: _tasks.map((t) {
        final overdue = t.due != null &&
            !t.done &&
            DateTime.fromMillisecondsSinceEpoch(t.due!).isBefore(DateTime.now());
        return Dismissible(
          key: ValueKey(t.id),
          direction: DismissDirection.endToStart,
          background: Container(
            color: Colors.red,
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            child: const Icon(Icons.delete, color: Colors.white),
          ),
          onDismissed: (_) async {
            final messenger = ScaffoldMessenger.of(context);
            await _taskDao.delete(t.id);
            _load();
            messenger
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(
                content: Text('"${t.title}" deleted'),
                action: SnackBarAction(
                  label: 'Undo',
                  onPressed: () async {
                    await _taskDao.upsert(t);
                    _load();
                  },
                ),
              ));
          },
          child: ListTile(
            leading: Checkbox(
              value: t.done,
              onChanged: (v) async {
                t.done = v ?? false;
                await _taskDao.upsert(t);
                _load();
              },
            ),
            title: Text(
              t.title,
              style: TextStyle(
                  decoration: t.done ? TextDecoration.lineThrough : null),
            ),
            subtitle: t.due != null
                ? Text(
                    Fmt.relativeDays(
                        DateTime.fromMillisecondsSinceEpoch(t.due!)),
                    style: TextStyle(color: overdue ? Colors.red : null),
                  )
                : (t.notes != null && t.notes!.isNotEmpty
                    ? Text(t.notes!, maxLines: 1, overflow: TextOverflow.ellipsis)
                    : null),
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: _priorityColors[t.priority].withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(_priorityLabels[t.priority],
                  style: TextStyle(
                      color: _priorityColors[t.priority], fontSize: 12)),
            ),
            onTap: () => _editTask(t),
          ),
        );
      }).toList(),
    );
  }

  Widget _goalList(List<Goal> todayGoals) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              const Icon(Icons.today),
              const SizedBox(width: 8),
              Text("Today's goals",
                  style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              Text('${todayGoals.where((g) => g.done).length}/${todayGoals.length}'),
            ],
          ),
        ),
        Expanded(
          child: todayGoals.isEmpty
              ? const EmptyState(
                  icon: Icons.flag_outlined,
                  title: 'No goals today',
                  subtitle: 'Set a few goals to focus your day.')
              : ListView(
                  padding: const EdgeInsets.only(bottom: 96),
                  children: todayGoals
                      .map((g) => CheckboxListTile(
                            value: g.done,
                            title: Text(g.title,
                                style: TextStyle(
                                    decoration: g.done
                                        ? TextDecoration.lineThrough
                                        : null)),
                            onChanged: (v) async {
                              g.done = v ?? false;
                              await _goalDao.upsert(g);
                              _load();
                            },
                            secondary: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                await _goalDao.delete(g.id);
                                _load();
                              },
                            ),
                          ))
                      .toList(),
                ),
        ),
      ],
    );
  }

  Future<void> _addGoal() async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('New goal'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Add')),
        ],
      ),
    );
    if (ok == true && c.text.trim().isNotEmpty) {
      await _goalDao.upsert(
          Goal(title: c.text.trim(), date: DateTime.now().millisecondsSinceEpoch));
      _load();
    }
  }

  Future<void> _editTask(Task task) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _TaskSheet(
        task: task,
        onSave: (t) async {
          await _taskDao.upsert(t);
          _load();
        },
      ),
    );
  }
}

class _TaskSheet extends StatefulWidget {
  final Task task;
  final Future<void> Function(Task) onSave;
  const _TaskSheet({required this.task, required this.onSave});

  @override
  State<_TaskSheet> createState() => _TaskSheetState();
}

class _TaskSheetState extends State<_TaskSheet> {
  late final _title = TextEditingController(text: widget.task.title);
  late final _notes = TextEditingController(text: widget.task.notes ?? '');
  late int _priority = widget.task.priority;
  late DateTime? _due =
      widget.task.due != null ? DateTime.fromMillisecondsSinceEpoch(widget.task.due!) : null;

  @override
  Widget build(BuildContext context) {
    return Padding(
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
          TextField(
            controller: _title,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Task'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notes,
            decoration: const InputDecoration(labelText: 'Notes (optional)'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('Priority:'),
              const SizedBox(width: 12),
              Expanded(
                child: SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Low')),
                    ButtonSegment(value: 1, label: Text('Normal')),
                    ButtonSegment(value: 2, label: Text('High')),
                  ],
                  selected: {_priority},
                  onSelectionChanged: (s) => setState(() => _priority = s.first),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(_due == null
                    ? 'No due date'
                    : 'Due: ${Fmt.date(_due!)}'),
              ),
              if (_due != null)
                IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () => setState(() => _due = null),
                ),
              TextButton.icon(
                icon: const Icon(Icons.calendar_today, size: 18),
                label: const Text('Due date'),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _due ?? DateTime.now(),
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (picked != null) setState(() => _due = picked);
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () async {
              if (_title.text.trim().isEmpty) return;
              widget.task
                ..title = _title.text.trim()
                ..notes = _notes.text.trim()
                ..priority = _priority
                ..due = _due?.millisecondsSinceEpoch;
              await widget.onSave(widget.task);
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
