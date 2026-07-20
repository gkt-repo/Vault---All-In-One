import 'package:flutter/material.dart';

import '../../core/db/dao.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';

class PantryItem {
  final String id;
  String name;
  double qty;
  String? unit;
  int? expiry;
  int createdAt;
  PantryItem({
    String? id,
    required this.name,
    this.qty = 1,
    this.unit,
    this.expiry,
    int? createdAt,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;
  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'qty': qty,
        'unit': unit,
        'expiry': expiry,
        'createdAt': createdAt,
      };
  factory PantryItem.fromMap(Map<String, Object?> m) => PantryItem(
        id: m['id'] as String,
        name: m['name'] as String,
        qty: (m['qty'] as num).toDouble(),
        unit: m['unit'] as String?,
        expiry: m['expiry'] as int?,
        createdAt: m['createdAt'] as int,
      );
}

class PantryScreen extends StatefulWidget {
  const PantryScreen({super.key});
  @override
  State<PantryScreen> createState() => _PantryScreenState();
}

class _PantryScreenState extends State<PantryScreen> {
  final _dao = Dao<PantryItem>('pantry_item',
      toMap: (i) => i.toMap(), fromMap: PantryItem.fromMap);
  List<PantryItem> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _items = await _dao.all(orderBy: 'expiry');
    _items.sort((a, b) => (a.expiry ?? 1 << 62).compareTo(b.expiry ?? 1 << 62));
    if (!mounted) return;
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pantry Inventory')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(PantryItem(name: '')),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const EmptyState(
                  icon: Icons.kitchen_outlined,
                  title: 'Pantry is empty',
                  subtitle: 'Track food items and their expiry dates.')
              : ListView(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
                  children: _items.map((i) {
                    final expiry = i.expiry != null
                        ? DateTime.fromMillisecondsSinceEpoch(i.expiry!)
                        : null;
                    final soon = expiry != null &&
                        expiry.difference(DateTime.now()).inDays <= 3;
                    return Dismissible(
                      key: ValueKey(i.id),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        color: Colors.red,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        child: const Icon(Icons.delete, color: Colors.white),
                      ),
                      onDismissed: (_) async {
                        final messenger = ScaffoldMessenger.of(context);
                        await _dao.delete(i.id);
                        _load();
                        messenger
                          ..hideCurrentSnackBar()
                          ..showSnackBar(SnackBar(
                            content: Text('"${i.name}" deleted'),
                            action: SnackBarAction(
                              label: 'Undo',
                              onPressed: () async {
                                await _dao.upsert(i);
                                _load();
                              },
                            ),
                          ));
                      },
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: (soon ? Colors.red : Colors.green)
                              .withValues(alpha: 0.15),
                          child: Icon(Icons.fastfood,
                              color: soon ? Colors.red : Colors.green),
                        ),
                        title: Text(i.name),
                        subtitle: Text([
                          '${Fmt.qty(i.qty)} ${i.unit ?? ''}'.trim(),
                          if (expiry != null)
                            'Expires ${Fmt.relativeDays(expiry)}',
                        ].join(' • '),
                            style: TextStyle(color: soon ? Colors.red : null)),
                        onTap: () => _edit(i),
                      ),
                    );
                  }).toList(),
                ),
    );
  }

  Future<void> _edit(PantryItem item) async {
    final name = TextEditingController(text: item.name);
    final qty = TextEditingController(text: item.qty == 1 && item.name.isEmpty ? '' : '${item.qty}');
    final unit = TextEditingController(text: item.unit ?? '');
    var expiry = item.expiry != null
        ? DateTime.fromMillisecondsSinceEpoch(item.expiry!)
        : null;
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
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Item name')),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                        controller: qty,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(labelText: 'Quantity')),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                        controller: unit,
                        decoration:
                            const InputDecoration(labelText: 'Unit (kg, pcs)')),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                      child: Text(expiry == null
                          ? 'No expiry date'
                          : 'Expires: ${Fmt.date(expiry!)}')),
                  if (expiry != null)
                    IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () => setSheet(() => expiry = null)),
                  TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: expiry ?? DateTime.now(),
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) setSheet(() => expiry = picked);
                    },
                    child: const Text('Set expiry'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  if (name.text.trim().isEmpty) return;
                  item
                    ..name = name.text.trim()
                    ..qty = double.tryParse(qty.text) ?? 1
                    ..unit = unit.text.trim().isEmpty ? null : unit.text.trim()
                    ..expiry = expiry?.millisecondsSinceEpoch;
                  await _dao.upsert(item);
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
