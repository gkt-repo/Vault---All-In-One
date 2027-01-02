import 'dart:async';
import 'dart:convert';

import 'package:campus_vault/features/college/college_models.dart';
import 'package:campus_vault/features/college/college_info_screen.dart';
import 'package:campus_vault/features/college/nith_batch_prefetcher.dart';
import 'package:campus_vault/features/college/nith_result_scraper.dart';
import 'package:campus_vault/features/college/result_api_service.dart';
import 'package:campus_vault/features/college/result_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _sampleIndexHtml = '''
<html>
<body>
  <form method="POST" action="result.asp">
    <input type="text" name="RollNumber" size="20" maxlength=12 />
    <input type="hidden" name="CSRFToken" value="{TEST-CSRF-123}">
    <input name="RequestVerificationToken" type="hidden" value="TEST-RVT-456" />
    <input type="submit" value="Submit" name="B1" />
  </form>
</body>
</html>
''';

const String _sampleResultOneSemHtml = '''
<!DOCTYPE html>
<html>
<body>
  <div id="page-wrap">
    <table width="100%">
      <tr>
        <td>
          <p class="formSetting"><b>ROLL NUMBER </b></p>
          <p class="formSetting"> 24BCS001 </p>
        </td>
        <td>
          <p class="formSetting"><b>STUDENT NAME</b></p>
          <p class="formSetting"> TEST STUDENT </p>
        </td>
        <td>
          <p class="formSetting"><b>FATHER NAME </b></p>
          <p class="formSetting"> TEST FATHER </p>
        </td>
      </tr>
    </table>
    <table width="100%">
      <tr class="info">
        <td colspan="6"> Semester : S01 </td>
      </tr>
      <tr class="thcolor">
        <th>#</th>
        <th>Subject </th>
        <th>Subject Code</th>
        <th>Sub Point</th>
        <th>Grade</th>
        <th>Sub GP</th>
      </tr>
      <tr>
        <td>1</td>
        <td>LINEAR ALGEBRA</td>
        <td>MA-111</td>
        <td>3</td>
        <td>B</td>
        <td>24</td>
      </tr>
      <tr>
        <td>2</td>
        <td>PROGRAMMING IN C</td>
        <td>CS-111</td>
        <td>3</td>
        <td>A</td>
        <td>30</td>
      </tr>
    </table>
    <table width="100%">
      <tr>
        <td><p><b>SR</b></p><p>S01</p></td>
        <td><p><b>SGPI</b></p><p>54/6=9.00</p></td>
        <td><p><b>SGPI TOTAL</b></p><p>54</p></td>
        <td><p><b>CGPI</b></p><p>54/6=9.00</p></td>
        <td><p><b>CGPI TOTAL</b></p><p>54</p></td>
      </tr>
    </table>
  </div>
</body>
</html>
''';

const String _sampleResultTwoSemHtml = '''
<!DOCTYPE html>
<html>
<body>
  <div id="page-wrap">
    <table width="100%">
      <tr>
        <td>
          <p class="formSetting"><b>ROLL NUMBER </b></p>
          <p class="formSetting"> 24BCS001 </p>
        </td>
        <td>
          <p class="formSetting"><b>STUDENT NAME</b></p>
          <p class="formSetting"> TEST STUDENT </p>
        </td>
      </tr>
    </table>
    <table width="100%">
      <tr class="info"><td colspan="6"> Semester : S01 </td></tr>
      <tr><th>#</th><th>Subject</th><th>Subject Code</th><th>Sub Point</th><th>Grade</th><th>Sub GP</th></tr>
      <tr><td>1</td><td>LINEAR ALGEBRA</td><td>MA-111</td><td>3</td><td>B</td><td>24</td></tr>
      <tr><td>2</td><td>PROGRAMMING IN C</td><td>CS-111</td><td>3</td><td>A</td><td>30</td></tr>
    </table>
    <table width="100%">
      <tr>
        <td><b>SGPI</b> 54/6=9.00</td>
        <td><b>CGPI</b> 54/6=9.00</td>
      </tr>
    </table>
    <table width="100%">
      <tr class="info"><td colspan="6"> Semester : S02 </td></tr>
      <tr><th>#</th><th>Subject</th><th>Subject Code</th><th>Sub Point</th><th>Grade</th><th>Sub GP</th></tr>
      <tr><td>1</td><td>DATA STRUCTURES</td><td>CS-121</td><td>4</td><td>AB</td><td>36</td></tr>
    </table>
    <table width="100%">
      <tr>
        <td><b>SGPI</b> 36/4=9.00</td>
        <td><b>CGPI</b> 90/10=9.00</td>
      </tr>
    </table>
  </div>
</body>
</html>
''';

CachedStudentResult _cachedOneSemAlphabetical() => const CachedStudentResult(
  rollNo: '24BCS001',
  name: 'TEST STUDENT',
  branch: 'Computer Science & Engineering',
  programme: 'B.Tech',
  batch: '24',
  latestSemester: 1,
  cgpa: 9.0,
  sgpa: 9.0,
  rankings: ResultRanking(branchRank: 3, yearRank: 12),
  semesterResults: [
    SemesterResult(
      semester: 1,
      sgpa: 9.0,
      cgpa: 9.0,
      subjects: [
        // Alphabetically sorted by subjectCode as returned by backend DB.
        SubjectGrade(
          subjectCode: 'CS-111',
          subjectName: 'PROGRAMMING IN C',
          credits: 3,
          grade: 'A',
          gradePoints: 30,
        ),
        SubjectGrade(
          subjectCode: 'MA-111',
          subjectName: 'LINEAR ALGEBRA',
          credits: 3,
          grade: 'B',
          gradePoints: 24,
        ),
      ],
    ),
  ],
);

void main() {
  tearDown(() {
    NithBatchPrefetcher.resetForTesting();
    NithResultScraper.testFetchOverride = null;
    NithResultScraper.testClientFactory = null;
    ResultApiService.testCheckCacheOverride = null;
    ResultApiService.testFetchCachedRollsOverride = null;
    ResultApiService.testSubmitToCacheOverride = null;
    ResultApiService.testRefreshResultOverride = null;
  });

  group('NithResultScraper', () {
    test('parses multi-semester NITH result.asp HTML layout', () {
      final outcome = NithResultScraper.parseResultPage(
        '24bcs001',
        _sampleResultTwoSemHtml,
      );

      expect(outcome.status, NithScrapeStatus.found);
      final res = outcome.result!;
      expect(res.rollNo, '24BCS001');
      expect(res.name, 'TEST STUDENT');
      expect(res.semester, 2);
      expect(res.cgpa, 9.0);
      expect(res.sgpa, 9.0);
      expect(res.pastSemesters, hasLength(2));
      expect(res.pastSemesters[0].subjects, hasLength(2));
      expect(res.pastSemesters[1].subjects.single.subjectCode, 'CS-121');
    });

    test('detects Roll number Problem as notFound', () {
      final outcome = NithResultScraper.parseResultPage(
        '24BCS999',
        '<html><body><p>Roll number Problem</p></body></html>',
      );
      expect(outcome.status, NithScrapeStatus.notFound);
      expect(
        outcome.message,
        'No result found on NITH portal for 24BCS999.',
      );
    });

    test('detects Kindly Check the Roll Number page as notFound', () {
      const invalidRollHtml = '''
<html>
<body bgcolor="#ccccff">
  <p align="center"><b>Kindly&nbsp;Check\n  the Roll Number.</b></p>
  <p align="center">Note: <font color="red">Try Again with Correct Roll Number</font></p>
  <p align="center">Prepared and Maintained by : Computer Centre, NIT Hamirpur.</p>
</body>
</html>
''';
      final outcome = NithResultScraper.parseResultPage(
        '24BCS999',
        invalidRollHtml,
      );
      expect(outcome.status, NithScrapeStatus.notFound);
      expect(outcome.message, NithResultScraper.invalidRollNumberMessage);

      final noteOnly = NithResultScraper.parseResultPage(
        '24BCS999',
        '<html><body><div>Note: Try Again with Correct Roll Number</div></body></html>',
      );
      expect(noteOnly.status, NithScrapeStatus.notFound);
      expect(noteOnly.message, NithResultScraper.invalidRollNumberMessage);

      final inCommentOnly = NithResultScraper.parseResultPage(
        '24BCS001',
        '<!-- Kindly Check the Roll Number. -->$_sampleResultOneSemHtml',
      );
      expect(inCommentOnly.status, NithScrapeStatus.found);
    });

    test('fetchResult preserves Kindly check message across candidate folders', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path.startsWith('/scheme24/')) {
          if (request.method == 'GET') {
            return http.Response(_sampleIndexHtml, 200);
          }
          return http.Response(
            '<html><body><p>Kindly Check the Roll Number.</p>'
            '<p>Note: <font color="red">Try Again with Correct Roll Number</font></p>'
            '</body></html>',
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final outcome = await NithResultScraper.fetchResult(
        '24bcs999',
        '24',
        client: mockClient,
      );

      expect(outcome.status, NithScrapeStatus.notFound);
      expect(outcome.message, NithResultScraper.invalidRollNumberMessage);
    });

    test('fetchResult prefers Kindly check message over generic notFound from earlier folder', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path.startsWith('/scheme24/')) {
          if (request.method == 'GET') {
            return http.Response(_sampleIndexHtml, 200);
          }
          return http.Response('<p>Roll number Problem</p>', 200);
        }
        if (request.url.path.startsWith('/dualdegree24/')) {
          if (request.method == 'GET') {
            return http.Response(_sampleIndexHtml, 200);
          }
          return http.Response('<p>Kindly Check the Roll Number.</p>', 200);
        }
        return http.Response('Not found', 404);
      });

      final outcome = await NithResultScraper.fetchResult(
        '24bcs999',
        '24',
        client: mockClient,
      );

      expect(outcome.status, NithScrapeStatus.notFound);
      expect(outcome.message, NithResultScraper.invalidRollNumberMessage);
    });

    test('fetchResult follows 302 POST redirect to rnf.asp and merges cookies', () async {
      final seenRequests = <String>[];
      String? redirectCookie;
      String? redirectReferer;

      final mockClient = MockClient((request) async {
        seenRequests.add('${request.method} ${request.url.path}');
        if (request.url.path == '/scheme24/studentresult/index.asp' &&
            request.method == 'GET') {
          return http.Response(
            _sampleIndexHtml,
            200,
            headers: {'set-cookie': 'ASPSESSIONID=FIRST; path=/'},
          );
        }
        if (request.url.path == '/scheme24/studentresult/result.asp' &&
            request.method == 'POST') {
          return http.Response(
            '',
            302,
            headers: {
              'location': '../rnf.asp',
              'set-cookie': 'TOKEN=SECOND; path=/; secure',
            },
          );
        }
        if (request.url.path == '/scheme24/rnf.asp' &&
            request.method == 'GET') {
          redirectCookie = request.headers['cookie'];
          redirectReferer = request.headers['referer'];
          return http.Response(
            '<html><body>'
            '<p>Roll number Problem</p>'
            '<h2>Nindly Check the Roll Number.</h2>'
            '<p>Note: Try Again with Correct Roll Number</p>'
            '</body></html>',
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final outcome = await NithResultScraper.fetchResult(
        '24bcs999',
        '24',
        client: mockClient,
      );

      expect(outcome.status, NithScrapeStatus.notFound);
      expect(outcome.message, NithResultScraper.invalidRollNumberMessage);
      expect(seenRequests, [
        'GET /scheme24/studentresult/index.asp',
        'POST /scheme24/studentresult/result.asp',
        'GET /scheme24/rnf.asp',
        'GET /dualdegree24/studentresult/index.asp',
      ]);
      expect(redirectCookie, 'ASPSESSIONID=FIRST; TOKEN=SECOND');
      expect(
        redirectReferer,
        'http://results.nith.ac.in/scheme24/studentresult/result.asp',
      );
    });

    test('fetchResult does not follow off-host POST redirects', () async {
      var followedExternal = false;
      final mockClient = MockClient((request) async {
        if (request.url.host != 'results.nith.ac.in') {
          followedExternal = true;
          return http.Response('unexpected', 200);
        }
        if (request.url.path == '/scheme24/studentresult/index.asp' &&
            request.method == 'GET') {
          return http.Response(_sampleIndexHtml, 200);
        }
        if (request.url.path == '/scheme24/studentresult/result.asp' &&
            request.method == 'POST') {
          return http.Response(
            '',
            302,
            headers: {'location': 'http://example.com/rnf.asp'},
          );
        }
        return http.Response('Not found', 404);
      });

      final outcome = await NithResultScraper.fetchResult(
        '24bcs999',
        '24',
        client: mockClient,
      );

      expect(followedExternal, isFalse);
      expect(outcome.status, NithScrapeStatus.networkError);
    });

    test('hasResultChanged ignores subject ordering differences from DB', () {
      final parsed = NithResultScraper.parseResultPage(
        '24BCS001',
        _sampleResultOneSemHtml,
      ).result!;
      final dbCached = _cachedOneSemAlphabetical();

      expect(NithResultScraper.hasResultChanged(dbCached, parsed), isFalse);

      final updated = NithResultScraper.parseResultPage(
        '24BCS001',
        _sampleResultTwoSemHtml,
      ).result!;
      expect(NithResultScraper.hasResultChanged(dbCached, updated), isTrue);
    });

    test('fetchResult preserves Set-Cookie and CSRF hidden inputs', () async {
      String? postedCookie;
      String? postedBody;

      final mockClient = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path.endsWith('/scheme24/studentresult/index.asp')) {
          return http.Response(
            _sampleIndexHtml,
            200,
            headers: {
              'set-cookie':
                  'RequestVerificationToken=TEST-RVT-456; path=/; Expires=Sat, 12-Dec-2026 18:00:00 GMT, ASPSESSIONIDAQRABCDD=XYZ123; path=/',
            },
          );
        }
        if (request.method == 'POST' &&
            request.url.path.endsWith('/scheme24/studentresult/result.asp')) {
          postedCookie = request.headers['cookie'] ?? request.headers['Cookie'];
          postedBody = request.body;
          return http.Response(_sampleResultOneSemHtml, 200);
        }
        return http.Response('Not found', 404);
      });

      final outcome = await NithResultScraper.fetchResult(
        '24bcs001',
        '24',
        client: mockClient,
      );

      expect(outcome.status, NithScrapeStatus.found);
      expect(postedCookie, contains('RequestVerificationToken=TEST-RVT-456'));
      expect(postedCookie, contains('ASPSESSIONIDAQRABCDD=XYZ123'));
      expect(postedBody, contains('RollNumber=24BCS001'));
      expect(
        postedBody,
        contains(
          'CSRFToken=${Uri.encodeQueryComponent('{TEST-CSRF-123}')}',
        ),
      );
      expect(postedBody, contains('RequestVerificationToken=TEST-RVT-456'));
    });
  });

  group('ResultScreen & CollegeInfoScreen background flow', () {
    setUp(() {
      NithBatchPrefetcher.enabled = false;
    });

    testWidgets(
      'ResultScreen shows saved result immediately and updates live when background scan finds changes',
      (tester) async {
        var submittedCount = 0;
        final cachedOld = _cachedOneSemAlphabetical();
        const cachedUpdated = CachedStudentResult(
          rollNo: '24BCS001',
          name: 'TEST STUDENT',
          branch: 'Computer Science & Engineering',
          programme: 'B.Tech',
          batch: '24',
          latestSemester: 2,
          cgpa: 9.25,
          sgpa: 9.5,
          rankings: ResultRanking(branchRank: 2, yearRank: 8),
          semesterResults: [
            SemesterResult(
              semester: 1,
              sgpa: 9.0,
              cgpa: 9.0,
              subjects: [
                SubjectGrade(
                  subjectCode: 'CS-111',
                  subjectName: 'PROGRAMMING IN C',
                  credits: 3,
                  grade: 'A',
                  gradePoints: 30,
                ),
              ],
            ),
            SemesterResult(
              semester: 2,
              sgpa: 9.5,
              cgpa: 9.25,
              subjects: [
                SubjectGrade(
                  subjectCode: 'CS-121',
                  subjectName: 'DATA STRUCTURES',
                  credits: 4,
                  grade: 'A',
                  gradePoints: 40,
                ),
              ],
            ),
          ],
        );

        ResultApiService.testSubmitToCacheOverride = (payload) async {
          submittedCount++;
          expect(payload['rollNo'], '24BCS001');
          return true;
        };
        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(
              cached: true,
              source: 'CACHE',
              data: cachedUpdated,
            );

        NithResultScraper.testFetchOverride = (_, _) async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return NithResultScraper.parseResultPage(
            '24BCS001',
            _sampleResultTwoSemHtml,
          );
        };

        await tester.pumpWidget(
          MaterialApp(
            home: ResultScreen(
              resultData: cachedOld,
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: true,
            ),
          ),
        );

        // Immediately renders the saved result while checking in the background.
        expect(find.text('TEST STUDENT'), findsOneWidget);
        expect(find.text('9.00'), findsNWidgets(2));
        expect(find.text('Semester 2'), findsNothing);
        expect(find.text('View Original on NITH Portal'), findsOneWidget);

        await tester.pumpAndSettle();

        expect(submittedCount, 1);
        expect(find.text('9.25'), findsOneWidget);
        expect(find.text('9.50'), findsOneWidget);
        expect(find.text('Semester 2'), findsOneWidget);
        expect(find.text('#2'), findsOneWidget);
      },
    );

    testWidgets(
      'ResultScreen skips cache write when background scan sees no changes',
      (tester) async {
        var submittedCount = 0;
        final cached = _cachedOneSemAlphabetical();

        ResultApiService.testSubmitToCacheOverride = (_) async {
          submittedCount++;
          return true;
        };
        NithResultScraper.testFetchOverride = (_, _) async =>
            NithResultScraper.parseResultPage(
              '24BCS001',
              _sampleResultOneSemHtml,
            );

        await tester.pumpWidget(
          MaterialApp(
            home: ResultScreen(
              resultData: cached,
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: true,
            ),
          ),
        );

        await tester.pumpAndSettle();

        expect(submittedCount, 0);
        expect(find.text('TEST STUDENT'), findsOneWidget);
      },
    );

    testWidgets(
      'CollegeInfoScreen scans in background on cache miss and opens ResultScreen directly from DB',
      (tester) async {
        var cacheChecks = 0;
        var cacheWrites = 0;
        final dbRecord = _cachedOneSemAlphabetical();

        ResultApiService.testCheckCacheOverride = (roll) async {
          cacheChecks++;
          if (cacheChecks == 1) {
            return const ResultApiResponse(cached: false, source: 'NITH');
          }
          return ResultApiResponse(
            cached: true,
            source: 'CACHE',
            data: dbRecord,
          );
        };
        ResultApiService.testSubmitToCacheOverride = (payload) async {
          cacheWrites++;
          expect(jsonEncode(payload), contains('24BCS001'));
          return true;
        };
        NithResultScraper.testFetchOverride = (_, _) async =>
            NithResultScraper.parseResultPage(
              '24BCS001',
              _sampleResultOneSemHtml,
            );

        await tester.pumpWidget(const MaterialApp(home: CollegeInfoScreen()));

        await tester.tap(find.text('NIT Hamirpur'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Result'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), '24BCS001');
        await tester.tap(find.text('View result'));
        await tester.pumpAndSettle();

        expect(cacheWrites, 1);
        expect(cacheChecks, 2);
        expect(find.text('Result Analytics'), findsOneWidget);
        expect(find.text('TEST STUDENT'), findsOneWidget);
        expect(find.text('#3'), findsOneWidget);
        expect(find.text('View Original on NITH Portal'), findsOneWidget);
      },
    );

    testWidgets(
      'CollegeInfoScreen shows Visit Portal prompt on cache miss notFound',
      (tester) async {
        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(cached: false, source: 'NITH');
        NithResultScraper.testFetchOverride = (_, _) async =>
            const NithScrapeOutcome.notFound(
              'No result found on NITH portal for 24BCS999.',
            );

        await tester.pumpWidget(const MaterialApp(home: CollegeInfoScreen()));

        await tester.tap(find.text('NIT Hamirpur'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Result'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), '24BCS999');
        await tester.tap(find.text('View result'));
        await tester.pumpAndSettle();

        expect(find.text('Result Analytics'), findsNothing);
        expect(
          find.text('No result found on NITH portal for 24BCS999.'),
          findsOneWidget,
        );
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        expect(find.text('Visit Portal'), findsOneWidget);
        expect(find.text('Okay'), findsOneWidget);

        await tester.pump(const Duration(seconds: 10));
        expect(find.byType(AlertDialog), findsOneWidget);

        await tester.tap(find.text('Okay'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
      },
    );

    testWidgets(
      'CollegeInfoScreen shows centered persistent error dialog with Okay on invalid roll format',
      (tester) async {
        await tester.pumpWidget(const MaterialApp(home: CollegeInfoScreen()));

        await tester.tap(find.text('Result'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'BAD');
        await tester.tap(find.text('View result'));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        expect(
          find.text('Enter a valid NIT Hamirpur roll number to continue.'),
          findsOneWidget,
        );
        expect(find.text('Okay'), findsOneWidget);
        expect(find.text('Visit Portal'), findsNothing);

        await tester.pump(const Duration(seconds: 10));
        expect(find.byType(AlertDialog), findsOneWidget);

        await tester.tap(find.text('Okay'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
      },
    );

    testWidgets(
      'CollegeInfoScreen shows Kindly check message without opening WebView when portal returns invalid roll HTML',
      (tester) async {
        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(cached: false, source: 'NITH');
        NithResultScraper.testClientFactory = () => MockClient((request) async {
          if (request.url.path.startsWith('/scheme24/')) {
            if (request.method == 'GET') {
              return http.Response(_sampleIndexHtml, 200);
            }
            return http.Response(
              '<html><body><p>Kindly Check the Roll Number.</p>'
              '<p>Note: <font color="red">Try Again with Correct Roll Number</font></p>'
              '</body></html>',
              200,
            );
          }
          return http.Response('Not found', 404);
        });

        await tester.pumpWidget(const MaterialApp(home: CollegeInfoScreen()));

        await tester.tap(find.text('NIT Hamirpur'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Result'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), '24BCS999');
        await tester.tap(find.text('View result'));
        await tester.pumpAndSettle();

        expect(find.text('Result Analytics'), findsNothing);
        expect(find.text('24 batch result'), findsNothing);
        expect(
          find.text('Could not auto-scan result; opening official NITH portal.'),
          findsNothing,
        );
        expect(
          find.text(NithResultScraper.invalidRollNumberMessage),
          findsOneWidget,
        );
        expect(find.text('Visit Portal'), findsOneWidget);
      },
    );

    testWidgets(
      'CollegeInfoScreen shows Kindly check message without opening WebView on 302 redirect to rnf.asp',
      (tester) async {
        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(cached: false, source: 'NITH');
        NithResultScraper.testClientFactory = () => MockClient((request) async {
          if (request.url.path == '/scheme24/studentresult/index.asp' &&
              request.method == 'GET') {
            return http.Response(_sampleIndexHtml, 200);
          }
          if (request.url.path == '/scheme24/studentresult/result.asp' &&
              request.method == 'POST') {
            return http.Response('', 302, headers: {'location': '../rnf.asp'});
          }
          if (request.url.path == '/scheme24/rnf.asp' &&
              request.method == 'GET') {
            return http.Response(
              '<html><body><h2>Kindly Check the Roll Number.</h2>'
              '<p>Note: Try Again with Correct Roll Number</p></body></html>',
              200,
            );
          }
          return http.Response('Not found', 404);
        });

        await tester.pumpWidget(const MaterialApp(home: CollegeInfoScreen()));

        await tester.tap(find.text('NIT Hamirpur'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Result'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), '24BCS999');
        await tester.tap(find.text('View result'));
        await tester.pumpAndSettle();

        expect(find.text('Result Analytics'), findsNothing);
        expect(find.text('24 batch result'), findsNothing);
        expect(
          find.text('Could not auto-scan result; opening official NITH portal.'),
          findsNothing,
        );
        expect(
          find.text(NithResultScraper.invalidRollNumberMessage),
          findsOneWidget,
        );
        expect(find.text('Visit Portal'), findsOneWidget);
      },
    );

    testWidgets(
      'Manual refresh updates rankings when unchanged and surfaces Visit Portal on error',
      (tester) async {
        var failScrape = false;
        final initial = _cachedOneSemAlphabetical();
        const refreshedRanks = CachedStudentResult(
          rollNo: '24BCS001',
          name: 'TEST STUDENT',
          branch: 'Computer Science & Engineering',
          programme: 'B.Tech',
          batch: '24',
          latestSemester: 1,
          cgpa: 9.0,
          sgpa: 9.0,
          rankings: ResultRanking(branchRank: 1, yearRank: 4),
          semesterResults: [
            SemesterResult(
              semester: 1,
              sgpa: 9.0,
              cgpa: 9.0,
              subjects: [
                SubjectGrade(
                  subjectCode: 'CS-111',
                  subjectName: 'PROGRAMMING IN C',
                  credits: 3,
                  grade: 'A',
                  gradePoints: 30,
                ),
                SubjectGrade(
                  subjectCode: 'MA-111',
                  subjectName: 'LINEAR ALGEBRA',
                  credits: 3,
                  grade: 'B',
                  gradePoints: 24,
                ),
              ],
            ),
          ],
        );

        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(
              cached: true,
              source: 'CACHE',
              data: refreshedRanks,
            );
        NithResultScraper.testFetchOverride = (_, _) async {
          if (failScrape) {
            return const NithScrapeOutcome.networkError('Portal unreachable.');
          }
          return NithResultScraper.parseResultPage(
            '24BCS001',
            _sampleResultOneSemHtml,
          );
        };

        await tester.pumpWidget(
          MaterialApp(
            home: ResultScreen(
              resultData: initial,
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: false,
            ),
          ),
        );

        expect(find.text('#3'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.refresh));
        await tester.pumpAndSettle();

        expect(find.text('#1'), findsOneWidget);
        expect(find.text('#4'), findsOneWidget);
        expect(find.text('Result is already up to date.'), findsOneWidget);

        failScrape = true;
        await tester.tap(find.byIcon(Icons.refresh));
        await tester.pumpAndSettle();

        expect(find.text('Portal unreachable.'), findsOneWidget);
        expect(find.text('Visit Portal'), findsOneWidget);
      },
    );

    test(
      'fetchResult falls back across candidate PG portals and decodes entities',
      () async {
        final htmlWithEntities = _sampleResultOneSemHtml
            .replaceAll('24BCS001', '24MSC001')
            .replaceAll('PROGRAMMING IN C', 'DATA &amp; ALGORITHMS');

        final requestedPaths = <String>[];
        final mockClient = MockClient((request) async {
          requestedPaths.add('${request.method} ${request.url.path}');
          if (request.url.path.startsWith('/msc24/')) {
            if (request.method == 'GET') {
              return http.Response(_sampleIndexHtml, 200);
            }
            return http.Response('<p>Roll number Problem</p>', 200);
          }
          if (request.url.path.startsWith('/mtech24/')) {
            if (request.method == 'GET') {
              return http.Response(
                '<form method="POST"><input type="text" name="RollNumber"></form>',
                200,
              );
            }
            return http.Response(htmlWithEntities, 200);
          }
          return http.Response('Not found', 404);
        });

        final outcome = await NithResultScraper.fetchResult(
          '24msc001',
          '24',
          client: mockClient,
        );

        expect(outcome.status, NithScrapeStatus.found);
        expect(
          requestedPaths,
          containsAllInOrder([
            'GET /msc24/studentresult/index.asp',
            'POST /msc24/studentresult/result.asp',
            'GET /mtech24/studentresult/index.asp',
            'POST /mtech24/studentresult/result.asp',
          ]),
        );
        expect(
          outcome.result!.subjects.any(
            (s) => s.subjectName == 'DATA & ALGORITHMS',
          ),
          isTrue,
        );
      },
    );
  });

  group('NithBatchPrefetcher', () {
    test('defaults to batchSize 20 and 2-second stepDelay', () {
      expect(NithBatchPrefetcher.batchSize, 20);
      expect(NithBatchPrefetcher.stepDelay, const Duration(seconds: 2));
    });

    test('nextRollNumbers computes next 20 sequential rolls starting at 001', () {
      expect(
        NithBatchPrefetcher.nextRollNumbers('24bma001'),
        List.generate(
          20,
          (i) => '24BMA${(i + 2).toString().padLeft(3, '0')}',
        ),
      );
      expect(
        NithBatchPrefetcher.nextRollNumbers('24bcs000'),
        List.generate(
          20,
          (i) => '24BCS${(i + 1).toString().padLeft(3, '0')}',
        ),
      );
      expect(
        NithBatchPrefetcher.nextRollNumbers('24BCS095'),
        List.generate(
          20,
          (i) => '24BCS${(i + 96).toString().padLeft(3, '0')}',
        ),
      );
      expect(
        NithBatchPrefetcher.nextRollNumbers('24MCS003'),
        List.generate(
          20,
          (i) => '24MCS${(i + 4).toString().padLeft(3, '0')}',
        ),
      );
      expect(NithBatchPrefetcher.nextRollNumbers('24BCS'), isEmpty);
      expect(
        NithBatchPrefetcher.nextRollNumbers('24BMA001', count: 0),
        isEmpty,
      );
    });

    test(
      'prefetchNext skips cached rolls to load next 20 uncached rolls and advances on repeat search',
      () async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        final cachedInDb = <String>{
          '24BMA001',
          '24BMA002',
          '24BMA003',
          '24BMA004',
          '24BMA005',
          '24BMA006',
        };
        final scraped = <String>[];
        final submitted = <String>[];

        ResultApiService.testCheckCacheOverride = (rollNo) async {
          if (cachedInDb.contains(rollNo)) {
            return ResultApiResponse(
              cached: true,
              source: 'CACHE',
              data: _cachedOneSemAlphabetical(),
            );
          }
          return const ResultApiResponse(cached: false, source: 'NITH');
        };
        NithResultScraper.testFetchOverride = (rollNo, _) async {
          scraped.add(rollNo);
          return NithResultScraper.parseResultPage(
            rollNo,
            _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
          );
        };
        ResultApiService.testSubmitToCacheOverride = (payload) async {
          final roll = payload['rollNo'] as String;
          submitted.add(roll);
          cachedInDb.add(roll);
          return true;
        };

        // 24BMA001..006 are already in DB -> fetches 007..026 (20 uncached).
        final savedFirst = await NithBatchPrefetcher.prefetchNext(
          rollNo: '24BMA001',
          year: '24',
        );
        final expectedFirst = List.generate(
          20,
          (i) => '24BMA${(i + 7).toString().padLeft(3, '0')}',
        );
        expect(savedFirst, 20);
        expect(scraped, expectedFirst);
        expect(submitted, expectedFirst);

        // Searching 24BMA001 again skips 002..026 and loads 027..046.
        scraped.clear();
        submitted.clear();
        final savedSecond = await NithBatchPrefetcher.prefetchNext(
          rollNo: '24BMA001',
          year: '24',
        );
        final expectedSecond = List.generate(
          20,
          (i) => '24BMA${(i + 27).toString().padLeft(3, '0')}',
        );
        expect(savedSecond, 20);
        expect(scraped, expectedSecond);
        expect(submitted, expectedSecond);
      },
    );

    test(
      'prefetchNext stops on 2 consecutive notFound rolls and remembers them on re-run',
      () async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        final scraped = <String>[];

        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(cached: false, source: 'NITH');
        NithResultScraper.testFetchOverride = (rollNo, _) async {
          scraped.add(rollNo);
          if (rollNo == '24BCS063' || rollNo == '24BCS064') {
            return const NithScrapeOutcome.notFound();
          }
          return NithResultScraper.parseResultPage(
            rollNo,
            _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
          );
        };
        ResultApiService.testSubmitToCacheOverride = (_) async => true;

        final savedFirst = await NithBatchPrefetcher.prefetchNext(
          rollNo: '24BCS062',
          year: '24',
        );
        expect(savedFirst, 0);
        expect(scraped, ['24BCS063', '24BCS064']);

        scraped.clear();
        final savedSecond = await NithBatchPrefetcher.prefetchNext(
          rollNo: '24BCS062',
          year: '24',
        );
        expect(savedSecond, 0);
        expect(scraped, isEmpty);
      },
    );

    test('prefetchNext aborts immediately on RATE_LIMITED and after 2 backend ERRORs', () async {
      NithBatchPrefetcher.stepDelay = Duration.zero;
      var checkCount = 0;
      var scrapeCount = 0;

      ResultApiService.testCheckCacheOverride = (_) async {
        checkCount++;
        return const ResultApiResponse(cached: false, source: 'RATE_LIMITED');
      };
      NithResultScraper.testFetchOverride = (_, _) async {
        scrapeCount++;
        return const NithScrapeOutcome.notFound();
      };

      expect(
        await NithBatchPrefetcher.prefetchNext(rollNo: '24BCS011', year: '24'),
        0,
      );
      expect(checkCount, 1);
      expect(scrapeCount, 0);

      checkCount = 0;
      ResultApiService.testCheckCacheOverride = (_) async {
        checkCount++;
        return const ResultApiResponse(cached: false, source: 'ERROR');
      };
      expect(
        await NithBatchPrefetcher.prefetchNext(rollNo: '24BCS011', year: '24'),
        0,
      );
      expect(checkCount, 2);
      expect(scrapeCount, 0);
    });

    test(
      'prefetchNext tolerates a single transient error and does not blacklist failed rolls',
      () async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        var failNetworkRolls = <String>{'24BMA002'};
        var failSaveRolls = <String>{};
        final scraped = <String>[];

        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(cached: false, source: 'NITH');
        NithResultScraper.testFetchOverride = (rollNo, _) async {
          scraped.add(rollNo);
          if (failNetworkRolls.contains(rollNo)) {
            return const NithScrapeOutcome.networkError('Temporary failure');
          }
          return NithResultScraper.parseResultPage(
            rollNo,
            _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
          );
        };
        ResultApiService.testSubmitToCacheOverride = (payload) async =>
            !failSaveRolls.contains(payload['rollNo']);

        // Single networkError on 24BMA002 does not kill the remaining 19 rolls.
        expect(
          await NithBatchPrefetcher.prefetchNext(rollNo: '24BMA001', year: '24'),
          19,
        );
        expect(scraped.first, '24BMA002');
        expect(scraped.last, '24BMA021');

        // 2 consecutive networkErrors stop without blacklisting.
        NithBatchPrefetcher.resetForTesting();
        NithBatchPrefetcher.stepDelay = Duration.zero;
        scraped.clear();
        failNetworkRolls = {'24BMA002', '24BMA003'};
        expect(
          await NithBatchPrefetcher.prefetchNext(rollNo: '24BMA001', year: '24'),
          0,
        );
        expect(scraped, ['24BMA002', '24BMA003']);

        // 2 consecutive failed saves stop without blacklisting.
        scraped.clear();
        failNetworkRolls = {};
        failSaveRolls = {'24BMA002', '24BMA003'};
        expect(
          await NithBatchPrefetcher.prefetchNext(rollNo: '24BMA001', year: '24'),
          0,
        );
        expect(scraped, ['24BMA002', '24BMA003']);

        // Once healthy, 24BMA002 is retried and saved along with the next 19.
        scraped.clear();
        failSaveRolls = {};
        expect(
          await NithBatchPrefetcher.prefetchNext(rollNo: '24BMA001', year: '24'),
          20,
        );
        expect(scraped.first, '24BMA002');
        expect(scraped.last, '24BMA021');
      },
    );

    test(
      'preserves 12-credit / 120-GP major projects and recovers isolated failed submit without leapfrogging',
      () async {
        // 1. Verify high-credit project parsing matches backend DTO bounds (20 / 200)
        const projectHtml = '''
<html><body>
  <table>
    <tr><td>Student Name</td><td>TEST STUDENT</td></tr>
  </table>
  <p>Semester S07</p>
  <table>
    <tr><th>Sub. Code</th><th>Subject</th><th>Sub Point</th><th>Grade</th><th>Sub GP</th></tr>
    <tr><th>CS-401</th><td>MAJOR PROJECT</td><td>12</td><td>A+</td><td>120</td></tr>
    <tr><td>SGPI</td><td>10.00</td><td>CGPI</td><td>9.50</td></tr>
  </table>
</body></html>
''';
        final parsed = NithResultScraper.parseResultPage('22BCS001', projectHtml);
        expect(parsed.status, NithScrapeStatus.found);
        final sub = parsed.result!.subjects.single;
        expect(sub.credits, 12.0);
        expect(sub.gradePoints, 120.0);

        // 2. Isolated submit failure on 24BMA002 is pinned & recovered at end of batch
        NithBatchPrefetcher.resetForTesting();
        NithBatchPrefetcher.stepDelay = Duration.zero;
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        NithBatchPrefetcher.configurePersistence(prefs);

        final submitAttempts = <String, int>{};
        final saved = <String>{};
        final savedOffsetsForFailedRoll = <int>[];
        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(cached: false, source: 'NITH');
        NithResultScraper.testFetchOverride = (rollNo, _) async =>
            NithResultScraper.parseResultPage(
              rollNo,
              _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
            );
        ResultApiService.testSubmitToCacheOverride = (payload) async {
          final roll = payload['rollNo'] as String;
          final attempt = (submitAttempts[roll] ?? 0) + 1;
          submitAttempts[roll] = attempt;
          if (roll == '24BMA002' && attempt <= 2) {
            return false; // fail initial + immediate retry
          }
          if (roll == '24BMA004') {
            final raw = prefs.getString('nith_prefetch_queue_v1');
            if (raw != null && raw.contains('"offset":0')) {
              savedOffsetsForFailedRoll.add(0);
            }
          }
          saved.add(roll);
          return true;
        };

        final savedCount = await NithBatchPrefetcher.prefetchNext(
          rollNo: '24BMA001',
          year: '24',
        );
        expect(savedCount, 20);
        expect(saved.contains('24BMA002'), isTrue);
        expect(submitAttempts['24BMA002'], 3);
        expect(savedOffsetsForFailedRoll, [0]);
      },
    );

    test(
      'FIFO queue processes multiple searches sequentially (24BCE080, 24BMA002, 23BEE007 -> 60 rolls) without overlap',
      () async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        final scraped = <String>[];
        var concurrentScrapes = 0;
        var maxConcurrentScrapes = 0;

        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(cached: false, source: 'NITH');
        NithResultScraper.testFetchOverride = (rollNo, _) async {
          concurrentScrapes++;
          if (concurrentScrapes > maxConcurrentScrapes) {
            maxConcurrentScrapes = concurrentScrapes;
          }
          scraped.add(rollNo);
          try {
            await Future<void>.delayed(Duration.zero);
            return NithResultScraper.parseResultPage(
              rollNo,
              _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
            );
          } finally {
            concurrentScrapes--;
          }
        };
        ResultApiService.testSubmitToCacheOverride = (_) async => true;

        final f1 = NithBatchPrefetcher.prefetchNext(
          rollNo: '24BCE080',
          year: '24',
        );
        final f2 = NithBatchPrefetcher.prefetchNext(
          rollNo: '24BMA002',
          year: '24',
        );
        final f3 = NithBatchPrefetcher.prefetchNext(
          rollNo: '23BEE007',
          year: '23',
        );
        // Duplicate while queued shares the existing job instead of adding 20 more.
        final f2Dup = NithBatchPrefetcher.prefetchNext(
          rollNo: '24bma002',
          year: '24',
        );

        expect(await f1, 20);
        expect(await f2, 20);
        expect(await f2Dup, 20);
        expect(await f3, 20);
        expect(maxConcurrentScrapes, 1);
        expect(scraped, [
          ...List.generate(20, (i) => '24BCE${(81 + i).toString().padLeft(3, '0')}'),
          ...List.generate(20, (i) => '24BMA${(3 + i).toString().padLeft(3, '0')}'),
          ...List.generate(20, (i) => '23BEE${(8 + i).toString().padLeft(3, '0')}'),
        ]);
      },
    );

    test(
      'end of branch (24BMA045 max 050) stops only that job and moves on to queued 24BEE007',
      () async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        final scraped = <String>[];

        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(cached: false, source: 'NITH');
        NithResultScraper.testFetchOverride = (rollNo, _) async {
          scraped.add(rollNo);
          if (rollNo.startsWith('24BMA')) {
            final num = int.parse(rollNo.substring(5));
            if (num > 50) return const NithScrapeOutcome.notFound();
          }
          if (rollNo.startsWith('24BEE')) {
            final num = int.parse(rollNo.substring(5));
            if (num > 100) return const NithScrapeOutcome.notFound();
          }
          return NithResultScraper.parseResultPage(
            rollNo,
            _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
          );
        };
        ResultApiService.testSubmitToCacheOverride = (_) async => true;

        final bmaFuture = NithBatchPrefetcher.prefetchNext(
          rollNo: '24BMA045',
          year: '24',
        );
        final beeFuture = NithBatchPrefetcher.prefetchNext(
          rollNo: '24BEE007',
          year: '24',
        );

        expect(await bmaFuture, 5);
        expect(await beeFuture, 20);
        expect(scraped, [
          '24BMA046',
          '24BMA047',
          '24BMA048',
          '24BMA049',
          '24BMA050',
          '24BMA051',
          '24BMA052',
          ...List.generate(20, (i) => '24BEE${(8 + i).toString().padLeft(3, '0')}'),
        ]);
      },
    );

    test(
      'RATE_LIMITED aborts remaining queued batches cleanly',
      () async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        var checks = 0;

        ResultApiService.testCheckCacheOverride = (_) async {
          checks++;
          return const ResultApiResponse(cached: false, source: 'RATE_LIMITED');
        };

        final f1 = NithBatchPrefetcher.prefetchNext(
          rollNo: '24BCE080',
          year: '24',
        );
        final f2 = NithBatchPrefetcher.prefetchNext(
          rollNo: '24BMA002',
          year: '24',
        );

        expect(await f1, 0);
        expect(await f2, 0);
        expect(checks, 1);
      },
    );

    testWidgets(
      'ResultScreen prefetches next 20 uncached rolls at 2-second interval even when result is already in DB',
      (tester) async {
        final cachedRolls = <String>{'24BMA001'};
        final scraped = <String>[];
        const cachedBma001 = CachedStudentResult(
          rollNo: '24BMA001',
          name: 'BMA STUDENT',
          branch: 'Mathematics & Computing',
          programme: 'B.Tech',
          batch: '24',
          latestSemester: 1,
          cgpa: 9.0,
          sgpa: 9.0,
          rankings: ResultRanking(branchRank: 1, yearRank: 1),
          semesterResults: [
            SemesterResult(
              semester: 1,
              sgpa: 9.0,
              cgpa: 9.0,
              subjects: [
                SubjectGrade(
                  subjectCode: 'MA-111',
                  subjectName: 'LINEAR ALGEBRA',
                  credits: 3,
                  grade: 'A',
                  gradePoints: 30,
                ),
              ],
            ),
          ],
        );

        ResultApiService.testCheckCacheOverride = (rollNo) async {
          if (cachedRolls.contains(rollNo)) {
            return const ResultApiResponse(
              cached: true,
              source: 'CACHE',
              data: cachedBma001,
            );
          }
          return const ResultApiResponse(cached: false, source: 'NITH');
        };
        NithResultScraper.testFetchOverride = (rollNo, _) async {
          if (rollNo != '24BMA001') scraped.add(rollNo);
          return NithResultScraper.parseResultPage(
            rollNo,
            _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
          );
        };
        ResultApiService.testSubmitToCacheOverride = (payload) async {
          cachedRolls.add(payload['rollNo'] as String);
          return true;
        };

        await tester.pumpWidget(
          const MaterialApp(
            home: ResultScreen(
              resultData: cachedBma001,
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: true,
            ),
          ),
        );

        // Background sync for 24BMA001 finishes, then waits 2s before 24BMA002.
        await tester.pump();
        expect(scraped, isEmpty);

        await tester.pump(const Duration(seconds: 1));
        expect(scraped, isEmpty);

        await tester.pump(const Duration(seconds: 1));
        expect(scraped, ['24BMA002']);

        // Advance through the remaining 19 two-second intervals.
        for (var i = 0; i < 19; i++) {
          await tester.pump(const Duration(seconds: 2));
        }

        final expectedNext20 = List.generate(
          20,
          (i) => '24BMA${(i + 2).toString().padLeft(3, '0')}',
        );
        expect(scraped, expectedNext20);
        expect(cachedRolls, containsAll(expectedNext20));

        // Additional time does not fetch a 21st roll.
        await tester.pump(const Duration(seconds: 4));
        expect(scraped, hasLength(20));
      },
    );

    testWidgets(
      'ResultScreen prefetches next rolls and unlocks rankings when newly cached',
      (tester) async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        final cachedRolls = <String>{'24BCS001'};
        final lockedInitial = const CachedStudentResult(
          rollNo: '24BCS001',
          name: 'TEST STUDENT',
          branch: 'Computer Science & Engineering',
          programme: 'B.Tech',
          batch: '24',
          latestSemester: 1,
          cgpa: 9.0,
          sgpa: 9.0,
          rankings: ResultRanking(branchRank: 0, yearRank: 0),
          semesterResults: [
            SemesterResult(
              semester: 1,
              sgpa: 9.0,
              cgpa: 9.0,
              subjects: [
                SubjectGrade(
                  subjectCode: 'CS-111',
                  subjectName: 'PROGRAMMING IN C',
                  credits: 3,
                  grade: 'A',
                  gradePoints: 30,
                ),
              ],
            ),
          ],
        );

        ResultApiService.testCheckCacheOverride = (rollNo) async {
          if (!cachedRolls.contains(rollNo)) {
            return const ResultApiResponse(cached: false, source: 'NITH');
          }
          if (rollNo == '24BCS001' && cachedRolls.length >= 21) {
            return ResultApiResponse(
              cached: true,
              source: 'CACHE',
              data: _cachedOneSemAlphabetical(),
            );
          }
          return ResultApiResponse(
            cached: true,
            source: 'CACHE',
            data: lockedInitial,
          );
        };
        NithResultScraper.testFetchOverride = (rollNo, _) async =>
            NithResultScraper.parseResultPage(
              rollNo,
              _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
            );
        ResultApiService.testSubmitToCacheOverride = (payload) async {
          cachedRolls.add(payload['rollNo'] as String);
          return true;
        };

        await tester.pumpWidget(
          MaterialApp(
            home: ResultScreen(
              resultData: lockedInitial,
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: false,
            ),
          ),
        );

        expect(find.text('Rankings Unavailable'), findsOneWidget);

        await tester.pumpAndSettle();

        expect(
          cachedRolls,
          containsAll(
            List.generate(
              20,
              (i) => '24BCS${(i + 2).toString().padLeft(3, '0')}',
            ),
          ),
        );
        expect(find.text('#3'), findsOneWidget);
        expect(find.text('#12'), findsOneWidget);
      },
    );

    testWidgets(
      'ResultScreen refreshes non-zero ranks after prefetch saves new rolls',
      (tester) async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        final cachedRolls = <String>{'24BCS001'};
        final initial = _cachedOneSemAlphabetical(); // branchRank: 3, yearRank: 12
        const updated = CachedStudentResult(
          rollNo: '24BCS001',
          name: 'TEST STUDENT',
          branch: 'Computer Science & Engineering',
          programme: 'B.Tech',
          batch: '24',
          latestSemester: 1,
          cgpa: 9.0,
          sgpa: 9.0,
          rankings: ResultRanking(branchRank: 5, yearRank: 19),
          semesterResults: [
            SemesterResult(
              semester: 1,
              sgpa: 9.0,
              cgpa: 9.0,
              subjects: [
                SubjectGrade(
                  subjectCode: 'CS-111',
                  subjectName: 'PROGRAMMING IN C',
                  credits: 3,
                  grade: 'A',
                  gradePoints: 30,
                ),
              ],
            ),
          ],
        );

        ResultApiService.testCheckCacheOverride = (rollNo) async {
          if (!cachedRolls.contains(rollNo)) {
            return const ResultApiResponse(cached: false, source: 'NITH');
          }
          if (rollNo == '24BCS001' && cachedRolls.length >= 21) {
            return const ResultApiResponse(
              cached: true,
              source: 'CACHE',
              data: updated,
            );
          }
          return ResultApiResponse(
            cached: true,
            source: 'CACHE',
            data: initial,
          );
        };
        NithResultScraper.testFetchOverride = (rollNo, _) async =>
            NithResultScraper.parseResultPage(
              rollNo,
              _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
            );
        ResultApiService.testSubmitToCacheOverride = (payload) async {
          cachedRolls.add(payload['rollNo'] as String);
          return true;
        };

        await tester.pumpWidget(
          MaterialApp(
            home: ResultScreen(
              resultData: initial,
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: false,
            ),
          ),
        );

        expect(find.text('#3'), findsOneWidget);
        expect(find.text('#12'), findsOneWidget);

        await tester.pumpAndSettle();

        expect(find.text('#5'), findsOneWidget);
        expect(find.text('#19'), findsOneWidget);
      },
    );

    testWidgets(
      'prefetch keeps running after leaving ResultScreen, CollegeInfoScreen, and manual refresh',
      (tester) async {
        final scraped = <String>[];
        NithBatchPrefetcher.stepDelay = const Duration(seconds: 2);
        ResultApiService.testCheckCacheOverride = (rollNo) async =>
            rollNo == '24BCS001'
                ? ResultApiResponse(
                    cached: true,
                    source: 'CACHE',
                    data: _cachedOneSemAlphabetical(),
                  )
                : const ResultApiResponse(cached: false, source: 'NITH');
        NithResultScraper.testFetchOverride = (rollNo, _) async {
          if (rollNo != '24BCS001') scraped.add(rollNo);
          return NithResultScraper.parseResultPage(
            rollNo,
            _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
          );
        };
        ResultApiService.testSubmitToCacheOverride = (_) async => true;

        // Open CollegeInfoScreen, search 24BCS001 (pushes ResultScreen).
        await tester.pumpWidget(const MaterialApp(home: CollegeInfoScreen()));
        await tester.tap(find.text('NIT Hamirpur'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Result'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '24BCS001');
        await tester.tap(find.text('View result'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        // Manual refresh on ResultScreen must NOT cancel the active queue.
        await tester.tap(find.byIcon(Icons.refresh));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        expect(scraped, ['24BCS002']);

        // Disposing both ResultScreen and CollegeInfoScreen must NOT cancel it.
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await tester.pump(const Duration(seconds: 2));
        expect(scraped, ['24BCS002', '24BCS003']);

        // Explicit cancelActive() still stops cleanly.
        NithBatchPrefetcher.cancelActive();
        await tester.pump(const Duration(seconds: 4));
        expect(scraped, ['24BCS002', '24BCS003']);
      },
    );

    testWidgets(
      'cached ResultScreen stays queued even if user leaves before background sync completes',
      (tester) async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        final syncGate = Completer<NithScrapeOutcome>();
        final scraped = <String>[];
        const cachedBma001 = CachedStudentResult(
          rollNo: '24BMA001',
          name: 'BMA STUDENT',
          branch: 'Mathematics & Computing',
          programme: 'B.Tech',
          batch: '24',
          latestSemester: 1,
          cgpa: 9.0,
          sgpa: 9.0,
          rankings: ResultRanking(branchRank: 1, yearRank: 1),
          semesterResults: [
            SemesterResult(
              semester: 1,
              sgpa: 9.0,
              cgpa: 9.0,
              subjects: [
                SubjectGrade(
                  subjectCode: 'MA-111',
                  subjectName: 'LINEAR ALGEBRA',
                  credits: 3,
                  grade: 'A',
                  gradePoints: 30,
                ),
              ],
            ),
          ],
        );

        ResultApiService.testCheckCacheOverride = (rollNo) async =>
            rollNo == '24BMA001'
                ? const ResultApiResponse(
                    cached: true,
                    source: 'CACHE',
                    data: cachedBma001,
                  )
                : const ResultApiResponse(cached: false, source: 'NITH');
        NithResultScraper.testFetchOverride = (rollNo, _) {
          if (rollNo == '24BMA001') return syncGate.future;
          scraped.add(rollNo);
          return Future.value(
            NithResultScraper.parseResultPage(
              rollNo,
              _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
            ),
          );
        };
        ResultApiService.testSubmitToCacheOverride = (_) async => true;

        await tester.pumpWidget(
          const MaterialApp(
            home: ResultScreen(
              resultData: cachedBma001,
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: true,
            ),
          ),
        );

        // User leaves ResultScreen while 24BMA001 sync is still in flight.
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        expect(scraped, isEmpty);

        // A second search is opened right after.
        final secondFuture = NithBatchPrefetcher.prefetchNext(
          rollNo: '24BEE007',
          year: '24',
        );
        expect(scraped, isEmpty);

        // Once 24BMA001's sync completes, 24BMA001 runs first, then 24BEE007.
        syncGate.complete(
          NithResultScraper.parseResultPage(
            '24BMA001',
            _sampleResultOneSemHtml.replaceAll('24BCS001', '24BMA001'),
          ),
        );
        expect(await secondFuture, 20);
        expect(scraped, [
          ...List.generate(20, (i) => '24BMA${(2 + i).toString().padLeft(3, '0')}'),
          ...List.generate(20, (i) => '24BEE${(8 + i).toString().padLeft(3, '0')}'),
        ]);
      },
    );

    test(
      'persists unfinished FIFO queue on rate limit/close, resumes exact offset on restart, and clears when done',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        NithBatchPrefetcher.configurePersistence(prefs);
        NithBatchPrefetcher.stepDelay = Duration.zero;

        final cachedInDb = <String>{'24BCH001', '24BCH002', '24BCH003', '24BCH004'};
        final scraped = <String>[];
        var hitRateLimitAt17 = true;

        ResultApiService.testCheckCacheOverride = (rollNo) async {
          if (hitRateLimitAt17 && rollNo == '24BCH017') {
            return const ResultApiResponse(cached: false, source: 'RATE_LIMITED');
          }
          if (cachedInDb.contains(rollNo)) {
            return ResultApiResponse(
              cached: true,
              source: 'CACHE',
              data: _cachedOneSemAlphabetical(),
            );
          }
          return const ResultApiResponse(cached: false, source: 'NITH');
        };
        NithResultScraper.testFetchOverride = (rollNo, _) async {
          scraped.add(rollNo);
          return NithResultScraper.parseResultPage(
            rollNo,
            _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
          );
        };
        ResultApiService.testSubmitToCacheOverride = (payload) async {
          cachedInDb.add(payload['rollNo'] as String);
          return true;
        };

        // Start 24BCH001 + 24BCH020; pauses at 24BCH017 after saving 005..016 (12 rolls).
        final f1 = NithBatchPrefetcher.prefetchNext(
          rollNo: '24BCH001',
          year: '24',
        );
        final f2 = NithBatchPrefetcher.prefetchNext(
          rollNo: '24BCH020',
          year: '24',
        );
        expect(await f1, 12);
        expect(await f2, 0);

        final savedRaw = prefs.getString('nith_prefetch_queue_v1');
        expect(savedRaw, isNotNull);
        final savedList = jsonDecode(savedRaw!) as List;
        expect(savedList, hasLength(2));
        expect(savedList[0]['rollNo'], '24BCH001');
        expect(savedList[0]['offset'], 15);
        expect(savedList[0]['uncachedSearched'], 12);
        expect(savedList[1]['rollNo'], '24BCH020');

        // Simulate app restart: clear in-memory state, keep SharedPreferences.
        NithBatchPrefetcher.resetForTesting();
        NithBatchPrefetcher.stepDelay = Duration.zero;
        scraped.clear();
        hitRateLimitAt17 = false;
        final checkedAfterRestart = <String>[];
        ResultApiService.testCheckCacheOverride = (rollNo) async {
          checkedAfterRestart.add(rollNo);
          if (cachedInDb.contains(rollNo)) {
            return ResultApiResponse(
              cached: true,
              source: 'CACHE',
              data: _cachedOneSemAlphabetical(),
            );
          }
          return const ResultApiResponse(cached: false, source: 'NITH');
        };

        await NithBatchPrefetcher.resumePersistedQueue(prefs);
        // Drain async worker completion.
        for (var i = 0; i < 60 && prefs.getString('nith_prefetch_queue_v1') != null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }

        // Did NOT re-check 002..016; started right at 24BCH017 and finished remaining 8
        // uncached rolls for 24BCH001 (017..024), then fetched 20 uncached after 24BCH020 (025..044).
        expect(checkedAfterRestart.first, '24BCH017');
        expect(
          scraped,
          List.generate(28, (i) => '24BCH${(17 + i).toString().padLeft(3, '0')}'),
        );
        expect(prefs.getString('nith_prefetch_queue_v1'), isNull);
      },
    );

    test(
      'corrupt persisted queue is cleared safely and cancelActive clears persisted queue',
      () async {
        SharedPreferences.setMockInitialValues({
          'nith_prefetch_queue_v1': '{not valid json',
        });
        final prefs = await SharedPreferences.getInstance();
        await NithBatchPrefetcher.resumePersistedQueue(prefs);
        expect(prefs.getString('nith_prefetch_queue_v1'), isNull);

        NithBatchPrefetcher.configurePersistence(prefs);
        NithBatchPrefetcher.stepDelay = const Duration(seconds: 5);
        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(cached: false, source: 'NITH');
        unawaited(
          NithBatchPrefetcher.prefetchNext(rollNo: '24BCH001', year: '24'),
        );
        await Future<void>.delayed(Duration.zero);
        expect(prefs.getString('nith_prefetch_queue_v1'), isNotNull);

        NithBatchPrefetcher.cancelActive();
        await Future<void>.delayed(Duration.zero);
        expect(prefs.getString('nith_prefetch_queue_v1'), isNull);
      },
    );

    test(
      'uses single bulk fetchCachedRolls request and sends zero per-roll checkCache requests',
      () async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        var bulkCalls = 0;
        var perRollChecks = 0;
        final scraped = <String>[];

        ResultApiService.testFetchCachedRollsOverride = (prefix, after) async {
          bulkCalls++;
          expect(prefix, '24BCH');
          expect(after, 1);
          return CachedRollsLookupResult(
            status: CachedRollsLookupStatus.ok,
            cachedRolls: {
              for (var i = 2; i <= 16; i++)
                '24BCH${i.toString().padLeft(3, '0')}',
            },
          );
        };
        ResultApiService.testCheckCacheOverride = (_) async {
          perRollChecks++;
          return const ResultApiResponse(cached: false, source: 'NITH');
        };
        NithResultScraper.testFetchOverride = (rollNo, _) async {
          scraped.add(rollNo);
          return NithResultScraper.parseResultPage(
            rollNo,
            _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
          );
        };
        ResultApiService.testSubmitToCacheOverride = (_) async => true;

        final saved = await NithBatchPrefetcher.prefetchNext(
          rollNo: '24BCH001',
          year: '24',
        );
        expect(saved, 20);
        expect(bulkCalls, 1);
        expect(perRollChecks, 0);
        expect(
          scraped,
          List.generate(20, (i) => '24BCH${(17 + i).toString().padLeft(3, '0')}'),
        );
      },
    );

    test(
      'skips repeat cached-rolls and portal probes once a branch range is verified complete this session',
      () async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        var bulkCalls = 0;
        var perRollChecks = 0;
        final scraped = <String>[];
        var failOnceOn005 = false;

        ResultApiService.testFetchCachedRollsOverride = (prefix, after) async {
          bulkCalls++;
          return CachedRollsLookupResult(
            status: CachedRollsLookupStatus.ok,
            cachedRolls: {
              for (var i = 2; i <= 10; i++)
                if (i > after) '24BCH${i.toString().padLeft(3, '0')}',
            },
          );
        };
        ResultApiService.testCheckCacheOverride = (_) async {
          perRollChecks++;
          return const ResultApiResponse(cached: false, source: 'NITH');
        };
        NithResultScraper.testFetchOverride = (rollNo, _) async {
          scraped.add(rollNo);
          if (failOnceOn005 && rollNo == '24BCH005') {
            failOnceOn005 = false;
            return const NithScrapeOutcome.networkError('Temporary error');
          }
          final num = int.parse(rollNo.substring(5));
          if (num > 10) return const NithScrapeOutcome.notFound();
          return NithResultScraper.parseResultPage(
            rollNo,
            _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
          );
        };
        ResultApiService.testSubmitToCacheOverride = (_) async => true;

        // First search verifies 24BCH after=1 through end of branch (011, 012 notFound).
        expect(
          await NithBatchPrefetcher.prefetchNext(
            rollNo: '24BCH001',
            year: '24',
          ),
          0,
        );
        expect(bulkCalls, 1);
        expect(perRollChecks, 0);
        expect(scraped, ['24BCH011', '24BCH012']);

        // Repeat searches inside [1, 10] skip both backend and portal calls.
        bulkCalls = 0;
        scraped.clear();
        expect(
          await NithBatchPrefetcher.prefetchNext(
            rollNo: '24BCH005',
            year: '24',
          ),
          0,
        );
        expect(
          await NithBatchPrefetcher.prefetchNext(
            rollNo: '24BCH010',
            year: '24',
          ),
          0,
        );
        expect(bulkCalls, 0);
        expect(perRollChecks, 0);
        expect(scraped, isEmpty);

        // Search outside the covered range (after=0 -> checks 001, or after=11 -> checks 012, 013) still runs.
        expect(
          await NithBatchPrefetcher.prefetchNext(
            rollNo: '24BCH000',
            year: '24',
          ),
          1,
        );
        expect(bulkCalls, 1);
        expect(scraped, ['24BCH001']);

        // Transient error during a scan must NOT mark the range complete.
        NithBatchPrefetcher.resetForTesting();
        NithBatchPrefetcher.stepDelay = Duration.zero;
        bulkCalls = 0;
        scraped.clear();
        failOnceOn005 = true;
        ResultApiService.testFetchCachedRollsOverride = (prefix, after) async {
          bulkCalls++;
          return const CachedRollsLookupResult(
            status: CachedRollsLookupStatus.ok,
            cachedRolls: {'24BCH002', '24BCH003', '24BCH004'},
          );
        };
        await NithBatchPrefetcher.prefetchNext(rollNo: '24BCH001', year: '24');
        expect(bulkCalls, 1);
        bulkCalls = 0;
        await NithBatchPrefetcher.prefetchNext(rollNo: '24BCH001', year: '24');
        expect(bulkCalls, 1);
      },
    );
  });

  group('Direct official PDF export', () {
    const pdfChannel = MethodChannel('com.gulshan.allinone/result_pdf');

    setUp(() {
      NithBatchPrefetcher.enabled = false;
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pdfChannel, null);
    });

    test('NithResultScraper.fetchResult returns raw HTML and baseUrl', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/scheme24/studentresult/index.asp' &&
            request.method == 'GET') {
          return http.Response(_sampleIndexHtml, 200);
        }
        if (request.url.path == '/scheme24/studentresult/result.asp' &&
            request.method == 'POST') {
          return http.Response(_sampleResultOneSemHtml, 200);
        }
        return http.Response('Not Found', 404);
      });

      final outcome = await NithResultScraper.fetchResult(
        '24BCS001',
        '24',
        client: client,
      );

      expect(outcome.status, NithScrapeStatus.found);
      expect(outcome.rawHtml, _sampleResultOneSemHtml);
      expect(outcome.baseUrl, 'http://results.nith.ac.in/scheme24/studentresult/');
    });

    testWidgets(
      'ResultScreen reuses preloaded official HTML for direct PDF export',
      (tester) async {
        MethodCall? capturedCall;
        var fetchCalls = 0;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pdfChannel, (call) async {
              capturedCall = call;
              return null;
            });
        NithResultScraper.testFetchOverride = (_, _) async {
          fetchCalls++;
          return NithResultScraper.parseResultPage(
            '24BCS001',
            _sampleResultOneSemHtml,
          );
        };

        await tester.pumpWidget(
          MaterialApp(
            home: ResultScreen(
              resultData: _cachedOneSemAlphabetical(),
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: false,
              initialOfficialHtml: _sampleResultOneSemHtml,
              initialOfficialBaseUrl:
                  'http://results.nith.ac.in/scheme24/studentresult/',
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Download official PDF'));
        await tester.pumpAndSettle();

        expect(fetchCalls, 0);
        expect(capturedCall?.method, 'exportHtmlResultPdf');
        final args = Map<String, dynamic>.from(capturedCall!.arguments as Map);
        expect(args['html'], _sampleResultOneSemHtml);
        expect(
          args['baseUrl'],
          'http://results.nith.ac.in/scheme24/studentresult/',
        );
        expect(args['jobName'], '24BCS001_NITH_Result');
      },
    );

    testWidgets(
      'ResultScreen fetches official HTML on demand and exports PDF',
      (tester) async {
        MethodCall? capturedCall;
        var fetchCalls = 0;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pdfChannel, (call) async {
              capturedCall = call;
              return null;
            });
        NithResultScraper.testFetchOverride = (rollNo, _) async {
          fetchCalls++;
          final parsed = NithResultScraper.parseResultPage(
            rollNo,
            _sampleResultOneSemHtml,
          );
          return parsed.withSource(
            rawHtml: _sampleResultOneSemHtml,
            baseUrl: 'http://results.nith.ac.in/scheme24/studentresult/',
          );
        };

        await tester.pumpWidget(
          MaterialApp(
            home: ResultScreen(
              resultData: _cachedOneSemAlphabetical(),
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final downloadButton = find.text('Download Official PDF');
        await tester.ensureVisible(downloadButton);
        await tester.tap(downloadButton);
        await tester.pumpAndSettle();

        expect(fetchCalls, 1);
        expect(capturedCall?.method, 'exportHtmlResultPdf');
        final args = Map<String, dynamic>.from(capturedCall!.arguments as Map);
        expect(args['html'], _sampleResultOneSemHtml);
        expect(
          args['baseUrl'],
          'http://results.nith.ac.in/scheme24/studentresult/',
        );
        expect(args['jobName'], '24BCS001_NITH_Result');

        // Second tap reuses cached HTML without refetching.
        await tester.tap(find.byTooltip('Download official PDF'));
        await tester.pumpAndSettle();
        expect(fetchCalls, 1);
      },
    );

    testWidgets(
      'ResultScreen shows Visit Portal fallback if official PDF export fails',
      (tester) async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pdfChannel, (call) async {
              throw PlatformException(
                code: 'pdf_render',
                message: 'WebView render error',
              );
            });

        await tester.pumpWidget(
          MaterialApp(
            home: ResultScreen(
              resultData: _cachedOneSemAlphabetical(),
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: false,
              initialOfficialHtml: _sampleResultOneSemHtml,
              initialOfficialBaseUrl:
                  'http://results.nith.ac.in/scheme24/studentresult/',
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Download official PDF'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Could not create official PDF: WebView render error'),
          findsOneWidget,
        );
        expect(find.text('Visit Portal'), findsOneWidget);
      },
    );

    testWidgets(
      'ResultScreen cancels pending native PDF export when disposed',
      (tester) async {
        final completer = Completer<void>();
        final methods = <String>[];

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pdfChannel, (call) async {
              methods.add(call.method);
              if (call.method == 'exportHtmlResultPdf') {
                await completer.future;
              }
              return null;
            });

        await tester.pumpWidget(
          MaterialApp(
            home: ResultScreen(
              resultData: _cachedOneSemAlphabetical(),
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: false,
              initialOfficialHtml: _sampleResultOneSemHtml,
              initialOfficialBaseUrl:
                  'http://results.nith.ac.in/scheme24/studentresult/',
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Download official PDF'));
        await tester.pump();
        expect(methods, ['exportHtmlResultPdf']);

        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await tester.pump();
        expect(methods, ['exportHtmlResultPdf', 'cancelHtmlResultPdf']);

        completer.complete();
        await tester.pump();
      },
    );

    testWidgets(
      'ResultScreen updates displayed result when on-demand PDF fetch finds newer data',
      (tester) async {
        ResultApiService.testSubmitToCacheOverride = (_) async => true;
        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(cached: false, source: 'MISS');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pdfChannel, (_) async => null);
        NithResultScraper.testFetchOverride = (rollNo, _) async =>
            NithResultScraper.parseResultPage(
              rollNo,
              _sampleResultTwoSemHtml,
            ).withSource(
              rawHtml: _sampleResultTwoSemHtml,
              baseUrl: 'http://results.nith.ac.in/scheme24/studentresult/',
            );

        await tester.pumpWidget(
          MaterialApp(
            home: ResultScreen(
              resultData: _cachedOneSemAlphabetical(),
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Semester 2'), findsNothing);

        await tester.tap(find.byTooltip('Download official PDF'));
        await tester.pumpAndSettle();
        expect(find.text('Semester 2'), findsOneWidget);
      },
    );

    testWidgets(
      'ResultScreen silences pdf_cancelled errors from native layer',
      (tester) async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pdfChannel, (_) async {
              throw PlatformException(
                code: 'pdf_cancelled',
                message: 'Replaced by a newer PDF export request.',
              );
            });

        await tester.pumpWidget(
          MaterialApp(
            home: ResultScreen(
              resultData: _cachedOneSemAlphabetical(),
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: false,
              initialOfficialHtml: _sampleResultOneSemHtml,
              initialOfficialBaseUrl:
                  'http://results.nith.ac.in/scheme24/studentresult/',
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Download official PDF'));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);
      },
    );
  });
}
