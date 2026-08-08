import 'package:campus_vault/core/vault/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('VaultCrypto', () {
    test('randomBytes / randomKey have the right length and vary', () {
      expect(VaultCrypto.randomKey().length, VaultCrypto.keyLength);
      final a = VaultCrypto.randomBytes(16);
      final b = VaultCrypto.randomBytes(16);
      expect(a.length, 16);
      expect(a, isNot(equals(b)));
    });

    test('zero wipes a modifiable buffer', () {
      final buf = VaultCrypto.randomBytes(16);
      VaultCrypto.zero(buf);
      expect(buf.every((b) => b == 0), isTrue);
    });

    test('zero does not throw on an unmodifiable buffer', () {
      // The biometric secret arrives as an unmodifiable view over the platform
      // channel buffer; zeroing it in place must never abort the unlock flow.
      final unmodifiable =
          List<int>.unmodifiable(VaultCrypto.randomBytes(16));
      expect(() => VaultCrypto.zero(unmodifiable), returnsNormally);
    });

    test('AES-GCM wrap/unwrap round-trips', () async {
      final kek = VaultCrypto.randomKey();
      final mk = VaultCrypto.randomKey();
      final blob = await VaultCrypto.aesGcmWrap(mk, kek);
      final out = await VaultCrypto.aesGcmUnwrap(blob, kek);
      expect(out, equals(mk));
    });

    test('AES-GCM unwrap returns null with the wrong key', () async {
      final kek = VaultCrypto.randomKey();
      final wrongKek = VaultCrypto.randomKey();
      final mk = VaultCrypto.randomKey();
      final blob = await VaultCrypto.aesGcmWrap(mk, kek);
      expect(await VaultCrypto.aesGcmUnwrap(blob, wrongKek), isNull);
    });

    test('AES-GCM unwrap returns null on tampered ciphertext', () async {
      final kek = VaultCrypto.randomKey();
      final mk = VaultCrypto.randomKey();
      final blob = await VaultCrypto.aesGcmWrap(mk, kek);
      blob[blob.length - 1] ^= 0xFF; // flip a MAC byte
      expect(await VaultCrypto.aesGcmUnwrap(blob, kek), isNull);
    });

    test('argon2id is deterministic for the same inputs', () async {
      final salt = VaultCrypto.randomBytes(VaultCrypto.saltLength);
      final pepper = VaultCrypto.randomBytes(32);
      final a = await VaultCrypto.argon2id('correct horse', salt, pepper);
      final b = await VaultCrypto.argon2id('correct horse', salt, pepper);
      expect(a, equals(b));
      expect(a.length, VaultCrypto.keyLength);
    });

    test('argon2id changes with salt, password, and pepper', () async {
      final salt = VaultCrypto.randomBytes(VaultCrypto.saltLength);
      final salt2 = VaultCrypto.randomBytes(VaultCrypto.saltLength);
      final pepper = VaultCrypto.randomBytes(32);
      final pepper2 = VaultCrypto.randomBytes(32);
      final base = await VaultCrypto.argon2id('pw', salt, pepper);
      expect(await VaultCrypto.argon2id('pw', salt2, pepper),
          isNot(equals(base)));
      expect(await VaultCrypto.argon2id('other', salt, pepper),
          isNot(equals(base)));
      expect(await VaultCrypto.argon2id('pw', salt, pepper2),
          isNot(equals(base)));
    });

    test('full key hierarchy: only right password+bio unwraps the MK',
        () async {
      final pepper = VaultCrypto.randomBytes(32);
      final bio = VaultCrypto.randomBytes(32);
      final salt = VaultCrypto.randomBytes(VaultCrypto.saltLength);

      final pwKey = await VaultCrypto.argon2id('space-A', salt, pepper);
      final kek = await VaultCrypto.hkdf(pwKey, bio);
      final mk = VaultCrypto.randomKey();
      final wrapped = await VaultCrypto.aesGcmWrap(mk, kek);

      // Right password + right bio -> recovers MK.
      final pwKey2 = await VaultCrypto.argon2id('space-A', salt, pepper);
      final kek2 = await VaultCrypto.hkdf(pwKey2, bio);
      expect(await VaultCrypto.aesGcmUnwrap(wrapped, kek2), equals(mk));

      // Right password + WRONG bio -> fails (this is the 2FA property).
      final wrongBio = VaultCrypto.randomBytes(32);
      final kekWrongBio = await VaultCrypto.hkdf(pwKey2, wrongBio);
      expect(await VaultCrypto.aesGcmUnwrap(wrapped, kekWrongBio), isNull);
    });
  });
}
