import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common/sqlite_api.dart';

void main() async {
  sqfliteFfiInit();
  var factory = databaseFactoryFfi;
  
  // Create bak db (v9 schema)
  var bakPath = 'test_bak.db';
  var bakDb = await factory.openDatabase(bakPath, options: OpenDatabaseOptions(
    version: 1,
    onCreate: (db, version) async {
      await db.execute('''CREATE TABLE att_subject(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        color INTEGER,
        createdAt INTEGER NOT NULL
      )''');
      await db.insert('att_subject', {'id': 'sub1', 'name': 'Math', 'color': 1, 'createdAt': 123});
    }
  ));
  await bakDb.close();
  
  // Create main db (v11 schema)
  var mainPath = 'test_main.db';
  var mainDb = await factory.openDatabase(mainPath, options: OpenDatabaseOptions(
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
  
  try {
    await mainDb.execute('ATTACH DATABASE ? AS bak', [bakPath]);
    
    // Simulate _mergeTable for att_subject
    await mainDb.transaction((txn) async {
      final mainInfo = await txn.rawQuery('PRAGMA main.table_info("att_subject")');
      final mainCols = [for (final r in mainInfo) r['name'] as String];
      final bakInfo = await txn.rawQuery('PRAGMA bak.table_info("att_subject")');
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
          
      final sql = 'INSERT INTO main."att_subject" ($cols) '
          'SELECT $cols FROM bak."att_subject" WHERE true '
          'ON CONFLICT($target) DO ${updates.isEmpty ? 'NOTHING' : 'UPDATE SET $updates'}';
          
      print("SQL: $sql");
      await txn.rawInsert(sql);
      print("Successfully merged!");
    });
    
    var rows = await mainDb.query('att_subject');
    print("Main DB rows: $rows");
  } catch (e) {
    print("Error: $e");
  }
}
