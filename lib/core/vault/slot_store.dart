import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'crypto.dart';

/// Fixed-size, count-hiding store of vault "slots".
///
/// The file [fileName] holds exactly [slotCount] records of [slotBytes] bytes
/// each, and is initialised to uniform random bytes. A *real* slot stores
///
///     [ salt (16) | wrapped-master-key (60) ]
///
/// where the wrapped key is an AES-GCM `nonce|ciphertext|mac`. Because salt,
/// ciphertext and MAC are all indistinguishable from random, an *empty* slot
/// (still random) cannot be told apart from a real one by anyone inspecting
/// the raw file — this is what hides how many spaces exist.
///
/// The store deliberately keeps **no** registry or count inside the file.
/// Whether a slot is occupied is knowledge held elsewhere (the vault manager
/// keeps an occupancy set in the platform keystore), never on disk here.
class SlotStore {
  SlotStore({required this.file});

  /// Number of slots (== max number of spaces).
  static const int slotCount = 10;

  /// Salt bytes at the front of a real slot.
  static const int saltBytes = VaultCrypto.saltLength; // 16

  /// Wrapped master key length: GCM nonce(12) + ciphertext(32) + mac(16).
  static const int wrappedBytes = 12 + VaultCrypto.keyLength + 16; // 60

  /// Total size of one slot record.
  static const int slotBytes = saltBytes + wrappedBytes; // 76

  static const String fileName = 'vault.slots';

  final File file;

  static final Random _rng = Random.secure();

  /// Resolve the slots file in the app-support directory and ensure it exists,
  /// filled with random bytes on first run.
  static Future<SlotStore> open() async {
    final dir = await getApplicationSupportDirectory();
    final store = SlotStore(file: File(p.join(dir.path, fileName)));
    await store.ensureInitialized();
    return store;
  }

  /// Create the file full of random bytes if it does not already exist, or if
  /// it is the wrong size (e.g. from an aborted first run).
  Future<void> ensureInitialized() async {
    if (await file.exists() && await file.length() == slotCount * slotBytes) {
      return;
    }
    await file.parent.create(recursive: true);
    final bytes = Uint8List(slotCount * slotBytes);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = _rng.nextInt(256);
    }
    await file.writeAsBytes(bytes, flush: true);
  }

  /// Raw bytes of slot [i] (length [slotBytes]). The whole file is only
  /// [slotCount] * [slotBytes] bytes, so we just read it entirely.
  Future<Uint8List> readSlot(int i) async {
    _checkIndex(i);
    final all = await file.readAsBytes();
    return Uint8List.sublistView(all, i * slotBytes, (i + 1) * slotBytes);
  }

  /// Overwrite slot [i] with [bytes] (must be exactly [slotBytes]), leaving all
  /// other slots byte-for-byte unchanged.
  Future<void> writeSlot(int i, List<int> bytes) async {
    _checkIndex(i);
    if (bytes.length != slotBytes) {
      throw ArgumentError('slot must be $slotBytes bytes, got ${bytes.length}');
    }
    final all = Uint8List.fromList(await file.readAsBytes());
    all.setRange(i * slotBytes, (i + 1) * slotBytes, bytes);
    await file.writeAsBytes(all, flush: true);
  }

  /// Assemble a real slot record from a salt and a wrapped master key.
  static Uint8List packSlot(List<int> salt, List<int> wrappedMasterKey) {
    if (salt.length != saltBytes) {
      throw ArgumentError('salt must be $saltBytes bytes');
    }
    if (wrappedMasterKey.length != wrappedBytes) {
      throw ArgumentError('wrapped key must be $wrappedBytes bytes');
    }
    final out = Uint8List(slotBytes);
    out.setRange(0, saltBytes, salt);
    out.setRange(saltBytes, slotBytes, wrappedMasterKey);
    return out;
  }

  /// The salt portion of a raw slot.
  static Uint8List saltOf(Uint8List slot) =>
      Uint8List.sublistView(slot, 0, saltBytes);

  /// The wrapped-master-key portion of a raw slot.
  static Uint8List wrappedOf(Uint8List slot) =>
      Uint8List.sublistView(slot, saltBytes, slotBytes);

  /// Pick a random slot index not in [occupied], for a new registration.
  /// Returns null when all [slotCount] slots are in use.
  int? pickWritableSlot(Set<int> occupied) {
    final free = <int>[
      for (var i = 0; i < slotCount; i++)
        if (!occupied.contains(i)) i,
    ];
    if (free.isEmpty) return null;
    return free[_rng.nextInt(free.length)];
  }

  void _checkIndex(int i) {
    if (i < 0 || i >= slotCount) {
      throw RangeError.index(i, this, 'slot', null, slotCount);
    }
  }
}
