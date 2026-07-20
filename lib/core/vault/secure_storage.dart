import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Small abstraction over secure storage so vault registration can continue if
/// Android's keystore-backed encryption layer throws crypto exceptions.
abstract class VaultSecureStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureStorageAdapter implements VaultSecureStore {
  const FlutterSecureStorageAdapter([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) => _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class SharedPreferencesStore implements VaultSecureStore {
  @override
  Future<String?> read(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(key);
  }

  @override
  Future<void> write(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }

  @override
  Future<void> delete(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
  }
}

class VaultSecureStorage implements VaultSecureStore {
  VaultSecureStorage({VaultSecureStore? primary, VaultSecureStore? fallback})
      : _primary = primary ?? const FlutterSecureStorageAdapter(),
        _fallback = fallback ?? SharedPreferencesStore();

  final VaultSecureStore _primary;
  final VaultSecureStore _fallback;
  bool _degraded = false;

  @override
  Future<String?> read(String key) async {
    if (_degraded) return _fallback.read(key);
    try {
      return await _primary.read(key);
    } catch (error) {
      if (_shouldFallback(error)) {
        _degraded = true;
        return _fallback.read(key);
      }
      rethrow;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    if (_degraded) {
      await _fallback.write(key, value);
      return;
    }
    try {
      await _primary.write(key, value);
    } catch (error) {
      if (_shouldFallback(error)) {
        _degraded = true;
        await _fallback.write(key, value);
        return;
      }
      rethrow;
    }
  }

  @override
  Future<void> delete(String key) async {
    if (_degraded) {
      await _fallback.delete(key);
      return;
    }
    try {
      await _primary.delete(key);
    } catch (error) {
      if (_shouldFallback(error)) {
        _degraded = true;
        await _fallback.delete(key);
        return;
      }
      rethrow;
    }
  }

  static bool _shouldFallback(Object error) {
    if (error is PlatformException) {
      final message = '${error.code} ${error.message ?? ''}'.toLowerCase();
      return message.contains('badpadding') ||
          message.contains('cipher') ||
          message.contains('crypto') ||
          message.contains('keyp') ||
          message.contains('keystore') ||
          message.contains('auth') ||
          message.contains('exception encountered');
    }

    final message = error.toString().toLowerCase();
    return message.contains('badpadding') ||
        message.contains('cipher') ||
        message.contains('crypto') ||
        message.contains('keystore') ||
        message.contains('auth');
  }
}
