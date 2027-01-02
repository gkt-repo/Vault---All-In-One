import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'college_models.dart';
import 'nith_batch_prefetcher.dart';
import 'nith_result_scraper.dart';
import 'rankings_list_screen.dart';
import 'result_api_service.dart';
import 'result_webview_screen.dart';

class ResultScreen extends StatefulWidget {
  final CachedStudentResult resultData;
  final String year;
  final String officialUrl;
  final bool checkUpdatesOnOpen;
  final String? initialOfficialHtml;
  final String? initialOfficialBaseUrl;

  const ResultScreen({
    super.key,
    required this.resultData,
    required this.year,
    required this.officialUrl,
    this.checkUpdatesOnOpen = true,
    this.initialOfficialHtml,
    this.initialOfficialBaseUrl,
  });

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  static const _resultPdfChannel = MethodChannel(
    'com.gulshan.allinone/result_pdf',
  );
  late CachedStudentResult _resultData;
  String? _officialHtml;
  String? _officialBaseUrl;
  bool _isBackgroundChecking = false;
  bool _isManualRefreshing = false;
  bool _isDownloadingPdf = false;
  bool _startedNativePdfExport = false;
  bool _nextPrefetchStarted = false;

  @override
  void dispose() {
    if (_startedNativePdfExport) {
      _startedNativePdfExport = false;
      unawaited(
        _resultPdfChannel
            .invokeMethod<void>('cancelHtmlResultPdf')
            .catchError((_) {}),
      );
    }
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _resultData = widget.resultData;
    _officialHtml = widget.initialOfficialHtml;
    _officialBaseUrl = widget.initialOfficialBaseUrl;
    if (widget.checkUpdatesOnOpen) {
      final syncFuture = _syncWithOfficialPortal(isManual: false);
      unawaited(_startNextPrefetch(waitBeforeStart: syncFuture));
    } else {
      unawaited(_startNextPrefetch());
    }
  }

  Future<void> _startNextPrefetch({Future<void>? waitBeforeStart}) async {
    if (_nextPrefetchStarted || !mounted) {
      return;
    }
    _nextPrefetchStarted = true;

    final savedCount = await NithBatchPrefetcher.prefetchNext(
      rollNo: _resultData.rollNo,
      year: widget.year,
      waitBeforeStart: waitBeforeStart,
    );
    if (!mounted || savedCount <= 0) return;

    final cacheResp = await ResultApiService.checkCache(_resultData.rollNo);
    if (!mounted) return;
    if (cacheResp.cached && cacheResp.data != null) {
      setState(() => _resultData = cacheResp.data!);
    }
  }

  Future<void> _syncWithOfficialPortal({required bool isManual}) async {
    if (_isBackgroundChecking || _isManualRefreshing) return;

    setState(() {
      if (isManual) {
        _isManualRefreshing = true;
      } else {
        _isBackgroundChecking = true;
      }
    });

    try {
      final outcome = await NithResultScraper.fetchResult(
        _resultData.rollNo,
        widget.year,
      );
      if (!mounted) return;

      if (outcome.status == NithScrapeStatus.found && outcome.result != null) {
        if (outcome.rawHtml != null && outcome.rawHtml!.trim().isNotEmpty) {
          _officialHtml = outcome.rawHtml;
          _officialBaseUrl = outcome.baseUrl;
        }
        final updated = await _applyFreshResultIfChanged(
          outcome.result!,
          showUpdatedSnackBar: true,
        );
        if (!mounted) return;
        if (!updated && isManual) {
          final cacheResp = await ResultApiService.checkCache(
            _resultData.rollNo,
          );
          if (!mounted) return;
          if (cacheResp.cached && cacheResp.data != null) {
            setState(() => _resultData = cacheResp.data!);
          }
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(
                content: Text('Result is already up to date.'),
                persist: false,
              ),
            );
        }
      } else if (isManual) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                outcome.message ?? 'Could not refresh from NITH portal.',
              ),
              duration: const Duration(seconds: 5),
              persist: false,
              action: SnackBarAction(
                label: 'Visit Portal',
                onPressed: _openOfficialPortal,
              ),
            ),
          );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isBackgroundChecking = false;
          _isManualRefreshing = false;
        });
      }
    }
  }

  Future<bool> _applyFreshResultIfChanged(
    ParsedNithResult fresh, {
    required bool showUpdatedSnackBar,
  }) async {
    if (!NithResultScraper.hasResultChanged(_resultData, fresh)) {
      return false;
    }

    final saved = await ResultApiService.submitToCache(fresh.toCachePayload());
    CachedStudentResult? reloaded;
    if (saved) {
      final cacheResp = await ResultApiService.checkCache(_resultData.rollNo);
      if (cacheResp.cached) {
        reloaded = cacheResp.data;
      }
    }
    if (!mounted) return true;

    final updatedData =
        reloaded ??
        fresh.toCachedStudentResult(
          rankings: _resultData.rankings,
          branch: _resultData.branch,
          programme: _resultData.programme,
          batch: _resultData.batch,
        );

    setState(() => _resultData = updatedData);
    if (showUpdatedSnackBar) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Result updated from official NITH portal.'),
            persist: false,
          ),
        );
    }
    return true;
  }

  void _showPdfErrorSnackBar(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 5),
          persist: false,
          action: SnackBarAction(
            label: 'Visit Portal',
            onPressed: _openOfficialPortal,
          ),
        ),
      );
  }

  Future<void> _downloadOfficialPdf() async {
    if (_isDownloadingPdf) return;
    setState(() => _isDownloadingPdf = true);

    try {
      var html = _officialHtml;
      var baseUrl = _officialBaseUrl;

      if (html == null || html.trim().isEmpty) {
        final outcome = await NithResultScraper.fetchResult(
          _resultData.rollNo,
          widget.year,
        );
        if (!mounted) return;
        if (outcome.status != NithScrapeStatus.found ||
            outcome.rawHtml == null ||
            outcome.rawHtml!.trim().isEmpty) {
          _showPdfErrorSnackBar(
            outcome.message ??
                'Could not fetch official result page for PDF export.',
          );
          return;
        }
        html = outcome.rawHtml!;
        baseUrl = outcome.baseUrl;
        _officialHtml = html;
        _officialBaseUrl = baseUrl;
        if (outcome.result != null) {
          await _applyFreshResultIfChanged(
            outcome.result!,
            showUpdatedSnackBar: true,
          );
          if (!mounted) return;
        }
      }

      _startedNativePdfExport = true;
      await _resultPdfChannel.invokeMethod<void>('exportHtmlResultPdf', {
        'html': html,
        'baseUrl': baseUrl ?? widget.officialUrl,
        'jobName': '${_resultData.rollNo}_NITH_Result',
      });
    } on PlatformException catch (error) {
      if (!mounted || error.code == 'pdf_cancelled') return;
      _showPdfErrorSnackBar(
        'Could not create official PDF: ${error.message ?? error.code}',
      );
    } catch (error) {
      if (!mounted) return;
      _showPdfErrorSnackBar('Could not create official PDF: $error');
    } finally {
      _startedNativePdfExport = false;
      if (mounted) setState(() => _isDownloadingPdf = false);
    }
  }

  Future<void> _openOfficialPortal() async {
    final updatedInWebView = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ResultWebViewScreen(
          rollNumber: _resultData.rollNo,
          year: widget.year,
          initialUrl: widget.officialUrl,
        ),
      ),
    );
    if (!mounted) return;
    if (updatedInWebView == true) {
      _officialHtml = null;
      _officialBaseUrl = null;
      final cacheResp = await ResultApiService.checkCache(_resultData.rollNo);
      if (!mounted) return;
      if (cacheResp.cached && cacheResp.data != null) {
        setState(() => _resultData = cacheResp.data!);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _isBackgroundChecking || _isManualRefreshing;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Result Analytics'),
        actions: [
          if (_isDownloadingPdf)
            const Padding(
              padding: EdgeInsets.all(16.0),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.picture_as_pdf_outlined),
              tooltip: 'Download official PDF',
              onPressed: _downloadOfficialPdf,
            ),
          if (_isManualRefreshing)
            const Padding(
              padding: EdgeInsets.all(16.0),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh from NITH portal',
              onPressed: busy
                  ? null
                  : () => _syncWithOfficialPortal(isManual: true),
            ),
        ],
        bottom: _isBackgroundChecking
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_isBackgroundChecking)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.sync,
                      size: 16,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Checking official portal for updates…',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            _buildStudentInfo(context),
            const SizedBox(height: 16),
            _buildHighlights(context),
            const SizedBox(height: 16),
            _buildRankings(context),
            const SizedBox(height: 16),
            if (_resultData.semesterResults.length >= 2) ...[
              _buildTrendChart(context),
              const SizedBox(height: 16),
            ],
            ..._resultData.semesterResults.map(
              (sem) => _buildSemesterCard(context, sem),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _isDownloadingPdf ? null : _downloadOfficialPdf,
              icon: _isDownloadingPdf
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.picture_as_pdf_outlined),
              label: Text(
                _isDownloadingPdf
                    ? 'Preparing Official PDF…'
                    : 'Download Official PDF',
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _openOfficialPortal,
              icon: const Icon(Icons.open_in_browser),
              label: const Text('View Original on NITH Portal'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStudentInfo(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _resultData.name,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Roll No: ${_resultData.rollNo}',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '${_resultData.programme} in ${_resultData.branch}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHighlights(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _StatCard(
            title: 'CGPA',
            value: _resultData.cgpa.toStringAsFixed(2),
            color: Colors.blue,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _StatCard(
            title: 'Latest SGPA',
            value: _resultData.sgpa.toStringAsFixed(2),
            color: Colors.teal,
          ),
        ),
      ],
    );
  }

  void _openRankings(RankingListScope scope) {
    final batch = _resultData.batch.trim().isNotEmpty
        ? _resultData.batch.trim()
        : widget.year.trim();
    final rank = scope == RankingListScope.branch
        ? _resultData.rankings.branchRank
        : _resultData.rankings.yearRank;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RankingsListScreen(
          scope: scope,
          batch: batch,
          branch: _resultData.branch,
          programme: _resultData.programme,
          highlightRollNo: _resultData.rollNo,
          highlightName: _resultData.name,
          highlightRank: rank,
          highlightCgpa: _resultData.cgpa,
        ),
      ),
    );
  }

  Widget _buildRankings(BuildContext context) {
    // Fallback when rankings have not been synced from the backend yet
    if (_resultData.rankings.branchRank == 0) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Rankings Unavailable',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              'Rankings will appear once this result is synced with the server.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      );
    }

    final batch = _resultData.batch.trim().isNotEmpty
        ? _resultData.batch.trim()
        : widget.year.trim();
    final canOpenBranch =
        _resultData.rankings.branchRank > 0 &&
        batch.isNotEmpty &&
        _resultData.branch.trim().isNotEmpty &&
        _resultData.programme.trim().isNotEmpty;
    final canOpenYear =
        _resultData.rankings.yearRank > 0 && batch.isNotEmpty;

    // Rankings available — show both badges
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Rankings',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          const SizedBox(height: 2),
          Text(
            'Tap a rank to view full list',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _RankBadge(
                label: 'Branch Rank',
                rank: _resultData.rankings.branchRank,
                onTap: canOpenBranch
                    ? () => _openRankings(RankingListScope.branch)
                    : null,
              ),
              _RankBadge(
                label: 'Year Rank',
                rank: _resultData.rankings.yearRank,
                onTap: canOpenYear
                    ? () => _openRankings(RankingListScope.year)
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTrendChart(BuildContext context) {
    final semesters = [..._resultData.semesterResults]
      ..sort((a, b) => a.semester.compareTo(b.semester));
    if (semesters.length < 2) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('SGPA Trend', style: theme.textTheme.titleMedium),
            const SizedBox(height: 24),
            SizedBox(
              height: 200,
              child: LineChart(
                LineChartData(
                  gridData: const FlGridData(show: false),
                  lineTouchData: LineTouchData(
                    touchSpotThreshold: double.infinity,
                    touchTooltipData: LineTouchTooltipData(
                      tooltipBorderRadius: BorderRadius.circular(8),
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      getTooltipColor: (_) => scheme.primary,
                      getTooltipItems: (touchedSpots) => touchedSpots
                          .map(
                            (spot) => LineTooltipItem(
                              'Sem ${spot.x.toInt()}\n${spot.y.toStringAsFixed(2)}',
                              (theme.textTheme.labelMedium ?? const TextStyle())
                                  .copyWith(
                                    color: scheme.onPrimary,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                  titlesData: FlTitlesData(
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 1,
                        getTitlesWidget: (value, meta) {
                          // Ignore non-integer values just in case
                          if (value % 1 != 0) return const SizedBox.shrink();
                          return Text('Sem ${value.toInt()}');
                        },
                        reservedSize: 30,
                      ),
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  lineBarsData: [
                    LineChartBarData(
                      spots: semesters
                          .map((s) => FlSpot(s.semester.toDouble(), s.sgpa))
                          .toList(),
                      isCurved: true,
                      color: scheme.primary,
                      barWidth: 3,
                      isStrokeCapRound: true,
                      dotData: const FlDotData(show: true),
                      belowBarData: BarAreaData(
                        show: true,
                        color: scheme.primary.withValues(alpha: 0.1),
                      ),
                    ),
                  ],
                  minY: 0,
                  maxY: 10,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSemesterCard(BuildContext context, SemesterResult sem) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        title: Text('Semester ${sem.semester}'),
        subtitle: Text(
          'SGPA: ${sem.sgpa.toStringAsFixed(2)} | CGPA: ${sem.cgpa.toStringAsFixed(2)}',
        ),
        children: [
          if (sem.subjects.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const [
                  DataColumn(label: Text('Code')),
                  DataColumn(label: Text('Subject')),
                  DataColumn(label: Text('Cr')),
                  DataColumn(label: Text('Grade')),
                ],
                rows: sem.subjects
                    .map(
                      (sub) => DataRow(
                        cells: [
                          DataCell(Text(sub.subjectCode)),
                          DataCell(Text(sub.subjectName)),
                          DataCell(Text(sub.credits.toString())),
                          DataCell(
                            Text(
                              sub.grade,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                    .toList(),
              ),
            ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String title;
  final String value;
  final Color color;

  const _StatCard({
    required this.title,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      color: color.withValues(alpha: 0.1),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(
              title,
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: TextStyle(
                color: color,
                fontSize: 24,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RankBadge extends StatelessWidget {
  final String label;
  final int rank;
  final VoidCallback? onTap;

  const _RankBadge({required this.label, required this.rank, this.onTap});

  @override
  Widget build(BuildContext context) {
    final isLocked = rank == 0;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isLocked
                  ? scheme.surfaceContainerHighest
                  : scheme.primaryContainer,
              border: isLocked
                  ? Border.all(
                      color: scheme.outlineVariant,
                      width: 1.5,
                    )
                  : null,
            ),
            alignment: Alignment.center,
            child: isLocked
                ? Icon(
                    Icons.lock_rounded,
                    size: 22,
                    color: scheme.onSurfaceVariant,
                  )
                : Text(
                    '#$rank',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: rank >= 100 ? 14 : 18,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          Text(label, style: theme.textTheme.bodySmall),
          if (isLocked)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Unavailable',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 10,
                ),
              ),
            )
          else if (onTap != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'View list',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.primary,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 14,
                    color: scheme.primary,
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    if (onTap == null) return content;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: content,
      ),
    );
  }
}
