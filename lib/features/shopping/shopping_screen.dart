import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/db/dao.dart';
import '../../core/settings/settings_provider.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/vault/picker_guard.dart';
import '../../core/widgets/empty_state.dart';

class ShoppingList {
  final String id;
  String name;
  int createdAt;
  ShoppingList({String? id, required this.name, int? createdAt})
      : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;
  Map<String, Object?> toMap() =>
      {'id': id, 'name': name, 'createdAt': createdAt};
  factory ShoppingList.fromMap(Map<String, Object?> m) => ShoppingList(
      id: m['id'] as String,
      name: m['name'] as String,
      createdAt: m['createdAt'] as int);
}

class ShoppingItem {
  final String id;
  String listId;
  String name;
  double qty;
  double price;
  String? category;
  bool checked;
  ShoppingItem({
    String? id,
    required this.listId,
    required this.name,
    this.qty = 1,
    this.price = 0,
    this.category,
    this.checked = false,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
        'id': id,
        'listId': listId,
        'name': name,
        'qty': qty,
        'price': price,
        'category': category,
        'checked': checked ? 1 : 0,
      };
  factory ShoppingItem.fromMap(Map<String, Object?> m) => ShoppingItem(
        id: m['id'] as String,
        listId: m['listId'] as String,
        name: m['name'] as String,
        qty: (m['qty'] as num).toDouble(),
        price: (m['price'] as num).toDouble(),
        category: m['category'] as String?,
        checked: (m['checked'] as int? ?? 0) == 1,
      );
}

class ShoppingScreen extends StatefulWidget {
  const ShoppingScreen({super.key});

  @override
  State<ShoppingScreen> createState() => _ShoppingScreenState();
}

class _ShoppingScreenState extends State<ShoppingScreen> {
  final _listDao = Dao<ShoppingList>('shopping_list',
      toMap: (l) => l.toMap(), fromMap: ShoppingList.fromMap);
  List<ShoppingList> _lists = [];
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
      appBar: AppBar(title: const Text('Shopping Lists')),
      floatingActionButton: FloatingActionButton(
        onPressed: _newList,
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _lists.isEmpty
              ? const EmptyState(
                  icon: Icons.shopping_cart_outlined,
                  title: 'No lists yet',
                  subtitle: 'Create a grocery or shopping list.')
              : ListView(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
                  children: _lists
                      .map((l) => ListTile(
                            leading: const CircleAvatar(
                                child: Icon(Icons.list_alt)),
                            title: Text(l.name),
                            trailing: IconButton(
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                await _listDao.delete(l.id);
                                await Dao<ShoppingItem>('shopping_item',
                                        toMap: (i) => i.toMap(),
                                        fromMap: ShoppingItem.fromMap)
                                    .deleteWhere('listId = ?', [l.id]);
                                _load();
                              },
                            ),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                  builder: (_) => _ListDetail(list: l)),
                            ),
                          ))
                      .toList(),
                ),
    );
  }

  Future<void> _newList() async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('New list'),
        content: TextField(
            controller: c,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'e.g. Groceries')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Create')),
        ],
      ),
    );
    if (ok == true && c.text.trim().isNotEmpty) {
      await _listDao.upsert(ShoppingList(name: c.text.trim()));
      _load();
    }
  }
}

class _ListDetail extends StatefulWidget {
  final ShoppingList list;
  const _ListDetail({required this.list});

  @override
  State<_ListDetail> createState() => _ListDetailState();
}

class _ListDetailState extends State<_ListDetail> {
  final _dao = Dao<ShoppingItem>('shopping_item',
      toMap: (i) => i.toMap(), fromMap: ShoppingItem.fromMap);
  List<ShoppingItem> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _items = await _dao.all(where: 'listId = ?', whereArgs: [widget.list.id]);
    if (!mounted) return;
    setState(() {});
  }

  double get _total =>
      _items.fold(0.0, (a, i) => a + i.price * i.qty);
  double get _remaining => _items
      .where((i) => !i.checked)
      .fold(0.0, (a, i) => a + i.price * i.qty);

  @override
  Widget build(BuildContext context) {
    final cur = context.watch<SettingsProvider>().currency;
    final grouped = <String, List<ShoppingItem>>{};
    for (final i in _items) {
      grouped.putIfAbsent(i.category ?? 'Other', () => []).add(i);
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.list.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.share),
            onPressed: () => PickerGuard.run(() =>
                Share.share(_asText(cur), subject: widget.list.name)),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _addItem,
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _stat('Est. total', Fmt.money(_total, cur)),
                _stat('Still to buy', Fmt.money(_remaining, cur)),
                _stat('Items', '${_items.length}'),
              ],
            ),
          ),
          Expanded(
            child: _items.isEmpty
                ? const EmptyState(
                    icon: Icons.add_shopping_cart,
                    title: 'Empty list',
                    subtitle: 'Add items to start shopping.')
                : ListView(
                    padding: const EdgeInsets.only(bottom: 96),
                    children: [
                      for (final entry in grouped.entries) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(entry.key,
                              style: Theme.of(context).textTheme.labelLarge),
                        ),
                        ...entry.value.map((i) => Dismissible(
                              key: ValueKey(i.id),
                              direction: DismissDirection.endToStart,
                              background: Container(
                                color: Colors.red,
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 20),
                                child: const Icon(Icons.delete,
                                    color: Colors.white),
                              ),
                              onDismissed: (_) async {
                                final messenger =
                                    ScaffoldMessenger.of(context);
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
                              child: CheckboxListTile(
                                value: i.checked,
                                onChanged: (v) async {
                                  i.checked = v ?? false;
                                  await _dao.upsert(i);
                                  _load();
                                },
                                title: Text(i.name,
                                    style: TextStyle(
                                        decoration: i.checked
                                            ? TextDecoration.lineThrough
                                            : null)),
                                subtitle: Text(
                                    '${Fmt.qty(i.qty)} × ${Fmt.money(i.price, cur)}'),
                                secondary: IconButton(
                                  icon: const Icon(Icons.edit_outlined),
                                  onPressed: () => _addItem(existing: i),
                                ),
                              ),
                            )),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _stat(String label, String value) => Column(
        children: [
          Text(value,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      );

  String _asText(String cur) {
    final buf = StringBuffer('${widget.list.name}\n');
    for (final i in _items) {
      buf.writeln(
          '${i.checked ? '☑' : '☐'} ${i.name} — ${Fmt.qty(i.qty)} × ${Fmt.money(i.price, cur)}');
    }
    buf.writeln('Total: ${Fmt.money(_total, cur)}');
    return buf.toString();
  }

  Future<void> _addItem({ShoppingItem? existing}) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ItemSheet(
        listId: widget.list.id,
        existing: existing,
        onSave: (item) async {
          await _dao.upsert(item);
          _load();
        },
      ),
    );
  }
}

class _ItemSheet extends StatefulWidget {
  final String listId;
  final ShoppingItem? existing;
  final Future<void> Function(ShoppingItem) onSave;
  const _ItemSheet(
      {required this.listId, this.existing, required this.onSave});

  @override
  State<_ItemSheet> createState() => _ItemSheetState();
}

class _ItemSheetState extends State<_ItemSheet> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _qty =
      TextEditingController(text: '${widget.existing?.qty ?? 1}');
  late final _price =
      TextEditingController(text: '${widget.existing?.price ?? 0}');
  late final _category =
      TextEditingController(text: widget.existing?.category ?? '');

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
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Item name'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _qty,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Qty'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _price,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Price each'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _category,
            decoration:
                const InputDecoration(labelText: 'Category (optional)'),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () async {
              if (_name.text.trim().isEmpty) return;
              final item = widget.existing ??
                  ShoppingItem(listId: widget.listId, name: '');
              item
                ..name = _name.text.trim()
                ..qty = double.tryParse(_qty.text) ?? 1
                ..price = double.tryParse(_price.text) ?? 0
                ..category = _category.text.trim().isEmpty
                    ? null
                    : _category.text.trim();
              await widget.onSave(item);
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
