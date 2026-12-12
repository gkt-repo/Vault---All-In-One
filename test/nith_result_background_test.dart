import 'dart:convert';

import 'package:campus_vault/features/college/college_models.dart';
import 'package:campus_vault/features/college/college_info_screen.dart';
import 'package:campus_vault/features/college/nith_batch_prefetcher.dart';
import 'package:campus_vault/features/college/nith_result_scraper.dart';
import 'package:campus_vault/features/college/result_api_service.dart';
import 'package:campus_vault/features/college/result_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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
    test('bucketNeighbors computes 5-roll buckets starting at 001', () {
      expect(NithBatchPrefetcher.bucketNeighbors('24bcs000'), [
        '24BCS001',
        '24BCS002',
        '24BCS003',
        '24BCS004',
        '24BCS005',
      ]);
      expect(NithBatchPrefetcher.bucketNeighbors('24BCS001'), [
        '24BCS002',
        '24BCS003',
        '24BCS004',
        '24BCS005',
      ]);
      expect(NithBatchPrefetcher.bucketNeighbors('24BCS042'), [
        '24BCS041',
        '24BCS043',
        '24BCS044',
        '24BCS045',
      ]);
      expect(NithBatchPrefetcher.bucketNeighbors('24BCS099'), [
        '24BCS096',
        '24BCS097',
        '24BCS098',
        '24BCS100',
      ]);
      expect(NithBatchPrefetcher.bucketNeighbors('24MCS003'), [
        '24MCS001',
        '24MCS002',
        '24MCS004',
        '24MCS005',
      ]);
      expect(NithBatchPrefetcher.bucketNeighbors('24BCS'), isEmpty);
    });

    test(
      'prefetchBucket skips already cached rolls, stops on 2 misses, and avoids re-scanning in same session',
      () async {
        NithBatchPrefetcher.stepDelay = Duration.zero;
        final scraped = <String>[];
        final submitted = <String>[];

        ResultApiService.testCheckCacheOverride = (rollNo) async {
          if (rollNo == '24BCS061') {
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
          if (rollNo == '24BCS063' || rollNo == '24BCS064') {
            return const NithScrapeOutcome.notFound();
          }
          return NithResultScraper.parseResultPage(
            rollNo,
            _sampleResultOneSemHtml.replaceAll('24BCS001', rollNo),
          );
        };
        ResultApiService.testSubmitToCacheOverride = (payload) async {
          submitted.add(payload['rollNo'] as String);
          return true;
        };

        // 24BCS062 triggers bucket 061, 063, 064, 065.
        // 061 is cached (skipped), 063 & 064 are notFound -> stops before 065.
        final savedFirst = await NithBatchPrefetcher.prefetchBucket(
          rollNo: '24BCS062',
          year: '24',
        );
        expect(savedFirst, 0);
        expect(scraped, ['24BCS063', '24BCS064']);
        expect(submitted, isEmpty);

        // Next, search 24BCS001 -> 002..005 all uncached & valid.
        scraped.clear();
        final savedSecond = await NithBatchPrefetcher.prefetchBucket(
          rollNo: '24BCS001',
          year: '24',
        );
        expect(savedSecond, 4);
        expect(scraped, ['24BCS002', '24BCS003', '24BCS004', '24BCS005']);
        expect(submitted, ['24BCS002', '24BCS003', '24BCS004', '24BCS005']);

        // Re-running 24BCS001 in same session does not re-scrape 002..005.
        scraped.clear();
        final savedThird = await NithBatchPrefetcher.prefetchBucket(
          rollNo: '24BCS001',
          year: '24',
        );
        expect(savedThird, 0);
        expect(scraped, isEmpty);
      },
    );

    test('prefetchBucket aborts immediately on backend ERROR', () async {
      NithBatchPrefetcher.stepDelay = Duration.zero;
      var scrapeCount = 0;

      ResultApiService.testCheckCacheOverride = (_) async =>
          const ResultApiResponse(cached: false, source: 'ERROR');
      NithResultScraper.testFetchOverride = (_, _) async {
        scrapeCount++;
        return const NithScrapeOutcome.notFound();
      };

      final saved = await NithBatchPrefetcher.prefetchBucket(
        rollNo: '24BCS011',
        year: '24',
      );
      expect(saved, 0);
      expect(scrapeCount, 0);
    });

    testWidgets(
      'ResultScreen prefetches bucket neighbors and unlocks rankings when newly cached',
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
          if (rollNo == '24BCS001' && cachedRolls.length >= 5) {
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

        expect(find.text('Rankings Locked 🔒'), findsOneWidget);

        await tester.pumpAndSettle();

        expect(cachedRolls, containsAll(['24BCS002', '24BCS003', '24BCS004', '24BCS005']));
        expect(find.text('#3'), findsOneWidget);
        expect(find.text('#12'), findsOneWidget);
      },
    );

    testWidgets(
      'ResultScreen cancels pending bucket delay cleanly on dispose',
      (tester) async {
        NithBatchPrefetcher.stepDelay = const Duration(seconds: 5);
        ResultApiService.testCheckCacheOverride = (_) async =>
            const ResultApiResponse(cached: false, source: 'NITH');
        NithResultScraper.testFetchOverride = (_, _) async =>
            const NithScrapeOutcome.notFound();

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

        await tester.pump();
        // Pop/replace the widget while the 5s delay timer is pending.
        await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
        await tester.pumpAndSettle();
      },
    );
  });
}
