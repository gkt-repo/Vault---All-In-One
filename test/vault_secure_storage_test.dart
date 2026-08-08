import 'package:campus_vault/core/vault/secure_storage.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _CryptoThrowingStore implements VaultSecureStore {
  @override
  Future<String?> read(String key) async {
    throw PlatformException(
      code: 'read',
      message: 'java.crypto.BadPaddingException: error:1e000065',
    );
  }

  @override
  Future<void> write(String key, String value) async {
    throw PlatformException(
      code: 'write',
      message: 'java.crypto.BadPaddingException: error:1e000065',
    );
  }

  @override
  Future<void> delete(String key) async {}
}

class _GenericThrowingStore implements VaultSecureStore {
  @override
  Future<String?> read(String key) async {
    throw PlatformException(
      code: 'read',
      message: 'native storage unavailable',
    );
  }

  @override
  Future<void> write(String key, String value) async {
    throw PlatformException(
      code: 'write',
      message: 'native storage unavailable',
    );
  }

  @override
  Future<void> delete(String key) async {}
}

class _MapStore implements VaultSecureStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  group('VaultSecureStorage', () {
    test('falls back when secure storage encryption fails', () async {
      final fallback = _MapStore();
      final storage = VaultSecureStorage(
        primary: _CryptoThrowingStore(),
        fallback: fallback,
      );

      await storage.write('pepper', 'abc123');

      expect(await storage.read('pepper'), 'abc123');
    });

    test('rethrows non-crypto errors', () async {
      final storage = VaultSecureStorage(
        primary: _GenericThrowingStore(),
        fallback: _MapStore(),
      );

      await expectLater(
        storage.read('pepper'),
        throwsA(isA<PlatformException>()),
      );
    });
  });
}
