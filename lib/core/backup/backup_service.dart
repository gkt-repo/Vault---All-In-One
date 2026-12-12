import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../db/app_database.dart';
import '../notifications/reminder_reconciler.dart';
import '../vault/crypto.dart';
import '../vault/media_store.dart';

/// Raised for user-facing backup/restore failures (wrong passphrase, corrupt or
/// unrecognised file, no space open). The message is safe to show verbatim.
class BackupException implements Exception {
  BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Summary returned by [BackupService.restore] so the UI can confirm what landed.
class RestoreResult {
  RestoreResult({required this.rowsMerged, required this.mediaRestored});
  final int rowsMerged;
  final int mediaRestored;
}

/// Exports the currently-unlocked space to a single portable `.aio` file and
/// imports (merges) one back in.
///
/// The file is encrypted **only** under a user passphrase — deliberately
/// independent of the device biometric key and the device-held Argon2 pepper —
/// so it is portable across devices and survives biometric invalidation, which
/// is the entire point of a backup. Restore **merges** the file's contents into
/// the space that is open right now (register a fresh space first to recover
/// onto a new device).
///
/// ## File layout (all integers big-endian)
/// ```
///   "AIO1"                     magic (4 bytes)
///   uint32  headerLen
///   header  JSON (UTF-8, NOT secret): version, Argon2 params, salt, createdAt
///   uint32  encDbLen
///   encDb   SQLCipher database (the space, re-encrypted under a key derived
///           solely from the passphrase — never a plaintext DB on disk)
///   uint32  mediaCount
///   repeat mediaCount:
///     uint16 tokenLen | token (UTF-8)
///     uint32 blobLen  | blob  (AES-256-GCM under the passphrase media key)
/// ```
///
/// Key schedule (portable — no pepper, no biometric):
/// ```
///   backupKey    = Argon2id(passphrase, salt, pepper = [])
///   dbKeyBackup  = hex(HKDF(backupKey, ".../backup/db/v1"))
///   mediaKeyBkup = HKDF(backupKey, ".../backup/media/v1")
/// ```
class BackupService {
  BackupService._();

  static const String fileExtension = 'aio';
  static const List<int> _magic = [0x41, 0x49, 0x4F, 0x31]; // "AIO1"
  static const int _formatVersion = 1;

  static const String _dbKeyInfo = 'all-in-one/backup/db/v1';
  static const String _mediaKeyInfo = 'all-in-one/backup/media/v1';
  static Future<void> _operationTail = Future<void>.value();

  // Tables never carried across in a merge: SQLite bookkeeping and the per-space
  // UI layout (merging it would clobber the target space's arrangement).
  static const Set<String> _skipTables = {
    'space_pref',
    'sqlite_sequence',
    'android_metadata',
  };

  // ---- Export -------------------------------------------------------------

  /// Export the open space to a fresh `.aio` file in the temp directory,
  /// encrypted under [password], and return it for the caller to share/save.
  static Future<File> export(String password) =>
      _serialize(() => _export(password));

  // Export and restore both attach a database as `bak` on the same connection.
  // Keep manual backups, scheduled snapshots and restores from overlapping.
  static Future<T> _serialize<T>(Future<T> Function() action) {
    final result = Completer<T>();
    _operationTail = _operationTail.then((_) async {
      try {
        result.complete(await action());
      } catch (e, stack) {
        result.completeError(e, stack);
      }
    });
    return result.future;
  }

  static Future<File> _export(String password) async {
    if (password.isEmpty) throw BackupException('Enter a passphrase');
    if (!AppDatabase.instance.isOpen) {
      throw BackupException('No space is open to back up');
    }
    final db = await AppDatabase.instance.database;

    final salt = VaultCrypto.randomBytes(VaultCrypto.saltLength);
    final keys = await _deriveKeys(password, salt);

    // 1. Re-encrypt the space DB under the passphrase-derived key via
    //    sqlcipher_export. The intermediate file is a *SQLCipher* database
    //    (encrypted with dbKeyBackup), so no plaintext DB ever hits disk.
    final tmpDir = await getTemporaryDirectory();
    final exportDbPath = p.join(tmpDir.path, 'aio_export_${_rand()}.db');
    late Uint8List encDb;
    try {
      await db.rawQuery('ATTACH DATABASE ? AS bak KEY ?', [
        exportDbPath,
        keys.dbKey,
      ]);
      try {
        await db.rawQuery("SELECT sqlcipher_export('bak')");
      } finally {
        await db.execute('DETACH DATABASE bak');
      }
      encDb = await File(exportDbPath).readAsBytes();
    } finally {
      await _secureDelete(exportDbPath);
    }

    // 2. Decrypt every media blob and re-encrypt it under the backup media key.
    final media = await MediaStore.instance.exportAll();
    final mediaEntries = <MapEntry<String, Uint8List>>[];
    for (final e in media.entries) {
      final blob = await VaultCrypto.aesGcmWrap(e.value, keys.mediaKey);
      mediaEntries.add(MapEntry(e.key, blob));
    }
    VaultCrypto.zero(keys.mediaKey);

    // 3. Assemble the container.
    final header = jsonEncode({
      'v': _formatVersion,
      'kdf': 'argon2id',
      'mem': VaultCrypto.argonMemoryKib,
      'iter': VaultCrypto.argonIterations,
      'par': VaultCrypto.argonParallelism,
      'salt': VaultCrypto.toHex(salt),
      'createdAt': DateTime.now().millisecondsSinceEpoch,
    });
    final w = _Writer()
      ..bytes(_magic)
      ..u32(utf8.encode(header).length)
      ..bytes(utf8.encode(header))
      ..u32(encDb.length)
      ..bytes(encDb)
      ..u32(mediaEntries.length);
    for (final e in mediaEntries) {
      final token = utf8.encode(e.key);
      w
        ..u16(token.length)
        ..bytes(token)
        ..u32(e.value.length)
        ..bytes(e.value);
    }

    final stamp = DateTime.now();
    final name =
        'CampusVault-${stamp.year}${_pad2(stamp.month)}${_pad2(stamp.day)}-${_pad2(stamp.hour)}${_pad2(stamp.minute)}-${_rand()}.$fileExtension';
    final out = File(p.join(tmpDir.path, name));
    await out.writeAsBytes(w.take(), flush: true);
    return out;
  }

  // ---- Restore ------------------------------------------------------------

  /// Merge the `.aio` file at [bytes] into the currently-open space, unlocking
  /// it with [password]. Rows are merged by primary key (re-importing the same
  /// backup is idempotent); media is rebuilt so `enc:` references resolve.
  static Future<RestoreResult> restore(Uint8List bytes, String password) =>
      _serialize(() => _restore(bytes, password));

  static Future<RestoreResult> _restore(
    Uint8List bytes,
    String password,
  ) async {
    if (password.isEmpty) throw BackupException('Enter the passphrase');
    if (!AppDatabase.instance.isOpen) {
      throw BackupException('Open a space first, then restore into it');
    }

    final r = _Reader(bytes);
    if (!_bytesEqual(r.bytes(_magic.length), _magic)) {
      throw BackupException('Not a CampusVault backup file');
    }
    final Map<String, Object?> header;
    try {
      header =
          jsonDecode(utf8.decode(r.bytes(r.u32()))) as Map<String, Object?>;
    } catch (_) {
      throw BackupException('Backup file is corrupt');
    }
    if (header['v'] != _formatVersion) {
      throw BackupException('Unsupported backup version');
    }
    if (header['kdf'] != 'argon2id') {
      throw BackupException('Unsupported backup key format');
    }
    final saltHex = header['salt'];
    final mem = header['mem'];
    final iter = header['iter'];
    final par = header['par'];
    if (saltHex is! String ||
        saltHex.isEmpty ||
        saltHex.length.isOdd ||
        mem is! int ||
        iter is! int ||
        par is! int ||
        mem < 1024 ||
        mem > 262144 ||
        iter < 1 ||
        iter > 64 ||
        par < 1 ||
        par > 16) {
      throw BackupException('Backup file header is corrupt');
    }
    final Uint8List salt;
    try {
      salt = _unhex(saltHex);
    } on FormatException {
      throw BackupException('Backup file header is corrupt');
    }
    if (salt.length < 8 || salt.length > 64) {
      throw BackupException('Backup file header is corrupt');
    }
    final keys = await _deriveKeys(
      password,
      salt,
      memoryKib: mem,
      iterations: iter,
      parallelism: par,
    );

    final encDb = r.bytes(r.u32());
    final mediaCount = r.u32();
    final mediaBlobs = <String, Uint8List>{};
    for (var i = 0; i < mediaCount; i++) {
      final token = utf8.decode(r.bytes(r.u16()));
      mediaBlobs[token] = r.bytes(r.u32());
    }

    // Stage the embedded DB and attach it under the passphrase-derived key.
    final tmpDir = await getTemporaryDirectory();
    final stageDbPath = p.join(tmpDir.path, 'aio_restore_${_rand()}.db');
    await File(stageDbPath).writeAsBytes(encDb, flush: true);

    final db = await AppDatabase.instance.database;
    var rowsMerged = 0;
    try {
      await db.rawQuery('ATTACH DATABASE ? AS bak KEY ?', [
        stageDbPath,
        keys.dbKey,
      ]);
      try {
        // A wrong passphrase yields a wrong key: the first read of the attached
        // DB fails to decrypt. Treat any failure here as bad passphrase/corrupt.
        List<Map<String, Object?>> tables;
        try {
          tables = await db.rawQuery(
            "SELECT name FROM bak.sqlite_master WHERE type='table'",
          );
        } catch (_) {
          throw BackupException('Wrong passphrase or corrupt backup');
        }
        await db.transaction((txn) async {
          for (final row in tables) {
            final table = row['name'] as String;
            if (_skipTables.contains(table)) continue;
            rowsMerged += await _mergeTable(txn, table);
          }
        });
      } finally {
        await db.execute('DETACH DATABASE bak');
      }
    } finally {
      await _secureDelete(stageDbPath);
    }

    // Rebuild media under the current space's media key.
    var mediaRestored = 0;
    for (final e in mediaBlobs.entries) {
      final clear = await VaultCrypto.aesGcmUnwrap(e.value, keys.mediaKey);
      if (clear == null) continue; // shouldn't happen once the DB decrypted
      await MediaStore.instance.restoreBlob(e.key, clear);
      mediaRestored++;
    }
    VaultCrypto.zero(keys.mediaKey);

    await ReminderReconciler.rebuild(db);
    return RestoreResult(rowsMerged: rowsMerged, mediaRestored: mediaRestored);
  }

  /// Copy [table] from the attached backup DB into the live space DB, matching
  /// on the columns the two schemas share (robust to minor schema drift) and
  /// upserting by primary key. Returns the number of source rows.
  ///
  /// This must be a real upsert, not `INSERT OR REPLACE`: the attached backup
  /// keeps whatever (possibly older) schema it was created with, and REPLACE
  /// deletes the whole live row before re-inserting only the shared columns —
  /// silently resetting every column the backup predates (e.g.
  /// `bill.expenseId`, `category.isCustom`) to its default. `ON CONFLICT … DO
  /// UPDATE` overwrites only the columns the backup actually carries and
  /// leaves the rest of the live row alone.
  static Future<int> _mergeTable(Transaction txn, String table) async {
    final mainInfo = await txn.rawQuery('PRAGMA main.table_info("$table")');
    final mainCols = [for (final r in mainInfo) r['name'] as String];
    final bakCols = await _columns(txn, 'bak', table);
    final common = mainCols.where(bakCols.contains).toList();
    if (common.isEmpty) return 0;
    final cols = common.map((c) => '"$c"').join(', ');
    final pk = [
      for (final r in mainInfo)
        if ((r['pk'] as int? ?? 0) > 0) r['name'] as String,
    ];
    if (pk.isEmpty || !pk.every(common.contains)) {
      // No shared key to match rows on — fall back to whole-row replace.
      await txn.rawInsert(
        'INSERT OR REPLACE INTO main."$table" ($cols) SELECT $cols FROM bak."$table"',
      );
    } else {
      final target = pk.map((c) => '"$c"').join(', ');
      final updates = common
          .where((c) => !pk.contains(c))
          .map((c) => '"$c" = excluded."$c"')
          .join(', ');
      // `WHERE true` disambiguates the upsert clause after a SELECT source.
      await txn.rawInsert(
        'INSERT INTO main."$table" ($cols) '
        'SELECT $cols FROM bak."$table" WHERE true '
        'ON CONFLICT($target) DO ${updates.isEmpty ? 'NOTHING' : 'UPDATE SET $updates'}',
      );
    }
    final count = await txn.rawQuery('SELECT COUNT(*) AS n FROM bak."$table"');
    return (count.first['n'] as int?) ?? 0;
  }

  static Future<List<String>> _columns(
    DatabaseExecutor db,
    String schema,
    String table,
  ) async {
    final rows = await db.rawQuery('PRAGMA $schema.table_info("$table")');
    return [for (final r in rows) r['name'] as String];
  }

  // ---- Key schedule -------------------------------------------------------

  static Future<_BackupKeys> _deriveKeys(
    String password,
    List<int> salt, {
    int? memoryKib,
    int? iterations,
    int? parallelism,
  }) async {
    // Empty pepper => portable, device-independent key.
    final backupKey = await VaultCrypto.argon2idWithParams(
      password,
      salt,
      const <int>[],
      memoryKib: memoryKib ?? VaultCrypto.argonMemoryKib,
      iterations: iterations ?? VaultCrypto.argonIterations,
      parallelism: parallelism ?? VaultCrypto.argonParallelism,
    );
    final dbRaw = await VaultCrypto.deriveSubkey(backupKey, _dbKeyInfo);
    final mediaKey = await VaultCrypto.deriveSubkey(backupKey, _mediaKeyInfo);
    VaultCrypto.zero(backupKey);
    final dbKey = VaultCrypto.dbKeyFromMasterKey(dbRaw);
    VaultCrypto.zero(dbRaw);
    return _BackupKeys(dbKey: dbKey, mediaKey: mediaKey);
  }

  // ---- Small helpers ------------------------------------------------------

  static Future<void> _secureDelete(String path) async {
    for (final suffix in const ['', '-journal', '-wal', '-shm']) {
      final f = File('$path$suffix');
      try {
        if (await f.exists()) {
          final len = await f.length();
          if (len > 0) {
            await f.writeAsBytes(VaultCrypto.randomBytes(len), flush: true);
          }
          await f.delete();
        }
      } catch (_) {
        // best effort
      }
    }
  }

  static String _rand() => VaultCrypto.toHex(VaultCrypto.randomBytes(8));
  static String _pad2(int n) => n.toString().padLeft(2, '0');

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static Uint8List _unhex(String hex) {
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}

class _BackupKeys {
  _BackupKeys({required this.dbKey, required this.mediaKey});
  final String dbKey;
  final Uint8List mediaKey;
}

/// Minimal big-endian byte-buffer writer.
class _Writer {
  final BytesBuilder _b = BytesBuilder(copy: false);

  void bytes(List<int> v) => _b.add(v);
  void u16(int v) => _b.add([(v >> 8) & 0xFF, v & 0xFF]);
  void u32(int v) =>
      _b.add([(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]);
  Uint8List take() => _b.toBytes();
}

/// Minimal big-endian byte-buffer reader with bounds checking.
class _Reader {
  _Reader(this._data);
  final Uint8List _data;
  int _pos = 0;

  Uint8List bytes(int n) {
    if (n < 0 || _pos + n > _data.length) {
      throw BackupException('Backup file is truncated or corrupt');
    }
    final out = Uint8List.sublistView(_data, _pos, _pos + n);
    _pos += n;
    return out;
  }

  int u16() {
    final b = bytes(2);
    return (b[0] << 8) | b[1];
  }

  int u32() {
    final b = bytes(4);
    return (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
  }
}
