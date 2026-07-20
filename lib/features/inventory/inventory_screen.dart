import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/db/dao.dart';
import '../../core/settings/settings_provider.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/vault/media_store.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/encrypted_image.dart';
import '../../core/widgets/photo_field.dart';

class InventoryItem {
  final String id;
  String name;
  String? room;
  double? value;
  int? warrantyExpiry;
  String? photo;
  String? note;
  int createdAt;
  InventoryItem({
    String? id,
    required this.name,
    this.room,
    this.value,
    this.warrantyExpiry,
    this.photo,
    this.note,
    int? createdAt,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;
  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'room': room,
        'value': value,
        'warrantyExpiry': warrantyExpiry,
        'photo': photo,
        'note': note,
        'createdAt': createdAt,
      };
  factory InventoryItem.fromMap(Map<String, Object?> m) => InventoryItem(
        id: m['id'] as String,
        name: m['name'] as String,
        room: m['room'] as String?,
        value: (m['value'] as num?)?.toDouble(),
        warrantyExpiry: m['warrantyExpiry'] as int?,
        photo: m['photo'] as String?,
        note: m['note'] as String?,
        createdAt: m['createdAt'] as int,
      );
}

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});
  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  final _dao = Dao<InventoryItem>('inventory_item',
      toMap: (i) => i.toMap(), fromMap: InventoryItem.fromMap);
  List<InventoryItem> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _items = await _dao.all(orderBy: 'createdAt DESC');
    if (!mounted) return;
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final cur = context.watch<SettingsProvider>().currency;
    final totalValue = _items.fold(0.0, (a, i) => a + (i.value ?? 0));
    return Scaffold(
      appBar: AppBar(title: const Text('Home Inventory')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(InventoryItem(name: '')),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const EmptyState(
                  icon: Icons.inventory_2_outlined,
                  title: 'No items',
                  subtitle: 'Catalog your belongings with photos and value.')
              : Column(
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      color: Theme.of(context)
                          .colorScheme
                          .primaryContainer
                          .withValues(alpha: 0.4),
                      child: Text(
                          'Total value: ${Fmt.money(totalValue, cur)} • ${_items.length} items',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    ),
                    Expanded(
                      child: GridView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.8,
                        ),
                        itemCount: _items.length,
                        itemBuilder: (_, idx) {
                          final i = _items[idx];
                          return GestureDetector(
                            onTap: () => _edit(i),
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                color: Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest
                                    .withValues(alpha: 0.4),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: i.photo != null
                                        ? EncryptedImage(
                                            mediaRef: i.photo,
                                            fit: BoxFit.cover,
                                            placeholder: _photoPlaceholder(i),
                                          )
                                        : _photoPlaceholder(i),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(i.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w600)),
                                        Text(
                                            [
                                              if (i.room != null) i.room,
                                              if (i.value != null)
                                                Fmt.money(i.value!, cur),
                                            ].join(' • '),
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _photoPlaceholder(InventoryItem i) => Container(
        color: i.room != null ? Colors.blueGrey.withValues(alpha: 0.2) : null,
        child: const Center(
            child: Icon(Icons.inventory_2_outlined, size: 40)),
      );

  Future<void> _edit(InventoryItem item) async {
    final name = TextEditingController(text: item.name);
    final room = TextEditingController(text: item.room ?? '');
    final value =
        TextEditingController(text: item.value != null ? '${item.value}' : '');
    final note = TextEditingController(text: item.note ?? '');
    var warranty = item.warrantyExpiry != null
        ? DateTime.fromMillisecondsSinceEpoch(item.warrantyExpiry!)
        : null;
    final originalPhoto = item.photo;
    var photo = item.photo;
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
              PhotoField(path: photo, onChanged: (p) => setSheet(() => photo = p)),
              const SizedBox(height: 12),
              TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Item name')),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                        controller: room,
                        decoration:
                            const InputDecoration(labelText: 'Room / place')),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                        controller: value,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(labelText: 'Value')),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                      child: Text(warranty == null
                          ? 'No warranty date'
                          : 'Warranty until ${Fmt.date(warranty!)}')),
                  TextButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: warranty ?? DateTime.now(),
                        firstDate: DateTime(2000),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) setSheet(() => warranty = picked);
                    },
                    child: const Text('Set'),
                  ),
                ],
              ),
              TextField(
                  controller: note,
                  decoration: const InputDecoration(labelText: 'Note')),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        if (name.text.trim().isEmpty) return;
                        item
                          ..name = name.text.trim()
                          ..room = room.text.trim().isEmpty
                              ? null
                              : room.text.trim()
                          ..value = double.tryParse(value.text)
                          ..warrantyExpiry = warranty?.millisecondsSinceEpoch
                          ..note = note.text.trim()
                          ..photo = photo;
                        await _dao.upsert(item);
                        // A replaced/removed photo leaves its old blob orphaned;
                        // delete it so media doesn't accumulate on disk.
                        if (originalPhoto != null && originalPhoto != photo) {
                          await MediaStore.instance.deleteBlob(originalPhoto);
                        }
                        if (context.mounted) Navigator.pop(context);
                        _load();
                      },
                      child: const Text('Save'),
                    ),
                  ),
                  if (item.name.isNotEmpty) ...[
                    const SizedBox(width: 12),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Delete item?'),
                            content: Text('"${item.name}" and its photo '
                                'will be permanently deleted.'),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Cancel')),
                              FilledButton(
                                  style: FilledButton.styleFrom(
                                      backgroundColor: Colors.red),
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Delete')),
                            ],
                          ),
                        );
                        if (ok != true) return;
                        await _dao.delete(item.id);
                        if (originalPhoto != null) {
                          await MediaStore.instance.deleteBlob(originalPhoto);
                        }
                        if (context.mounted) Navigator.pop(context);
                        _load();
                      },
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
