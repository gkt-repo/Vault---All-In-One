import 'dart:io';
import 'dart:typed_data';

import 'package:campus_vault/core/vault/crypto.dart';
import 'package:campus_vault/core/vault/legacy_media_migration.dart';
import 'package:campus_vault/core/vault/media_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('LegacyMediaMigration.migrateRef', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('legacy_media_test');
      await MediaStore.instance
          .open(mediaKey: VaultCrypto.randomKey(), dir: p.join(tmp.path, 'media'));
    });

    tearDown(() async {
      MediaStore.instance.close();
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('re-encrypts a bare plaintext path and secure-deletes the original',
        () async {
      final plaintext = Uint8List.fromList(List.generate(300, (i) => i % 256));
      final legacy = File(p.join(tmp.path, 'old_photo.jpg'));
      await legacy.writeAsBytes(plaintext);

      final newRef = await LegacyMediaMigration.migrateRef(legacy.path);

      expect(newRef, isNotNull);
      expect(MediaStore.isEncryptedRef(newRef!), isTrue);
      // Original plaintext file is gone.
      expect(await legacy.exists(), isFalse);
      // The new reference decrypts back to the original bytes.
      expect(await MediaStore.instance.bytesFor(newRef), equals(plaintext));
      // Original filename is preserved on the reference.
      expect(MediaStore.displayName(newRef), 'old_photo.jpg');
    });

    test('leaves an already-encrypted ref untouched', () async {
      const ref = 'enc:deadbeef::x.png';
      expect(await LegacyMediaMigration.migrateRef(ref), equals(ref));
    });

    test('returns null for a dangling path to a missing file', () async {
      final missing = p.join(tmp.path, 'does_not_exist.bin');
      expect(await LegacyMediaMigration.migrateRef(missing), isNull);
    });
  });
}
