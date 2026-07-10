import 'package:sqflite_sqlcipher/sqflite.dart';

import 'app_database.dart';

/// Thin generic helper over a single table to cut per-feature CRUD boilerplate.
/// Features can use this directly or wrap it in a typed repository.
class Dao<T> {
  final String table;
  final Map<String, Object?> Function(T) toMap;
  final T Function(Map<String, Object?>) fromMap;

  Dao(this.table, {required this.toMap, required this.fromMap});

  Future<Database> get _db async => AppDatabase.instance.database;

  Future<List<T>> all({String? where, List<Object?>? whereArgs, String? orderBy}) async {
    final db = await _db;
    final rows = await db.query(table,
        where: where, whereArgs: whereArgs, orderBy: orderBy);
    return rows.map(fromMap).toList();
  }

  Future<void> upsert(T value) async {
    final db = await _db;
    await db.insert(table, toMap(value),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> delete(String id) async {
    final db = await _db;
    await db.delete(table, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteWhere(String where, List<Object?> args) async {
    final db = await _db;
    await db.delete(table, where: where, whereArgs: args);
  }
}
