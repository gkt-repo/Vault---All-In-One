import 'dart:io';
import 'dart:typed_data';

import 'package:campus_vault/core/vault/crypto.dart';
import 'package:campus_vault/core/vault/media_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Exercises the MediaStore capabilities that back Phase 3's backup (media
/// export/restore) and document viewer (temp handoff + purge). The BackupService
/// container itself needs sqflite + path_provider, so it is verified on device
/// rather than in the plain-VM test harness.
void main() {
  group('MediaStore backup round-trip', () {
    test('exportAll + restoreBlob rebuilds blobs under a new key', () async {
      final srcDir = await Directory.systemTemp.createTemp('mstore_src');
      final dstDir = await Directory.systemTemp.createTemp('mstore_dst');
      addTearDown(() async {
        MediaStore.instance.close();
        if (await srcDir.exists()) await srcDir.delete(recursive: true);
        if (await dstDir.exists()) await dstDir.delete(recursive: true);
      });

      // Space A: import two files, then export every blob as plaintext.
      await MediaStore.instance
          .open(mediaKey: VaultCrypto.randomKey(), dir: srcDir.path);
      final a = Uint8List.fromList(List.generate(300, (i) => i % 256));
      final b = Uint8List.fromList([10, 20, 30, 40]);
      final fa = File(p.join(srcDir.path, 'a.bin'))..writeAsBytesSync(a);
      final fb = File(p.join(srcDir.path, 'b.bin'))..writeAsBytesSync(b);
      final refA = await MediaStore.instance.importFile(fa.path);
      final refB = await MediaStore.instance.importFile(fb.path);
      final exported = await MediaStore.instance.exportAll();
      expect(exported, hasLength(2));

      // Space B: a different key + dir. Restore the exported blobs by token.
      MediaStore.instance.close();
      await MediaStore.instance
          .open(mediaKey: VaultCrypto.randomKey(), dir: dstDir.path);
      for (final e in exported.entries) {
        await MediaStore.instance.restoreBlob(e.key, e.value);
      }

      // The original references now resolve to the original plaintext in B.
      expect(await MediaStore.instance.bytesFor(refA), equals(a));
      expect(await MediaStore.instance.bytesFor(refB), equals(b));
      // Tokens survive the round-trip so DB references stay valid.
      expect(exported.keys, contains(MediaStore.tokenOf(refA)));
    });
  });

  group('MediaStore document handoff', () {
    test('openTemp writes a plaintext copy that close() purges', () async {
      final dir = await Directory.systemTemp.createTemp('mstore_handoff');
      final handoff = await Directory.systemTemp.createTemp('mstore_tmp');
      addTearDown(() async {
        MediaStore.instance.close();
        for (final d in [dir, handoff]) {
          if (await d.exists()) await d.delete(recursive: true);
        }
      });

      await MediaStore.instance
          .open(mediaKey: VaultCrypto.randomKey(), dir: dir.path);
      final src = File(p.join(dir.path, 'orig'))..writeAsBytesSync([1, 2, 3]);
      final ref = await MediaStore.instance
          .importFile(src.path, originalName: 'report.pdf');

      final temp =
          await MediaStore.instance.openTemp(ref, tempDir: handoff.path);
      expect(temp, isNotNull);
      expect(temp!.existsSync(), isTrue);
      expect(p.basename(temp.path), 'report.pdf');
      expect(temp.readAsBytesSync(), equals([1, 2, 3]));

      // Locking / backgrounding must wipe the decrypted handoff copy.
      MediaStore.instance.close();
      expect(temp.existsSync(), isFalse);
    });
  });

  group('VaultCrypto backup key schedule', () {
    test('argon2idWithParams is portable (empty pepper) and deterministic',
        () async {
      final salt = VaultCrypto.randomBytes(VaultCrypto.saltLength);
      final k1 = await VaultCrypto.argon2idWithParams('pw', salt, const [],
          memoryKib: 8 * 1024, iterations: 2, parallelism: 1);
      final k2 = await VaultCrypto.argon2idWithParams('pw', salt, const [],
          memoryKib: 8 * 1024, iterations: 2, parallelism: 1);
      final wrong = await VaultCrypto.argon2idWithParams('nope', salt, const [],
          memoryKib: 8 * 1024, iterations: 2, parallelism: 1);
      expect(k1, equals(k2)); // no device pepper => reproducible on any device
      expect(k1, isNot(equals(wrong)));
    });
  });
}
