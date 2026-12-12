import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:workmanager/workmanager.dart';

import '../db/app_database.dart';
import '../settings/settings_provider.dart';
import '../utils/ids.dart';
import 'backup_queue.dart';
import 'backup_service.dart';
import 'cloud_backup_service.dart';

@pragma('vm:entry-point')
void backupCallbackDispatcher() {
  Workmanager().executeTask((task, _) async {
    if (task != AutoBackupManager.taskName) return true;
    try {
      return await AutoBackupManager.uploadPending(
        await SettingsProvider.create(),
      );
    } catch (e) {
      debugPrint('Background backup failed: $e');
      return false;
    }
  });
}

class AutoBackupManager {
  static const taskName = 'campus_vault.backup';
  static bool _isRunning = false;
  static bool _initialized = false;
  static final _backupIds = Expando<Future<String>>();

  static Future<String> backupId() async {
    final db = await AppDatabase.instance.database;
    return _backupIds[db] ??= _loadBackupId(db);
  }

  static Future<String> _loadBackupId(Database db) async {
    const key = 'cloud_backup_id';
    // Use the captured connection throughout, including across await points.
    return db.transaction((txn) async {
      final rows = await txn.query(
        'space_pref',
        where: 'key = ?',
        whereArgs: [key],
      );
      if (rows.isNotEmpty) return rows.single['value'] as String;
      final id = newId();
      await txn.insert('space_pref', {'key': key, 'value': id});
      return id;
    });
  }

  static Future<void> configure(SettingsProvider settings) async {
    try {
      if (!kIsWeb && Platform.isAndroid) {
        if (!_initialized) {
          await Workmanager().initialize(backupCallbackDispatcher);
          _initialized = true;
        }
        if (settings.cloudBackupSchedule == 'none') {
          await Workmanager().cancelByUniqueName(taskName);
          await Workmanager().cancelByUniqueName('$taskName.now');
        } else {
          await Workmanager().registerPeriodicTask(
            taskName,
            taskName,
            frequency: const Duration(minutes: 15),
            existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
            constraints: Constraints(networkType: NetworkType.connected),
          );
        }
      }
      if (settings.cloudBackupSchedule == 'none') {
        await (await BackupQueue.open()).clear();
      }
    } catch (e) {
      debugPrint('Could not configure background backups: $e');
    }
  }

  /// Captures an authenticated vault. Workers upload this encrypted snapshot;
  /// they never persist an unlock key or reopen a locked vault.
  static Future<void> checkAndRun(
    SettingsProvider settings, {
    required String scope,
    required bool Function() isSessionCurrent,
    bool force = false,
  }) async {
    if (_isRunning ||
        settings.cloudBackupSchedule == 'none' ||
        (!force && !settings.isCloudBackupDueFor(scope)) ||
        !isSessionCurrent()) {
      return;
    }
    _isRunning = true;
    File? file;
    try {
      final password = await CloudBackupService.getAutoBackupPassword();
      if (password == null || password.isEmpty || !isSessionCurrent()) return;
      final account = await CloudBackupService.restoreSignIn();
      if (account == null || !isSessionCurrent()) return;
      file = await BackupService.export(password);
      if (!isSessionCurrent() || settings.cloudBackupSchedule == 'none') return;
      await (await BackupQueue.open()).stage(scope, account.id, file);
      if (!kIsWeb && Platform.isAndroid) {
        await configure(settings);
        await Workmanager().registerOneOffTask(
          '$taskName.now',
          taskName,
          existingWorkPolicy: ExistingWorkPolicy.keep,
          constraints: Constraints(networkType: NetworkType.connected),
        );
      } else {
        await uploadPending(settings);
      }
    } catch (e) {
      debugPrint('Could not prepare automatic backup: $e');
    } finally {
      if (file != null) {
        try {
          await file.delete();
        } on FileSystemException {
          /* best effort */
        }
      }
      _isRunning = false;
    }
  }

  static Future<bool> uploadPending(SettingsProvider settings) async {
    await settings.reload();
    if (settings.cloudBackupSchedule == 'none') return true;
    final account = await CloudBackupService.restoreSignIn();
    if (account == null) return false;
    return (await BackupQueue.open()).uploadDue(
      settings: settings,
      account: account.id,
      upload: (bytes, id) async {
        if (CloudBackupService.currentAccount?.id != account.id) {
          throw CloudBackupException('Google account changed');
        }
        await CloudBackupService.upload(bytes, backupId: id);
      },
    );
  }
}
