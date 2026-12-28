import 'dart:io';

import 'package:flutter/foundation.dart';

import '../db/app_database.dart';
import 'media_store.dart';
import 'pin_lock.dart';

/// Observable state of the currently-unlocked space.
///
/// Widgets watch this to decide whether to show the auth gate or the app. The
/// vault manager calls [onUnlocked] after opening a space, and [lock] tears the
/// session down (closes the DB, zeroes the key, deletes a throwaway guest DB).
class VaultSession extends ChangeNotifier {
  int? _slotIndex;
  bool _isGuest = false;
  bool _autoUnlockEnabled = false;
  String? _guestDbPath;
  String? _guestMediaDir;
  Uint8List? _masterKey;

  /// True while a space (real or guest) is open.
  bool get isUnlocked => AppDatabase.instance.isOpen;

  /// True when the open space is the throwaway guest space.
  bool get isGuest => _isGuest;

  /// True when the open real space is configured for auto-unlock (no startup
  /// authentication). Always false when locked or in a guest space.
  bool get autoUnlockEnabled =>
      !_isGuest && _slotIndex != null && _autoUnlockEnabled;

  /// True when leaving the app in the background should lock the session.
  /// Guest spaces and spaces requiring startup authentication always lock;
  /// real spaces with auto-unlock enabled stay open so navigation and screen
  /// state are preserved across app switches.
  bool get shouldLockOnBackground => _isGuest || !autoUnlockEnabled;

  /// Slot index of the open real space, or null for guest / locked.
  int? get slotIndex => _slotIndex;

  /// The live master key of the open space, or null when locked. Used by
  /// space management (re-wrapping the key on a password change) — never
  /// persisted or copied out of the session.
  Uint8List? get masterKey => _masterKey;

  /// Called by the vault manager once a space DB has been opened.
  void onUnlocked({
    int? slotIndex,
    required bool isGuest,
    String? guestDbPath,
    String? guestMediaDir,
    required Uint8List masterKey,
    bool autoUnlockEnabled = false,
  }) {
    _slotIndex = slotIndex;
    _isGuest = isGuest;
    _autoUnlockEnabled = !isGuest && slotIndex != null && autoUnlockEnabled;
    _guestDbPath = guestDbPath;
    _guestMediaDir = guestMediaDir;
    _masterKey = masterKey;
    notifyListeners();
  }

  /// Sync whether the active real space has auto-unlock enabled without
  /// firing [notifyListeners] (avoiding extra rebuilds or backup runs).
  void setAutoUnlockEnabled(bool enabled) {
    _autoUnlockEnabled = !_isGuest && _slotIndex != null && enabled;
  }

  /// Lock the current space: close the DB, wipe the in-memory key, and — if this
  /// was the guest space — delete its throwaway database file.
  Future<void> lock() async {
    await AppDatabase.instance.close();
    // Zeroes the media key and drops the decrypted-bytes cache.
    MediaStore.instance.close();
    // Zeroes the master-key-derived PIN-verifier secret.
    PinLock.instance.close();

    final mk = _masterKey;
    if (mk != null) {
      for (var i = 0; i < mk.length; i++) {
        mk[i] = 0;
      }
    }
    _masterKey = null;

    if (_isGuest) {
      if (_guestDbPath != null) await _deleteQuietly(_guestDbPath!);
      if (_guestMediaDir != null) await MediaStore.deleteDir(_guestMediaDir!);
    }

    _slotIndex = null;
    _isGuest = false;
    _autoUnlockEnabled = false;
    _guestDbPath = null;
    _guestMediaDir = null;
    notifyListeners();
  }

  Future<void> _deleteQuietly(String path) async {
    for (final suffix in const ['', '-journal', '-wal', '-shm']) {
      try {
        final f = File('$path$suffix');
        if (await f.exists()) await f.delete();
      } catch (_) {
        // best effort
      }
    }
  }
}
