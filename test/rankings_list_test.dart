import 'package:campus_vault/core/theme/app_theme.dart';
import 'package:campus_vault/features/college/college_models.dart';
import 'package:campus_vault/features/college/nith_batch_prefetcher.dart';
import 'package:campus_vault/features/college/result_api_service.dart';
import 'package:campus_vault/features/college/result_screen.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final bright = l1 > l2 ? l1 : l2;
  final dark = l1 > l2 ? l2 : l1;
  return (bright + 0.05) / (dark + 0.05);
}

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
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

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
    'tapping Year Rank opens programme-scoped year leaderboard showing branch subtitles and branch search',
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
            programme: 'B.Tech, Dual Degree & B.Arch',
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
      expect(requestedProgramme, 'B.Tech');

      expect(find.text('Year Rankings'), findsOneWidget);
      expect(find.text('B.Tech, Dual Degree & B.Arch • Batch 2024'), findsOneWidget);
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
    'Year Rank keeps M.Tech separate from B.Tech and omits programme label for older unfiltered responses',
    (tester) async {
      String? requestedProgramme;
      var callCount = 0;

      const mtechStudent = CachedStudentResult(
        rollNo: '26MCS001',
        name: 'Aditya Singh',
        branch: 'Computer Science & Engineering',
        programme: 'M.Tech',
        batch: '26',
        latestSemester: 1,
        cgpa: 9.09,
        sgpa: 9.09,
        rankings: ResultRanking(branchRank: 1, yearRank: 2),
        semesterResults: [],
      );

      ResultApiService.testFetchRankingsOverride = ({
        required scope,
        required batch,
        branch,
        programme,
      }) async {
        requestedProgramme = programme;
        callCount++;
        return RankingsLookupResult(
          status: RankingsLookupStatus.ok,
          data: RankingsListData(
            scope: RankingListScope.year,
            batch: '26',
            programme: callCount == 1 ? 'M.Tech' : null,
            total: 1,
            entries: const [
              RankingEntry(
                rank: 2,
                rollNo: '26MCS001',
                name: 'Aditya Singh',
                branch: 'Computer Science & Engineering',
                programme: 'M.Tech',
                latestSemester: 1,
                cgpa: 9.09,
                sgpa: 9.09,
              ),
            ],
          ),
        );
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: ResultScreen(
            resultData: mtechStudent,
            year: '26',
            officialUrl: 'http://results.nith.ac.in/',
            checkUpdatesOnOpen: false,
          ),
        ),
      );

      await tester.tap(find.text('Year Rank'));
      await tester.pumpAndSettle();

      expect(requestedProgramme, 'M.Tech');
      expect(find.text('M.Tech • Batch 2026'), findsOneWidget);

      await tester.tap(find.byTooltip('Refresh rankings'));
      await tester.pumpAndSettle();

      expect(find.text('Batch 2026 • All branches'), findsOneWidget);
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

  for (final brightness in [Brightness.light, Brightness.dark]) {
    final mode = brightness == Brightness.light ? 'light' : 'dark';

    testWidgets(
      'rankings summary bar and highlighted row stay high-contrast in $mode mode',
      (tester) async {
        final theme = brightness == Brightness.light
            ? AppTheme.light()
            : AppTheme.dark();
        final scheme = theme.colorScheme;

        ResultApiService.testFetchRankingsOverride = ({
          required scope,
          required batch,
          branch,
          programme,
        }) async {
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
                  rank: 2,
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
            theme: theme,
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

        final summaryText = tester.widget<Text>(
          find.text('24BCS001 • Aarav Sharma'),
        );
        final summaryBarFinder = find
            .ancestor(
              of: find.text('24BCS001 • Aarav Sharma'),
              matching: find.byType(Container),
            )
            .first;
        final summaryBar = tester.widget<Container>(summaryBarFinder);
        final summaryDecoration = summaryBar.decoration! as BoxDecoration;
        final summaryBg = Color.alphaBlend(
          summaryDecoration.color!,
          scheme.surfaceContainerHighest,
        );
        expect(
          _contrastRatio(summaryText.style!.color!, summaryBg),
          greaterThanOrEqualTo(4.5),
        );

        final currentRowMaterial = tester.widget<Material>(
          find
              .ancestor(
                of: find.text('You'),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(currentRowMaterial.color, scheme.primaryContainer);
        final rowBg = Color.alphaBlend(
          currentRowMaterial.color!,
          theme.scaffoldBackgroundColor,
        );
        final rollNoText = tester.widget<Text>(find.text('24BCS001'));
        expect(
          _contrastRatio(rollNoText.style!.color!, rowBg),
          greaterThanOrEqualTo(4.5),
        );
      },
    );

    testWidgets(
      'SGPA trend chart tooltip has high contrast and wide touch area in $mode mode',
      (tester) async {
        final theme = brightness == Brightness.light
            ? AppTheme.light()
            : AppTheme.dark();
        final scheme = theme.colorScheme;

        const multiSemStudent = CachedStudentResult(
          rollNo: '24BCS001',
          name: 'Aarav Sharma',
          branch: 'Computer Science & Engineering',
          programme: 'B.Tech',
          batch: '24',
          latestSemester: 2,
          cgpa: 9.10,
          sgpa: 9.20,
          rankings: ResultRanking(branchRank: 2, yearRank: 3),
          semesterResults: [
            SemesterResult(semester: 1, sgpa: 8.80, cgpa: 8.80, subjects: []),
            SemesterResult(semester: 2, sgpa: 9.20, cgpa: 9.00, subjects: []),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const ResultScreen(
              resultData: multiSemStudent,
              year: '24',
              officialUrl: 'http://results.nith.ac.in/',
              checkUpdatesOnOpen: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final chart = tester.widget<LineChart>(find.byType(LineChart));
        final touchData = chart.data.lineTouchData;
        expect(touchData.touchSpotThreshold, double.infinity);

        final tooltipData = touchData.touchTooltipData;
        expect(tooltipData.fitInsideHorizontally, isTrue);
        expect(tooltipData.fitInsideVertically, isTrue);

        final bar = chart.data.lineBarsData.single;
        final spot = LineBarSpot(bar, 0, bar.spots.last);
        final tooltipBg = tooltipData.getTooltipColor(spot);
        final tooltipItem = tooltipData.getTooltipItems([spot]).single!;

        expect(tooltipItem.text, 'Sem 2\n9.20');
        expect(
          _contrastRatio(tooltipItem.textStyle.color!, tooltipBg),
          greaterThanOrEqualTo(4.5),
        );
        expect(tooltipBg, scheme.primary);
        expect(tooltipItem.textStyle.color, scheme.onPrimary);

        // Touch well away from either dot's vertical line and verify no crash.
        final chartRect = tester.getRect(find.byType(LineChart));
        final gesture = await tester.startGesture(
          Offset(chartRect.left + chartRect.width * 0.35, chartRect.center.dy),
        );
        await tester.pump();
        await gesture.up();
        await tester.pump();
      },
    );
  }
}
