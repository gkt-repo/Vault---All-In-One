import 'package:flutter/material.dart';

import '../../core/db/dao.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';

class Subject {
  final String id;
  String name;
  int? color;
  Subject({String? id, required this.name, this.color}) : id = id ?? newId();
  Map<String, Object?> toMap() => {'id': id, 'name': name, 'color': color};
  factory Subject.fromMap(Map<String, Object?> m) =>
      Subject(id: m['id'] as String, name: m['name'] as String, color: m['color'] as int?);
}

class TimetableSlot {
  final String id;
  String subjectId;
  int weekday; // 1=Mon..7=Sun
  int startMinutes;
  int endMinutes;
  TimetableSlot({
    String? id,
    required this.subjectId,
    required this.weekday,
    required this.startMinutes,
    required this.endMinutes,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
        'id': id,
        'subjectId': subjectId,
        'weekday': weekday,
        'startMinutes': startMinutes,
        'endMinutes': endMinutes,
      };
  factory TimetableSlot.fromMap(Map<String, Object?> m) => TimetableSlot(
        id: m['id'] as String,
        subjectId: m['subjectId'] as String,
        weekday: m['weekday'] as int,
        startMinutes: m['startMinutes'] as int,
        endMinutes: m['endMinutes'] as int,
      );
}

class Revision {
  final String id;
  String subjectId;
  String topic;
  bool done;
  int date;
  Revision({
    String? id,
    required this.subjectId,
    required this.topic,
    this.done = false,
    required this.date,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
        'id': id,
        'subjectId': subjectId,
        'topic': topic,
        'done': done ? 1 : 0,
        'date': date,
      };
  factory Revision.fromMap(Map<String, Object?> m) => Revision(
        id: m['id'] as String,
        subjectId: m['subjectId'] as String,
        topic: m['topic'] as String,
        done: (m['done'] as int? ?? 0) == 1,
        date: m['date'] as int,
      );
}

final _subjectDao =
    Dao<Subject>('subject', toMap: (s) => s.toMap(), fromMap: Subject.fromMap);
final _slotDao = Dao<TimetableSlot>('timetable_slot',
    toMap: (s) => s.toMap(), fromMap: TimetableSlot.fromMap);
final _revisionDao = Dao<Revision>('revision',
    toMap: (r) => r.toMap(), fromMap: Revision.fromMap);

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _subjectColors = [
  0xFF303F9F, 0xFF00838F, 0xFF2E7D32, 0xFFEF6C00, 0xFFC2185B, 0xFF6A1B9A
];

class StudyScreen extends StatefulWidget {
  const StudyScreen({super.key});
  @override
  State<StudyScreen> createState() => _StudyScreenState();
}

class _StudyScreenState extends State<StudyScreen> {
  List<Subject> _subjects = [];
  List<TimetableSlot> _slots = [];
  List<Revision> _revisions = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _subjects = await _subjectDao.all(orderBy: 'name');
    _slots = await _slotDao.all(orderBy: 'startMinutes');
    _revisions = await _revisionDao.all(orderBy: 'date DESC');
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Subject? _subjectById(String id) =>
      _subjects.where((s) => s.id == id).firstOrNull;

  Future<void> _confirmDeleteSubject(Subject s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete subject?'),
        content: Text('"${s.name}" and its timetable slots and revision '
            'topics will be permanently deleted.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await _subjectDao.delete(s.id);
    await _slotDao.deleteWhere('subjectId = ?', [s.id]);
    await _revisionDao.deleteWhere('subjectId = ?', [s.id]);
    _load();
  }

  String _fmtTime(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    final ampm = h >= 12 ? 'PM' : 'AM';
    final hh = h % 12 == 0 ? 12 : h % 12;
    return '$hh:${m.toString().padLeft(2, '0')} $ampm';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Study Planner'),
          bottom: const TabBar(tabs: [
            Tab(text: 'Subjects', icon: Icon(Icons.book)),
            Tab(text: 'Timetable', icon: Icon(Icons.schedule)),
            Tab(text: 'Revision', icon: Icon(Icons.task_alt)),
          ]),
        ),
        floatingActionButton: Builder(
          builder: (context) => FloatingActionButton(
            onPressed: () {
              switch (DefaultTabController.of(context).index) {
                case 0:
                  _addSubject();
                  break;
                case 1:
                  _addSlot();
                  break;
                default:
                  _addRevision();
              }
            },
            child: const Icon(Icons.add),
          ),
        ),
        body: TabBarView(
          children: [_subjectsTab(), _timetableTab(), _revisionTab()],
        ),
      ),
    );
  }

  Widget _subjectsTab() {
    if (_subjects.isEmpty) {
      return const EmptyState(
          icon: Icons.book_outlined,
          title: 'No subjects',
          subtitle: 'Add subjects, then build your timetable.');
    }
    return ListView(
      children: _subjects
          .map((s) => ListTile(
                leading: Container(
                  width: 4,
                  height: 24,
                  decoration: BoxDecoration(
                    color: Color(s.color ?? _subjectColors.first),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                minLeadingWidth: 12,
                title: Text(s.name),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _confirmDeleteSubject(s),
                ),
              ))
          .toList(),
    );
  }

  Widget _timetableTab() {
    if (_slots.isEmpty) {
      return const EmptyState(
          icon: Icons.schedule_outlined,
          title: 'Empty timetable',
          subtitle: 'Add class slots to your weekly schedule.');
    }
    return ListView(
      children: List.generate(7, (day) {
        final weekday = day + 1;
        final daySlots =
            _slots.where((s) => s.weekday == weekday).toList();
        if (daySlots.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(_weekdays[day],
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            ...daySlots.map((slot) {
              final subject = _subjectById(slot.subjectId);
              return ListTile(
                leading: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: Color(subject?.color ?? _subjectColors.first),
                    shape: BoxShape.circle,
                  ),
                ),
                minLeadingWidth: 14,
                title: Text(subject?.name ?? 'Unknown'),
                subtitle: Text(
                    '${_fmtTime(slot.startMinutes)} – ${_fmtTime(slot.endMinutes)}'),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    await _slotDao.delete(slot.id);
                    _load();
                    messenger
                      ..hideCurrentSnackBar()
                      ..showSnackBar(SnackBar(
                        content: const Text('Slot deleted'),
                        duration: const Duration(seconds: 5),
                        persist: false,
                        action: SnackBarAction(
                          label: 'Undo',
                          onPressed: () async {
                            await _slotDao.upsert(slot);
                            _load();
                          },
                        ),
                      ));
                  },
                ),
              );
            }),
          ],
        );
      }),
    );
  }

  Widget _revisionTab() {
    if (_revisions.isEmpty) {
      return const EmptyState(
          icon: Icons.task_alt,
          title: 'No revision topics',
          subtitle: 'Track topics you need to revise.');
    }
    final done = _revisions.where((r) => r.done).length;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: LinearProgressIndicator(
            value: _revisions.isEmpty ? 0 : done / _revisions.length,
            minHeight: 8,
          ),
        ),
        Expanded(
          child: ListView(
            children: _revisions.map((r) {
              final subject = _subjectById(r.subjectId);
              return CheckboxListTile(
                value: r.done,
                title: Text(r.topic,
                    style: TextStyle(
                        decoration:
                            r.done ? TextDecoration.lineThrough : null)),
                subtitle: Text(subject?.name ?? ''),
                secondary: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    await _revisionDao.delete(r.id);
                    _load();
                    messenger
                      ..hideCurrentSnackBar()
                      ..showSnackBar(SnackBar(
                        content: Text('"${r.topic}" deleted'),
                        duration: const Duration(seconds: 5),
                        persist: false,
                        action: SnackBarAction(
                          label: 'Undo',
                          onPressed: () async {
                            await _revisionDao.upsert(r);
                            _load();
                          },
                        ),
                      ));
                  },
                ),
                onChanged: (v) async {
                  r.done = v ?? false;
                  await _revisionDao.upsert(r);
                  _load();
                },
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Future<void> _addSubject() async {
    final name = TextEditingController();
    var color = _subjectColors.first;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, setD) => AlertDialog(
          title: const Text('New subject'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, autofocus: true),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: _subjectColors
                    .map((c) => GestureDetector(
                          onTap: () => setD(() => color = c),
                          child: CircleAvatar(
                            backgroundColor: Color(c),
                            radius: 14,
                            child: color == c
                                ? const Icon(Icons.check,
                                    size: 16, color: Colors.white)
                                : null,
                          ),
                        ))
                    .toList(),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Add')),
          ],
        ),
      ),
    ).whenComplete(() => Future<void>.delayed(
        const Duration(milliseconds: 200), name.dispose));
    if (ok == true && name.text.trim().isNotEmpty) {
      await _subjectDao.upsert(Subject(name: name.text.trim(), color: color));
      _load();
    }
  }

  Future<void> _addSlot() async {
    if (_subjects.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Add a subject first')));
      return;
    }
    var subjectId = _subjects.first.id;
    var weekday = 1;
    var start = const TimeOfDay(hour: 9, minute: 0);
    var end = const TimeOfDay(hour: 10, minute: 0);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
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
              DropdownButtonFormField<String>(
                initialValue: subjectId,
                decoration: const InputDecoration(labelText: 'Subject'),
                items: _subjects
                    .map((s) => DropdownMenuItem(value: s.id, child: Text(s.name)))
                    .toList(),
                onChanged: (v) => setSheet(() => subjectId = v ?? subjectId),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: weekday,
                decoration: const InputDecoration(labelText: 'Day'),
                items: List.generate(
                    7,
                    (i) => DropdownMenuItem(
                        value: i + 1, child: Text(_weekdays[i]))),
                onChanged: (v) => setSheet(() => weekday = v ?? 1),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () async {
                        final t = await showTimePicker(
                            context: context, initialTime: start);
                        if (t != null) setSheet(() => start = t);
                      },
                      child: Text('Start: ${start.format(context)}'),
                    ),
                  ),
                  Expanded(
                    child: TextButton(
                      onPressed: () async {
                        final t = await showTimePicker(
                            context: context, initialTime: end);
                        if (t != null) setSheet(() => end = t);
                      },
                      child: Text('End: ${end.format(context)}'),
                    ),
                  ),
                ],
              ),
              FilledButton(
                onPressed: () {
                  final startMin = start.hour * 60 + start.minute;
                  final endMin = end.hour * 60 + end.minute;
                  if (endMin <= startMin) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('End time must be after start time')));
                    return;
                  }
                  Navigator.pop(context, true);
                },
                child: const Text('Add slot'),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok == true) {
      await _slotDao.upsert(TimetableSlot(
        subjectId: subjectId,
        weekday: weekday,
        startMinutes: start.hour * 60 + start.minute,
        endMinutes: end.hour * 60 + end.minute,
      ));
      _load();
    }
  }

  Future<void> _addRevision() async {
    if (_subjects.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Add a subject first')));
      return;
    }
    final topic = TextEditingController();
    var subjectId = _subjects.first.id;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, setD) => AlertDialog(
          title: const Text('New revision topic'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: topic,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Topic')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: subjectId,
                decoration: const InputDecoration(labelText: 'Subject'),
                items: _subjects
                    .map((s) => DropdownMenuItem(value: s.id, child: Text(s.name)))
                    .toList(),
                onChanged: (v) => setD(() => subjectId = v ?? subjectId),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Add')),
          ],
        ),
      ),
    ).whenComplete(() => Future<void>.delayed(
        const Duration(milliseconds: 200), topic.dispose));
    if (ok == true && topic.text.trim().isNotEmpty) {
      await _revisionDao.upsert(Revision(
        subjectId: subjectId,
        topic: topic.text.trim(),
        date: DateTime.now().millisecondsSinceEpoch,
      ));
      _load();
    }
  }
}
