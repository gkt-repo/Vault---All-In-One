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

/// A logged payment/receipt event, written whenever a bill is marked paid or a
/// repeating bill is advanced. Kept separate from [Bill] so history survives
/// even after the bill itself changes state or is edited.
class PaymentRecord {
  final String id;
  String billId;
  String name;
  String? type;
  double amount;
  int paidAt;
  PaymentRecord({
    String? id,
    required this.billId,
    required this.name,
    this.type,
    this.amount = 0,
    required this.paidAt,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
        'id': id,
        'billId': billId,
        'name': name,
        'type': type,
        'amount': amount,
        'paidAt': paidAt,
      };
  factory PaymentRecord.fromMap(Map<String, Object?> m) => PaymentRecord(
        id: m['id'] as String,
        billId: m['billId'] as String,
        name: m['name'] as String,
        type: m['type'] as String?,
        amount: (m['amount'] as num).toDouble(),
        paidAt: m['paidAt'] as int,
      );
}

// Udhar = money owed *to* the user (a receivable) rather than a bill to pay.
// Treated specially throughout: incoming direction, "Receive" wording, and a
// distinct colour so it reads apart from outgoing bills.
const _udharType = 'Udhar (owed to me)';

const _billTypes = [
  'Electricity',
  'Water',
  'Rent',
  'Internet',
  'Insurance',
  'Phone',
  _udharType,
  'Custom',
];

class BillScreen extends StatefulWidget {
  const BillScreen({super.key});

  @override
  State<BillScreen> createState() => _BillScreenState();
}

class _BillScreenState extends State<BillScreen> {
  final _dao = Dao<Bill>('bill', toMap: (b) => b.toMap(), fromMap: Bill.fromMap);
  final _payments = Dao<PaymentRecord>('bill_payment',
      toMap: (p) => p.toMap(), fromMap: PaymentRecord.fromMap);
  List<Bill> _bills = [];
  bool _loading = true;

  static bool _isUdhar(Bill b) => b.type == _udharType;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _bills = await _dao.all(orderBy: 'dueDate');
    if (!mounted) return;
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final cur = context.watch<SettingsProvider>().currency;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bill Reminders'),
        actions: [
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'Payment history',
            onPressed: _showHistory,
          ),
        ],
      ),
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
                    final udhar = _isUdhar(b);
                    final settledColor = udhar ? Colors.blue : Colors.green;
                    final leadColor = b.paid
                        ? settledColor
                        : (overdue ? Colors.red : Colors.orange);
                    return Dismissible(
                      key: ValueKey(b.id),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        color: Colors.red,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        child: const Icon(Icons.delete, color: Colors.white),
                      ),
                      confirmDismiss: (_) => _confirmDelete(b),
                      onDismissed: (_) async {
                        await NotificationService.instance.cancel(b.notifId);
                        await _dao.delete(b.id);
                        _load();
                      },
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: leadColor.withValues(alpha: 0.15),
                          child: Icon(
                              b.paid
                                  ? (udhar ? Icons.call_received : Icons.check)
                                  : Icons.notifications_active_outlined,
                              color: leadColor),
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
                            Text(
                                b.paid
                                    ? (udhar ? 'Received' : 'Paid')
                                    : (udhar ? 'Mark received' : 'Mark paid'),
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
    final udhar = _isUdhar(b);
    // Confirm before changing state — a tap is easy to trigger accidentally.
    final settling = !b.paid; // are we marking it paid/received (vs unmarking)?
    final title = settling
        ? (udhar ? 'Mark as received?' : 'Mark as paid?')
        : (udhar ? 'Mark as not received?' : 'Mark as unpaid?');
    final body = settling
        ? (b.repeatEvery != null
            ? '"${b.name}" will be logged and moved to its next ${b.repeatEvery} due date.'
            : (udhar
                ? 'Log that you received "${b.name}"?'
                : 'Log "${b.name}" as paid?'))
        : 'This will move "${b.name}" back to unpaid. The history entry stays.';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(settling
                  ? (udhar ? 'Received' : 'Mark paid')
                  : 'Confirm')),
        ],
      ),
    );
    if (ok != true) return;

    if (settling) {
      // Log the payment/receipt before mutating the bill so history is captured
      // regardless of what happens to the bill's state afterwards.
      await _payments.upsert(PaymentRecord(
        billId: b.id,
        name: b.name,
        type: b.type,
        amount: b.amount,
        paidAt: DateTime.now().millisecondsSinceEpoch,
      ));
    }

    if (settling && b.repeatEvery != null) {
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
      await NotificationService.instance.cancel(b.notifId);
      if (b.paid) {
        // A settled non-repeating bill must not keep firing its reminder.
        b.notifId = null;
      } else {
        // Re-opened: reschedule the reminder for its due date at 9am.
        final due = DateTime.fromMillisecondsSinceEpoch(b.dueDate);
        final when = DateTime(due.year, due.month, due.day, 9);
        b.notifId = await NotificationService.instance.schedule(
          title: 'Bill due: ${b.name}',
          body: 'Your ${b.type ?? 'bill'} is due today.',
          when: when,
          idSeed: b.id,
        );
      }
    }
    await _dao.upsert(b);
    _load();
  }

  /// Confirmation popup for the swipe-to-delete gesture.
  Future<bool> _confirmDelete(Bill b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete reminder?'),
        content: Text(
            'Delete "${b.name}"? Its payment history will be kept.'),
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
    return ok ?? false;
  }

  /// Bottom sheet listing every logged payment/receipt, newest first.
  Future<void> _showHistory() async {
    final cur = context.read<SettingsProvider>().currency;
    final records =
        await _payments.all(orderBy: 'paidAt DESC');
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, controller) => records.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text('No payments logged yet.'),
                ),
              )
            : ListView.builder(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                itemCount: records.length + 1,
                itemBuilder: (_, i) {
                  if (i == 0) {
                    return const Padding(
                      padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Text('Payment history',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.bold)),
                    );
                  }
                  final p = records[i - 1];
                  final udhar = p.type == _udharType;
                  final when =
                      DateTime.fromMillisecondsSinceEpoch(p.paidAt);
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor:
                          (udhar ? Colors.blue : Colors.green)
                              .withValues(alpha: 0.15),
                      child: Icon(
                          udhar ? Icons.call_received : Icons.check,
                          color: udhar ? Colors.blue : Colors.green),
                    ),
                    title: Text(p.name),
                    subtitle: Text(
                        '${p.type ?? ''} • ${Fmt.date(when)}'),
                    trailing: Text(Fmt.money(p.amount, cur),
                        style: const TextStyle(
                            fontWeight: FontWeight.bold)),
                  );
                },
              ),
      ),
    );
  }

  // Advances [from] by one repeat period, skipping ahead until the result is in
  // the future so a long-overdue repeating bill lands on its next real due date.
  //
  // The original day-of-month is kept as the anchor and clamped to each target
  // month's length, so a bill due on the 31st doesn't drift later every cycle
  // (Jan 31 -> Feb 28/29 -> Mar 31, not Jan 31 -> "Feb 31" -> Mar 3 -> …). The
  // same clamping keeps a yearly Feb 29 bill on Feb 28 in non-leap years.
  DateTime _nextDueDate(DateTime from, String repeatEvery) {
    final anchorDay = from.day;
    var year = from.year;
    var month = from.month;
    final now = DateTime.now();
    DateTime next;
    do {
      if (repeatEvery == 'yearly') {
        year += 1;
      } else {
        month += 1;
        if (month > 12) {
          month = 1;
          year += 1;
        }
      }
      final lastDay = _daysInMonth(year, month);
      next = DateTime(year, month, anchorDay < lastDay ? anchorDay : lastDay);
    } while (next.isBefore(now));
    return next;
  }

  // Number of days in [month] of [year]. Day 0 of the following month rolls
  // back to the last day of this one.
  static int _daysInMonth(int year, int month) =>
      DateTime(year, month + 1, 0).day;

  Future<void> _edit(Bill bill) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _BillSheet(
        bill: bill,
        onSave: (b) async {
          // (Re)schedule a reminder for the due date at 9am — but never for an
          // already-settled bill, or it would fire "due today" for a paid bill.
          await NotificationService.instance.cancel(b.notifId);
          b.notifId = null;
          if (!b.paid) {
            final due = DateTime.fromMillisecondsSinceEpoch(b.dueDate);
            final when = DateTime(due.year, due.month, due.day, 9);
            b.notifId = await NotificationService.instance.schedule(
              title: 'Bill due: ${b.name}',
              body: 'Your ${b.type ?? 'bill'} is due today.',
              when: when,
              idSeed: b.id,
            );
          }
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
