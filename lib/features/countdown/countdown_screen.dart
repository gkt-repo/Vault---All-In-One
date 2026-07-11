import 'package:flutter/material.dart';

import '../../core/db/dao.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';

class CountdownEvent {
  final String id;
  String title;
  int date;
  String? type;
  int? color;
  CountdownEvent(
      {String? id, required this.title, required this.date, this.type, this.color})
      : id = id ?? newId();
  Map<String, Object?> toMap() =>
      {'id': id, 'title': title, 'date': date, 'type': type, 'color': color};
  factory CountdownEvent.fromMap(Map<String, Object?> m) => CountdownEvent(
        id: m['id'] as String,
        title: m['title'] as String,
        date: m['date'] as int,
        type: m['type'] as String?,
        color: m['color'] as int?,
      );
}

const _eventColors = [
  0xFFC62828,
  0xFF6A1B9A,
  0xFF1565C0,
  0xFF00838F,
  0xFF2E7D32,
  0xFFEF6C00,
];

class CountdownScreen extends StatefulWidget {
  const CountdownScreen({super.key});
  @override
  State<CountdownScreen> createState() => _CountdownScreenState();
}

class _CountdownScreenState extends State<CountdownScreen> {
  final _dao = Dao<CountdownEvent>('countdown_event',
      toMap: (e) => e.toMap(), fromMap: CountdownEvent.fromMap);
  List<CountdownEvent> _events = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _events = await _dao.all(orderBy: 'date');
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _confirmDelete(CountdownEvent e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete event?'),
        content: Text('Delete "${e.title}"? This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await _dao.delete(e.id);
    _load();
  }

  String _remaining(DateTime target) {
    final diff = target.difference(DateTime.now());
    if (diff.isNegative) {
      final d = (-diff.inDays);
      return d == 0 ? 'Today' : '$d ${_plural(d, 'day')} ago';
    }
    final days = diff.inDays;
    if (days > 0) return '$days ${_plural(days, 'day')}';
    if (diff.inHours > 0) {
      return '${diff.inHours} ${_plural(diff.inHours, 'hour')}';
    }
    return '${diff.inMinutes} ${_plural(diff.inMinutes, 'min')}';
  }

  String _plural(int n, String unit) => n == 1 ? unit : '${unit}s';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Countdown')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(CountdownEvent(
            title: '',
            date: DateTime.now()
                .add(const Duration(days: 7))
                .millisecondsSinceEpoch)),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _events.isEmpty
              ? const EmptyState(
                  icon: Icons.hourglass_empty,
                  title: 'No events',
                  subtitle: 'Add birthdays, trips or exams to count down to.')
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  children: _events.map((e) {
                    final date = DateTime.fromMillisecondsSinceEpoch(e.date);
                    final color = Color(e.color ?? _eventColors.first);
                    return Card(
                      color: color.withValues(alpha: 0.15),
                      child: ListTile(
                        contentPadding: const EdgeInsets.all(16),
                        title: Text(e.title,
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold)),
                        subtitle: Text('${e.type ?? ''} • ${Fmt.date(date)}'),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(_remaining(date),
                                style: TextStyle(
                                    color: color,
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold)),
                          ],
                        ),
                        onTap: () => _edit(e),
                        onLongPress: () => _confirmDelete(e),
                      ),
                    );
                  }).toList(),
                ),
    );
  }

  Future<void> _edit(CountdownEvent event) async {
    final title = TextEditingController(text: event.title);
    final type = TextEditingController(text: event.type ?? '');
    var date = DateTime.fromMillisecondsSinceEpoch(event.date);
    var color = event.color ?? _eventColors.first;
    await showModalBottomSheet(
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
              TextField(
                  controller: title,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Event title')),
              const SizedBox(height: 12),
              TextField(
                  controller: type,
                  decoration: const InputDecoration(
                      labelText: 'Type (Birthday, Trip, Exam…)')),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: Text('Date: ${Fmt.date(date)}')),
                  TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: date,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) setSheet(() => date = picked);
                    },
                    child: const Text('Change'),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                children: _eventColors
                    .map((c) => GestureDetector(
                          onTap: () => setSheet(() => color = c),
                          child: CircleAvatar(
                            backgroundColor: Color(c),
                            radius: 16,
                            child: color == c
                                ? const Icon(Icons.check,
                                    color: Colors.white, size: 18)
                                : null,
                          ),
                        ))
                    .toList(),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () async {
                  if (title.text.trim().isEmpty) return;
                  event
                    ..title = title.text.trim()
                    ..type = type.text.trim()
                    ..date = date.millisecondsSinceEpoch
                    ..color = color;
                  await _dao.upsert(event);
                  if (context.mounted) Navigator.pop(context);
                  _load();
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
