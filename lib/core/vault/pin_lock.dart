import 'dart:typed_data';

import '../db/app_database.dart';
import 'crypto.dart';

/// Abstract key/value store the [PinLock] persists its state through. The
/// production store is backed by the unlocked space's encrypted `space_pref`
/// table (see [_SpacePrefStore]); tests inject an in-memory map so the lock's
/// verify/lockout logic is exercisable in a plain `flutter test` VM.
abstract class PinPrefStore {
  Future<String?> get(String key);
  Future<void> set(String key, String value);
  Future<void> remove(String key);
}

/// Default store: the currently-unlocked space's encrypted `space_pref` table.
class _SpacePrefStore implements PinPrefStore {
  const _SpacePrefStore();
  @override
  Future<String?> get(String key) => AppDatabase.instance.getPref(key);
  @override
  Future<void> set(String key, String value) =>
      AppDatabase.instance.setPref(key, value);
  @override
  Future<void> remove(String key) => AppDatabase.instance.removePref(key);
}

/// Outcome of a [PinLock.verify] call.
enum PinStatus { ok, wrong, lockedOut, notSet }

/// Result of verifying a PIN attempt. [retryAfter] is set only for
/// [PinStatus.lockedOut] — how long the caller must wait before trying again.
class PinResult {
  const PinResult(this.status, {this.retryAfter});
  final PinStatus status;
  final Duration? retryAfter;

  bool get isOk => status == PinStatus.ok;
}

/// Guards the app's "locked" surfaces (locked notes, the private vault)
/// behind a PIN — the softest part of the stack before this, when the PIN was
/// kept in plaintext in global shared_preferences and compared with `==`.
///
/// Now, mirroring [AppDatabase]/[MediaStore], it is a per-session holder opened
/// by the vault right after a space unlocks and closed on lock. The PIN is
/// stored **only** as a salted Argon2id verifier inside the space's encrypted
/// `space_pref` table, and the Argon2 *secret* is an HKDF subkey of the space
/// master key — so the verifier is meaningless without the fully-unlocked
/// vault, and the plaintext PIN never touches disk. Failed attempts are
/// rate-limited with an escalating lockout whose state is persisted (encrypted)
/// so killing and relaunching the app cannot reset it.
class PinLock {
  PinLock._();
  static final PinLock instance = PinLock._();

  /// HKDF info label for the PIN-verifier secret derived from the space master
  /// key. Distinct from the DB key and the media key derivations.
  static const String pinKeyInfo = 'all-in-one/vault/pin/v1';

  // space_pref keys.
  static const String _kSalt = 'pin.salt';
  static const String _kHash = 'pin.hash';
  static const String _kFails = 'pin.fails';
  static const String _kLockUntil = 'pin.lockUntil';

  // Argon2id cost for the PIN verifier. Lighter than the vault password
  // (which faces offline brute-force): the PIN verifier already lives inside
  // SQLCipher AND is bound to the master key, so it cannot be attacked offline
  // without a full vault compromise. Online guessing is stopped by the lockout
  // below. These params keep an unlock tap responsive (~0.1–0.2s).
  static const int _argonMemoryKib = 19 * 1024; // 19 MiB (OWASP minimum)
  static const int _argonIterations = 2;
  static const int _argonParallelism = 1;

  /// Free attempts before the escalating lockout kicks in.
  static const int freeAttempts = 4;

  Uint8List? _pepper; // HKDF subkey of the master key; zeroed on close.
  PinPrefStore _store = const _SpacePrefStore();

  bool get isOpen => _pepper != null;

  /// Bind the lock to the freshly-unlocked space. [pinPepper] must be the HKDF
  /// subkey `deriveSubkey(masterKey, pinKeyInfo)`; ownership is taken and it is
  /// zeroed by [close]. Pass [store] only in tests.
  void open(Uint8List pinPepper, {PinPrefStore? store}) {
    close();
    _pepper = pinPepper;
    _store = store ?? const _SpacePrefStore();
  }

  /// Tear down on lock/background: zero the master-key-derived secret.
  void close() {
    final p = _pepper;
    if (p != null) VaultCrypto.zero(p);
    _pepper = null;
    _store = const _SpacePrefStore();
  }

  /// Whether this space has a PIN configured.
  Future<bool> isSet() async => (await _store.get(_kHash)) != null;

  /// Set (or replace) the PIN. Generates a fresh salt, stores the salted
  /// Argon2id verifier, and clears any accumulated lockout state.
  Future<void> setPin(String pin) async {
    final salt = VaultCrypto.randomBytes(VaultCrypto.saltLength);
    final hash = await _hash(pin, salt);
    await _store.set(_kSalt, VaultCrypto.toHex(salt));
    await _store.set(_kHash, VaultCrypto.toHex(hash));
    await _resetAttempts();
  }

  /// Remove the PIN entirely (caller must have already verified it).
  Future<void> disable() async {
    await _store.remove(_kSalt);
    await _store.remove(_kHash);
    await _resetAttempts();
  }

  /// Verify [pin], enforcing the persisted lockout. On success the attempt
  /// counter resets; on failure it advances and, past [freeAttempts], schedules
  /// an escalating lockout. [now] is injectable for tests.
  Future<PinResult> verify(String pin, {DateTime? now}) async {
    final storedHex = await _store.get(_kHash);
    if (storedHex == null) return const PinResult(PinStatus.notSet);
    now ??= DateTime.now();

    final lockUntil = await _lockUntil();
    if (lockUntil != null && now.isBefore(lockUntil)) {
      return PinResult(PinStatus.lockedOut, retryAfter: lockUntil.difference(now));
    }

    final saltHex = await _store.get(_kSalt);
    if (saltHex == null) return const PinResult(PinStatus.notSet);
    final candidate = await _hash(pin, VaultCrypto.fromHex(saltHex));
    if (VaultCrypto.constantTimeEquals(candidate, VaultCrypto.fromHex(storedHex))) {
      await _resetAttempts();
      return const PinResult(PinStatus.ok);
    }

    final fails = (await _fails()) + 1;
    await _store.set(_kFails, '$fails');
    final penalty = lockDuration(fails);
    if (penalty > Duration.zero) {
      final until = now.add(penalty);
      await _store.set(_kLockUntil, '${until.millisecondsSinceEpoch}');
      return PinResult(PinStatus.lockedOut, retryAfter: penalty);
    }
    return const PinResult(PinStatus.wrong);
  }

  /// Escalating lockout schedule as a pure function of the running failure
  /// count, so it is unit-testable. The first [freeAttempts] failures cost
  /// nothing; after that the wait grows 30s → 1m → 2m → 5m → 15m and caps.
  static Duration lockDuration(int fails) {
    if (fails <= freeAttempts) return Duration.zero;
    const steps = [
      Duration(seconds: 30),
      Duration(minutes: 1),
      Duration(minutes: 2),
      Duration(minutes: 5),
      Duration(minutes: 15),
    ];
    final i = fails - freeAttempts - 1;
    return i < steps.length ? steps[i] : steps.last;
  }

  Future<Uint8List> _hash(String pin, Uint8List salt) {
    final pepper = _pepper;
    if (pepper == null) throw StateError('PinLock is not open');
    return VaultCrypto.argon2idWithParams(
      pin,
      salt,
      pepper,
      memoryKib: _argonMemoryKib,
      iterations: _argonIterations,
      parallelism: _argonParallelism,
    );
  }

  Future<int> _fails() async =>
      int.tryParse(await _store.get(_kFails) ?? '') ?? 0;

  Future<DateTime?> _lockUntil() async {
    final ms = int.tryParse(await _store.get(_kLockUntil) ?? '');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> _resetAttempts() async {
    await _store.remove(_kFails);
    await _store.remove(_kLockUntil);
  }
}
