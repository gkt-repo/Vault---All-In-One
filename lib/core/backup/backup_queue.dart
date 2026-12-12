import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../settings/settings_provider.dart';
import '../utils/ids.dart';

/// Durable encrypted snapshots. SQLite leases serialize uploads across Flutter
/// engines; a Dart boolean alone cannot protect a background isolate.
class BackupQueue {
  BackupQueue(this._db, this._directory);

  final Database _db;
  final Directory _directory;

  static Future<BackupQueue>? _opening;
  static Future<BackupQueue> open() => _opening ??= _open();

  static Future<BackupQueue> _open() async {
    final root = await getApplicationSupportDirectory();
    final directory = await Directory(
      p.join(root.path, 'backup_queue'),
    ).create(recursive: true);
    final db = await openDatabase(
      p.join(directory.path, 'queue.db'),
      version: 1,
      onCreate: (db, _) => createSchema(db),
    );
    return BackupQueue(db, directory);
  }

  static Future<void> createSchema(Database db) => db.execute('''
    CREATE TABLE snapshot(
      id TEXT PRIMARY KEY, account TEXT NOT NULL, path TEXT NOT NULL,
      leaseOwner TEXT, leasePath TEXT, leaseUntil INTEGER NOT NULL DEFAULT 0
    )
  ''');

  Future<void> stage(String id, String account, File source) async {
    final destination = await source.copy(
      p.join(_directory.path, '${newId()}.aio'),
    );
    String? obsolete;
    try {
      await _db.transaction((txn) async {
        final rows = await txn.query(
          'snapshot',
          where: 'id = ?',
          whereArgs: [id],
        );
        if (rows.isEmpty) {
          await txn.insert('snapshot', {
            'id': id,
            'account': account,
            'path': destination.path,
          });
        } else {
          final old = rows.single;
          if (old['path'] != old['leasePath']) obsolete = old['path'] as String;
          await txn.update(
            'snapshot',
            {'account': account, 'path': destination.path},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      });
    } catch (_) {
      await _delete(destination.path);
      rethrow;
    }
    if (obsolete != null) await _delete(obsolete!);
  }

  /// Failed uploads leave the snapshot and its due time intact for retry.
  Future<bool> uploadDue({
    required SettingsProvider settings,
    required String account,
    required Future<void> Function(Uint8List bytes, String id) upload,
  }) async {
    var succeeded = true;
    final rows = await _db.query(
      'snapshot',
      where: 'account = ?',
      whereArgs: [account],
    );
    for (final row in rows) {
      final id = row['id'] as String;
      final owner = newId();
      final claimed = await _db.transaction((txn) async {
        final current = await txn.query(
          'snapshot',
          where: 'id = ? AND account = ? AND leaseUntil <= ?',
          whereArgs: [id, account, DateTime.now().millisecondsSinceEpoch],
        );
        if (current.isEmpty) return null;
        final path = current.single['path'] as String;
        await txn.update(
          'snapshot',
          {
            'leaseOwner': owner,
            'leasePath': path,
            'leaseUntil': DateTime.now()
                .add(const Duration(hours: 1))
                .millisecondsSinceEpoch,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        return path;
      });
      if (claimed == null) continue;
      var uploaded = false;
      try {
        await settings.reload();
        if (!settings.isCloudBackupDueFor(id)) continue;
        final bytes = await File(claimed).readAsBytes();
        await upload(bytes, id);
        await settings.recordCloudBackup(id, DateTime.now());
        uploaded = true;
      } catch (e) {
        debugPrint('Automatic backup upload failed: $e');
        succeeded = false;
      } finally {
        final obsolete = await _db.transaction((txn) async {
          final current = await txn.query(
            'snapshot',
            where: 'id = ?',
            whereArgs: [id],
          );
          if (current.isEmpty) return true;
          final currentPath = current.single['path'] as String;
          if (uploaded && currentPath == claimed) {
            final deleted = await txn.delete(
              'snapshot',
              where: 'id = ? AND path = ? AND leaseOwner = ?',
              whereArgs: [id, claimed, owner],
            );
            return deleted == 1;
          }
          final released = await txn.update(
            'snapshot',
            {'leaseOwner': null, 'leasePath': null, 'leaseUntil': 0},
            where: 'id = ? AND leaseOwner = ?',
            whereArgs: [id, owner],
          );
          return released == 1 && currentPath != claimed;
        });
        if (obsolete) await _delete(claimed);
      }
    }
    return succeeded;
  }

  Future<void> remove(String id) async {
    final rows = await _db.transaction((txn) async {
      final rows = await txn.query(
        'snapshot',
        where: 'id = ?',
        whereArgs: [id],
      );
      await txn.delete('snapshot', where: 'id = ?', whereArgs: [id]);
      return rows;
    });
    await _deleteUnleasedFiles(rows);
  }

  Future<void> clear() async {
    final rows = await _db.transaction((txn) async {
      final rows = await txn.query('snapshot');
      await txn.delete('snapshot');
      return rows;
    });
    await _deleteUnleasedFiles(rows);
  }

  static Future<void> _deleteUnleasedFiles(
    List<Map<String, Object?>> rows,
  ) async {
    for (final row in rows) {
      if (row['leaseOwner'] == null || row['path'] != row['leasePath']) {
        await _delete(row['path'] as String);
      }
    }
  }

  static Future<void> _delete(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      /* best effort */
    }
  }
}
