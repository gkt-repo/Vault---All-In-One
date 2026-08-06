import 'dart:io';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() async {
  sqfliteFfiInit();
  var databaseFactory = databaseFactoryFfi;
  
  // Create main db
  final db1 = await databaseFactory.openDatabase(inMemoryDatabasePath, options: OpenDatabaseOptions(
    version: 1,
    onCreate: (db, version) async {
      await db.execute('''CREATE TABLE att_subject(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        color INTEGER,
        scheduledDays TEXT NOT NULL DEFAULT '',
        createdAt INTEGER NOT NULL
      )''');
    }
  ));
  
  // Create bak db
  final db2 = await databaseFactory.openDatabase(inMemoryDatabasePath, options: OpenDatabaseOptions(
    version: 1,
    onCreate: (db, version) async {
      await db.execute('''CREATE TABLE att_subject(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        color INTEGER,
        createdAt INTEGER NOT NULL
      )''');
      await db.insert('att_subject', {'id': '1', 'name': 'Math', 'color': 1, 'createdAt': 1});
    }
  ));
  
  // Try to merge
  await db1.execute('ATTACH DATABASE ? AS bak', [db2.path]);
  
  try {
    final mainInfo = await db1.rawQuery('PRAGMA main.table_info("att_subject")');
    final mainCols = [for (final r in mainInfo) r['name'] as String];
    
    final bakInfo = await db1.rawQuery('PRAGMA bak.table_info("att_subject")');
    final bakCols = [for (final r in bakInfo) r['name'] as String];
    
    final common = mainCols.where(bakCols.contains).toList();
    final cols = common.map((c) => '"$c"').join(', ');
    
    final pk = [
      for (final r in mainInfo)
        if ((r['pk'] as int? ?? 0) > 0) r['name'] as String,
    ];
    
    final target = pk.map((c) => '"$c"').join(', ');
    final updates = common
        .where((c) => !pk.contains(c))
        .map((c) => '"$c" = excluded."$c"')
        .join(', ');
        
    final sql = 'INSERT INTO main."att_subject" ($cols) SELECT $cols FROM bak."att_subject" WHERE true ON CONFLICT($target) DO UPDATE SET $updates';
    print("Executing SQL: $sql");
    await db1.rawInsert(sql);
    print("Success!");
  } catch (e) {
    print("Error: $e");
  }
}
