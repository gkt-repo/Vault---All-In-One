import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/db/dao.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/settings/settings_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/format.dart';
import '../../core/utils/ids.dart';
import '../../core/widgets/empty_state.dart';

class Bill {
  final String id;
  String name;
  String? type;
  double amount;
  int dueDate;
  int? reminderDate;
  String? repeatEvery; // null | 'monthly' | 'yearly'
  bool paid;
  int? notifId;
  // Legacy Expense Tracker columns retained solely for database/backup
  // compatibility so existing rows round-trip without losing stored values.
  String? walletId;
  String? note;
  String? expenseId;
  Bill({
    String? id,
    required this.name,
    this.type,
    this.amount = 0,
    required this.dueDate,
    this.reminderDate,
    this.repeatEvery,
    this.paid = false,
    this.notifId,
    this.walletId,
    this.note,
    this.expenseId,
  }) : id = id ?? newId();
  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'type': type,
    'amount': amount,
    'dueDate': dueDate,
    'reminderDate': reminderDate,
    'repeatEvery': repeatEvery,
    'paid': paid ? 1 : 0,
    'notifId': notifId,
    'walletId': walletId,
    'note': note,
    'expenseId': expenseId,
  };
  factory Bill.fromMap(Map<String, Object?> m) => Bill(
    id: m['id'] as String,
    name: m['name'] as String,
    type: m['type'] as String?,
    amount: (m['amount'] as num).toDouble(),
    dueDate: m['dueDate'] as int,
    reminderDate: m['reminderDate'] as int?,
    repeatEvery: m['repeatEvery'] as String?,
    paid: (m['paid'] as int? ?? 0) == 1,
    notifId: m['notifId'] as int?,
    walletId: m['walletId'] as String?,
    note: m['note'] as String?,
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
  // Legacy Expense Tracker column retained solely for database/backup
  // compatibility so existing rows round-trip without losing stored values.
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

class _AddedHistoryEntry {
  final String name;
  final String? type;
  final double amount;
  final int? eventAt;
  final int? dueDate;
  final bool inferredFirst;

  const _AddedHistoryEntry({
    required this.name,
    this.type,
    required this.amount,
    this.eventAt,
    this.dueDate,
    this.inferredFirst = false,
  });

  factory _AddedHistoryEntry.fromRecord(PaymentRecord r) => _AddedHistoryEntry(
    name: r.name,
    type: r.type,
    amount: r.amount,
    eventAt: r.paidAt,
    dueDate: r.dueDate,
  );
}

const _borrowType = 'Borrow';
const _lendType = 'Lend';
const _legacyReceivableType = 'Amount Receivable';

const _borrowLendTypes = [_borrowType, _lendType];

class BorrowLendScreen extends StatefulWidget {
  const BorrowLendScreen({super.key});

  @override
  State<BorrowLendScreen> createState() => _BorrowLendScreenState();
}

class _BorrowLendScreenState extends State<BorrowLendScreen> {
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
  List<Bill> _bills = [];
  bool _loading = true;

  static bool _isLend(Bill b) =>
      b.type == _lendType || b.type == _legacyReceivableType;
  static bool _isBorrow(Bill b) => b.type == _borrowType;
  static bool _isBorrowLend(Bill b) => _isBorrow(b) || _isLend(b);
  static bool _isBorrowLendRecord(PaymentRecord r) =>
      r.type == _borrowType ||
      r.type == _lendType ||
      r.type == _legacyReceivableType;
  static bool _isLendRecord(PaymentRecord r) =>
      r.type == _lendType || r.type == _legacyReceivableType;

  static const _screenTitle = 'Borrow / Lend Management';

  String _reminderTitle(Bill b) =>
      _isLend(b) ? 'Amount due: ${b.name}' : 'Repayment due: ${b.name}';

  String _reminderBody(Bill b) => _isLend(b)
      ? 'Your lent amount is due to be received today.'
      : 'Your borrowed amount is due to be repaid today.';

  String _settledLabel(Bill b, {required bool partial}) {
    if (_isLend(b)) return partial ? 'Partially received' : 'Received';
    return partial ? 'Partially repaid' : 'Repaid';
  }

  @override
  void initState() {
    super.initState();
    _reloadBills();
  }

  Future<void> _reloadBills() async {
    final allBills = await _dao.all(orderBy: 'dueDate');
    _bills = allBills.where(_isBorrowLend).toList();
    if (!mounted) return;
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final cur = context.watch<SettingsProvider>().currency;
    return Scaffold(
      appBar: AppBar(
        title: const Text(_screenTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'Settlement history',
            onPressed: _showHistory,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(
          Bill(
            name: '',
            type: _borrowLendTypes.first,
            dueDate: DateTime.now().millisecondsSinceEpoch,
          ),
        ),
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _bills.isEmpty
          ? const EmptyState(
              icon: Icons.swap_horiz_rounded,
              title: 'No borrow/lend entries',
              subtitle: 'Track money borrowed and lent.',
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
  /// types first in [_borrowLendTypes] order, then any other type found,
  /// then untyped entries last under "Other") so entries read grouped by
  /// type instead of one flat list.
  List<({String type, List<Bill> bills})> _groupedByType(List<Bill> bills) {
    final byType = <String, List<Bill>>{};
    for (final b in bills) {
      byType.putIfAbsent(b.type ?? 'Other', () => []).add(b);
    }
    final order = [
      ..._borrowLendTypes,
      ...byType.keys.where((t) => !_borrowLendTypes.contains(t)),
    ];
    return [
      for (final t in order)
        if (byType[t] != null) (type: t, bills: byType[t]!),
    ];
  }

  Widget _billTile(BuildContext context, String cur, Bill b) {
    final due = DateTime.fromMillisecondsSinceEpoch(b.dueDate);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dueDateOnly = DateTime(due.year, due.month, due.day);
    final overdue = !b.paid && dueDateOnly.isBefore(today);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isLend = _isLend(b);
    final settledColor = isLend
        ? AppTheme.info(isDark)
        : AppTheme.success(isDark);
    final danger = AppTheme.danger(isDark);
    final leadColor = b.paid
        ? settledColor
        : (overdue ? danger : AppTheme.warning(isDark));
    return Dismissible(
      key: ValueKey(b.id),
      direction: DismissDirection.endToStart,
      background: Container(
        color: theme.colorScheme.error,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: Icon(Icons.delete_outline, color: theme.colorScheme.onError),
      ),
      confirmDismiss: (_) => _confirmDelete(b),
      onDismissed: (_) async {
        await NotificationService.instance.cancel(b.notifId);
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
                  ? (isLend ? Icons.call_received : Icons.check)
                  : Icons.notifications_active_outlined,
              color: leadColor,
            ),
          ),
        ),
        title: Text(b.name),
        subtitle: Text(
          [
            '${b.type ?? ''} · ${Fmt.date(due)} (${Fmt.relativeDays(due)})',
            if (b.repeatEvery != null) b.repeatEvery,
            if ((b.note ?? '').isNotEmpty) b.note,
          ].join(' · '),
          style: TextStyle(color: overdue ? danger : null),
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              Fmt.money(b.amount, cur),
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontFeatures: AppTheme.tabular,
              ),
            ),
            Text(
              b.paid
                  ? _settledLabel(b, partial: false)
                  : (_isBorrow(b) ? 'Mark repaid' : 'Mark received'),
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
    // Confirm before changing state — a tap is easy to trigger accidentally.
    final settling = !b.paid; // are we marking it paid/received (vs unmarking)?
    final title = settling
        ? (_isLend(b) ? 'Mark as received?' : 'Mark as repaid?')
        : (_isLend(b) ? 'Mark as not received?' : 'Mark as not repaid?');
    final body = settling
        ? (b.repeatEvery != null
              ? '"${b.name}" will be logged and moved to its next ${b.repeatEvery} due date.'
              : (_isLend(b)
                    ? 'Log that you received "${b.name}"?'
                    : 'Log that you repaid "${b.name}"?'))
        : 'This will move "${b.name}" back to unsettled. The history entry stays.';
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          if (settling)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'partial'),
              child: Text(_settledLabel(b, partial: true)),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, settling ? 'full' : 'undo'),
            child: Text(
              settling ? _settledLabel(b, partial: false) : 'Confirm',
            ),
          ),
        ],
      ),
    );
    if (action == null) return;
    if (action == 'partial') {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (!mounted) return;
      await _recordPartialSettlement(b);
      return;
    }

    if (settling) {
      await _markFullySettled(b);
      return;
    }

    b.paid = false;
    b.notifId = await _scheduleReminder(b);
    await _dao.upsert(b);
    _reloadBills();
  }

  Future<int?> _scheduleReminder(Bill b) async {
    await NotificationService.instance.cancel(b.notifId);
    if (b.paid) return null;
    await NotificationService.instance.requestPermissions();
    final due = DateTime.fromMillisecondsSinceEpoch(b.dueDate);
    final refDate = b.reminderDate != null
        ? DateTime.fromMillisecondsSinceEpoch(b.reminderDate!)
        : due;
    final when = DateTime(refDate.year, refDate.month, refDate.day, 9);
    return NotificationService.instance.schedule(
      title: _reminderTitle(b),
      body: _reminderBody(b),
      when: when,
      idSeed: b.id,
    );
  }

  Future<void> _markFullySettled(Bill b) async {
    await _recordSettlement(b, b.amount);

    if (b.repeatEvery != null) {
      // Marking a repeating bill paid advances it to the next occurrence and
      // reschedules the reminder, so it keeps recurring instead of staying paid.
      final next = _nextDueDate(
        DateTime.fromMillisecondsSinceEpoch(b.dueDate),
        b.repeatEvery!,
      );
      if (b.reminderDate != null) {
        final currentDue = DateTime.fromMillisecondsSinceEpoch(b.dueDate);
        final currentReminder = DateTime.fromMillisecondsSinceEpoch(b.reminderDate!);
        final diff = currentDue.difference(currentReminder);
        b.reminderDate = next.subtract(diff).millisecondsSinceEpoch;
      }
      b
        ..dueDate = next.millisecondsSinceEpoch
        ..paid = false;
      b.notifId = await _scheduleReminder(b);
    } else {
      b.paid = true;
      await NotificationService.instance.cancel(b.notifId);
      // A settled non-repeating bill must not keep firing its reminder.
      b.notifId = null;
    }
    await _dao.upsert(b);
    _reloadBills();
  }

  Future<void> _recordPartialSettlement(Bill b) async {
    final amount = await _promptPartialAmount(b);
    if (amount == null) return;
    if (amount >= b.amount) {
      await _markFullySettled(b);
      return;
    }
    await _recordSettlement(b, amount);
    b.amount -= amount;
    await _dao.upsert(b);
    _reloadBills();
  }

  Future<double?> _promptPartialAmount(Bill b) {
    final cur = context.read<SettingsProvider>().currency;
    final controller = TextEditingController();
    String? error;
    return showDialog<double>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(_settledLabel(b, partial: true)),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Amount',
              helperText: 'Remaining ${Fmt.money(b.amount, cur)}',
              errorText: error,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final value = double.tryParse(controller.text.trim());
                if (value == null || value <= 0) {
                  setDialogState(
                    () => error = 'Enter an amount greater than 0',
                  );
                  return;
                }
                Navigator.pop(ctx, value);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      Future<void>.delayed(
        const Duration(milliseconds: 200),
        controller.dispose,
      );
    });
  }

  Future<void> _recordSettlement(Bill b, double amount) async {
    await _payments.upsert(
      PaymentRecord(
        billId: b.id,
        name: b.name,
        type: b.type,
        amount: amount,
        paidAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// Confirmation popup for the swipe-to-delete gesture.
  Future<bool> _confirmDelete(Bill b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete entry?'),
        content: Text('Delete "${b.name}"? Its history will be kept.'),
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
  static bool _recordBelongsToBill(PaymentRecord r, Bill bill) =>
      r.billId == bill.id ||
      (r.billId.isEmpty && r.name.toLowerCase() == bill.name.toLowerCase());

  Future<void> _showHistory({Bill? bill}) async {
    final cur = context.read<SettingsProvider>().currency;
    var records = await _payments.all(orderBy: 'paidAt DESC');
    records = records
        .where((r) => r.eventType == 'payment' && _isBorrowLendRecord(r))
        .toList();
    if (bill != null) {
      records = records.where((r) => _recordBelongsToBill(r, bill)).toList();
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
                                ? 'Settlement history'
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
                  final isLend = _isLendRecord(p);
                  final when = DateTime.fromMillisecondsSinceEpoch(p.paidAt);
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor:
                          (isLend ? Colors.blue : Colors.green).withValues(
                            alpha: 0.15,
                          ),
                      child: Icon(
                        isLend ? Icons.call_received : Icons.check,
                        color: isLend ? Colors.blue : Colors.green,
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
    final allRecords = await _payments.all(orderBy: 'paidAt DESC');
    var records = allRecords
        .where((r) => r.eventType == 'added' && _isBorrowLendRecord(r))
        .toList();
    if (bill != null) {
      records = records.where((r) => _recordBelongsToBill(r, bill)).toList();
    }
    final entries = records.map(_AddedHistoryEntry.fromRecord).toList();
    if (bill != null) {
      final addedTotal = records.fold<double>(0, (sum, r) => sum + r.amount);
      final paidTotal = bill.paid
          ? 0
          : allRecords
                .where(
                  (r) =>
                      r.eventType == 'payment' &&
                      _recordBelongsToBill(r, bill),
                )
                .fold<double>(0, (sum, r) => sum + r.amount);
      final missingFirstAmount = bill.amount + paidTotal - addedTotal;
      if (missingFirstAmount > 0.009) {
        entries.add(
          _AddedHistoryEntry(
            name: bill.name,
            type: bill.type,
            amount: missingFirstAmount,
            dueDate: bill.dueDate,
            inferredFirst: true,
          ),
        );
      }
    }
    final total = entries.fold<double>(0, (sum, r) => sum + r.amount);
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, controller) => entries.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    bill == null
                        ? 'No added history logged yet.'
                        : 'No added history for "${bill.name}" yet.',
                  ),
                ),
              )
            : ListView.builder(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                itemCount: entries.length + 1,
                itemBuilder: (context, i) {
                  if (i == 0) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            bill == null
                                ? 'Borrow/lend added history'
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
                                '${entries.length} '
                                '${entries.length == 1 ? 'entry' : 'entries'}'
                                ' • Total ${Fmt.money(total, cur)}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
                    );
                  }
                  final p = entries[i - 1];
                  final dueText = p.dueDate != null
                      ? ' • due ${Fmt.date(DateTime.fromMillisecondsSinceEpoch(p.dueDate!))}'
                      : '';
                  final eventText = p.inferredFirst || p.eventAt == null
                      ? 'First entry added'
                      : Fmt.date(
                          DateTime.fromMillisecondsSinceEpoch(p.eventAt!),
                        );
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: Colors.orange.withValues(alpha: 0.15),
                      child: const Icon(Icons.add, color: Colors.orange),
                    ),
                    title: Text(p.name),
                    subtitle: Text('${p.type ?? ''} • $eventText$dueText'),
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
      builder: (_) => _BorrowLendSheet(
        bill: bill,
        existingBills: _bills,
        onViewHistory: isExisting ? () => _showHistory(bill: bill) : null,
        onViewAddedHistory: isExisting
            ? () => _showAddedHistory(bill: bill)
            : null,
        onAddHistory: (bill, amount, dueDate) async {
          await _payments.upsert(
            PaymentRecord(
              billId: bill.id,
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
          b.notifId = await _scheduleReminder(b);
          await _dao.upsert(b);
          _reloadBills();
        },
      ),
    );
  }
}

class _BorrowLendSheet extends StatefulWidget {
  final Bill bill;
  // The screen's current entries, used to detect a duplicate name when creating
  // a new entry so the user can merge into the existing entry instead.
  final List<Bill> existingBills;
  // Opens this entry's settlement history on top of the sheet; null when
  // creating a new entry (no history yet), which also hides the button.
  final VoidCallback? onViewHistory;
  final VoidCallback? onViewAddedHistory;
  final Future<void> Function(Bill) onSave;
  final Future<void> Function(Bill bill, double amount, int dueDate)?
  onAddHistory;
  const _BorrowLendSheet({
    required this.bill,
    required this.existingBills,
    this.onViewHistory,
    this.onViewAddedHistory,
    this.onAddHistory,
    required this.onSave,
  });

  @override
  State<_BorrowLendSheet> createState() => _BorrowLendSheetState();
}

class _BorrowLendSheetState extends State<_BorrowLendSheet> {
  late final _name = TextEditingController(text: widget.bill.name);
  late final _amount = TextEditingController(
    text: widget.bill.amount == 0 ? '' : '${widget.bill.amount}',
  );
  late final _note = TextEditingController(text: widget.bill.note ?? '');
  late String _type = widget.bill.type ?? _borrowLendTypes.first;
  late DateTime _due = DateTime.fromMillisecondsSinceEpoch(widget.bill.dueDate);
  late DateTime? _reminder = widget.bill.reminderDate != null
      ? DateTime.fromMillisecondsSinceEpoch(widget.bill.reminderDate!)
      : null;
  late String? _repeat = widget.bill.repeatEvery;
  String? _nameError;
  String? _amountError;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Asks what to do when a new entry's name matches [dup], an existing
  /// unsettled entry: returns true to add the amount into [dup], false to
  /// create a separate entry anyway, or null if the user cancelled.
  Future<bool?> _resolveDuplicate(Bill dup) {
    final cur = context.read<SettingsProvider>().currency;
    final due = DateTime.fromMillisecondsSinceEpoch(dup.dueDate);
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Name already exists'),
        content: Text(
          '"${dup.name}" is already in your ${_BorrowLendScreenState._screenTitle} '
          '(${dup.type ?? 'entry'} • ${Fmt.money(dup.amount, cur)} • '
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
    return SafeArea(
      child: SingleChildScrollView(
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
              items: [
                ..._borrowLendTypes.map(
                  (t) => DropdownMenuItem(value: t, child: Text(t)),
                ),
                if (!_borrowLendTypes.contains(_type))
                  DropdownMenuItem(value: _type, child: Text(_type)),
              ],
              onChanged: (v) {
                setState(() => _type = v ?? _borrowLendTypes.first);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              onChanged: (_) {
                if (_nameError != null) setState(() => _nameError = null);
              },
              decoration: InputDecoration(
                labelText: 'Name',
                errorText: _nameError,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) {
                if (_amountError != null) setState(() => _amountError = null);
              },
              decoration: InputDecoration(
                labelText: 'Amount',
                errorText: _amountError,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${_type == _borrowType ? 'Due to repay' : 'Due to receive'}: ${Fmt.date(_due)}',
                  ),
                ),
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
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Reminder Date: ${_reminder != null ? Fmt.date(_reminder!) : 'Same as due date'}',
                  ),
                ),
                if (_reminder != null)
                  IconButton(
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () => setState(() => _reminder = null),
                  ),
                TextButton.icon(
                  icon: const Icon(Icons.calendar_today, size: 18),
                  label: const Text('Set'),
                  onPressed: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _reminder ?? _due,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null) setState(() => _reminder = picked);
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
            TextField(
              controller: _note,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                prefixIcon: Icon(Icons.notes),
              ),
            ),
            const SizedBox(height: 12),
            if (widget.onViewHistory != null ||
                widget.onViewAddedHistory != null) ...[
              if (widget.onViewHistory != null) ...[
                OutlinedButton.icon(
                  onPressed: widget.onViewHistory,
                  icon: const Icon(Icons.history, size: 18),
                  label: const Text('View settlement history'),
                ),
                const SizedBox(height: 8),
              ],
              if (widget.onViewAddedHistory != null) ...[
                OutlinedButton.icon(
                  onPressed: widget.onViewAddedHistory,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('View entries added history'),
                ),
                const SizedBox(height: 8),
              ],
            ],
            FilledButton(
              onPressed: () async {
                final name = _name.text.trim();
                final parsedAmount = double.tryParse(_amount.text.trim());
                if (name.isEmpty) {
                  setState(() => _nameError = 'Enter a name');
                  return;
                }
                if (parsedAmount == null ||
                    !parsedAmount.isFinite ||
                    parsedAmount <= 0) {
                  setState(
                    () => _amountError = 'Enter an amount greater than 0',
                  );
                  return;
                }
                final cleanNote = _note.text.trim();
                // Creating (not editing) a reminder whose name + type matches an
                // existing unpaid one: ask whether to add this amount into the
                // existing entry or keep both as separate reminders. Settled
                // bills are history and never merge targets.
                final isNew = !widget.existingBills.any(
                  (b) => b.id == widget.bill.id,
                );
                if (isNew) {
                  String canonicalType(String? t) =>
                      t == _legacyReceivableType ? _lendType : (t ?? '');
                  final targetType = canonicalType(_type);
                  final dup = widget.existingBills
                      .where(
                        (b) =>
                            !b.paid &&
                            canonicalType(
                                  b.type ?? _borrowLendTypes.first,
                                ) ==
                                targetType &&
                            b.name.toLowerCase() == name.toLowerCase(),
                      )
                      .firstOrNull;
                  if (dup != null) {
                    final merged = await _resolveDuplicate(dup);
                    if (merged == null) return; // cancelled — stay on the sheet
                    if (merged) {
                      dup.amount += parsedAmount;
                      await widget.onSave(dup);
                      await widget.onAddHistory?.call(
                        dup,
                        parsedAmount,
                        dup.dueDate,
                      );
                      if (context.mounted) Navigator.pop(context);
                      return;
                    }
                    // else fall through and create a separate new reminder
                  }
                }
                widget.bill
                  ..name = name
                  ..type = _type
                  ..amount = parsedAmount
                  ..dueDate = _due.millisecondsSinceEpoch
                  ..reminderDate = _reminder?.millisecondsSinceEpoch
                  ..repeatEvery = _repeat
                  ..note = cleanNote.isEmpty ? null : cleanNote;
                await widget.onSave(widget.bill);
                if (isNew) {
                  await widget.onAddHistory?.call(
                    widget.bill,
                    widget.bill.amount,
                    widget.bill.dueDate,
                  );
                }
                if (context.mounted) Navigator.pop(context);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
