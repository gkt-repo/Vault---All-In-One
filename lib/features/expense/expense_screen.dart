import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/settings/settings_provider.dart';
import '../../core/utils/format.dart';
import '../../core/vault/picker_guard.dart';
import '../../core/widgets/empty_state.dart';
import 'expense_models.dart';
import 'expense_provider.dart';

class ExpenseScreen extends StatelessWidget {
  const ExpenseScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => ExpenseProvider()..load(),
      child: const _ExpenseView(),
    );
  }
}

class _ExpenseView extends StatefulWidget {
  const _ExpenseView();

  @override
  State<_ExpenseView> createState() => _ExpenseViewState();
}

class _ExpenseViewState extends State<_ExpenseView> {
  DateTime _month = DateTime.now();
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final p = context.watch<ExpenseProvider>();
    final cur = context.watch<SettingsProvider>().currency;
    if (p.loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final monthList = p.forMonth(_month);
    final filtered = monthList.where((e) {
      if (_search.isEmpty) return true;
      final cat = p.categoryById(e.categoryId)?.name ?? '';
      return (e.note ?? '').toLowerCase().contains(_search.toLowerCase()) ||
          cat.toLowerCase().contains(_search.toLowerCase());
    }).toList();

    final income = p.totalIncome(monthList);
    final expense = p.totalExpense(monthList);
    final byCat = p.expenseByCategory(monthList);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Expense Tracker'),
        actions: [
          IconButton(
            tooltip: 'Wallets',
            icon: const Icon(Icons.account_balance_wallet_outlined),
            onPressed: () => _showWallets(context, p, cur),
          ),
          IconButton(
            tooltip: 'Export CSV',
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: () => PickerGuard.run(
                () => Share.share(p.toCsv(), subject: 'Expenses export')),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _addEntry(context, p),
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          _monthSelector(),
          const SizedBox(height: 12),
          Row(
            children: [
              _summaryCard('Income', income, cur, Colors.green),
              const SizedBox(width: 12),
              _summaryCard('Expense', expense, cur, Colors.red),
            ],
          ),
          const SizedBox(height: 8),
          _summaryCard('Balance', income - expense, cur,
              income - expense >= 0 ? Colors.blue : Colors.deepOrange,
              full: true),
          const SizedBox(height: 16),
          if (byCat.isNotEmpty) ...[
            Text('Spending by category',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            SizedBox(height: 180, child: _pie(byCat)),
            const SizedBox(height: 8),
            ..._budgetRows(context, p, byCat, cur),
            const SizedBox(height: 16),
          ],
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Transactions',
                  style: Theme.of(context).textTheme.titleMedium),
              Text('${filtered.length}',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            onChanged: (v) => setState(() => _search = v),
            decoration: const InputDecoration(
              hintText: 'Search transactions',
              prefixIcon: Icon(Icons.search),
            ),
          ),
          const SizedBox(height: 8),
          if (filtered.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 40),
              child: EmptyState(
                icon: Icons.receipt_long,
                title: 'No transactions',
                subtitle: 'Tap Add to record income or an expense.',
              ),
            )
          else
            ...filtered.map((e) => _tile(context, p, e, cur)),
        ],
      ),
    );
  }

  Widget _monthSelector() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          icon: const Icon(Icons.chevron_left),
          onPressed: () => setState(
              () => _month = DateTime(_month.year, _month.month - 1)),
        ),
        Text(Fmt.monthLabel(_month),
            style: Theme.of(context).textTheme.titleMedium),
        IconButton(
          icon: const Icon(Icons.chevron_right),
          onPressed: () => setState(
              () => _month = DateTime(_month.year, _month.month + 1)),
        ),
      ],
    );
  }

  Widget _summaryCard(String label, double value, String cur, Color color,
      {bool full = false}) {
    final card = Card(
      color: color.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(Fmt.money(value, cur),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );
    return full ? SizedBox(width: double.infinity, child: card) : Expanded(child: card);
  }

  Widget _pie(Map<String, double> byCat) {
    final colors = Colors.primaries;
    final entries = byCat.entries.toList();
    final total = byCat.values.fold(0.0, (a, b) => a + b);
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: PieChart(PieChartData(
            sectionsSpace: 2,
            centerSpaceRadius: 32,
            sections: [
              for (var i = 0; i < entries.length; i++)
                PieChartSectionData(
                  value: entries[i].value,
                  color: colors[i % colors.length],
                  title:
                      '${(entries[i].value / total * 100).round()}%',
                  radius: 46,
                  titleStyle: const TextStyle(
                      fontSize: 11,
                      color: Colors.white,
                      fontWeight: FontWeight.bold),
                ),
            ],
          )),
        ),
        Expanded(
          flex: 2,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < entries.length; i++)
                Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                          color: colors[i % colors.length],
                          shape: BoxShape.circle),
                    ),
                    Expanded(
                        child: Text(entries[i].key,
                            maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _budgetRows(BuildContext context, ExpenseProvider p,
      Map<String, double> byCat, String cur) {
    final rows = <Widget>[];
    for (final cat in p.categories.where((c) => c.type == 'expense')) {
      final budget = p.budgetFor(cat.id, _month);
      if (budget == null) continue;
      final spent = byCat[cat.name] ?? 0;
      final ratio = budget.amount > 0 ? (spent / budget.amount).clamp(0, 1.5) : 0.0;
      final over = spent > budget.amount;
      rows.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('${cat.name} budget'),
                Text('${Fmt.money(spent, cur)} / ${Fmt.money(budget.amount, cur)}',
                    style: TextStyle(
                        color: over ? Colors.red : null,
                        fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: ratio.toDouble().clamp(0, 1),
                minHeight: 6,
                color: over ? Colors.red : Colors.green,
              ),
            ),
          ],
        ),
      ));
    }
    return rows;
  }

  Widget _tile(BuildContext context, ExpenseProvider p, Expense e, String cur) {
    final cat = p.categoryById(e.categoryId);
    final isIncome = e.type == 'income';
    return Dismissible(
      key: ValueKey(e.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: Colors.red,
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      onDismissed: (_) => p.deleteExpense(e),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor:
              (isIncome ? Colors.green : Colors.red).withValues(alpha: 0.15),
          child: Icon(isIncome ? Icons.south_west : Icons.north_east,
              color: isIncome ? Colors.green : Colors.red, size: 18),
        ),
        title: Text(cat?.name ?? 'Uncategorized'),
        subtitle: Text([
          if ((e.note ?? '').isNotEmpty) e.note,
          Fmt.date(e.dateTime),
        ].join(' • ')),
        trailing: Text('${isIncome ? '+' : '-'}${Fmt.money(e.amount, cur)}',
            style: TextStyle(
                color: isIncome ? Colors.green : Colors.red,
                fontWeight: FontWeight.bold)),
      ),
    );
  }

  Future<void> _addEntry(BuildContext context, ExpenseProvider p) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _AddEntrySheet(provider: p),
    );
  }

  void _showWallets(BuildContext context, ExpenseProvider p, String cur) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        // Listen to the provider so a newly added wallet appears immediately
        // instead of only after reopening the sheet.
        child: ListenableBuilder(
          listenable: p,
          builder: (context, _) => ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(16),
            children: [
              Text('Wallets', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              ...p.wallets.map((w) => ListTile(
                    leading: const Icon(Icons.account_balance_wallet),
                    title: Text(w.name),
                    trailing: Text(Fmt.money(w.balance, cur),
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                  )),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () async {
                  final name = await _prompt(context, 'New wallet name');
                  if (name != null && name.isNotEmpty) {
                    await p.addWallet(Wallet(name: name));
                  }
                },
                icon: const Icon(Icons.add),
                label: const Text('Add wallet'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<String?> _prompt(BuildContext context, String title,
    {String initial = ''}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(context, c.text.trim()),
            child: const Text('Save')),
      ],
    ),
  ).whenComplete(c.dispose);
}

class _AddEntrySheet extends StatefulWidget {
  final ExpenseProvider provider;
  const _AddEntrySheet({required this.provider});

  @override
  State<_AddEntrySheet> createState() => _AddEntrySheetState();
}

class _AddEntrySheetState extends State<_AddEntrySheet> {
  String _type = 'expense';
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String? _categoryId;
  String? _walletId;
  DateTime _date = DateTime.now();

  @override
  void initState() {
    super.initState();
    _walletId = widget.provider.wallets.firstOrNull?.id;
    _syncCategory();
  }

  void _syncCategory() {
    final cats = widget.provider.categories.where((c) => c.type == _type).toList();
    _categoryId = cats.firstOrNull?.id;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.provider;
    final cats = p.categories.where((c) => c.type == _type).toList();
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
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'expense', label: Text('Expense')),
              ButtonSegment(value: 'income', label: Text('Income')),
            ],
            selected: {_type},
            onSelectionChanged: (s) => setState(() {
              _type = s.first;
              _syncCategory();
            }),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            autofocus: true,
            decoration: const InputDecoration(
                labelText: 'Amount', prefixIcon: Icon(Icons.numbers)),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _categoryId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: [
                    for (final c in cats)
                      DropdownMenuItem(value: c.id, child: Text(c.name)),
                  ],
                  onChanged: (v) => setState(() => _categoryId = v),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.add_circle_outline),
                onPressed: () async {
                  final name = await _prompt(context, 'New category');
                  if (name != null && name.isNotEmpty) {
                    await p.addCategory(Category(name: name, type: _type));
                    setState(() => _categoryId = p.categories
                        .firstWhere((c) => c.name == name && c.type == _type)
                        .id);
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _walletId,
            decoration: const InputDecoration(labelText: 'Wallet'),
            items: [
              for (final w in p.wallets)
                DropdownMenuItem(value: w.id, child: Text(w.name)),
            ],
            onChanged: (v) => setState(() => _walletId = v),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _note,
            decoration: const InputDecoration(
                labelText: 'Note (optional)', prefixIcon: Icon(Icons.notes)),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text('Date: ${Fmt.date(_date)}')),
              TextButton.icon(
                icon: const Icon(Icons.calendar_today, size: 18),
                label: const Text('Change'),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: DateTime(2000),
                    lastDate: DateTime(2100),
                  );
                  if (picked != null) setState(() => _date = picked);
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () async {
              final amount = double.tryParse(_amount.text) ?? 0;
              if (amount <= 0) return;
              await p.addExpense(Expense(
                amount: amount,
                type: _type,
                categoryId: _categoryId,
                walletId: _walletId,
                note: _note.text.trim(),
                date: _date.millisecondsSinceEpoch,
              ));
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Save'),
          ),
          const SizedBox(height: 8),
          if (_type == 'expense' && _categoryId != null)
            TextButton.icon(
              icon: const Icon(Icons.savings_outlined, size: 18),
              label: const Text('Set monthly budget for this category'),
              onPressed: () async {
                final v = await _prompt(context, 'Budget amount');
                final amt = double.tryParse(v ?? '');
                if (amt != null) {
                  await p.setBudget(_categoryId, amt, _date);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Budget saved')));
                  }
                }
              },
            ),
        ],
      ),
    );
  }
}
