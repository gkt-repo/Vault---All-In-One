import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/db/dao.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/settings/settings_provider.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';

class Bill {
  final String id;
  String name;
  String? type;
  double amount;
  int dueDate;
  String? repeatEvery; // null | 'monthly' | 'yearly'
  bool paid;
  int? notifId;
  Bill({
    String? id,
    required this.name,
    this.type,
    this.amount = 0,
    required this.dueDate,
    this.repeatEvery,
    this.paid = false,
    this.notifId,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'type': type,
        'amount': amount,
        'dueDate': dueDate,
        'repeatEvery': repeatEvery,
        'paid': paid ? 1 : 0,
        'notifId': notifId,
      };
  factory Bill.fromMap(Map<String, Object?> m) => Bill(
        id: m['id'] as String,
        name: m['name'] as String,
        type: m['type'] as String?,
        amount: (m['amount'] as num).toDouble(),
        dueDate: m['dueDate'] as int,
        repeatEvery: m['repeatEvery'] as String?,
        paid: (m['paid'] as int? ?? 0) == 1,
        notifId: m['notifId'] as int?,
      );
}

const _billTypes = [
  'Electricity',
  'Water',
  'Rent',
  'Internet',
  'Insurance',
  'Phone',
  'Custom',
];

class BillScreen extends StatefulWidget {
  const BillScreen({super.key});

  @override
  State<BillScreen> createState() => _BillScreenState();
}

class _BillScreenState extends State<BillScreen> {
  final _dao = Dao<Bill>('bill', toMap: (b) => b.toMap(), fromMap: Bill.fromMap);
  List<Bill> _bills = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _bills = await _dao.all(orderBy: 'dueDate');
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final cur = context.watch<SettingsProvider>().currency;
    return Scaffold(
      appBar: AppBar(title: const Text('Bill Reminders')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(Bill(
            name: '', dueDate: DateTime.now().millisecondsSinceEpoch)),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _bills.isEmpty
              ? const EmptyState(
                  icon: Icons.receipt_long,
                  title: 'No bills',
                  subtitle: 'Add bills to get reminders before they are due.')
              : ListView(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
                  children: _bills.map((b) {
                    final due = DateTime.fromMillisecondsSinceEpoch(b.dueDate);
                    final overdue = !b.paid && due.isBefore(DateTime.now());
                    return Dismissible(
                      key: ValueKey(b.id),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        color: Colors.red,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        child: const Icon(Icons.delete, color: Colors.white),
                      ),
                      onDismissed: (_) async {
                        await NotificationService.instance.cancel(b.notifId);
                        await _dao.delete(b.id);
                        _load();
                      },
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: (b.paid
                                  ? Colors.green
                                  : (overdue ? Colors.red : Colors.orange))
                              .withValues(alpha: 0.15),
                          child: Icon(
                              b.paid
                                  ? Icons.check
                                  : Icons.notifications_active_outlined,
                              color: b.paid
                                  ? Colors.green
                                  : (overdue ? Colors.red : Colors.orange)),
                        ),
                        title: Text(b.name),
                        subtitle: Text(
                            '${b.type ?? ''} • ${Fmt.date(due)} (${Fmt.relativeDays(due)})'
                                '${b.repeatEvery != null ? ' • ${b.repeatEvery}' : ''}',
                            style: TextStyle(color: overdue ? Colors.red : null)),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(Fmt.money(b.amount, cur),
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold)),
                            Text(b.paid ? 'Paid' : 'Mark paid',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary)),
                          ],
                        ),
                        onTap: () => _togglePaid(b),
                        onLongPress: () => _edit(b),
                      ),
                    );
                  }).toList(),
                ),
    );
  }

  Future<void> _togglePaid(Bill b) async {
    if (!b.paid && b.repeatEvery != null) {
      // Marking a repeating bill paid advances it to the next occurrence and
      // reschedules the reminder, so it keeps recurring instead of staying paid.
      final next = _nextDueDate(
          DateTime.fromMillisecondsSinceEpoch(b.dueDate), b.repeatEvery!);
      b
        ..dueDate = next.millisecondsSinceEpoch
        ..paid = false;
      await NotificationService.instance.cancel(b.notifId);
      final when = DateTime(next.year, next.month, next.day, 9);
      b.notifId = await NotificationService.instance.schedule(
        title: 'Bill due: ${b.name}',
        body: 'Your ${b.type ?? 'bill'} is due today.',
        when: when,
        idSeed: b.id,
      );
    } else {
      b.paid = !b.paid;
    }
    await _dao.upsert(b);
    _load();
  }

  // Advances [from] by one repeat period, skipping ahead until the result is in
  // the future so a long-overdue repeating bill lands on its next real due date.
  DateTime _nextDueDate(DateTime from, String repeatEvery) {
    var next = from;
    final now = DateTime.now();
    do {
      next = repeatEvery == 'yearly'
          ? DateTime(next.year + 1, next.month, next.day)
          : DateTime(next.year, next.month + 1, next.day);
    } while (next.isBefore(now));
    return next;
  }

  Future<void> _edit(Bill bill) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _BillSheet(
        bill: bill,
        onSave: (b) async {
          // (Re)schedule a reminder for the due date at 9am.
          await NotificationService.instance.cancel(b.notifId);
          final due = DateTime.fromMillisecondsSinceEpoch(b.dueDate);
          final when = DateTime(due.year, due.month, due.day, 9);
          b.notifId = await NotificationService.instance.schedule(
            title: 'Bill due: ${b.name}',
            body: 'Your ${b.type ?? 'bill'} is due today.',
            when: when,
            idSeed: b.id,
          );
          await _dao.upsert(b);
          _load();
        },
      ),
    );
  }
}

class _BillSheet extends StatefulWidget {
  final Bill bill;
  final Future<void> Function(Bill) onSave;
  const _BillSheet({required this.bill, required this.onSave});

  @override
  State<_BillSheet> createState() => _BillSheetState();
}

class _BillSheetState extends State<_BillSheet> {
  late final _name = TextEditingController(text: widget.bill.name);
  late final _amount = TextEditingController(
      text: widget.bill.amount == 0 ? '' : '${widget.bill.amount}');
  late String _type = widget.bill.type ?? _billTypes.first;
  late DateTime _due = DateTime.fromMillisecondsSinceEpoch(widget.bill.dueDate);
  late String? _repeat = widget.bill.repeatEvery;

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
          DropdownButtonFormField<String>(
            initialValue: _type,
            decoration: const InputDecoration(labelText: 'Type'),
            items: _billTypes
                .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                .toList(),
            onChanged: (v) => setState(() => _type = v ?? _billTypes.first),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text('Due: ${Fmt.date(_due)}')),
              TextButton.icon(
                icon: const Icon(Icons.calendar_today, size: 18),
                label: const Text('Change'),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _due,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (picked != null) setState(() => _due = picked);
                },
              ),
            ],
          ),
          DropdownButtonFormField<String?>(
            initialValue: _repeat,
            decoration: const InputDecoration(labelText: 'Repeat'),
            items: const [
              DropdownMenuItem(value: null, child: Text('Does not repeat')),
              DropdownMenuItem(value: 'monthly', child: Text('Monthly')),
              DropdownMenuItem(value: 'yearly', child: Text('Yearly')),
            ],
            onChanged: (v) => setState(() => _repeat = v),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () async {
              if (_name.text.trim().isEmpty) return;
              widget.bill
                ..name = _name.text.trim()
                ..type = _type
                ..amount = double.tryParse(_amount.text) ?? 0
                ..dueDate = _due.millisecondsSinceEpoch
                ..repeatEvery = _repeat;
              await widget.onSave(widget.bill);
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }
}
