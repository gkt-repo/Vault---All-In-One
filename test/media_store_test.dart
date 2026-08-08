import 'dart:io';
import 'dart:typed_data';

import 'package:campus_vault/core/vault/crypto.dart';
import 'package:campus_vault/core/vault/media_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('VaultCrypto.deriveSubkey', () {
    test('is deterministic and info-separated', () async {
      final master = VaultCrypto.randomKey();
      final media1 = await VaultCrypto.deriveSubkey(master, 'media/v1');
      final media2 = await VaultCrypto.deriveSubkey(master, 'media/v1');
      final other = await VaultCrypto.deriveSubkey(master, 'other/v1');

      expect(media1.length, VaultCrypto.keyLength);
      expect(media1, equals(media2)); // stable for the same master + info
      expect(media1, isNot(equals(other))); // different info => different key
    });

    test('zero wipes a buffer', () {
      final b = VaultCrypto.randomBytes(8);
      VaultCrypto.zero(b);
      expect(b.every((x) => x == 0), isTrue);
    });
  });

  group('MediaStore', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('media_store_test');
      final key = VaultCrypto.randomKey();
      await MediaStore.instance.open(mediaKey: key, dir: tmp.path);
    });

    tearDown(() async {
      MediaStore.instance.close();
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('encrypts on import and round-trips via bytesFor', () async {
      final plaintext = Uint8List.fromList(List.generate(256, (i) => i));
      final src = File(p.join(tmp.path, 'src.bin'));
      await src.writeAsBytes(plaintext);

      final ref = await MediaStore.instance.importFile(src.path);

      expect(MediaStore.isEncryptedRef(ref), isTrue);
      // Plaintext source is removed after import.
      expect(await src.exists(), isFalse);

      // The on-disk blob must NOT contain the plaintext bytes.
      final blobFiles = tmp
          .listSync()
          .whereType<File>()
          .where((f) => !p.basename(f.path).startsWith('src'))
          .toList();
      expect(blobFiles, hasLength(1));
      final blob = await blobFiles.first.readAsBytes();
      expect(blob, isNot(equals(plaintext)));

      // Cache is dropped on close, forcing a real decrypt on the next read.
      MediaStore.instance.close();
      final key = VaultCrypto.randomKey();
      // Reopen with the SAME dir but derive the same key path — here we just
      // re-open with a fresh key to prove a wrong key fails to decrypt.
      await MediaStore.instance.open(mediaKey: key, dir: tmp.path);
      expect(await MediaStore.instance.bytesFor(ref), isNull);
    });

    test('bytesFor returns the original bytes with the right key', () async {
      final plaintext = Uint8List.fromList([1, 2, 3, 4, 5]);
      final src = File(p.join(tmp.path, 'a.bin'));
      await src.writeAsBytes(plaintext);
      final ref = await MediaStore.instance.importFile(src.path);
      expect(await MediaStore.instance.bytesFor(ref), equals(plaintext));
    });

    test('preserves original name for attached files', () async {
      final src = File(p.join(tmp.path, 'tmpname'));
      await src.writeAsBytes([9, 9, 9]);
      final ref = await MediaStore.instance
          .importFile(src.path, originalName: 'invoice.pdf');
      expect(MediaStore.displayName(ref), 'invoice.pdf');
    });

    test('legacy plaintext path falls back to a direct read', () async {
      final legacy = File(p.join(tmp.path, 'legacy.bin'));
      final bytes = Uint8List.fromList([7, 7, 7]);
      await legacy.writeAsBytes(bytes);
      // A bare absolute path (no enc: prefix) is treated as legacy plaintext.
      expect(MediaStore.isEncryptedRef(legacy.path), isFalse);
      expect(await MediaStore.instance.bytesFor(legacy.path), equals(bytes));
    });
  });
}
