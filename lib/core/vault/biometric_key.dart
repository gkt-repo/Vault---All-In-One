import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// Raised when the fingerprint-bound secret cannot be produced.
class BiometricException implements Exception {
  BiometricException(this.code, [this.message]);

  /// One of: `unavailable`, `cancelled`, `key_invalidated`, or a platform code.
  final String code;
  final String? message;

  /// The biometric key was invalidated (fingerprints re-enrolled) — any spaces
  /// protected by it can no longer be opened.
  bool get isInvalidated => code == 'key_invalidated';

  @override
  String toString() => 'BiometricException($code, $message)';
}

/// Dart wrapper over the native [MethodChannel] that yields the stable,
/// fingerprint-gated secret used as the biometric half of the vault 2FA.
class BiometricKey {
  BiometricKey._();
  static final BiometricKey instance = BiometricKey._();

  static const MethodChannel _channel =
      MethodChannel('campus_vault/biometric_key');

  bool get _supported => !kIsWeb && Platform.isAndroid;

  /// Whether the device can produce the biometric secret (enrolled fingerprint
  /// + strong biometric hardware).
  Future<bool> isAvailable() async {
    if (!_supported) return false;
    try {
      return (await _channel.invokeMethod<bool>('isAvailable')) ?? false;
    } on PlatformException {
      return false;
    }
  }

  /// Prompt for the fingerprint and return the derived 32-byte secret.
  ///
  /// Throws [BiometricException] on cancellation, unavailability, or key
  /// invalidation.
  ///
  /// Pass [recreateOnInvalidation] only from **registration**: if the
  /// underlying keystore key has been permanently invalidated (fingerprints
  /// re-enrolled), the dead key is deleted and regenerated so a fresh space can
  /// still be created. Login/changePassword leave it false so an invalidated
  /// key surfaces as `key_invalidated` rather than minting a new key that can
  /// never open the existing spaces.
  Future<Uint8List> getBioSecret({bool recreateOnInvalidation = false}) async {
    if (!_supported) {
      throw BiometricException('unavailable', 'biometrics require Android');
    }
    try {
      final bytes = await _channel.invokeMethod<Uint8List>(
        'getBioSecret',
        {'recreateOnInvalidation': recreateOnInvalidation},
      );
      if (bytes == null || bytes.isEmpty) {
        throw BiometricException('unavailable', 'no secret returned');
      }
      // The platform channel hands back a Uint8List that is a *view* over the
      // (unmodifiable) incoming message buffer. The vault later wipes this
      // secret in place via VaultCrypto.zero(), which would throw
      // "Unsupported operation: Cannot modify an unmodifiable list" on that
      // view. Return an owned, modifiable copy so it can be zeroed.
      return Uint8List.fromList(bytes);
    } on PlatformException catch (e) {
      throw BiometricException(e.code, e.message);
    }
  }
}
