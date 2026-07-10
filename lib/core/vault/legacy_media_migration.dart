import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../db/app_database.dart';
import 'media_store.dart';

/// One-time, per-space migration that closes the last "still leaks on disk"
/// caveat: any media that predates Phase 2 encryption is still referenced in the
/// DB as a **bare plaintext path** to a file sitting unencrypted on disk. This
/// re-encrypts each such file into the space's [MediaStore], rewrites the DB
/// reference to the resulting `enc:<token>` form, and securely deletes the
/// plaintext original.
///
/// It is guarded by a flag in the space's own encrypted `space_pref` so it runs
/// at most once per space, and every step is idempotent (already-`enc:` refs and
/// missing files are skipped) so a crash mid-run is safely resumed next unlock.
class LegacyMediaMigration {
  LegacyMediaMigration._();

  static const String guardKey = 'media.legacyMigrated';

  /// (table, column) pairs whose value is a single media reference.
  static const List<List<String>> _singleRefColumns = [
    ['inventory_item', 'photo'],
    ['warranty', 'invoicePhoto'],
    ['receipt', 'photo'],
  ];

  /// Run the migration against the currently-unlocked space. No-op if no space
  /// is open, media isn't ready, or this space has already been migrated.
  static Future<void> run() async {
    final store = AppDatabase.instance;
    if (!store.isOpen || !MediaStore.instance.isOpen) return;
    if (await store.getPref(guardKey) == '1') return;

    for (final entry in _singleRefColumns) {
      await _migrateSingleRefColumn(entry[0], entry[1]);
    }
    await _migrateNoteImages();

    await store.setPref(guardKey, '1');
  }

  static Future<void> _migrateSingleRefColumn(String table, String column) async {
    final db = await AppDatabase.instance.database;
    final rows = await db.query(
      table,
      columns: ['id', column],
      where: '$column IS NOT NULL AND $column != ?',
      whereArgs: [''],
    );
    for (final row in rows) {
      final ref = row[column] as String?;
      if (ref == null) continue;
      final migrated = await migrateRef(ref);
      if (migrated != null && migrated != ref) {
        await db.update(table, {column: migrated},
            where: 'id = ?', whereArgs: [row['id']]);
      }
    }
  }

  static Future<void> _migrateNoteImages() async {
    final db = await AppDatabase.instance.database;
    final rows = await db.query(
      'note',
      columns: ['id', 'images'],
      where: 'images IS NOT NULL AND images != ?',
      whereArgs: [''],
    );
    for (final row in rows) {
      final raw = row['images'] as String?;
      if (raw == null || raw.isEmpty) continue;
      final decoded = jsonDecode(raw);
      if (decoded is! List) continue;
      var changed = false;
      final out = <String>[];
      for (final item in decoded) {
        if (item is! String) continue;
        final migrated = await migrateRef(item);
        final next = migrated ?? item;
        if (next != item) changed = true;
        out.add(next);
      }
      if (changed) {
        await db.update('note', {'images': jsonEncode(out)},
            where: 'id = ?', whereArgs: [row['id']]);
      }
    }
  }

  /// Migrate a single reference. Returns the (possibly new) reference to store,
  /// or null if nothing should change:
  ///   * already an `enc:` ref → returned unchanged;
  ///   * a bare path to a missing file → null (dangling; left as-is);
  ///   * a bare path to an existing plaintext file → re-encrypted into the
  ///     MediaStore (original name preserved) and securely deleted, returning
  ///     the new `enc:<token>` reference.
  static Future<String?> migrateRef(String ref) async {
    if (MediaStore.isEncryptedRef(ref)) return ref;
    if (!await File(ref).exists()) return null;
    return MediaStore.instance
        .importFile(ref, originalName: p.basename(ref), secureDelete: true);
  }
}
