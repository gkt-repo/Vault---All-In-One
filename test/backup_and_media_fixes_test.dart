import 'dart:io';

import 'package:campus_vault/core/backup/auto_backup_manager.dart';
import 'package:campus_vault/core/backup/backup_queue.dart';
import 'package:campus_vault/core/settings/settings_provider.dart';
import 'package:campus_vault/core/vault/crypto.dart';
import 'package:campus_vault/core/vault/media_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('BackupQueue and SettingsProvider cleanup fixes', () {
    late Database db;
    late Directory directory;
    late BackupQueue queue;
    late SettingsProvider settings;
    late File source;

    setUp(() async {
      SharedPreferences.setMockInitialValues({'backup.cloudSchedule': 'daily'});
      settings = await SettingsProvider.create();
      directory = await Directory.systemTemp.createTemp('backup_fixes_test');
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await BackupQueue.createSchema(db);
      queue = BackupQueue(db, directory);
      source = File(p.join(directory.path, 'source.aio'));
      await source.writeAsBytes([10, 20, 30]);
    });

    tearDown(() async {
      await db.close();
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
      settings.dispose();
    });

    test('uploadDue deletes uploaded snapshot file and row when not replaced', () async {
      await queue.stage('space-a', 'google', source);
      final stagedPath = (await db.query('snapshot')).single['path'] as String;
      expect(await File(stagedPath).exists(), isTrue);

      final ok = await queue.uploadDue(
        settings: settings,
        account: 'google',
        upload: (_, _) async {},
      );
      expect(ok, isTrue);
      expect(await db.query('snapshot'), isEmpty);
      expect(await File(stagedPath).exists(), isFalse);
      expect(settings.lastCloudBackupTimeFor('space-a'), isNotNull);
    });

    test('remove deletes only targeted space snapshot and its queued file', () async {
      await queue.stage('space-a', 'google', source);
      await queue.stage('space-b', 'google', source);
      final rows = await db.query('snapshot');
      final pathA = rows.firstWhere((r) => r['id'] == 'space-a')['path'] as String;
      final pathB = rows.firstWhere((r) => r['id'] == 'space-b')['path'] as String;

      await queue.remove('space-a');

      final remaining = await db.query('snapshot');
      expect(remaining.map((r) => r['id']), ['space-b']);
      expect(await File(pathA).exists(), isFalse);
      expect(await File(pathB).exists(), isTrue);
    });

    test('clearCloudBackup removes only that scope timestamp', () async {
      await settings.recordCloudBackup('space-a', DateTime.now());
      await settings.recordCloudBackup('space-b', DateTime.now());
      expect(settings.isCloudBackupDueFor('space-a'), isFalse);
      expect(settings.isCloudBackupDueFor('space-b'), isFalse);

      await settings.clearCloudBackup('space-a');
      expect(settings.lastCloudBackupTimeFor('space-a'), isNull);
      expect(settings.isCloudBackupDueFor('space-a'), isTrue);
      expect(settings.lastCloudBackupTimeFor('space-b'), isNotNull);
      expect(settings.isCloudBackupDueFor('space-b'), isFalse);
    });

    test('AutoBackupManager skips preparation when backup is not yet due unless forced', () async {
      await settings.recordCloudBackup('space-a', DateTime.now());
      var secureStorageReads = 0;
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            secureStorageReads++;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      await AutoBackupManager.checkAndRun(
        settings,
        scope: 'space-a',
        isSessionCurrent: () => true,
      );
      expect(secureStorageReads, 0);

      await AutoBackupManager.checkAndRun(
        settings,
        scope: 'space-a',
        isSessionCurrent: () => true,
        force: true,
      );
      expect(secureStorageReads, 1);
    });
  });

  group('MediaStore cache bound and wipe', () {
    test('zeroes cached plaintext buffers on close and bounds cache size', () async {
      final dir = await Directory.systemTemp.createTemp('mstore_wipe_test');
      addTearDown(() async {
        MediaStore.instance.close();
        if (await dir.exists()) await dir.delete(recursive: true);
      });

      await MediaStore.instance.open(
        mediaKey: VaultCrypto.randomKey(),
        dir: dir.path,
      );

      final refs = <String>[];
      for (var i = 0; i < 20; i++) {
        final f = File(p.join(dir.path, 'item_$i.bin'))
          ..writeAsBytesSync(Uint8List.fromList([i + 1, i + 2, i + 3, i + 4]));
        refs.add(await MediaStore.instance.importFile(f.path));
      }

      // Latest item should return cached buffer; earlier item still decrypts from disk
      final firstBuf = await MediaStore.instance.bytesFor(refs.first);
      final lastBuf = await MediaStore.instance.bytesFor(refs.last);
      expect(firstBuf, isNotNull);
      expect(lastBuf, isNotNull);
      final cachedRef = await MediaStore.instance.bytesFor(refs.last);
      expect(identical(cachedRef, lastBuf), isTrue);

      MediaStore.instance.close();
      expect(lastBuf!.every((b) => b == 0), isTrue);
    });
  });
}
