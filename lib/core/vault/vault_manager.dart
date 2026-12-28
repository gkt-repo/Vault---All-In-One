import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../backup/auto_backup_manager.dart';
import '../backup/backup_queue.dart';
import '../backup/cloud_backup_service.dart';
import '../db/app_database.dart';
import '../notifications/notification_service.dart';
import '../settings/settings_provider.dart';
import 'biometric_key.dart';
import 'crypto.dart';
import 'legacy_media_migration.dart';
import 'media_store.dart';
import 'pin_lock.dart';
import 'secure_storage.dart';
import 'slot_store.dart';
import 'vault_session.dart';

/// Raised for user-facing vault failures (wrong password, no free slot, …).
/// The message is intentionally vague on login failure so it never reveals
/// whether any space exists.
class VaultException implements Exception {
  VaultException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Orchestrates registration, login, and the throwaway guest space on top of
/// [SlotStore] (persistence), [VaultCrypto] (key hierarchy), and
/// [BiometricKey] (the fingerprint-bound secret).
class VaultManager {
  VaultManager(this.session);

  final VaultSession session;

  final VaultSecureStorage _secure = VaultSecureStorage();
  SlotStore? _slots;

  // Keys held in the platform keystore-backed secure storage.
  static const String _kPepper = 'vault.pepper';
  // Occupancy is stored OUTSIDE vault.slots (which stays uniformly random) so
  // the on-disk slot file never reveals how many spaces exist.
  static const String _kOccupied = 'vault.occupied';
  // At most one space can opt into opening without an app-level prompt. The
  // master key is still wrapped before it is saved; the database and media
  // files are never converted to plaintext.
  static const String _kAutoUnlockSlot = 'vault.auto_unlock.slot';
  static const String _kAutoUnlockMaster = 'vault.auto_unlock.master';
  // Automatic key for the direct-launch workspace (no login/password flow).
  static const String _kDefaultMaster = 'vault.default.master';

  static const String _legacyDbName = 'all_in_one.db';

  Future<SlotStore> _slotStore() async => _slots ??= await SlotStore.open();

  /// Whether the device can produce the biometric secret. The auth gate uses
  /// this to warn the user before Register/Login.
  Future<bool> biometricAvailable() => BiometricKey.instance.isAvailable();

  /// Whether the currently open real space is the one allowed to auto-unlock.
  Future<bool> noAuthenticationEnabled() async {
    final idx = session.slotIndex;
    if (session.isGuest || idx == null) return false;
    return (await _autoUnlockSlot()) == idx;
  }

  /// Verify the current space password plus fingerprint, then make this the
  /// sole space that may open without an app-level prompt. This changes only
  /// access to the existing master key; all user data remains encrypted.
  Future<void> enableNoAuthentication(String password) async {
    final idx = session.slotIndex;
    final master = session.masterKey;
    if (session.isGuest || idx == null || master == null) {
      throw VaultException('Guest spaces cannot be configured for auto-unlock');
    }
    await _verifyCurrentCredentials(idx, password);

    final pepper = await _pepper();
    try {
      await _saveAutoUnlock(idx, master, pepper);
      if (!session.isGuest && session.slotIndex == idx) {
        session.setAutoUnlockEnabled(true);
      }
    } finally {
      VaultCrypto.zero(pepper);
    }
  }

  Future<void> _saveAutoUnlock(
    int idx,
    Uint8List master,
    Uint8List pepper,
  ) async {
    final wrapped = await VaultCrypto.aesGcmWrap(master, pepper);
    try {
      // Write the key first: a crash before the slot marker leaves no space
      // auto-unlockable, which is safer than a dangling selected slot.
      await _secure.write(_kAutoUnlockMaster, _hex(wrapped));
      await _secure.write(_kAutoUnlockSlot, idx.toString());
    } finally {
      VaultCrypto.zero(wrapped);
    }
  }

  /// Verify the current credentials and remove this space's auto-unlock
  /// capability. If another space is selected, this does nothing to it.
  Future<void> disableNoAuthentication(String password) async {
    final idx = session.slotIndex;
    if (session.isGuest || idx == null) {
      throw VaultException('Guest spaces do not use startup authentication');
    }
    await _verifyCurrentCredentials(idx, password);
    if ((await _autoUnlockSlot()) == idx) {
      await _clearAutoUnlock();
      if (!session.isGuest && session.slotIndex == idx) {
        session.setAutoUnlockEnabled(false);
      }
    }
  }

  /// Open the user's workspace directly on app startup without login, password,
  /// registration, or biometric prompts.
  ///
  /// Reuses any existing auto-unlock space first so upgraded installs keep
  /// their existing data and media intact. Otherwise opens (or creates) a
  /// dedicated `default_space.db` without touching any legacy password-locked
  /// `space_<n>.db` files.
  Future<void> openDefaultSpace() async {
    if (session.isUnlocked) return;
    if (await autoUnlock()) return;

    final existingHex = await _secure.read(_kDefaultMaster);
    final hasKey = existingHex != null && existingHex.isNotEmpty;
    Uint8List? master;
    var handedOff = false;
    try {
      master = hasKey ? _unhex(existingHex) : VaultCrypto.randomKey();
      final dbKey = VaultCrypto.dbKeyFromMasterKey(master);
      final dir = await getApplicationSupportDirectory();
      final dbPath = p.join(dir.path, 'default_space.db');
      final mediaDir = p.join(dir.path, 'media_default');

      if (!hasKey) {
        await _secure.write(_kDefaultMaster, _hex(master));
      }
      if (!await File(dbPath).exists()) {
        await _migrateLegacyInto(dbPath, dbKey);
      }

      await AppDatabase.instance.openSpace(dbPath, key: dbKey);
      await _openMedia(master, mediaDir);
      await _afterUnlock(master, isGuest: false);
      session.onUnlocked(
        slotIndex: -1,
        isGuest: false,
        masterKey: master,
        autoUnlockEnabled: true,
      );
      handedOff = true;
    } finally {
      if (!handedOff && master != null) {
        VaultCrypto.zero(master);
      }
    }
  }

  /// Attempt startup without a password/fingerprint prompt. Returns false when
  /// no space was selected or the saved key cannot be used, allowing AuthGate
  /// to show the ordinary login screen.
  Future<bool> autoUnlock() async {
    if (session.isUnlocked) return true;
    final idx = await _autoUnlockSlot();
    final wrappedHex = await _secure.read(_kAutoUnlockMaster);
    if (idx == null || wrappedHex == null || wrappedHex.isEmpty) return false;

    Uint8List? pepper;
    Uint8List? wrapped;
    Uint8List? master;
    try {
      pepper = await _pepper();
      wrapped = _unhex(wrappedHex);
      master = await VaultCrypto.aesGcmUnwrap(wrapped, pepper);
      if (master == null) {
        await _clearAutoUnlock();
        return false;
      }
      final dbKey = VaultCrypto.dbKeyFromMasterKey(master);
      await AppDatabase.instance.openSpace(await _spaceDbPath(idx), key: dbKey);
      await _openMedia(master, await _spaceMediaDir(idx));
      await _afterUnlock(master, isGuest: false);
      session.onUnlocked(
        slotIndex: idx,
        isGuest: false,
        masterKey: master,
        autoUnlockEnabled: true,
      );
      master = null; // VaultSession now owns and wipes this buffer.
      return true;
    } catch (_) {
      // A deleted space, corrupt secure-storage value, or unavailable storage
      // must never strand the user in a loading state. Fall back to login.
      await AppDatabase.instance.close();
      MediaStore.instance.close();
      PinLock.instance.close();
      await _clearAutoUnlock();
      return false;
    } finally {
      if (pepper != null) VaultCrypto.zero(pepper);
      if (wrapped != null) VaultCrypto.zero(wrapped);
      if (master != null) VaultCrypto.zero(master);
    }
  }

  // ---- Registration -------------------------------------------------------

  /// Create a brand-new encrypted space protected by [password] + fingerprint.
  /// Startup authentication is skipped by default after this initial setup;
  /// the user can require it later in Settings → Security.
  /// On the very first real space created, any legacy plaintext DB is migrated
  /// in and then securely deleted.
  Future<void> register(String password) async {
    if (password.isEmpty) {
      throw VaultException('Password cannot be empty');
    }
    // Registration may regenerate a fingerprint-invalidated key so a fresh
    // space is still creatable after the user changes their fingerprints.
    final bioSecret = await BiometricKey.instance.getBioSecret(
      recreateOnInvalidation: true,
    );
    final pepper = await _pepper();
    Uint8List? pwKey;
    Uint8List? kek;
    Uint8List? masterKey;
    var handedOff = false;
    try {
      final slots = await _slotStore();
      final occupied = await _occupied();

      // Refuse if this password already unlocks an existing space. Login opens the
      // first slot whose tag verifies, so registering a second space under the
      // same password would silently strand it — reachable by neither login (the
      // earlier slot always wins) nor a second register. Try the password against
      // every occupied slot first and bail out before allocating a new one.
      if (await _passwordUnlocksExisting(
        password,
        pepper,
        bioSecret,
        slots,
        occupied,
      )) {
        throw VaultException('A space with this password already exists');
      }

      final salt = VaultCrypto.randomBytes(VaultCrypto.saltLength);
      pwKey = await VaultCrypto.argon2id(password, salt, pepper);
      kek = await VaultCrypto.hkdf(pwKey, bioSecret);
      masterKey = VaultCrypto.randomKey();
      final wrapped = await VaultCrypto.aesGcmWrap(masterKey, kek);

      final idx = slots.pickWritableSlot(occupied);
      if (idx == null) {
        throw VaultException('No space available');
      }

      await slots.writeSlot(idx, SlotStore.packSlot(salt, wrapped));
      await _setOccupied({...occupied, idx});

      final dbKey = VaultCrypto.dbKeyFromMasterKey(masterKey);
      final path = await _spaceDbPath(idx);

      // Migrate the pre-vault plaintext DB into the first real space that is
      // created into a not-yet-existing file. Never migrate into guest.
      if (!await File(path).exists()) {
        await _migrateLegacyInto(path, dbKey);
      }

      await AppDatabase.instance.openSpace(path, key: dbKey);
      await _openMedia(masterKey, await _spaceMediaDir(idx));
      await _afterUnlock(masterKey, isGuest: false);
      // Registration has already verified the password and fingerprint, so
      // save the auto-open key without asking for a second biometric check.
      await _saveAutoUnlock(idx, masterKey, pepper);
      session.onUnlocked(
        slotIndex: idx,
        isGuest: false,
        masterKey: masterKey,
        autoUnlockEnabled: true,
      );
      handedOff = true;
    } finally {
      _zeroAll([
        bioSecret,
        pepper,
        ?pwKey,
        ?kek,
        if (!handedOff) ?masterKey,
      ]);
    }
  }

  /// Whether [password] (+ the fingerprint secret) unwraps any currently
  /// occupied slot. Used by [register] to reject a password that already opens a
  /// space. Does not consume the caller's [bioSecret]; the caller zeroes it.
  Future<bool> _passwordUnlocksExisting(
    String password,
    Uint8List pepper,
    Uint8List bioSecret,
    SlotStore slots,
    Set<int> occupied,
  ) async {
    for (final i in occupied) {
      final raw = await slots.readSlot(i);
      final pwKey = await VaultCrypto.argon2id(
        password,
        SlotStore.saltOf(raw),
        pepper,
      );
      final kek = await VaultCrypto.hkdf(pwKey, bioSecret);
      final master = await VaultCrypto.aesGcmUnwrap(
        SlotStore.wrappedOf(raw),
        kek,
      );
      VaultCrypto.zero(pwKey);
      VaultCrypto.zero(kek);
      if (master != null) {
        VaultCrypto.zero(master);
        return true;
      }
    }
    return false;
  }

  // ---- Login --------------------------------------------------------------

  /// Try [password] + fingerprint against every slot. The single slot whose
  /// GCM tag verifies yields its master key and opens its space. If none
  /// verify, throws a vague [VaultException] — revealing nothing about how many
  /// (if any) spaces exist. Every slot is tried regardless of real occupancy,
  /// so work (and timing) is constant.
  Future<void> login(String password) async {
    if (password.isEmpty) {
      throw VaultException('Incorrect password');
    }
    final bioSecret = await BiometricKey.instance.getBioSecret();
    final pepper = await _pepper();
    final slots = await _slotStore();

    for (var i = 0; i < SlotStore.slotCount; i++) {
      final raw = await slots.readSlot(i);
      final salt = SlotStore.saltOf(raw);
      final wrapped = SlotStore.wrappedOf(raw);

      final pwKey = await VaultCrypto.argon2id(password, salt, pepper);
      final kek = await VaultCrypto.hkdf(pwKey, bioSecret);
      final masterKey = await VaultCrypto.aesGcmUnwrap(wrapped, kek);
      VaultCrypto.zero(pwKey);
      VaultCrypto.zero(kek);
      if (masterKey == null) continue;

      final dbKey = VaultCrypto.dbKeyFromMasterKey(masterKey);
      final path = await _spaceDbPath(i);
      await AppDatabase.instance.openSpace(path, key: dbKey);
      await _openMedia(masterKey, await _spaceMediaDir(i));
      await _afterUnlock(masterKey, isGuest: false);
      final autoUnlock = (await _autoUnlockSlot()) == i;
      VaultCrypto.zero(bioSecret);
      session.onUnlocked(
        slotIndex: i,
        isGuest: false,
        masterKey: masterKey,
        autoUnlockEnabled: autoUnlock,
      );
      return;
    }

    VaultCrypto.zero(bioSecret);
    throw VaultException('Incorrect password');
  }

  // ---- Space management ---------------------------------------------------

  /// Re-wrap the open space's master key under a new password, leaving the
  /// master key (and therefore the SQLCipher DB + media keys) unchanged, so no
  /// data is re-encrypted. Requires the current password (verified against the
  /// existing slot) and the fingerprint, exactly like login. Not available for
  /// the guest space.
  /// Verify the password of the currently open space.
  Future<bool> verifyPassword(String password) async {
    final idx = session.slotIndex;
    if (idx == null) return false;
    try {
      await _verifyCurrentCredentials(idx, password);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> changePassword(
    String currentPassword,
    String newPassword,
  ) async {
    final idx = session.slotIndex;
    final master = session.masterKey;
    if (session.isGuest || idx == null || master == null) {
      throw VaultException('This space has no password to change');
    }
    if (newPassword.isEmpty) {
      throw VaultException('New password cannot be empty');
    }

    final bioSecret = await BiometricKey.instance.getBioSecret();
    final pepper = await _pepper();
    Uint8List? oldPwKey;
    Uint8List? oldKek;
    Uint8List? check;
    Uint8List? newPwKey;
    Uint8List? newKek;
    try {
      final slots = await _slotStore();

      // Verify the current password by unwrapping the existing slot.
      final raw = await slots.readSlot(idx);
      oldPwKey = await VaultCrypto.argon2id(
        currentPassword,
        SlotStore.saltOf(raw),
        pepper,
      );
      oldKek = await VaultCrypto.hkdf(oldPwKey, bioSecret);
      check = await VaultCrypto.aesGcmUnwrap(
        SlotStore.wrappedOf(raw),
        oldKek,
      );
      if (check == null) {
        throw VaultException('Incorrect current password');
      }

      // Ensure another occupied slot doesn't already use this password so
      // neither space becomes stranded on future logins.
      final otherSlots = (await _occupied()).where((i) => i != idx).toSet();
      if (otherSlots.isNotEmpty &&
          await _passwordUnlocksExisting(
            newPassword,
            pepper,
            bioSecret,
            slots,
            otherSlots,
          )) {
        throw VaultException('A space with this password already exists');
      }

      // Re-wrap the same master key under the new password + fresh salt.
      final newSalt = VaultCrypto.randomBytes(VaultCrypto.saltLength);
      newPwKey = await VaultCrypto.argon2id(newPassword, newSalt, pepper);
      newKek = await VaultCrypto.hkdf(newPwKey, bioSecret);
      final newWrapped = await VaultCrypto.aesGcmWrap(master, newKek);
      await slots.writeSlot(idx, SlotStore.packSlot(newSalt, newWrapped));
    } finally {
      _zeroAll([
        bioSecret,
        pepper,
        ?oldPwKey,
        ?oldKek,
        ?check,
        ?newPwKey,
        ?newKek,
      ]);
    }
  }

  /// Check [password] against one specific open space while also requiring a
  /// fresh fingerprint. Keeping this shared avoids a settings action being
  /// able to weaken startup protection without the same proof required at
  /// login.
  Future<void> _verifyCurrentCredentials(int idx, String password) async {
    if (password.isEmpty) throw VaultException('Enter your current password');
    final bioSecret = await BiometricKey.instance.getBioSecret();
    final pepper = await _pepper();
    Uint8List? pwKey;
    Uint8List? kek;
    Uint8List? check;
    try {
      final slots = await _slotStore();
      final raw = await slots.readSlot(idx);
      pwKey = await VaultCrypto.argon2id(
        password,
        SlotStore.saltOf(raw),
        pepper,
      );
      kek = await VaultCrypto.hkdf(pwKey, bioSecret);
      check = await VaultCrypto.aesGcmUnwrap(SlotStore.wrappedOf(raw), kek);
      if (check == null) throw VaultException('Incorrect current password');
    } finally {
      VaultCrypto.zero(bioSecret);
      VaultCrypto.zero(pepper);
      if (pwKey != null) VaultCrypto.zero(pwKey);
      if (kek != null) VaultCrypto.zero(kek);
      if (check != null) VaultCrypto.zero(check);
    }
  }

  /// Permanently delete the open real space: securely wipe its DB file + media
  /// directory, overwrite its slot with fresh random bytes (so the on-disk slot
  /// file keeps revealing nothing about how many spaces exist), drop it from the
  /// occupancy set, and lock the session back to the auth gate. Not available
  /// for the guest space.
  Future<void> deleteCurrentSpace() async {
    final idx = session.slotIndex;
    if (session.isGuest || idx == null) {
      throw VaultException('This space cannot be deleted');
    }
    String? backupScope;
    final notifIds = <int>[];
    if (AppDatabase.instance.isOpen) {
      try {
        backupScope = await AutoBackupManager.backupId();
      } catch (_) {}
      try {
        final db = await AppDatabase.instance.database;
        for (final table in const ['bill', 'task_reminder']) {
          final rows = await db.query(
            table,
            columns: ['notifId'],
            where: 'notifId IS NOT NULL',
          );
          for (final row in rows) {
            final id = row['notifId'] as int?;
            if (id != null) notifIds.add(id);
          }
        }
      } catch (_) {}
    }

    final dbPath = await _spaceDbPath(idx);
    final mediaDir = await _spaceMediaDir(idx);

    // Close everything before touching the files on disk.
    await AppDatabase.instance.close();
    MediaStore.instance.close();

    for (final suffix in const ['', '-journal', '-wal', '-shm']) {
      await _secureDelete(File('$dbPath$suffix'));
    }
    await MediaStore.deleteDir(mediaDir);

    final slots = await _slotStore();
    await slots.writeSlot(idx, VaultCrypto.randomBytes(SlotStore.slotBytes));
    final occupied = (await _occupied())..remove(idx);
    await _setOccupied(occupied);
    if ((await _autoUnlockSlot()) == idx) await _clearAutoUnlock();

    for (final id in notifIds) {
      await NotificationService.instance.cancel(id);
    }
    if (backupScope != null) {
      try {
        await (await BackupQueue.open()).remove(backupScope);
      } catch (_) {}
      try {
        await SettingsProvider.removeCloudBackup(backupScope);
      } catch (_) {}
    }
    if (occupied.isEmpty) {
      try {
        await CloudBackupService.setAutoBackupPassword(null);
      } catch (_) {}
    }

    // Resets session state (already-closed DB/media are no-ops) and returns the
    // UI to the auth gate.
    await session.lock();
  }

  // ---- Guest --------------------------------------------------------------

  /// Open a one-time throwaway guest space with an ephemeral, never-persisted
  /// key. The DB file is deleted when the session locks. Legacy data is *not*
  /// touched, so a legacy user who only ever taps Skip keeps their old data.
  Future<void> skipGuest() async {
    final ephemeralMaster = VaultCrypto.randomKey();
    final dbKey = VaultCrypto.dbKeyFromMasterKey(ephemeralMaster);
    final dir = await getApplicationSupportDirectory();
    final rand = _hex(VaultCrypto.randomBytes(8));
    final path = p.join(dir.path, 'guest_$rand.db');
    final mediaDir = p.join(dir.path, 'media_guest_$rand');

    await AppDatabase.instance.openSpace(path, key: dbKey);
    await _openMedia(ephemeralMaster, mediaDir);
    await _afterUnlock(ephemeralMaster, isGuest: true);
    session.onUnlocked(
      isGuest: true,
      guestDbPath: path,
      guestMediaDir: mediaDir,
      masterKey: ephemeralMaster,
    );
  }

  /// Derive the space's media-encryption key from its master key and open the
  /// [MediaStore] on [mediaDir]. Keeps the key hierarchy for loose media (photos,
  /// attached files) rooted in the same master key that unlocks the DB.
  Future<void> _openMedia(Uint8List masterKey, String mediaDir) async {
    final mediaKey = await VaultCrypto.deriveSubkey(
      masterKey,
      MediaStore.mediaKeyInfo,
    );
    await MediaStore.instance.open(mediaKey: mediaKey, dir: mediaDir);
  }

  /// Post-unlock wiring shared by register/login/guest: open the PIN lock with a
  /// verifier secret derived from the master key, then (real spaces only) run
  /// the one-time plaintext-PIN and legacy-media migrations. Called once the DB
  /// and media store are open and before the session is published to the UI.
  Future<void> _afterUnlock(
    Uint8List masterKey, {
    required bool isGuest,
  }) async {
    final pinPepper = await VaultCrypto.deriveSubkey(
      masterKey,
      PinLock.pinKeyInfo,
    );
    PinLock.instance.open(pinPepper);
    if (isGuest) return;
    await _migrateLegacyPin();
    await LegacyMediaMigration.run();
  }

  /// One-time import of the pre-hardening app PIN — previously kept in plaintext
  /// in global shared_preferences and compared with `==` — into this space's
  /// encrypted, rate-limited [PinLock], then delete the plaintext copy so the
  /// weak link is gone for good. If this space already has a PIN the plaintext
  /// copy is just dropped. The PIN is now per-space, so the first real space
  /// unlocked after upgrading inherits the old PIN; others re-set it if wanted.
  Future<void> _migrateLegacyPin() async {
    final prefs = await SharedPreferences.getInstance();
    const legacyKey = 'settings.pin';
    final legacy = prefs.getString(legacyKey);
    if (legacy == null || legacy.isEmpty) return;
    if (!await PinLock.instance.isSet()) {
      await PinLock.instance.setPin(legacy);
    }
    await prefs.remove(legacyKey);
  }

  void _zeroAll(List<Uint8List> buffers) {
    for (final b in buffers) {
      VaultCrypto.zero(b);
    }
  }

  // ---- Legacy migration ---------------------------------------------------

  /// Copy the old plaintext `all_in_one.db` into the encrypted space at
  /// [spaceDbPath] (opened with [dbKey]) via SQLCipher's `sqlcipher_export`,
  /// then securely delete the plaintext file. No-op if there is no legacy DB.
  Future<void> _migrateLegacyInto(String spaceDbPath, String dbKey) async {
    final legacyPath = await _legacyDbPath();
    final legacyFile = File(legacyPath);
    if (!await legacyFile.exists()) return;

    // Open the plaintext DB (no password) and attach the new encrypted file,
    // which is created encrypted with dbKey. sqlcipher_export clones schema+data.
    final db = await openDatabase(legacyPath);
    try {
      // sqlcipher_export copies schema + data but NOT user_version, which would
      // leave the new DB at version 0. openSpace() would then treat it as a
      // fresh install and run onCreate against tables that already exist,
      // crashing the first registration. Carry the legacy version across so the
      // subsequent open runs the correct upgrade path (or none) instead.
      final legacyVersion =
          Sqflite.firstIntValue(await db.rawQuery('PRAGMA user_version')) ?? 0;
      await db.rawQuery("ATTACH DATABASE ? AS enc KEY ?", [spaceDbPath, dbKey]);
      await db.rawQuery("SELECT sqlcipher_export('enc')");
      await db.execute("PRAGMA enc.user_version = $legacyVersion");
      await db.execute("DETACH DATABASE enc");
    } finally {
      await db.close();
    }

    await _secureDelete(legacyFile);
  }

  Future<String> _legacyDbPath() async {
    // The pre-vault app stored the DB in the documents dir.
    final dir = await getApplicationDocumentsDirectory();
    return p.join(dir.path, _legacyDbName);
  }

  /// Overwrite the file with random bytes before unlinking, to make casual
  /// recovery of the plaintext DB harder.
  Future<void> _secureDelete(File f) async {
    try {
      final len = await f.length();
      if (len > 0) {
        await f.writeAsBytes(VaultCrypto.randomBytes(len), flush: true);
      }
    } catch (_) {
      // fall through to delete
    }
    try {
      await f.delete();
    } catch (_) {}
  }

  // ---- Secure-storage backed state ---------------------------------------

  Future<Uint8List> _pepper() async {
    final existing = await _secure.read(_kPepper);
    if (existing != null && existing.isNotEmpty) {
      return _unhex(existing);
    }
    final pepper = VaultCrypto.randomBytes(32);
    await _secure.write(_kPepper, _hex(pepper));
    return pepper;
  }

  Future<Set<int>> _occupied() async {
    final s = await _secure.read(_kOccupied);
    if (s == null || s.isEmpty) return <int>{};
    return s.split(',').where((e) => e.isNotEmpty).map(int.parse).toSet();
  }

  Future<void> _setOccupied(Set<int> occupied) async {
    await _secure.write(_kOccupied, occupied.join(','));
  }

  Future<int?> _autoUnlockSlot() async {
    final value = await _secure.read(_kAutoUnlockSlot);
    return value == null ? null : int.tryParse(value);
  }

  Future<void> _clearAutoUnlock() async {
    await _secure.delete(_kAutoUnlockSlot);
    await _secure.delete(_kAutoUnlockMaster);
  }

  Future<String> _spaceDbPath(int slotIndex) async {
    final dir = await getApplicationSupportDirectory();
    return p.join(dir.path, 'space_$slotIndex.db');
  }

  Future<String> _spaceMediaDir(int slotIndex) async {
    final dir = await getApplicationSupportDirectory();
    return p.join(dir.path, 'media_space_$slotIndex');
  }

  static String _hex(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static Uint8List _unhex(String hex) {
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}
