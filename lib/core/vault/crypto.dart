import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

/// Pure-Dart crypto primitives for the vault key hierarchy.
///
/// Key flow for a space:
///   pwKey  = Argon2id(password, salt, pepper)         // slow, memory-hard
///   KEK    = HKDF(ikm: pwKey, salt: bioSecret)        // binds the fingerprint
///   MK     = random 32 bytes                          // the space master key
///   slot   = AES-GCM-wrap(MK, KEK)                    // what we persist
///
/// The space's SQLCipher key is derived from MK (see [dbKeyFromMasterKey]).
///
/// Nothing here touches the filesystem or platform channels, so it is unit
/// testable in a plain `flutter test` VM.
class VaultCrypto {
  VaultCrypto._();

  /// Length in bytes of every symmetric key we generate (256-bit).
  static const int keyLength = 32;

  /// Salt length stored per slot.
  static const int saltLength = 16;

  static const int _gcmNonceLength = 12;
  static const int _gcmMacLength = 16;

  // Argon2id cost parameters. ~64 MiB / 3 passes is a reasonable mobile target:
  // painful to brute-force, tolerable (~0.5–1s) on a mid-range phone.
  // Exposed publicly so the backup format can record the exact parameters used
  // to derive a file's key, keeping old backups decryptable if we ever retune.
  static const int argonMemoryKib = 64 * 1024; // 64 MiB
  static const int argonIterations = 3;
  static const int argonParallelism = 4;

  static final Random _rng = Random.secure();

  /// Cryptographically-secure random bytes.
  static Uint8List randomBytes(int n) {
    final out = Uint8List(n);
    for (var i = 0; i < n; i++) {
      out[i] = _rng.nextInt(256);
    }
    return out;
  }

  /// A fresh random 256-bit symmetric key.
  static Uint8List randomKey() => randomBytes(keyLength);

  /// Argon2id password hash. [pepper] is folded in as the Argon2 secret (K),
  /// so an attacker who dumps the slot file still cannot brute-force offline
  /// without the device-held pepper.
  static Future<Uint8List> argon2id(
    String password,
    List<int> salt,
    List<int> pepper,
  ) =>
      argon2idWithParams(
        password,
        salt,
        pepper,
        memoryKib: argonMemoryKib,
        iterations: argonIterations,
        parallelism: argonParallelism,
      );

  /// Argon2id with explicit cost parameters. Used by the backup format, which
  /// records the exact parameters in the file header so a backup made under one
  /// cost setting can still be opened after the app's defaults change. Pass an
  /// empty [pepper] for a portable, device-independent key (backups must not be
  /// bound to the device-held pepper).
  static Future<Uint8List> argon2idWithParams(
    String password,
    List<int> salt,
    List<int> pepper, {
    required int memoryKib,
    required int iterations,
    required int parallelism,
  }) async {
    // Use the pure-Dart, single-isolate implementation (maxIsolates: 0). The
    // default Argon2id factory in cryptography >=2.9 splits work across spawned
    // isolates using an FFI (malloc) shared buffer when parallelism > 1; that
    // native/isolate path throws `Unsupported operation` on device (and forces
    // `flutter test --concurrency=1`). maxIsolates: 0 keeps the SAME Argon2
    // `parallelism` lanes — so the derived key is byte-for-byte identical and
    // existing spaces/backups still open — while computing them single-threaded
    // with no FFI and no Isolate.spawn.
    final algorithm = DartArgon2id(
      parallelism: parallelism,
      memory: memoryKib,
      iterations: iterations,
      hashLength: keyLength,
      maxIsolates: 0,
    );
    final key = await algorithm.deriveKey(
      secretKey: SecretKey(utf8Bytes(password)),
      nonce: salt,
      optionalSecret: pepper,
    );
    return Uint8List.fromList(await key.extractBytes());
  }

  /// HKDF-SHA256 that mixes the password-derived key with the biometric secret
  /// to produce the key-encryption-key. Without the fingerprint-bound
  /// [bioSecret], the password alone cannot reconstruct the KEK (true 2FA).
  static Future<Uint8List> hkdf(List<int> pwKey, List<int> bioSecret) async {
    final algorithm = Hkdf(hmac: Hmac.sha256(), outputLength: keyLength);
    final key = await algorithm.deriveKey(
      secretKey: SecretKey(pwKey),
      nonce: bioSecret,
      info: utf8Bytes('all-in-one/vault/kek/v1'),
    );
    return Uint8List.fromList(await key.extractBytes());
  }

  /// AES-256-GCM wrap: returns `nonce | ciphertext | mac`.
  static Future<Uint8List> aesGcmWrap(List<int> plaintext, List<int> kek) async {
    final algorithm = AesGcm.with256bits();
    final box = await algorithm.encrypt(
      plaintext,
      secretKey: SecretKey(kek),
      nonce: randomBytes(_gcmNonceLength),
    );
    return Uint8List.fromList(box.concatenation());
  }

  /// AES-256-GCM unwrap. Returns null when the GCM tag fails to verify (wrong
  /// key / not this slot) — the caller uses null as "this isn't my slot",
  /// which reveals nothing about whether the slot is real.
  static Future<Uint8List?> aesGcmUnwrap(List<int> blob, List<int> kek) async {
    if (blob.length < _gcmNonceLength + _gcmMacLength) return null;
    final algorithm = AesGcm.with256bits();
    final box = SecretBox.fromConcatenation(
      blob,
      nonceLength: _gcmNonceLength,
      macLength: _gcmMacLength,
    );
    try {
      final clear = await algorithm.decrypt(box, secretKey: SecretKey(kek));
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      return null;
    }
  }

  /// SQLCipher expects a passphrase string. Derive a stable hex key from the
  /// raw master key so the same MK always opens the same database file.
  static String dbKeyFromMasterKey(List<int> masterKey) => toHex(masterKey);

  /// Derive a labelled 256-bit subkey from the space master key via HKDF-SHA256.
  /// Distinct [info] strings yield independent keys, so the media-encryption key
  /// (info `.../media/v1`) is cryptographically separate from the DB key while
  /// both flow from the same master key. No salt is needed — the master key is
  /// already a uniformly-random 256-bit secret.
  static Future<Uint8List> deriveSubkey(List<int> masterKey, String info) async {
    final algorithm = Hkdf(hmac: Hmac.sha256(), outputLength: keyLength);
    final key = await algorithm.deriveKey(
      secretKey: SecretKey(masterKey),
      nonce: const <int>[],
      info: utf8Bytes(info),
    );
    return Uint8List.fromList(await key.extractBytes());
  }

  /// Constant-time equality of two byte lists. Used to compare a recomputed
  /// PIN/verifier hash against the stored one without leaking, via timing, how
  /// many leading bytes matched.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Decode a lowercase/uppercase hex string back into bytes. Inverse of
  /// [toHex]. Returns an empty list for an empty string.
  static Uint8List fromHex(String hex) {
    final out = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  /// Overwrite a key buffer with zeros once it is no longer needed, so a stale
  /// key does not linger in the heap after use.
  static void zero(List<int> buffer) {
    try {
      for (var i = 0; i < buffer.length; i++) {
        buffer[i] = 0;
      }
    } on UnsupportedError {
      // An unmodifiable/fixed view (e.g. a raw platform-channel buffer) can't be
      // wiped in place. Swallow rather than let a best-effort scrub abort the
      // unlock flow — callers should hand in owned, modifiable copies.
    }
  }

  /// Lowercase hex encoding of a byte list.
  static String toHex(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  /// UTF-8 encode a password/label to bytes.
  static Uint8List utf8Bytes(String s) => Uint8List.fromList(utf8.encode(s));
}
