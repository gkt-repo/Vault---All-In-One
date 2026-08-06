import 'dart:io';

import '../settings/settings_provider.dart';
import 'backup_service.dart';
import 'cloud_backup_service.dart';

class AutoBackupManager {
  static bool _isRunning = false;

  /// Checks if an auto backup is due and runs it silently if the user is
  /// signed in to Google Drive and has an auto-backup password stored.
  static Future<void> checkAndRun(SettingsProvider settings) async {
    if (_isRunning) return;
    if (!settings.isCloudBackupDue) return;
    if (CloudBackupService.currentAccount == null) return;
    
    final password = await CloudBackupService.getAutoBackupPassword();
    if (password == null || password.isEmpty) return;

    _isRunning = true;
    try {
      final file = await BackupService.export(password);
      await CloudBackupService.upload(await file.readAsBytes());
      settings.lastCloudBackupTime = DateTime.now();
      // Optional: Delete the temp export file
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Fail silently in the background so as not to interrupt the user
    } finally {
      _isRunning = false;
    }
  }
}
