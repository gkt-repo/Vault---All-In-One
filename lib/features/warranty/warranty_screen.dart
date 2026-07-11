import 'package:flutter/material.dart';

import '../../core/db/dao.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/vault/media_store.dart';
import '../../core/widgets/empty_state.dart';
import '../../core/widgets/photo_field.dart';

class Warranty {
  final String id;
  String product;
  int? purchaseDate;
  int? expiry;
  String? invoicePhoto;
  String? note;
  Warranty({
    String? id,
    required this.product,
    this.purchaseDate,
    this.expiry,
    this.invoicePhoto,
    this.note,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
        'id': id,
        'product': product,
        'purchaseDate': purchaseDate,
        'expiry': expiry,
        'invoicePhoto': invoicePhoto,
        'note': note,
      };
  factory Warranty.fromMap(Map<String, Object?> m) => Warranty(
        id: m['id'] as String,
        product: m['product'] as String,
        purchaseDate: m['purchaseDate'] as int?,
        expiry: m['expiry'] as int?,
        invoicePhoto: m['invoicePhoto'] as String?,
        note: m['note'] as String?,
      );
}

class WarrantyScreen extends StatefulWidget {
  const WarrantyScreen({super.key});
  @override
  State<WarrantyScreen> createState() => _WarrantyScreenState();
}

class _WarrantyScreenState extends State<WarrantyScreen> {
  final _dao = Dao<Warranty>('warranty',
      toMap: (w) => w.toMap(), fromMap: Warranty.fromMap);
  List<Warranty> _items = [];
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

  Future<void> _confirmDelete(Warranty w) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete warranty?'),
        content: Text('Delete "${w.product}"? This cannot be undone.'),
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
    await _dao.delete(w.id);
    if (w.invoicePhoto != null) {
      await MediaStore.instance.deleteBlob(w.invoicePhoto!);
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Warranty Tracker')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(Warranty(product: '')),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const EmptyState(
                  icon: Icons.verified_user_outlined,
                  title: 'No warranties',
                  subtitle: 'Keep product warranties and invoices together.')
              : ListView(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
                  children: _items.map((w) {
                    final expiry = w.expiry != null
                        ? DateTime.fromMillisecondsSinceEpoch(w.expiry!)
                        : null;
                    final expired =
                        expiry != null && expiry.isBefore(DateTime.now());
                    return ListTile(
                      leading: const CircleAvatar(
                          child: Icon(Icons.verified_user)),
                      title: Text(w.product),
                      subtitle: Text(expiry == null
                          ? 'No expiry set'
                          : (expired
                              ? 'Expired ${Fmt.date(expiry)}'
                              : 'Valid until ${Fmt.date(expiry)} (${Fmt.relativeDays(expiry)})'),
                          style: TextStyle(color: expired ? Colors.red : null)),
                      trailing: w.invoicePhoto != null
                          ? const Icon(Icons.image, size: 18)
                          : null,
                      onTap: () => _edit(w),
                      onLongPress: () => _confirmDelete(w),
                    );
                  }).toList(),
                ),
    );
  }

  Future<void> _edit(Warranty w) async {
    final product = TextEditingController(text: w.product);
    final note = TextEditingController(text: w.note ?? '');
    var purchase = w.purchaseDate != null
        ? DateTime.fromMillisecondsSinceEpoch(w.purchaseDate!)
        : null;
    var expiry =
        w.expiry != null ? DateTime.fromMillisecondsSinceEpoch(w.expiry!) : null;
    final originalPhoto = w.invoicePhoto;
    var photo = w.invoicePhoto;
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
                  controller: product,
                  decoration: const InputDecoration(labelText: 'Product')),
              const SizedBox(height: 12),
              _dateRow('Purchase date', purchase,
                  (d) => setSheet(() => purchase = d)),
              _dateRow('Warranty expiry', expiry,
                  (d) => setSheet(() => expiry = d)),
              const SizedBox(height: 12),
              TextField(
                  controller: note,
                  decoration: const InputDecoration(labelText: 'Note')),
              const SizedBox(height: 12),
              PhotoField(
                path: photo,
                onChanged: (p) => setSheet(() => photo = p),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  if (product.text.trim().isEmpty) return;
                  w
                    ..product = product.text.trim()
                    ..purchaseDate = purchase?.millisecondsSinceEpoch
                    ..expiry = expiry?.millisecondsSinceEpoch
                    ..note = note.text.trim()
                    ..invoicePhoto = photo;
                  await _dao.upsert(w);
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _dateRow(String label, DateTime? value, ValueChanged<DateTime> onPick) {
    return Row(
      children: [
        Expanded(
            child: Text(value == null ? '$label: —' : '$label: ${Fmt.date(value)}')),
        TextButton(
          onPressed: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: value ?? DateTime.now(),
              firstDate: DateTime(2000),
              lastDate: DateTime(2100),
            );
            if (picked != null) onPick(picked);
          },
          child: const Text('Set'),
        ),
      ],
    );
  }
}
