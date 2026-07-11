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

class Receipt {
  final String id;
  String? photo;
  String? merchant;
  double? amount;
  int? date;
  String? category;
  Receipt({
    String? id,
    this.photo,
    this.merchant,
    this.amount,
    this.date,
    this.category,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
        'id': id,
        'photo': photo,
        'merchant': merchant,
        'amount': amount,
        'date': date,
        'category': category,
      };
  factory Receipt.fromMap(Map<String, Object?> m) => Receipt(
        id: m['id'] as String,
        photo: m['photo'] as String?,
        merchant: m['merchant'] as String?,
        amount: (m['amount'] as num?)?.toDouble(),
        date: m['date'] as int?,
        category: m['category'] as String?,
      );
}

class ReceiptScreen extends StatefulWidget {
  const ReceiptScreen({super.key});
  @override
  State<ReceiptScreen> createState() => _ReceiptScreenState();
}

class _ReceiptScreenState extends State<ReceiptScreen> {
  final _dao = Dao<Receipt>('receipt',
      toMap: (r) => r.toMap(), fromMap: Receipt.fromMap);
  List<Receipt> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _items = await _dao.all(orderBy: 'date DESC');
    if (!mounted) return;
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final cur = context.watch<SettingsProvider>().currency;
    return Scaffold(
      appBar: AppBar(title: const Text('Receipt Organizer')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(Receipt(date: DateTime.now().millisecondsSinceEpoch)),
        child: const Icon(Icons.add_a_photo),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const EmptyState(
                  icon: Icons.receipt_outlined,
                  title: 'No receipts',
                  subtitle: 'Snap and categorize receipts. (Auto text scan / OCR coming soon.)')
              : GridView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.72,
                  ),
                  itemCount: _items.length,
                  itemBuilder: (_, idx) {
                    final r = _items[idx];
                    return GestureDetector(
                      onTap: () => _edit(r),
                      onLongPress: () => _confirmDelete(r),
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
                              child: r.photo != null
                                  ? EncryptedImage(
                                      mediaRef: r.photo,
                                      fit: BoxFit.cover,
                                      placeholder: const Center(
                                          child: Icon(Icons.receipt_long,
                                              size: 40)),
                                    )
                                  : const Center(
                                      child:
                                          Icon(Icons.receipt_long, size: 40)),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(r.merchant ?? 'Receipt',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600)),
                                  Text([
                                    if (r.amount != null)
                                      Fmt.money(r.amount!, cur),
                                    if (r.category != null) r.category,
                                  ].join(' • '),
                                      style:
                                          Theme.of(context).textTheme.bodySmall),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }

  Future<void> _delete(Receipt r) async {
    await _dao.delete(r.id);
    if (r.photo != null) await MediaStore.instance.deleteBlob(r.photo!);
    _load();
  }

  Future<void> _confirmDelete(Receipt r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete receipt?'),
        content: Text(r.merchant?.isNotEmpty == true
            ? 'Delete the receipt from "${r.merchant}"?'
            : 'This receipt will be removed.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) await _delete(r);
  }

  Future<void> _edit(Receipt r) async {
    final merchant = TextEditingController(text: r.merchant ?? '');
    final amount =
        TextEditingController(text: r.amount != null ? '${r.amount}' : '');
    final category = TextEditingController(text: r.category ?? '');
    var date = r.date != null
        ? DateTime.fromMillisecondsSinceEpoch(r.date!)
        : DateTime.now();
    final originalPhoto = r.photo;
    var photo = r.photo;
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
              PhotoField(
                  path: photo,
                  height: 200,
                  onChanged: (p) => setSheet(() => photo = p)),
              const SizedBox(height: 12),
              TextField(
                  controller: merchant,
                  decoration: const InputDecoration(labelText: 'Merchant')),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                        controller: amount,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(labelText: 'Amount')),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                        controller: category,
                        decoration:
                            const InputDecoration(labelText: 'Category')),
                  ),
                ],
              ),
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
              Row(
                children: [
                  if (_items.any((e) => e.id == r.id))
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          Navigator.pop(context);
                          await _confirmDelete(r);
                        },
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Delete'),
                      ),
                    ),
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        r
                          ..merchant = merchant.text.trim()
                          ..amount = double.tryParse(amount.text)
                          ..category = category.text.trim()
                          ..date = date.millisecondsSinceEpoch
                          ..photo = photo;
                        await _dao.upsert(r);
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
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
