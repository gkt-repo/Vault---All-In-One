import 'package:campus_vault/core/vault/crypto.dart';
import 'package:campus_vault/core/vault/pin_lock.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory [PinPrefStore] so the lock's verify/lockout logic is exercisable
/// in a plain VM test, without a real encrypted database.
class _MapStore implements PinPrefStore {
  final Map<String, String> _m = {};
  @override
  Future<String?> get(String key) async => _m[key];
  @override
  Future<void> set(String key, String value) async => _m[key] = value;
  @override
  Future<void> remove(String key) async => _m.remove(key);
}

void main() {
  group('VaultCrypto helpers', () {
    test('constantTimeEquals matches value equality', () {
      expect(VaultCrypto.constantTimeEquals([1, 2, 3], [1, 2, 3]), isTrue);
      expect(VaultCrypto.constantTimeEquals([1, 2, 3], [1, 2, 4]), isFalse);
      expect(VaultCrypto.constantTimeEquals([1, 2], [1, 2, 3]), isFalse);
    });

    test('toHex/fromHex round-trip', () {
      final bytes = VaultCrypto.randomBytes(20);
      expect(VaultCrypto.fromHex(VaultCrypto.toHex(bytes)), equals(bytes));
    });
  });

  group('PinLock.lockDuration', () {
    test('is free for the first attempts, then escalates and caps', () {
      // No penalty while within the free window.
      for (var f = 1; f <= PinLock.freeAttempts; f++) {
        expect(PinLock.lockDuration(f), Duration.zero);
      }
      // Escalates after the free window.
      expect(PinLock.lockDuration(PinLock.freeAttempts + 1),
          const Duration(seconds: 30));
      expect(PinLock.lockDuration(PinLock.freeAttempts + 2),
          const Duration(minutes: 1));
      // Monotonic non-decreasing and capped.
      Duration prev = Duration.zero;
      for (var f = PinLock.freeAttempts + 1; f < 50; f++) {
        final d = PinLock.lockDuration(f);
        expect(d >= prev, isTrue);
        prev = d;
      }
      expect(PinLock.lockDuration(1000), const Duration(minutes: 15));
    });
  });

  group('PinLock', () {
    late _MapStore store;

    setUp(() {
      final pepper = VaultCrypto.randomBytes(VaultCrypto.keyLength);
      store = _MapStore();
      PinLock.instance.open(pepper, store: store);
    });

    tearDown(() => PinLock.instance.close());

    test('starts unset; setPin then verify succeeds', () async {
      expect(await PinLock.instance.isSet(), isFalse);
      await PinLock.instance.setPin('2468');
      expect(await PinLock.instance.isSet(), isTrue);
      final r = await PinLock.instance.verify('2468');
      expect(r.status, PinStatus.ok);
    });

    test('stores no plaintext PIN, only a salted hash', () async {
      await PinLock.instance.setPin('2468');
      expect(store._m.values.any((v) => v.contains('2468')), isFalse);
      expect(store._m.containsKey('pin.hash'), isTrue);
      expect(store._m.containsKey('pin.salt'), isTrue);
    });

    test('a fresh salt makes the hash differ for the same PIN', () async {
      await PinLock.instance.setPin('1111');
      final hash1 = store._m['pin.hash'];
      await PinLock.instance.setPin('1111');
      final hash2 = store._m['pin.hash'];
      expect(hash1, isNot(equals(hash2)));
    });

    test('wrong PIN returns wrong within the free window', () async {
      await PinLock.instance.setPin('2468');
      final r = await PinLock.instance.verify('0000');
      expect(r.status, PinStatus.wrong);
    });

    test('verify on an unset lock reports notSet', () async {
      expect((await PinLock.instance.verify('1234')).status, PinStatus.notSet);
    });

    test('locks out after the free attempts and blocks even a correct PIN',
        () async {
      await PinLock.instance.setPin('2468');
      final now = DateTime(2026, 1, 1, 12);
      // Exhaust the free attempts; the (freeAttempts+1)th failure locks out.
      for (var i = 0; i < PinLock.freeAttempts; i++) {
        expect((await PinLock.instance.verify('0000', now: now)).status,
            PinStatus.wrong);
      }
      final locked = await PinLock.instance.verify('0000', now: now);
      expect(locked.status, PinStatus.lockedOut);
      expect(locked.retryAfter, greaterThan(Duration.zero));

      // Even the correct PIN is refused while the lockout window is open.
      final duringLock = await PinLock.instance.verify('2468', now: now);
      expect(duringLock.status, PinStatus.lockedOut);

      // After the window elapses, the correct PIN works and clears the state.
      final after = now.add(const Duration(hours: 1));
      expect((await PinLock.instance.verify('2468', now: after)).status,
          PinStatus.ok);
      expect(store._m.containsKey('pin.lockUntil'), isFalse);
      expect(store._m.containsKey('pin.fails'), isFalse);
    });

    test('lockout state persists across a close/open (app relaunch)', () async {
      await PinLock.instance.setPin('2468');
      final now = DateTime(2026, 1, 1, 12);
      for (var i = 0; i <= PinLock.freeAttempts; i++) {
        await PinLock.instance.verify('0000', now: now);
      }
      // Simulate an app kill + relaunch: reopen against the same store.
      PinLock.instance.close();
      PinLock.instance
          .open(VaultCrypto.randomBytes(VaultCrypto.keyLength), store: store);
      final r = await PinLock.instance.verify('2468', now: now);
      expect(r.status, PinStatus.lockedOut);
    });

    test('disable removes the PIN and attempt state', () async {
      await PinLock.instance.setPin('2468');
      await PinLock.instance.disable();
      expect(await PinLock.instance.isSet(), isFalse);
      expect(store._m, isEmpty);
    });
  });
}
