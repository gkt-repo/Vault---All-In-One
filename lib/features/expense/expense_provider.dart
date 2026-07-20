import 'package:flutter/foundation.dart' hide Category;

import '../../core/db/dao.dart';
import '../../core/utils/format.dart';
import 'expense_models.dart';

class ExpenseProvider extends ChangeNotifier {
  final _walletDao = Dao<Wallet>(
    'wallet',
    toMap: (w) => w.toMap(),
    fromMap: Wallet.fromMap,
  );
  final _catDao = Dao<Category>(
    'category',
    toMap: (c) => c.toMap(),
    fromMap: Category.fromMap,
  );
  final _expDao = Dao<Expense>(
    'expense',
    toMap: (e) => e.toMap(),
    fromMap: Expense.fromMap,
  );
  final _budgetDao = Dao<Budget>(
    'budget',
    toMap: (b) => b.toMap(),
    fromMap: Budget.fromMap,
  );

  List<Wallet> wallets = [];
  List<Category> categories = [];
  List<Expense> expenses = [];
  List<Budget> budgets = [];
  bool loading = true;

  static const _defaultCategories = {
    'expense': ['Food', 'Transport', 'Shopping', 'Bills', 'Health', 'Other'],
    'income': ['Salary', 'Business', 'Gift', 'Other'],
  };

  Future<void> load() async {
    wallets = await _walletDao.all(orderBy: 'createdAt');
    categories = await _catDao.all(orderBy: 'name');
    expenses = await _expDao.all(orderBy: 'date DESC');
    budgets = await _budgetDao.all();

    if (wallets.isEmpty) {
      final w = Wallet(name: 'Cash');
      await _walletDao.upsert(w);
      wallets = [w];
    }
    if (categories.isEmpty) {
      for (final entry in _defaultCategories.entries) {
        for (final name in entry.value) {
          await _catDao.upsert(
            Category(name: name, type: entry.key, isCustom: false),
          );
        }
      }
      categories = await _catDao.all(orderBy: 'name');
    }
    loading = false;
    notifyListeners();
  }

  Category? categoryById(String? id) =>
      categories.where((c) => c.id == id).firstOrNull;
  Wallet? walletById(String? id) =>
      wallets.where((w) => w.id == id).firstOrNull;

  List<Expense> forMonth(DateTime month) => expenses
      .where((e) => Fmt.monthKey(e.dateTime) == Fmt.monthKey(month))
      .toList();

  double totalIncome(List<Expense> list) =>
      list.where((e) => e.type == 'income').fold(0.0, (a, e) => a + e.amount);
  double totalExpense(List<Expense> list) =>
      list.where((e) => e.type == 'expense').fold(0.0, (a, e) => a + e.amount);

  Map<String, double> expenseByCategory(List<Expense> list) {
    final map = <String, double>{};
    for (final e in list.where((e) => e.type == 'expense')) {
      final name = categoryById(e.categoryId)?.name ?? 'Uncategorized';
      map[name] = (map[name] ?? 0) + e.amount;
    }
    return map;
  }

  Future<void> addExpense(Expense e) async {
    await _expDao.upsert(e);
    // Adjust wallet balance.
    final w = walletById(e.walletId);
    if (w != null) {
      w.balance += e.type == 'income' ? e.amount : -e.amount;
      await _walletDao.upsert(w);
    }
    await load();
  }

  Future<void> deleteExpense(Expense e) async {
    final w = walletById(e.walletId);
    if (w != null) {
      w.balance -= e.type == 'income' ? e.amount : -e.amount;
      await _walletDao.upsert(w);
    }
    await _expDao.delete(e.id);
    await load();
  }

  Future<void> addWallet(Wallet w) async {
    await _walletDao.upsert(w);
    await load();
  }

  Future<void> addCategory(Category c) async {
    await _catDao.upsert(c);
    await load();
  }

  /// Deletes a user-created category. Built-in defaults can't be deleted —
  /// callers should check [Category.isCustom] before offering this. Any
  /// budgets set for this category are dropped too; expenses that reference
  /// it keep their (now dangling) categoryId and simply show as
  /// "Uncategorized" (see [categoryById]/[expenseByCategory]).
  Future<void> deleteCategory(Category c) async {
    await _catDao.delete(c.id);
    await _budgetDao.deleteWhere('categoryId = ?', [c.id]);
    await load();
  }

  Future<void> setBudget(
    String? categoryId,
    double amount,
    DateTime month,
  ) async {
    final key = Fmt.monthKey(month);
    final existing = budgets
        .where((b) => b.categoryId == categoryId && b.month == key)
        .firstOrNull;
    final b =
        existing ?? Budget(categoryId: categoryId, amount: amount, month: key);
    b.amount = amount;
    await _budgetDao.upsert(b);
    await load();
  }

  Budget? budgetFor(String? categoryId, DateTime month) => budgets
      .where(
        (b) => b.categoryId == categoryId && b.month == Fmt.monthKey(month),
      )
      .firstOrNull;

  String toCsv() {
    final buf = StringBuffer('Date,Type,Category,Wallet,Amount,Note\n');
    for (final e in expenses) {
      final cat = categoryById(e.categoryId)?.name ?? '';
      final wal = walletById(e.walletId)?.name ?? '';
      buf.writeln(
        [
          Fmt.date(e.dateTime),
          e.type,
          cat,
          wal,
          e.amount,
          e.note ?? '',
        ].map(_csvField).join(','),
      );
    }
    return buf.toString();
  }

  // Quote per RFC 4180 so commas, quotes and newlines in any field
  // (e.g. a multi-line note) don't break the row structure.
  String _csvField(Object value) {
    final s = value.toString();
    if (s.contains(RegExp('[",\n\r]'))) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }
}
