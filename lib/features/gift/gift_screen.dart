import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/db/dao.dart';
import '../../core/settings/settings_provider.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';

class Gift {
  final String id;
  String person;
  String? occasion;
  double? budget;
  String? idea;
  int? date;
  bool bought;
  Gift({
    String? id,
    required this.person,
    this.occasion,
    this.budget,
    this.idea,
    this.date,
    this.bought = false,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
        'id': id,
        'person': person,
        'occasion': occasion,
        'budget': budget,
        'idea': idea,
        'date': date,
        'bought': bought ? 1 : 0,
      };
  factory Gift.fromMap(Map<String, Object?> m) => Gift(
        id: m['id'] as String,
        person: m['person'] as String,
        occasion: m['occasion'] as String?,
        budget: (m['budget'] as num?)?.toDouble(),
        idea: m['idea'] as String?,
        date: m['date'] as int?,
        bought: (m['bought'] as int? ?? 0) == 1,
      );
}

class GiftScreen extends StatefulWidget {
  const GiftScreen({super.key});
  @override
  State<GiftScreen> createState() => _GiftScreenState();
}

class _GiftScreenState extends State<GiftScreen> {
  final _dao = Dao<Gift>('gift', toMap: (g) => g.toMap(), fromMap: Gift.fromMap);
  List<Gift> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _items = await _dao.all(orderBy: 'date');
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _confirmDelete(Gift g) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete gift?'),
        content: Text('Delete the gift plan for "${g.person}"? '
            'This cannot be undone.'),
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
    await _dao.delete(g.id);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final cur = context.watch<SettingsProvider>().currency;
    final totalBudget = _items.fold(0.0, (a, g) => a + (g.budget ?? 0));
    return Scaffold(
      appBar: AppBar(title: const Text('Gift Planner')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(Gift(person: '')),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const EmptyState(
                  icon: Icons.card_giftcard,
                  title: 'No gifts planned',
                  subtitle: 'Plan gift ideas, budgets and reminders.')
              : Column(
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      color: Theme.of(context)
                          .colorScheme
                          .primaryContainer
                          .withValues(alpha: 0.4),
                      child: Text('Total planned budget: ${Fmt.money(totalBudget, cur)}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
                        children: _items.map((g) {
                          final date = g.date != null
                              ? DateTime.fromMillisecondsSinceEpoch(g.date!)
                              : null;
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundColor: (g.bought
                                      ? Colors.green
                                      : Colors.pink)
                                  .withValues(alpha: 0.15),
                              child: Icon(
                                  g.bought
                                      ? Icons.check
                                      : Icons.card_giftcard,
                                  color: g.bought ? Colors.green : Colors.pink),
                            ),
                            title: Text('${g.person}${g.occasion != null ? ' • ${g.occasion}' : ''}'),
                            subtitle: Text([
                              if (g.idea != null && g.idea!.isNotEmpty) g.idea,
                              if (date != null) Fmt.date(date),
                            ].join(' • ')),
                            trailing: g.budget != null
                                ? Text(Fmt.money(g.budget!, cur),
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold))
                                : null,
                            onTap: () => _edit(g),
                            onLongPress: () => _confirmDelete(g),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
    );
  }

  Future<void> _edit(Gift g) async {
    final person = TextEditingController(text: g.person);
    final occasion = TextEditingController(text: g.occasion ?? '');
    final idea = TextEditingController(text: g.idea ?? '');
    final budget =
        TextEditingController(text: g.budget != null ? '${g.budget}' : '');
    var date = g.date != null
        ? DateTime.fromMillisecondsSinceEpoch(g.date!)
        : null;
    var bought = g.bought;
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
          child: ListView(
            shrinkWrap: true,
            children: [
              TextField(
                  controller: person,
                  decoration: const InputDecoration(labelText: 'Person')),
              const SizedBox(height: 12),
              TextField(
                  controller: occasion,
                  decoration: const InputDecoration(
                      labelText: 'Occasion (Birthday, Anniversary…)')),
              const SizedBox(height: 12),
              TextField(
                  controller: idea,
                  decoration: const InputDecoration(labelText: 'Gift idea')),
              const SizedBox(height: 12),
              TextField(
                  controller: budget,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Budget')),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                      child: Text(date == null
                          ? 'No date'
                          : 'Date: ${Fmt.date(date!)}')),
                  TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: date ?? DateTime.now(),
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) setSheet(() => date = picked);
                    },
                    child: const Text('Set date'),
                  ),
                ],
              ),
              SwitchListTile(
                title: const Text('Already bought'),
                value: bought,
                onChanged: (v) => setSheet(() => bought = v),
              ),
              FilledButton(
                onPressed: () async {
                  if (person.text.trim().isEmpty) return;
                  g
                    ..person = person.text.trim()
                    ..occasion = occasion.text.trim()
                    ..idea = idea.text.trim()
                    ..budget = double.tryParse(budget.text)
                    ..date = date?.millisecondsSinceEpoch
                    ..bought = bought;
                  await _dao.upsert(g);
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
