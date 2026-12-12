import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'crypto.dart';

/// Encrypts a space's loose media (photos, attached files) at rest, inside that
/// space's own directory, and decrypts it **in memory** for display so bytes
/// never touch disk in the clear.
///
/// Mirrors [AppDatabase] as a per-session holder: the vault calls [open] with
/// the space's media key + directory right after unlocking, and [close] on lock
/// (which zeroes the key and drops the plaintext cache).
///
/// On-disk each blob is `AES-256-GCM(nonce | ciphertext | mac)` in a file named
/// by a random token. The DB stores a reference string (see [importFile]); the
/// original plaintext file the picker handed us is deleted after import.
class MediaStore {
  MediaStore._();
  static final MediaStore instance = MediaStore._();

  /// HKDF info label for the media-encryption subkey derived from the space
  /// master key. Distinct from the DB key's derivation.
  static const String mediaKeyInfo = 'all-in-one/vault/media/v1';

  /// Every encrypted reference carries this prefix so it is distinguishable
  /// from a legacy plaintext absolute path (which was stored bare pre-Phase 2).
  static const String _refPrefix = 'enc:';
  static const String _nameSep = '::';

  Uint8List? _key;
  String? _dir;

  /// Plaintext bytes cache keyed by token, so repeated rebuilds of an image
  /// don't re-read + re-decrypt. Bounded and wiped on [close].
  final Map<String, Uint8List> _cache = {};
  static const int _maxCacheEntries = 16;
  static const int _maxCachedBlobBytes = 8 * 1024 * 1024;

  /// Plaintext files written out for the document "handoff" (see [openTemp]).
  /// Tracked so they can be purged on [close] (lock / background) — the decrypted
  /// copy must never outlive the unlocked session.
  final Set<String> _tempHandoffs = {};

  bool get isOpen => _key != null && _dir != null;

  /// Bind the store to a space's media [dir], encrypting with [mediaKey].
  /// Takes ownership of [mediaKey] — it is zeroed by [close].
  Future<void> open({required Uint8List mediaKey, required String dir}) async {
    close();
    _key = mediaKey;
    _dir = dir;
    await Directory(dir).create(recursive: true);
  }

  /// Tear down: zero the key, wipe and clear the decrypted-bytes cache, and
  /// purge any plaintext document handoffs written out during the session.
  void close() {
    final k = _key;
    if (k != null) VaultCrypto.zero(k);
    _key = null;
    _dir = null;
    for (final entry in _cache.values) {
      VaultCrypto.zero(entry);
    }
    _cache.clear();
    _purgeHandoffs();
  }

  void _cachePut(String token, Uint8List bytes) {
    if (bytes.length > _maxCachedBlobBytes) return;
    _cache.remove(token);
    while (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[token] = bytes;
  }

  void _purgeHandoffs() {
    for (final path in _tempHandoffs) {
      try {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
        // Each handoff lives in its own per-ref slot dir; remove it too so
        // empty directories don't accumulate across the session.
        final slot = f.parent;
        if (slot.existsSync()) slot.deleteSync();
      } catch (_) {
        // best effort — the OS temp cleaner will eventually reclaim it.
      }
    }
    _tempHandoffs.clear();
  }

  /// Whether [ref] points at an encrypted blob (vs a legacy plaintext path).
  static bool isEncryptedRef(String ref) => ref.startsWith(_refPrefix);

  /// Human-readable name for a reference (used for attached-file labels).
  static String displayName(String ref) {
    if (!isEncryptedRef(ref)) return p.basename(ref);
    final body = ref.substring(_refPrefix.length);
    final i = body.indexOf(_nameSep);
    return i >= 0 ? body.substring(i + _nameSep.length) : body;
  }

  static String _tokenOf(String ref) {
    final body = ref.substring(_refPrefix.length);
    final i = body.indexOf(_nameSep);
    return i >= 0 ? body.substring(0, i) : body;
  }

  /// Encrypt the file at [sourcePath] into this space's media dir and return the
  /// reference to store in the DB. When [originalName] is given (attached files)
  /// it is preserved in the reference so the UI can show it later. The plaintext
  /// source (an image_picker temp file / picked copy) is deleted after import.
  ///
  /// Pass [secureDelete] to overwrite the source with random bytes before
  /// unlinking — used by the legacy-media migration to make casual recovery of
  /// the pre-encryption plaintext file harder (picker temp files don't need it).
  ///
  /// Pass [deleteSource] as false to leave the original file untouched — used
  /// when importing a file the user still wants to keep in its original
  /// location (e.g. the Private Vault copying from arbitrary device storage),
  /// as opposed to a picker's own ephemeral temp copy that is safe to clean up.
  Future<String> importFile(String sourcePath,
      {String? originalName,
      bool secureDelete = false,
      bool deleteSource = true}) async {
    final dir = _dir;
    final key = _key;
    if (dir == null || key == null) {
      throw StateError('MediaStore is not open');
    }
    final src = File(sourcePath);
    final bytes = await src.readAsBytes();
    final token = VaultCrypto.toHex(VaultCrypto.randomBytes(16));
    final blob = await VaultCrypto.aesGcmWrap(bytes, key);
    await File(p.join(dir, token)).writeAsBytes(blob, flush: true);
    _cachePut(token, bytes);
    if (deleteSource) {
      try {
        if (secureDelete) {
          final len = await src.length();
          if (len > 0) {
            await src.writeAsBytes(VaultCrypto.randomBytes(len), flush: true);
          }
        }
        await src.delete();
      } catch (_) {
        // Source may already be gone or unreadable — ignore.
      }
    }
    if (originalName != null && originalName.isNotEmpty) {
      return '$_refPrefix$token$_nameSep$originalName';
    }
    return '$_refPrefix$token';
  }

  /// Decrypt (or, for a legacy plaintext path, read) the bytes for [ref].
  /// Returns null if the blob is missing or fails authentication.
  Future<Uint8List?> bytesFor(String ref) async {
    if (isEncryptedRef(ref)) {
      final dir = _dir;
      final key = _key;
      if (dir == null || key == null) return null;
      final token = _tokenOf(ref);
      final cached = _cache[token];
      if (cached != null) return cached;
      final f = File(p.join(dir, token));
      if (!await f.exists()) return null;
      final clear = await VaultCrypto.aesGcmUnwrap(await f.readAsBytes(), key);
      if (clear != null) _cachePut(token, clear);
      return clear;
    }
    // Legacy: pre-Phase 2 rows stored a bare absolute path to a plaintext file.
    // Render it as-is (still leaks on disk — a documented limitation), but only
    // new picks are encrypted going forward.
    final legacy = File(ref);
    if (await legacy.exists()) return legacy.readAsBytes();
    return null;
  }

  /// The token (filename) portion of a reference — public so the backup service
  /// can map a DB reference back to its on-disk blob.
  static String tokenOf(String ref) => _tokenOf(ref);

  /// Permanently delete the encrypted blob backing [ref] and drop its cached
  /// plaintext. Call this whenever the DB row (or list entry) that referenced it
  /// is deleted or overwritten, so blobs don't accumulate forever — and so
  /// deleted media isn't re-encrypted into every future backup by [exportAll].
  /// No-op for legacy plaintext refs (whose files live outside this dir) and
  /// when the store is closed.
  Future<void> deleteBlob(String ref) async {
    if (!isEncryptedRef(ref)) return;
    final dir = _dir;
    if (dir == null) return;
    final token = _tokenOf(ref);
    final removed = _cache.remove(token);
    if (removed != null) VaultCrypto.zero(removed);
    try {
      final f = File(p.join(dir, token));
      if (await f.exists()) await f.delete();
    } catch (_) {
      // best effort — a missing/locked blob is not worth failing the delete.
    }
  }

  /// Decrypt every blob in this space's media dir, keyed by token. Used by the
  /// backup export to capture all encrypted media (legacy bare-path media that
  /// lives outside this dir is not captured — a documented limitation).
  Future<Map<String, Uint8List>> exportAll() async {
    final dir = _dir;
    final key = _key;
    if (dir == null || key == null) throw StateError('MediaStore is not open');
    final out = <String, Uint8List>{};
    final d = Directory(dir);
    if (!await d.exists()) return out;
    await for (final entry in d.list()) {
      if (entry is! File) continue;
      final token = p.basename(entry.path);
      final clear = await VaultCrypto.aesGcmUnwrap(await entry.readAsBytes(), key);
      if (clear != null) out[token] = clear;
    }
    return out;
  }

  /// Write [plaintext] back into this space's media dir under a specific [token]
  /// (re-encrypted with the current space's media key). Used by restore to
  /// rebuild media so the imported DB rows' `enc:<token>` references resolve.
  Future<void> restoreBlob(String token, List<int> plaintext) async {
    final dir = _dir;
    final key = _key;
    if (dir == null || key == null) throw StateError('MediaStore is not open');
    final blob = await VaultCrypto.aesGcmWrap(plaintext, key);
    await File(p.join(dir, token)).writeAsBytes(blob, flush: true);
    _cache.remove(token);
  }

  /// Decrypt [ref] to a temporary plaintext file under [tempDir] (named with the
  /// reference's original name where known) and return it, for handing off to
  /// the OS to open a document. The file is tracked and purged on [close] (lock
  /// / background), so a decrypted copy never survives the unlocked session.
  /// Returns null if the blob is missing or fails to decrypt.
  Future<File?> openTemp(String ref, {required String tempDir}) async {
    final bytes = await bytesFor(ref);
    if (bytes == null) return null;
    final name = displayName(ref);
    final safe = name.isEmpty ? 'document' : p.basename(name);
    // Namespace each handoff under a per-ref token subdirectory so two files
    // sharing a display name (e.g. two `report.pdf`s) don't overwrite each
    // other's decrypted copy within a single unlocked session.
    final slot = isEncryptedRef(ref)
        ? _tokenOf(ref)
        : VaultCrypto.toHex(VaultCrypto.randomBytes(8));
    final dir = Directory(p.join(tempDir, slot));
    await dir.create(recursive: true);
    final out = File(p.join(dir.path, safe));
    await out.writeAsBytes(bytes, flush: true);
    _tempHandoffs.add(out.path);
    return out;
  }

  /// Recursively delete a media directory (used to wipe the guest space's media
  /// when its throwaway session locks).
  static Future<void> deleteDir(String dir) async {
    try {
      final d = Directory(dir);
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {
      // best effort
    }
  }
}
