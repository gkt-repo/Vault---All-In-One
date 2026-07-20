import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/db/app_database.dart';
import '../../core/db/dao.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/settings/settings_provider.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';
import '../expense/expense_models.dart';
import '../expense/expense_provider.dart';

// Custom bill types the user has added are persisted as a JSON string list in
// the per-space `space_pref` table, alongside the fixed [_billTypes] — bills
// don't get a full table for this like Expense Tracker categories do since
// it's just a flat list of names, not a richer entity.
const _customBillTypesPrefKey = 'bill_custom_types';

Future<List<String>> _loadCustomBillTypes() async {
  final raw = await AppDatabase.instance.getPref(_customBillTypesPrefKey);
  if (raw == null || raw.isEmpty) return [];
  try {
    return (jsonDecode(raw) as List).cast<String>();
  } catch (_) {
    // Corrupt pref value — treat as "no custom types" rather than surfacing
    // an unhandled async error every time a bill sheet opens.
    return [];
  }
}

Future<void> _saveCustomBillTypes(List<String> types) async {
  await AppDatabase.instance.setPref(
    _customBillTypesPrefKey,
    jsonEncode(types),
  );
}

Future<String?> _promptBillType(BuildContext context, String title) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, c.text.trim()),
          child: const Text('Save'),
        ),
      ],
    ),
  ).whenComplete(c.dispose);
}

class Bill {
  final String id;
  String name;
  String? type;
  double amount;
  int dueDate;
  String? repeatEvery; // null | 'monthly' | 'yearly'
  bool paid;
  int? notifId;
  String? walletId;
  // Only set for Amount Receivable bills: the id of the outflow Expense
  // created when the bill was added (money handed out up front). Used to
  // reverse that expense if the receivable is deleted before being received.
  String? expenseId;
  Bill({
    String? id,
    required this.name,
    this.type,
    this.amount = 0,
    required this.dueDate,
    this.repeatEvery,
    this.paid = false,
    this.notifId,
    this.walletId,
    this.expenseId,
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
    'walletId': walletId,
    'expenseId': expenseId,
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
    walletId: m['walletId'] as String?,
    expenseId: m['expenseId'] as String?,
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
  String eventType;
  int? dueDate;
  // Id of the Expense (a plain 'expense' for a paid bill, an 'income' for a
  // received Amount Receivable) created in the Expense Tracker for this event.
  String? expenseId;
  PaymentRecord({
    String? id,
    required this.billId,
    required this.name,
    this.type,
    this.amount = 0,
    required this.paidAt,
    this.eventType = 'payment',
    this.dueDate,
    this.expenseId,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
    'id': id,
    'billId': billId,
    'name': name,
    'type': type,
    'amount': amount,
    'paidAt': paidAt,
    'eventType': eventType,
    'dueDate': dueDate,
    'expenseId': expenseId,
  };
  factory PaymentRecord.fromMap(Map<String, Object?> m) => PaymentRecord(
    id: m['id'] as String,
    billId: m['billId'] as String,
    name: m['name'] as String,
    type: m['type'] as String?,
    amount: (m['amount'] as num).toDouble(),
    paidAt: m['paidAt'] as int,
    eventType: m['eventType'] as String? ?? 'payment',
    dueDate: m['dueDate'] as int?,
    expenseId: m['expenseId'] as String?,
  );
}

// Amount Receivable = money owed *to* the user (they lent it out) rather than
// a bill they owe. Treated specially throughout: incoming direction, an
// outflow expense posted immediately (money already handed over), a "Receive"
// wording, and a distinct colour so it reads apart from outgoing bills.
const _receivableType = 'Amount Receivable';

// Renter = rent the user (as house owner) collects from a tenant. Like a
// receivable it's incoming money that posts as Income to the Expense Tracker
// when marked received, but there's no money handed over up front, so — unlike
// a receivable — nothing is posted when the bill is added, only on receipt.
const _renterType = 'Renter';

const _billTypes = [
  'Electricity',
  'Water',
  'Rent',
  'Internet',
  'Insurance',
  'Phone',
  _receivableType,
  _renterType,
  'Custom',
];

class BillScreen extends StatefulWidget {
  const BillScreen({super.key});

  @override
  State<BillScreen> createState() => _BillScreenState();
}

class _BillScreenState extends State<BillScreen> {
  final _dao = Dao<Bill>(
    'bill',
    toMap: (b) => b.toMap(),
    fromMap: Bill.fromMap,
  );
  final _payments = Dao<PaymentRecord>(
    'bill_payment',
    toMap: (p) => p.toMap(),
    fromMap: PaymentRecord.fromMap,
  );
  // Shared with the Expense Tracker screen only by table, not by instance —
  // this is a private ExpenseProvider used solely to post/reverse the
  // expenses/income this screen creates on behalf of bills and receivables.
  final _expenses = ExpenseProvider();
  List<Bill> _bills = [];
  bool _loading = true;

  static bool _isReceivable(Bill b) => b.type == _receivableType;
  static bool _isRenter(Bill b) => b.type == _renterType;
  // Both receivables and renter income are money coming *in* to the user
  // (received rather than paid): they share the "Receive"/income wording,
  // direction, and colour. They differ only in the up-front posting — a
  // receivable posts an outflow when added (money lent out), renter income
  // posts nothing until it's actually received.
  static bool _isIncoming(Bill b) => _isReceivable(b) || _isRenter(b);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await _expenses.load();
    await _reloadBills();
  }

  /// Refresh only the bills list. After a user action, every expense/wallet
  /// change went through [_expenses]' own methods, which already end in an
  /// internal reload — running `_expenses.load()` again here would just
  /// repeat the same four table scans per tap (and grow with expense count).
  Future<void> _reloadBills() async {
    _bills = await _dao.all(orderBy: 'dueDate');
    if (!mounted) return;
    setState(() => _loading = false);
  }

  // Finds an existing category by name+type or creates it, so bill/receivable
  // expenses land in a sensible category without asking the user each time.
  Future<String?> _categoryIdFor(String name, String type) async {
    final existing = _expenses.categories
        .where((c) => c.name == name && c.type == type)
        .firstOrNull;
    if (existing != null) return existing.id;
    final c = Category(name: name, type: type, isCustom: false);
    await _expenses.addCategory(c);
    return c.id;
  }

  /// Posts the up-front outflow Expense for an Amount Receivable (the money
  /// has already been handed out) and returns its id — used when a receivable
  /// is created and again each time a repeating one starts a new cycle.
  Future<String> _postReceivableOutflow(Bill b) async {
    final catId = await _categoryIdFor(_receivableType, 'expense');
    final e = Expense(
      amount: b.amount,
      type: 'expense',
      categoryId: catId,
      walletId: b.walletId,
      note: 'Lent to ${b.name}',
      date: DateTime.now().millisecondsSinceEpoch,
    );
    await _expenses.addExpense(e);
    return e.id;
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
        onPressed: () => _edit(
          Bill(
            name: '',
            dueDate: DateTime.now().millisecondsSinceEpoch,
            walletId: _expenses.wallets.firstOrNull?.id,
          ),
        ),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _bills.isEmpty
          ? const EmptyState(
              icon: Icons.receipt_long,
              title: 'No bills',
              subtitle: 'Add bills to get reminders before they are due.',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
              children: _groupedByType(_bills).expand((group) {
                return [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
                    child: Text(
                      group.type,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  ...group.bills.map((b) => _billTile(context, cur, b)),
                ];
              }).toList(),
            ),
    );
  }

  /// Groups [bills] by their `type` for display, in a fixed order (known
  /// types first in [_billTypes] order, then any other/custom type found,
  /// then untyped bills last under "Other") so bills read grouped by which
  /// category/type they belong to instead of one flat list.
  List<({String type, List<Bill> bills})> _groupedByType(List<Bill> bills) {
    final byType = <String, List<Bill>>{};
    for (final b in bills) {
      byType.putIfAbsent(b.type ?? 'Other', () => []).add(b);
    }
    final order = [
      ..._billTypes,
      ...byType.keys.where((t) => !_billTypes.contains(t)),
    ];
    return [
      for (final t in order)
        if (byType[t] != null) (type: t, bills: byType[t]!),
    ];
  }

  Widget _billTile(BuildContext context, String cur, Bill b) {
    final due = DateTime.fromMillisecondsSinceEpoch(b.dueDate);
    final overdue = !b.paid && due.isBefore(DateTime.now());
    final udhar = _isIncoming(b);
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
        // An Amount Receivable that's deleted before being
        // received is being written off — reverse the outflow
        // expense it posted when added, so the wallet balance
        // isn't left permanently down for money never really
        // lent out. Once received, the bill's expenseId is
        // left untouched and both entries stay as history.
        if (!b.paid && b.expenseId != null) {
          final e = _expenses.expenses
              .where((e) => e.id == b.expenseId)
              .firstOrNull;
          if (e != null) await _expenses.deleteExpense(e);
        }
        await _dao.delete(b.id);
        _reloadBills();
      },
      child: ListTile(
        // Tapping the avatar shows this bill's own payment history, while a
        // tap anywhere else on the tile keeps the frequent action (mark
        // paid/received). The GestureDetector claims only plain taps, so the
        // tile's long-press (edit) still works over the avatar.
        leading: GestureDetector(
          onTap: () => _showHistory(bill: b),
          child: CircleAvatar(
            backgroundColor: leadColor.withValues(alpha: 0.15),
            child: Icon(
              b.paid
                  ? (udhar ? Icons.call_received : Icons.check)
                  : Icons.notifications_active_outlined,
              color: leadColor,
            ),
          ),
        ),
        title: Text(b.name),
        subtitle: Text(
          '${b.type ?? ''} • ${Fmt.date(due)} (${Fmt.relativeDays(due)})'
          '${b.repeatEvery != null ? ' • ${b.repeatEvery}' : ''}',
          style: TextStyle(color: overdue ? Colors.red : null),
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              Fmt.money(b.amount, cur),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              b.paid
                  ? (udhar ? 'Received' : 'Paid')
                  : (udhar ? 'Mark received' : 'Mark paid'),
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ],
        ),
        onTap: () => _togglePaid(b),
        onLongPress: () => _edit(b),
      ),
    );
  }

  Future<void> _togglePaid(Bill b) async {
    final udhar = _isIncoming(b);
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
        : 'This will move "${b.name}" back to unpaid, reversing what it posted to the Expense Tracker. The history entry stays.';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              settling ? (udhar ? 'Received' : 'Mark paid') : 'Confirm',
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;

    if (settling) {
      // Post the cash event to the Expense Tracker first, so the payment
      // record can carry a reference to it. A regular bill posts an outflow
      // expense only now (it wasn't paid before); a receivable posts an
      // income (the money lent out already left the wallet when it was
      // added — see _edit's onSave).
      final catName = _isReceivable(b)
          ? _receivableType
          : _isRenter(b)
          ? _renterType
          : 'Bills';
      final catId = await _categoryIdFor(
        catName,
        udhar ? 'income' : 'expense',
      );
      String? expenseId;
      if (b.amount > 0) {
        final e = Expense(
          amount: b.amount,
          type: udhar ? 'income' : 'expense',
          categoryId: catId,
          walletId: b.walletId,
          note: udhar ? 'Received from ${b.name}' : b.name,
          date: DateTime.now().millisecondsSinceEpoch,
        );
        await _expenses.addExpense(e);
        expenseId = e.id;
      }
      // Log the payment/receipt before mutating the bill so history is captured
      // regardless of what happens to the bill's state afterwards.
      await _payments.upsert(
        PaymentRecord(
          billId: b.id,
          name: b.name,
          type: b.type,
          amount: b.amount,
          paidAt: DateTime.now().millisecondsSinceEpoch,
          expenseId: expenseId,
        ),
      );
    } else {
      // Un-marking: the user is saying the settlement didn't happen, so the
      // Expense/income it posted (and its wallet effect) must be reversed —
      // otherwise re-marking it paid later would double-count. The history
      // row itself stays (as the dialog promises); only its link to the
      // now-deleted expense is cleared.
      final records = await _payments.all(orderBy: 'paidAt DESC');
      final last = records
          .where((r) => r.billId == b.id && r.expenseId != null)
          .firstOrNull;
      if (last != null) {
        final e = _expenses.expenses
            .where((e) => e.id == last.expenseId)
            .firstOrNull;
        if (e != null) await _expenses.deleteExpense(e);
        last.expenseId = null;
        await _payments.upsert(last);
      }
    }

    if (settling && b.repeatEvery != null) {
      // Marking a repeating bill paid advances it to the next occurrence and
      // reschedules the reminder, so it keeps recurring instead of staying paid.
      final next = _nextDueDate(
        DateTime.fromMillisecondsSinceEpoch(b.dueDate),
        b.repeatEvery!,
      );
      b
        ..dueDate = next.millisecondsSinceEpoch
        ..paid = false;
      // The settled cycle's outflow is history now. A repeating receivable's
      // next cycle is a fresh loan: post its outflow (as creating the bill
      // did) so each cycle's books balance, and repoint expenseId so
      // deleting the bill mid-cycle writes off *this* cycle's loan instead
      // of reversing the already-settled previous one.
      if (_isReceivable(b)) {
        b.expenseId =
            b.amount > 0 ? await _postReceivableOutflow(b) : null;
      }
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
    _reloadBills();
  }

  /// Confirmation popup for the swipe-to-delete gesture.
  Future<bool> _confirmDelete(Bill b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete reminder?'),
        content: Text('Delete "${b.name}"? Its payment history will be kept.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  /// Bottom sheet listing logged payments/receipts, newest first. With no
  /// [bill] it shows everything (the app-bar history button); given a [bill]
  /// it shows only that bill's records — matched by id *or* name, so history
  /// from a deleted-and-recreated bill with the same name still shows up —
  /// plus a running total.
  Future<void> _showHistory({Bill? bill}) async {
    final cur = context.read<SettingsProvider>().currency;
    var records = await _payments.all(orderBy: 'paidAt DESC');
    records = records.where((r) => r.eventType == 'payment').toList();
    if (bill != null) {
      records = records
          .where(
            (r) =>
                r.billId == bill.id ||
                r.name.toLowerCase() == bill.name.toLowerCase(),
          )
          .toList();
    }
    final total = records.fold<double>(0, (sum, r) => sum + r.amount);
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
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    bill == null
                        ? 'No history logged yet.'
                        : 'No history logged for "${bill.name}" yet.',
                  ),
                ),
              )
            : ListView.builder(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                itemCount: records.length + 1,
                itemBuilder: (context, i) {
                  if (i == 0) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            bill == null
                                ? 'Payment history'
                                : '${bill.name} — history',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (bill != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                '${records.length} '
                                '${records.length == 1 ? 'event' : 'events'}'
                                ' • Total ${Fmt.money(total, cur)}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
                    );
                  }
                  final p = records[i - 1];
                  final udhar = p.type == _receivableType || p.type == _renterType;
                  final when = DateTime.fromMillisecondsSinceEpoch(p.paidAt);
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: (udhar ? Colors.blue : Colors.green)
                          .withValues(alpha: 0.15),
                      child: Icon(
                        udhar ? Icons.call_received : Icons.check,
                        color: udhar ? Colors.blue : Colors.green,
                      ),
                    ),
                    title: Text(p.name),
                    subtitle: Text('${p.type ?? ''} • ${Fmt.date(when)}'),
                    trailing: Text(
                      Fmt.money(p.amount, cur),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  );
                },
              ),
      ),
    );
  }

  Future<void> _showAddedHistory({Bill? bill}) async {
    final cur = context.read<SettingsProvider>().currency;
    var records = await _payments.all(orderBy: 'paidAt DESC');
    records = records.where((r) => r.eventType == 'added').toList();
    if (bill != null) {
      records = records
          .where(
            (r) =>
                r.billId == bill.id ||
                r.name.toLowerCase() == bill.name.toLowerCase(),
          )
          .toList();
    }
    final total = records.fold<double>(0, (sum, r) => sum + r.amount);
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
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    bill == null
                        ? 'No added history logged yet.'
                        : 'No bills added history for "${bill.name}" yet.',
                  ),
                ),
              )
            : ListView.builder(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                itemCount: records.length + 1,
                itemBuilder: (context, i) {
                  if (i == 0) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            bill == null
                                ? 'Bills added history'
                                : '${bill.name} — added history',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (bill != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                '${records.length} '
                                '${records.length == 1 ? 'entry' : 'entries'}'
                                ' • Total ${Fmt.money(total, cur)}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
                    );
                  }
                  final p = records[i - 1];
                  final eventAt = DateTime.fromMillisecondsSinceEpoch(p.paidAt);
                  final dueText = p.dueDate != null
                      ? ' • due ${Fmt.date(DateTime.fromMillisecondsSinceEpoch(p.dueDate!))}'
                      : '';
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: Colors.orange.withValues(alpha: 0.15),
                      child: const Icon(Icons.add, color: Colors.orange),
                    ),
                    title: Text(p.name),
                    subtitle: Text(
                      '${p.type ?? ''} • ${Fmt.date(eventAt)}$dueText',
                    ),
                    trailing: Text(
                      Fmt.money(p.amount, cur),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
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
    // A brand-new bill (opened from the FAB) has no history to show yet, so
    // the sheet only gets the history callback when editing an existing one.
    final isExisting = _bills.any((x) => x.id == bill.id);
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _BillSheet(
        bill: bill,
        wallets: _expenses.wallets,
        existingBills: _bills,
        onViewHistory: isExisting ? () => _showHistory(bill: bill) : null,
        onViewAddedHistory:
            isExisting ? () => _showAddedHistory(bill: bill) : null,
        onAddHistory: (billId, amount, dueDate) async {
          await _payments.upsert(
            PaymentRecord(
              billId: billId,
              name: bill.name,
              type: bill.type,
              amount: amount,
              paidAt: DateTime.now().millisecondsSinceEpoch,
              eventType: 'added',
              dueDate: dueDate,
            ),
          );
        },
        onSave: (b) async {
          // An Amount Receivable means money has already been handed over —
          // its outflow expense is posted up front (not when it's later
          // marked received). Keep that expense in sync with the bill across
          // edits: post it for a new (or newly-receivable) entry, re-post it
          // when the amount/wallet changes, and reverse it when the type
          // stops being receivable. Once settled (paid) the posting belongs
          // to history and is left alone. Regular bills post nothing here.
          if (!b.paid) {
            final wants = _isReceivable(b) && b.amount > 0;
            var post = wants && b.expenseId == null;
            if (b.expenseId != null) {
              final old = _expenses.expenses
                  .where((e) => e.id == b.expenseId)
                  .firstOrNull;
              if (old == null) {
                // The linked expense was deleted from the Expense Tracker
                // directly — unlink, but don't re-post money the user chose
                // to erase there.
                b.expenseId = null;
              } else if (!wants ||
                  old.amount != b.amount ||
                  old.walletId != b.walletId) {
                await _expenses.deleteExpense(old);
                b.expenseId = null;
                post = wants;
              }
            }
            if (post) b.expenseId = await _postReceivableOutflow(b);
          }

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
          _reloadBills();
        },
      ),
    );
  }
}

class _BillSheet extends StatefulWidget {
  final Bill bill;
  final List<Wallet> wallets;
  // The screen's current bills, used to detect a duplicate name when creating
  // a new reminder so the user can merge into the existing entry instead.
  final List<Bill> existingBills;
  // Opens this bill's payment history on top of the sheet; null when creating
  // a new bill (no history yet), which also hides the button.
  final VoidCallback? onViewHistory;
  final VoidCallback? onViewAddedHistory;
  final Future<void> Function(Bill) onSave;
  final Future<void> Function(String billId, double amount, int dueDate)?
      onAddHistory;
  const _BillSheet({
    required this.bill,
    required this.wallets,
    required this.existingBills,
    this.onViewHistory,
    this.onViewAddedHistory,
    this.onAddHistory,
    required this.onSave,
  });

  @override
  State<_BillSheet> createState() => _BillSheetState();
}

const _addCustomTypeValue = '__add_custom_type__';

class _BillSheetState extends State<_BillSheet> {
  late final _name = TextEditingController(text: widget.bill.name);
  late final _amount = TextEditingController(
    text: widget.bill.amount == 0 ? '' : '${widget.bill.amount}',
  );
  late String _type = widget.bill.type ?? _billTypes.first;
  // The type dropdown is a FormField: `initialValue` only seeds it, so every
  // programmatic change to [_type] must be pushed into the field's own state
  // via this key (didChange) or the field keeps displaying its old value.
  final _typeField = GlobalKey<FormFieldState<String>>();
  late DateTime _due = DateTime.fromMillisecondsSinceEpoch(widget.bill.dueDate);
  late String? _repeat = widget.bill.repeatEvery;
  late String? _walletId =
      widget.bill.walletId ?? widget.wallets.firstOrNull?.id;
  List<String> _customTypes = [];

  @override
  void initState() {
    super.initState();
    _loadCustomBillTypes().then((types) {
      if (!mounted) return;
      setState(() => _customTypes = types);
    });
  }

  Future<void> _addCustomType() async {
    final name = await _promptBillType(context, 'New bill type');
    if (name == null ||
        name.isEmpty ||
        _billTypes.contains(name) ||
        _customTypes.contains(name)) {
      return;
    }
    final updated = [..._customTypes, name];
    await _saveCustomBillTypes(updated);
    if (!mounted) return;
    setState(() {
      _customTypes = updated;
      _type = name;
    });
    _typeField.currentState?.didChange(name);
  }

  /// Bottom sheet listing the user's custom bill types; long-press one to
  /// delete it. Built-in types aren't shown here since they can't be removed.
  Future<void> _manageTypes() async {
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text(
                'Manage custom types',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                'Long-press a type to delete it.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              if (_customTypes.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('No custom types yet.'),
                ),
              for (final t in _customTypes)
                ListTile(
                  title: Text(t),
                  onLongPress: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Delete type?'),
                        content: Text(
                          'Delete the "$t" bill type? Existing bills keep it as their type, but it will no longer appear in the picker.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Cancel'),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.red,
                            ),
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (ok != true) return;
                    final updated = _customTypes.where((x) => x != t).toList();
                    await _saveCustomBillTypes(updated);
                    // Both sheets may have been dismissed during the write —
                    // guard each State independently (the outer `mounted`
                    // says nothing about this StatefulBuilder's element).
                    if (mounted) {
                      setState(() {
                        _customTypes = updated;
                        if (_type == t) _type = _billTypes.first;
                      });
                      _typeField.currentState?.didChange(_type);
                    }
                    if (context.mounted) setSheetState(() {});
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Asks what to do when a new reminder's name matches [dup], an existing
  /// unpaid bill: returns true to add the amount into [dup], false to create
  /// a separate reminder anyway, or null if the user cancelled.
  Future<bool?> _resolveDuplicate(Bill dup) {
    final cur = context.read<SettingsProvider>().currency;
    final due = DateTime.fromMillisecondsSinceEpoch(dup.dueDate);
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Name already exists'),
        content: Text(
          '"${dup.name}" is already in your reminders '
          '(${dup.type ?? 'bill'} • ${Fmt.money(dup.amount, cur)} • '
          'due ${Fmt.date(due)}).\n\n'
          'Add this amount to the existing entry, or create a new one?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Create new'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Add to existing'),
          ),
        ],
      ),
    );
  }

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
          GestureDetector(
            onLongPress: _manageTypes,
            child: DropdownButtonFormField<String>(
              key: _typeField,
              initialValue: _type,
              decoration: const InputDecoration(
                labelText: 'Type',
                helperText: 'Long-press to manage custom types',
              ),
              items: [
                ..._billTypes.map(
                  (t) => DropdownMenuItem(value: t, child: Text(t)),
                ),
                ..._customTypes.map(
                  (t) => DropdownMenuItem(value: t, child: Text(t)),
                ),
                // A stored type the picker doesn't know — a custom type
                // whose async load hasn't landed yet, or one deleted from
                // the picker while bills still carry it — must still be an
                // item: the bill legitimately keeps it, and the dropdown
                // asserts that its value appears among its items.
                if (!_billTypes.contains(_type) &&
                    !_customTypes.contains(_type))
                  DropdownMenuItem(value: _type, child: Text(_type)),
                const DropdownMenuItem(
                  value: _addCustomTypeValue,
                  child: Row(
                    children: [
                      Icon(Icons.add, size: 18),
                      SizedBox(width: 6),
                      Text('Add custom type'),
                    ],
                  ),
                ),
              ],
              onChanged: (v) {
                if (v == _addCustomTypeValue) {
                  // The sentinel row is a button, not a real choice — bounce
                  // the field back to the current type and open the prompt.
                  _typeField.currentState?.didChange(_type);
                  _addCustomType();
                  return;
                }
                setState(() => _type = v ?? _billTypes.first);
              },
            ),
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
          DropdownButtonFormField<String?>(
            initialValue: _walletId,
            decoration: const InputDecoration(labelText: 'Wallet'),
            items: [
              for (final w in widget.wallets)
                DropdownMenuItem(value: w.id, child: Text(w.name)),
            ],
            onChanged: (v) => setState(() => _walletId = v),
          ),
          const SizedBox(height: 12),
          if (widget.onViewHistory != null || widget.onViewAddedHistory != null) ...[
            if (widget.onViewHistory != null) ...[
              OutlinedButton.icon(
                onPressed: widget.onViewHistory,
                icon: const Icon(Icons.history, size: 18),
                label: const Text('View payment history'),
              ),
              const SizedBox(height: 8),
            ],
            if (widget.onViewAddedHistory != null) ...[
              OutlinedButton.icon(
                onPressed: widget.onViewAddedHistory,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('View bills added history'),
              ),
              const SizedBox(height: 8),
            ],
          ],
          FilledButton(
            onPressed: () async {
              final name = _name.text.trim();
              if (name.isEmpty) return;
              // Creating (not editing) a reminder whose name matches an
              // existing unpaid one: ask whether to add this amount into the
              // existing entry or keep both as separate reminders. Settled
              // bills are history and never merge targets.
              final isNew = !widget.existingBills.any(
                (b) => b.id == widget.bill.id,
              );
              if (isNew) {
                final dup = widget.existingBills
                    .where(
                      (b) =>
                          !b.paid &&
                          b.name.toLowerCase() == name.toLowerCase(),
                    )
                    .firstOrNull;
                if (dup != null) {
                  final merged = await _resolveDuplicate(dup);
                  if (merged == null) return; // cancelled — stay on the sheet
                  if (merged) {
                    final addedAmount = double.tryParse(_amount.text) ?? 0;
                    dup.amount += addedAmount;
                    await widget.onSave(dup);
                    if (addedAmount > 0) {
                      await widget.onAddHistory?.call(
                        dup.id,
                        addedAmount,
                        dup.dueDate,
                      );
                    }
                    if (context.mounted) Navigator.pop(context);
                    return;
                  }
                  // else fall through and create a separate new reminder
                }
              }
              widget.bill
                ..name = name
                ..type = _type
                ..amount = double.tryParse(_amount.text) ?? 0
                ..dueDate = _due.millisecondsSinceEpoch
                ..repeatEvery = _repeat
                ..walletId = _walletId;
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
