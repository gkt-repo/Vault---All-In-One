import '../../core/utils/ids.dart';

class Wallet {
  final String id;
  String name;
  double balance;
  int createdAt;

  Wallet({String? id, required this.name, this.balance = 0, int? createdAt})
    : id = id ?? newId(),
      createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch;

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'balance': balance,
    'createdAt': createdAt,
  };

  factory Wallet.fromMap(Map<String, Object?> m) => Wallet(
    id: m['id'] as String,
    name: m['name'] as String,
    balance: (m['balance'] as num).toDouble(),
    createdAt: m['createdAt'] as int,
  );
}

class Category {
  final String id;
  String name;
  String type; // 'income' | 'expense'
  int? color;
  // Whether this category was created by the user (deletable) as opposed to
  // one of the built-in defaults seeded on first run.
  bool isCustom;

  Category({
    String? id,
    required this.name,
    required this.type,
    this.color,
    this.isCustom = true,
  }) : id = id ?? newId();

  Map<String, Object?> toMap() => {
    'id': id,
    'name': name,
    'type': type,
    'color': color,
    'isCustom': isCustom ? 1 : 0,
  };

  factory Category.fromMap(Map<String, Object?> m) => Category(
    id: m['id'] as String,
    name: m['name'] as String,
    type: m['type'] as String,
    color: m['color'] as int?,
    isCustom: (m['isCustom'] as int? ?? 1) == 1,
  );
}

class Expense {
  final String id;
  double amount;
  String type; // 'income' | 'expense'
  String? categoryId;
  String? walletId;
  String? note;
  int date;

  Expense({
    String? id,
    required this.amount,
    required this.type,
    this.categoryId,
    this.walletId,
    this.note,
    int? date,
  }) : id = id ?? newId(),
       date = date ?? DateTime.now().millisecondsSinceEpoch;

  DateTime get dateTime => DateTime.fromMillisecondsSinceEpoch(date);

  Map<String, Object?> toMap() => {
    'id': id,
    'amount': amount,
    'type': type,
    'categoryId': categoryId,
    'walletId': walletId,
    'note': note,
    'date': date,
  };

  factory Expense.fromMap(Map<String, Object?> m) => Expense(
    id: m['id'] as String,
    amount: (m['amount'] as num).toDouble(),
    type: m['type'] as String,
    categoryId: m['categoryId'] as String?,
    walletId: m['walletId'] as String?,
    note: m['note'] as String?,
    date: m['date'] as int,
  );
}

class Budget {
  final String id;
  String? categoryId;
  double amount;
  String month; // yyyy-MM

  Budget({
    String? id,
    this.categoryId,
    required this.amount,
    required this.month,
  }) : id = id ?? newId();

  Map<String, Object?> toMap() => {
    'id': id,
    'categoryId': categoryId,
    'amount': amount,
    'month': month,
  };

  factory Budget.fromMap(Map<String, Object?> m) => Budget(
    id: m['id'] as String,
    categoryId: m['categoryId'] as String?,
    amount: (m['amount'] as num).toDouble(),
    month: m['month'] as String,
  );
}
