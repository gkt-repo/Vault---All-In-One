import 'dart:convert';

import 'package:campus_vault/core/backup/cloud_backup_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'silent authentication restores the account without interactive login',
    () async {
      final calls = <String>[];
      const channel = MethodChannel('plugins.flutter.io/google_sign_in');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'signInSilently') {
              return {'id': 'google', 'email': 'test@example.com'};
            }
            if (call.method == 'signIn') {
              fail('Background restore must never open interactive sign-in');
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      expect(CloudBackupService.currentAccount, isNull);
      expect((await CloudBackupService.restoreSignIn())?.id, 'google');
      expect(calls, contains('signInSilently'));
      expect((await CloudBackupService.restoreSignIn())?.id, 'google');
      expect(calls.where((c) => c == 'signInSilently'), hasLength(1));
      await CloudBackupService.signOut();
    },
  );

  test(
    'successful upload retains five backups for its own vault across pages',
    () async {
      final deleted = <String>[];
      final queries = <String?>[];
      final client = MockClient((request) async {
        if (request.method == 'POST') {
          expect(request.body, contains('vault-a'));
          return http.Response(
            jsonEncode({'id': 'new-backup'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'DELETE') {
          deleted.add(request.url.pathSegments.last);
          return http.Response('', 204);
        }
        queries.add(request.url.queryParameters['q']);
        final secondPage = request.url.queryParameters['pageToken'] == 'page-2';
        return http.Response(
          jsonEncode({
            if (!secondPage) 'nextPageToken': 'page-2',
            'files': [
              for (var i = secondPage ? 4 : 0; i < (secondPage ? 8 : 4); i++)
                {'id': 'backup-$i'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.close);
      final id = await CloudBackupService.uploadToDrive(
        drive.DriveApi(client),
        Uint8List.fromList([1, 2]),
        backupId: 'vault-a',
      );
      expect(id, 'new-backup');
      expect(deleted, ['backup-5', 'backup-6', 'backup-7']);
      expect(queries, hasLength(2));
      expect(
        queries.every(
          (q) =>
              q == "appProperties has { key='backupId' and value='vault-a' }",
        ),
        isTrue,
      );
    },
  );

  test(
    'retention failure does not turn a successful upload into failure',
    () async {
      final client = MockClient(
        (request) async => request.method == 'POST'
            ? http.Response(
                '{"id":"saved"}',
                200,
                headers: {'content-type': 'application/json'},
              )
            : http.Response(
                '{"error":{"message":"offline","code":503}}',
                503,
                headers: {'content-type': 'application/json'},
              ),
      );
      addTearDown(client.close);
      expect(
        await CloudBackupService.uploadToDrive(
          drive.DriveApi(client),
          Uint8List(1),
          backupId: 'vault-a',
        ),
        'saved',
      );
    },
  );

  test('failed upload never prunes existing backups', () async {
    var cleanupCalls = 0;
    final client = MockClient((request) async {
      if (request.method != 'POST') cleanupCalls++;
      return http.Response(
        '{"error":{"message":"offline","code":503}}',
        503,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    await expectLater(
      CloudBackupService.uploadToDrive(
        drive.DriveApi(client),
        Uint8List(1),
        backupId: 'vault-a',
      ),
      throwsA(isA<Exception>()),
    );
    expect(cleanupCalls, 0);
  });
}
