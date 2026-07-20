import 'package:flutter/material.dart';

import '../../core/db/dao.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';

class PackingList {
  final String id;
  String name;
  int createdAt;
  PackingList({String? id, required this.name, int? createdAt})
      : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;
  Map<String, Object?> toMap() =>
      {'id': id, 'name': name, 'createdAt': createdAt};
  factory PackingList.fromMap(Map<String, Object?> m) => PackingList(
      id: m['id'] as String,
      name: m['name'] as String,
      createdAt: m['createdAt'] as int);
}

class PackingItem {
  final String id;
  String listId;
  String name;
  bool checked;
  PackingItem(
      {String? id, required this.listId, required this.name, this.checked = false})
      : id = id ?? newId();
  Map<String, Object?> toMap() =>
      {'id': id, 'listId': listId, 'name': name, 'checked': checked ? 1 : 0};
  factory PackingItem.fromMap(Map<String, Object?> m) => PackingItem(
        id: m['id'] as String,
        listId: m['listId'] as String,
        name: m['name'] as String,
        checked: (m['checked'] as int? ?? 0) == 1,
      );
}

const _templates = <String, List<String>>{
  'Weekend Trip': [
    'Clothes', 'Toothbrush', 'Charger', 'Phone', 'Wallet', 'Toiletries',
    'Medicines', 'Sunglasses'
  ],
  'Beach': [
    'Swimwear', 'Sunscreen', 'Towel', 'Sandals', 'Hat', 'Sunglasses',
    'Water bottle'
  ],
  'Business': [
    'Laptop', 'Charger', 'Documents', 'Formal wear', 'Business cards',
    'Notebook', 'Pen'
  ],
  'Camping': [
    'Tent', 'Sleeping bag', 'Flashlight', 'Matches', 'First aid kit',
    'Snacks', 'Water', 'Knife'
  ],
};

final _listDao = Dao<PackingList>('packing_list',
    toMap: (l) => l.toMap(), fromMap: PackingList.fromMap);
final _itemDao = Dao<PackingItem>('packing_item',
    toMap: (i) => i.toMap(), fromMap: PackingItem.fromMap);

class PackingScreen extends StatefulWidget {
  const PackingScreen({super.key});
  @override
  State<PackingScreen> createState() => _PackingScreenState();
}

class _PackingScreenState extends State<PackingScreen> {
  List<PackingList> _lists = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _lists = await _listDao.all(orderBy: 'createdAt DESC');
    if (!mounted) return;
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Packing Checklists')),
      floatingActionButton: FloatingActionButton(
        onPressed: _newList,
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _lists.isEmpty
              ? const EmptyState(
                  icon: Icons.luggage_outlined,
                  title: 'No packing lists',
                  subtitle: 'Create a list from a template or from scratch.')
              : ListView(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
                  children: _lists
                      .map((l) => ListTile(
                            leading: const CircleAvatar(child: Icon(Icons.luggage)),
                            title: Text(l.name),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                await _listDao.delete(l.id);
                                await _itemDao.deleteWhere('listId = ?', [l.id]);
                                _load();
                              },
                            ),
                            onTap: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => _PackingDetail(list: l)),
                              );
                              _load();
                            },
                          ))
                      .toList(),
                ),
    );
  }

  Future<void> _newList() async {
    final name = TextEditingController();
    String? template;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (context, setD) => AlertDialog(
          title: const Text('New packing list'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'List name')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String?>(
                initialValue: template,
                decoration: const InputDecoration(labelText: 'Start from template'),
                items: [
                  const DropdownMenuItem(value: null, child: Text('Empty list')),
                  ..._templates.keys
                      .map((t) => DropdownMenuItem(value: t, child: Text(t))),
                ],
                onChanged: (v) => setD(() => template = v),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Create')),
          ],
        ),
      ),
    );
    if (ok == true && name.text.trim().isNotEmpty) {
      final list = PackingList(name: name.text.trim());
      await _listDao.upsert(list);
      if (template != null) {
        for (final item in _templates[template]!) {
          await _itemDao.upsert(PackingItem(listId: list.id, name: item));
        }
      }
      _load();
    }
  }
}

class _PackingDetail extends StatefulWidget {
  final PackingList list;
  const _PackingDetail({required this.list});
  @override
  State<_PackingDetail> createState() => _PackingDetailState();
}

class _PackingDetailState extends State<_PackingDetail> {
  List<PackingItem> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _items = await _itemDao.all(where: 'listId = ?', whereArgs: [widget.list.id]);
    if (!mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final packed = _items.where((i) => i.checked).length;
    return Scaffold(
      appBar: AppBar(title: Text(widget.list.name)),
      floatingActionButton: FloatingActionButton(
        onPressed: _addItem,
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          if (_items.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  LinearProgressIndicator(
                    value: _items.isEmpty ? 0 : packed / _items.length,
                    minHeight: 8,
                  ),
                  const SizedBox(height: 4),
                  Text('$packed of ${_items.length} packed'),
                ],
              ),
            ),
          Expanded(
            child: _items.isEmpty
                ? const EmptyState(
                    icon: Icons.checklist,
                    title: 'No items',
                    subtitle: 'Add things to pack.')
                : ListView(
                    padding: const EdgeInsets.only(bottom: 96),
                    children: _items
                        .map((i) => Dismissible(
                              key: ValueKey(i.id),
                              direction: DismissDirection.endToStart,
                              background: Container(
                                  color: Colors.red,
                                  alignment: Alignment.centerRight,
                                  padding: const EdgeInsets.only(right: 20),
                                  child: const Icon(Icons.delete,
                                      color: Colors.white)),
                              onDismissed: (_) async {
                                final messenger =
                                    ScaffoldMessenger.of(context);
                                await _itemDao.delete(i.id);
                                _load();
                                messenger
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(SnackBar(
                                    content: Text('"${i.name}" deleted'),
                                    action: SnackBarAction(
                                      label: 'Undo',
                                      onPressed: () async {
                                        await _itemDao.upsert(i);
                                        _load();
                                      },
                                    ),
                                  ));
                              },
                              child: CheckboxListTile(
                                value: i.checked,
                                title: Text(i.name,
                                    style: TextStyle(
                                        decoration: i.checked
                                            ? TextDecoration.lineThrough
                                            : null)),
                                onChanged: (v) async {
                                  i.checked = v ?? false;
                                  await _itemDao.upsert(i);
                                  _load();
                                },
                              ),
                            ))
                        .toList(),
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _addItem() async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Add item'),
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
      await _itemDao.upsert(PackingItem(listId: widget.list.id, name: c.text.trim()));
      _load();
    }
  }
}
