import 'dart:async';
import 'dart:io';

import 'package:campus_vault/core/backup/auto_backup_manager.dart';
import 'package:campus_vault/core/backup/backup_queue.dart';
import 'package:campus_vault/core/settings/settings_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Database db;
  late Directory directory;
  late BackupQueue queue;
  late SettingsProvider settings;
  late File source;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'backup.cloudSchedule': 'daily'});
    settings = await SettingsProvider.create();
    directory = await Directory.systemTemp.createTemp('backup_queue_test');
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await BackupQueue.createSchema(db);
    queue = BackupQueue(db, directory);
    source = File('${directory.path}/source.aio');
    await source.writeAsBytes([1, 2, 3]);
  });

  tearDown(() async {
    await db.close();
    await directory.delete(recursive: true);
    settings.dispose();
  });

  test('one vault backup does not postpone another vault', () async {
    await settings.recordCloudBackup('a', DateTime.now());
    expect(settings.isCloudBackupDueFor('a'), isFalse);
    expect(settings.isCloudBackupDueFor('b'), isTrue);
    settings.activateBackupScope('a');
    expect(settings.lastCloudBackupTime, isNotNull);
    settings.activateBackupScope('b');
    expect(settings.lastCloudBackupTime, isNull);
    await queue.stage('a', 'google', source);
    await queue.stage('b', 'google', source);
    final uploaded = <String>[];
    expect(
      await queue.uploadDue(
        settings: settings,
        account: 'google',
        upload: (_, id) async => uploaded.add(id),
      ),
      isTrue,
    );
    expect(uploaded, ['b']);
  });

  test('parallel workers upload a snapshot only once', () async {
    await queue.stage('a', 'google', source);
    final entered = Completer<void>();
    final release = Completer<void>();
    var uploads = 0;
    Future<void> upload(_, String id) async {
      uploads++;
      entered.complete();
      await release.future;
    }

    final first = queue.uploadDue(
      settings: settings,
      account: 'google',
      upload: upload,
    );
    await entered.future;
    await queue.uploadDue(
      settings: settings,
      account: 'google',
      upload: upload,
    );
    expect(uploads, 1);
    release.complete();
    await first;
    await queue.uploadDue(
      settings: settings,
      account: 'google',
      upload: upload,
    );
    expect(uploads, 1);
  });

  test('failed upload remains due and succeeds on retry', () async {
    await queue.stage('a', 'google', source);
    expect(
      await queue.uploadDue(
        settings: settings,
        account: 'google',
        upload: (_, _) async => throw const SocketException('offline'),
      ),
      isFalse,
    );
    expect(settings.lastCloudBackupTimeFor('a'), isNull);
    expect((await db.query('snapshot')).single['leaseOwner'], isNull);
    expect(
      await queue.uploadDue(
        settings: settings,
        account: 'google',
        upload: (_, _) async {},
      ),
      isTrue,
    );
    expect(settings.lastCloudBackupTimeFor('a'), isNotNull);
  });

  test('replacing a snapshot preserves the file currently uploading', () async {
    await queue.stage('a', 'google', source);
    final oldPath = (await db.query('snapshot')).single['path'] as String;
    final entered = Completer<void>();
    final release = Completer<void>();
    final pending = queue.uploadDue(
      settings: settings,
      account: 'google',
      upload: (bytes, _) async {
        expect(bytes, [1, 2, 3]);
        entered.complete();
        await release.future;
      },
    );
    await entered.future;
    await source.writeAsBytes([4, 5]);
    await queue.stage('a', 'google', source);
    expect(await File(oldPath).exists(), isTrue);
    final newPath = (await db.query('snapshot')).single['path'] as String;
    release.complete();
    await pending;
    expect(await File(oldPath).exists(), isFalse);
    expect(await File(newPath).readAsBytes(), [4, 5]);
  });

  test('workers do not upload another Google account snapshots', () async {
    await queue.stage('a', 'google-a', source);
    var uploads = 0;
    await queue.uploadDue(
      settings: settings,
      account: 'google-b',
      upload: (_, _) async {
        uploads++;
      },
    );
    expect(uploads, 0);
    expect(settings.lastCloudBackupTimeFor('a'), isNull);
  });

  test('turning off scheduling stops queued uploads', () async {
    await queue.stage('a', 'google', source);
    settings.cloudBackupSchedule = 'none';
    var uploads = 0;
    await queue.uploadDue(
      settings: settings,
      account: 'google',
      upload: (_, _) async {
        uploads++;
      },
    );
    expect(uploads, 0);
    await queue.clear();
    expect(await db.query('snapshot'), isEmpty);
  });

  test('expired worker lease can be recovered after process death', () async {
    await queue.stage('a', 'google', source);
    await db.update('snapshot', {'leaseOwner': 'dead-worker', 'leaseUntil': 1});
    var uploads = 0;
    await queue.uploadDue(
      settings: settings,
      account: 'google',
      upload: (_, _) async {
        uploads++;
      },
    );
    expect(uploads, 1);
  });

  test(
    'storage failures are contained and release the preparation guard',
    () async {
      var reads = 0;
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            reads++;
            throw PlatformException(code: 'storage_unavailable');
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      await AutoBackupManager.checkAndRun(
        settings,
        scope: 'a',
        isSessionCurrent: () => true,
      );
      await AutoBackupManager.checkAndRun(
        settings,
        scope: 'a',
        isSessionCurrent: () => true,
      );
      expect(reads, 2);
    },
  );

  test('preparation guard is acquired before reading secure storage', () async {
    var reads = 0;
    final waiting = Completer<String?>();
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) {
          reads++;
          return waiting.future;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    final first = AutoBackupManager.checkAndRun(
      settings,
      scope: 'a',
      isSessionCurrent: () => true,
    );
    final second = AutoBackupManager.checkAndRun(
      settings,
      scope: 'a',
      isSessionCurrent: () => true,
    );
    await second;
    waiting.complete(null);
    await first;
    expect(reads, 1);
  });
}
