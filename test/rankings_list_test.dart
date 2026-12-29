import 'package:campus_vault/features/college/college_models.dart';
import 'package:campus_vault/features/college/nith_batch_prefetcher.dart';
import 'package:campus_vault/features/college/result_api_service.dart';
import 'package:campus_vault/features/college/result_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

CachedStudentResult _sampleStudent() => const CachedStudentResult(
  rollNo: '24BCS001',
  name: 'Aarav Sharma',
  branch: 'Computer Science & Engineering',
  programme: 'B.Tech',
  batch: '24',
  latestSemester: 3,
  cgpa: 9.10,
  sgpa: 9.20,
  rankings: ResultRanking(branchRank: 2, yearRank: 3),
  semesterResults: [
    SemesterResult(
      semester: 1,
      sgpa: 9.0,
      cgpa: 9.0,
      subjects: [
        SubjectGrade(
          subjectCode: 'CS-111',
          subjectName: 'Programming in C',
          credits: 4,
          grade: 'A',
          gradePoints: 36,
        ),
      ],
    ),
  ],
);

void main() {
  setUp(() {
    NithBatchPrefetcher.enabled = false;
  });

  tearDown(() {
    NithBatchPrefetcher.resetForTesting();
    ResultApiService.testFetchRankingsOverride = null;
  });

  test('RankingEntry.fromJson parses numeric fields cleanly', () {
    final entry = RankingEntry.fromJson({
      'rank': 2,
      'rollNo': '24BCS001',
      'name': 'Aarav Sharma',
      'branch': 'Computer Science & Engineering',
      'programme': 'B.Tech',
      'latestSemester': 3,
      'cgpa': 9,
      'sgpa': 9.25,
    });

    expect(entry.rank, 2);
    expect(entry.rollNo, '24BCS001');
    expect(entry.name, 'Aarav Sharma');
    expect(entry.cgpa, 9.0);
    expect(entry.sgpa, 9.25);
  });

  testWidgets(
    'tapping Branch Rank opens branch leaderboard with roll no, name, rank, and search',
    (tester) async {
      RankingListScope? requestedScope;
      String? requestedBatch;
      String? requestedBranch;
      String? requestedProgramme;

      ResultApiService.testFetchRankingsOverride = ({
        required scope,
        required batch,
        branch,
        programme,
      }) async {
        requestedScope = scope;
        requestedBatch = batch;
        requestedBranch = branch;
        requestedProgramme = programme;
        return const RankingsLookupResult(
          status: RankingsLookupStatus.ok,
          data: RankingsListData(
            scope: RankingListScope.branch,
            batch: '24',
            branch: 'Computer Science & Engineering',
            programme: 'B.Tech',
            total: 3,
            entries: [
              RankingEntry(
                rank: 1,
                rollNo: '24BCS002',
                name: 'Zara Khan',
                branch: 'Computer Science & Engineering',
                programme: 'B.Tech',
                latestSemester: 3,
                cgpa: 9.45,
                sgpa: 9.6,
              ),
              RankingEntry(
                rank: 2,
                rollNo: '24BCS001',
                name: 'Aarav Sharma',
                branch: 'Computer Science & Engineering',
                programme: 'B.Tech',
                latestSemester: 3,
                cgpa: 9.10,
                sgpa: 9.2,
              ),
              RankingEntry(
                rank: 2,
                rollNo: '24BCS003',
                name: 'Kabir Verma',
                branch: 'Computer Science & Engineering',
                programme: 'B.Tech',
                latestSemester: 3,
                cgpa: 9.10,
                sgpa: 9.0,
              ),
            ],
          ),
        );
      };

      await tester.pumpWidget(
        MaterialApp(
          home: ResultScreen(
            resultData: _sampleStudent(),
            year: '24',
            officialUrl: 'http://results.nith.ac.in/',
            checkUpdatesOnOpen: false,
          ),
        ),
      );

      await tester.tap(find.text('Branch Rank'));
      await tester.pumpAndSettle();

      expect(requestedScope, RankingListScope.branch);
      expect(requestedBatch, '24');
      expect(requestedBranch, 'Computer Science & Engineering');
      expect(requestedProgramme, 'B.Tech');

      expect(find.text('Branch Rankings'), findsOneWidget);
      expect(find.text('Zara Khan'), findsOneWidget);
      expect(find.text('24BCS002'), findsOneWidget);
      expect(find.text('Aarav Sharma'), findsOneWidget);
      expect(find.text('24BCS001'), findsOneWidget);
      expect(find.text('Kabir Verma'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.text('3 students'), findsOneWidget);

      // Search filters by roll number or name.
      await tester.enterText(find.byType(TextField), '24bcs003');
      await tester.pumpAndSettle();
      expect(find.text('Kabir Verma'), findsOneWidget);
      expect(find.text('Zara Khan'), findsNothing);
      expect(find.text('1 of 3 matching'), findsOneWidget);

      // Unmatched search shows Clear search button.
      await tester.enterText(find.byType(TextField), 'notfound');
      await tester.pumpAndSettle();
      expect(find.text('No matching students'), findsOneWidget);
      await tester.tap(find.text('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Zara Khan'), findsOneWidget);
    },
  );

  testWidgets(
    'tapping Year Rank opens year-wise leaderboard showing branch subtitles and branch search',
    (tester) async {
      RankingListScope? requestedScope;
      String? requestedBranch;
      String? requestedProgramme;

      ResultApiService.testFetchRankingsOverride = ({
        required scope,
        required batch,
        branch,
        programme,
      }) async {
        requestedScope = scope;
        requestedBranch = branch;
        requestedProgramme = programme;
        return const RankingsLookupResult(
          status: RankingsLookupStatus.ok,
          data: RankingsListData(
            scope: RankingListScope.year,
            batch: '24',
            total: 2,
            entries: [
              RankingEntry(
                rank: 1,
                rollNo: '24BEC005',
                name: 'Meera Nair',
                branch: 'Electronics & Communication Engineering',
                programme: 'B.Tech',
                latestSemester: 3,
                cgpa: 9.70,
                sgpa: 9.8,
              ),
              RankingEntry(
                rank: 3,
                rollNo: '24BCS001',
                name: 'Aarav Sharma',
                branch: 'Computer Science & Engineering',
                programme: 'B.Tech',
                latestSemester: 3,
                cgpa: 9.10,
                sgpa: 9.2,
              ),
            ],
          ),
        );
      };

      await tester.pumpWidget(
        MaterialApp(
          home: ResultScreen(
            resultData: _sampleStudent(),
            year: '24',
            officialUrl: 'http://results.nith.ac.in/',
            checkUpdatesOnOpen: false,
          ),
        ),
      );

      await tester.tap(find.text('Year Rank'));
      await tester.pumpAndSettle();

      expect(requestedScope, RankingListScope.year);
      expect(requestedBranch, isNull);
      expect(requestedProgramme, isNull);

      expect(find.text('Year Rankings'), findsOneWidget);
      expect(find.text('Batch 2024 • All branches'), findsOneWidget);
      expect(
        find.text('Electronics & Communication Engineering • B.Tech'),
        findsOneWidget,
      );
      expect(find.text('Meera Nair'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'electronics');
      await tester.pumpAndSettle();
      expect(find.text('Meera Nair'), findsOneWidget);
      expect(find.text('Aarav Sharma'), findsNothing);
    },
  );

  testWidgets(
    'shows friendly message when backend lacks rankings endpoint and recovers on Retry',
    (tester) async {
      var attempt = 0;
      ResultApiService.testFetchRankingsOverride = ({
        required scope,
        required batch,
        branch,
        programme,
      }) async {
        attempt++;
        if (attempt == 1) {
          return const RankingsLookupResult(
            status: RankingsLookupStatus.unsupported,
          );
        }
        return const RankingsLookupResult(
          status: RankingsLookupStatus.ok,
          data: RankingsListData(
            scope: RankingListScope.branch,
            batch: '24',
            branch: 'Computer Science & Engineering',
            programme: 'B.Tech',
            total: 1,
            entries: [
              RankingEntry(
                rank: 1,
                rollNo: '24BCS001',
                name: 'Aarav Sharma',
                branch: 'Computer Science & Engineering',
                programme: 'B.Tech',
                latestSemester: 3,
                cgpa: 9.10,
                sgpa: 9.2,
              ),
            ],
          ),
        );
      };

      await tester.pumpWidget(
        MaterialApp(
          home: ResultScreen(
            resultData: _sampleStudent(),
            year: '24',
            officialUrl: 'http://results.nith.ac.in/',
            checkUpdatesOnOpen: false,
          ),
        ),
      );

      await tester.tap(find.text('Branch Rank'));
      await tester.pumpAndSettle();

      expect(find.text('Rankings list unavailable'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('Aarav Sharma'), findsOneWidget);
      expect(find.text('1 student'), findsOneWidget);
    },
  );
}
