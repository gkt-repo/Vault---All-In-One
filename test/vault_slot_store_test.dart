import 'dart:io';

import 'package:campus_vault/core/vault/crypto.dart';
import 'package:campus_vault/core/vault/slot_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tmp;
  late SlotStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('vault_slots_test');
    store = SlotStore(file: File(p.join(tmp.path, SlotStore.fileName)));
    await store.ensureInitialized();
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('initialises to the exact fixed size', () async {
    expect(await store.file.length(),
        SlotStore.slotCount * SlotStore.slotBytes);
  });

  test('write then read a slot round-trips and leaves others intact',
      () async {
    final before = await store.readSlot(3);
    final salt = VaultCrypto.randomBytes(SlotStore.saltBytes);
    final wrapped = VaultCrypto.randomBytes(SlotStore.wrappedBytes);
    final record = SlotStore.packSlot(salt, wrapped);

    await store.writeSlot(5, record);

    expect(await store.readSlot(5), equals(record));
    expect(SlotStore.saltOf(await store.readSlot(5)), equals(salt));
    expect(SlotStore.wrappedOf(await store.readSlot(5)), equals(wrapped));
    // Slot 3 must be untouched by writing slot 5.
    expect(await store.readSlot(3), equals(before));
  });

  test('pickWritableSlot avoids occupied slots and returns null when full',
      () async {
    final all = {for (var i = 0; i < SlotStore.slotCount; i++) i};
    expect(store.pickWritableSlot(all), isNull);

    final occupied = {0, 1, 2, 3, 4, 5, 6, 7, 8};
    final pick = store.pickWritableSlot(occupied);
    expect(pick, 9);
  });

  test('packSlot rejects wrong-sized inputs', () {
    expect(
      () => SlotStore.packSlot(
          VaultCrypto.randomBytes(1), VaultCrypto.randomBytes(SlotStore.wrappedBytes)),
      throwsArgumentError,
    );
  });

  test('ensureInitialized does not clobber an existing valid file', () async {
    final salt = VaultCrypto.randomBytes(SlotStore.saltBytes);
    final wrapped = VaultCrypto.randomBytes(SlotStore.wrappedBytes);
    final record = SlotStore.packSlot(salt, wrapped);
    await store.writeSlot(2, record);

    // Re-open over the same file; contents must survive.
    final reopened = SlotStore(file: store.file);
    await reopened.ensureInitialized();
    expect(await reopened.readSlot(2), equals(record));
  });
}
