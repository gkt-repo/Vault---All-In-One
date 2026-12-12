import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'college_models.dart';
import 'nith_batch_prefetcher.dart';
import 'nith_result_scraper.dart';
import 'result_api_service.dart';
import 'result_webview_screen.dart';

class ResultScreen extends StatefulWidget {
  final CachedStudentResult resultData;
  final String year;
  final String officialUrl;
  final bool checkUpdatesOnOpen;

  const ResultScreen({
    super.key,
    required this.resultData,
    required this.year,
    required this.officialUrl,
    this.checkUpdatesOnOpen = true,
  });

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  late CachedStudentResult _resultData;
  final PrefetchCancelToken _prefetchToken = PrefetchCancelToken();
  bool _isBackgroundChecking = false;
  bool _isManualRefreshing = false;
  bool _bucketPrefetchStarted = false;

  @override
  void initState() {
    super.initState();
    _resultData = widget.resultData;
    if (widget.checkUpdatesOnOpen) {
      unawaited(_syncWithOfficialPortal(isManual: false));
    } else {
      unawaited(_startBucketPrefetch());
    }
  }

  @override
  void dispose() {
    _prefetchToken.cancel();
    super.dispose();
  }

  Future<void> _startBucketPrefetch() async {
    if (_bucketPrefetchStarted || !mounted || _prefetchToken.isCancelled) {
      return;
    }
    _bucketPrefetchStarted = true;

    final savedCount = await NithBatchPrefetcher.prefetchBucket(
      rollNo: _resultData.rollNo,
      year: widget.year,
      cancelToken: _prefetchToken,
    );
    if (!mounted || _prefetchToken.isCancelled || savedCount <= 0) return;

    if (_resultData.rankings.branchRank == 0 ||
        _resultData.rankings.yearRank == 0) {
      final cacheResp = await ResultApiService.checkCache(_resultData.rollNo);
      if (!mounted || _prefetchToken.isCancelled) return;
      if (cacheResp.cached && cacheResp.data != null) {
        setState(() => _resultData = cacheResp.data!);
      }
    }
  }

  Future<void> _syncWithOfficialPortal({required bool isManual}) async {
    if (_isBackgroundChecking || _isManualRefreshing) return;
    if (isManual) {
      _prefetchToken.cancel();
    }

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
        final fresh = outcome.result!;
        final changed = NithResultScraper.hasResultChanged(_resultData, fresh);

        if (changed) {
          final saved = await ResultApiService.submitToCache(
            fresh.toCachePayload(),
          );
          CachedStudentResult? reloaded;
          if (saved) {
            final cacheResp = await ResultApiService.checkCache(
              _resultData.rollNo,
            );
            if (cacheResp.cached) {
              reloaded = cacheResp.data;
            }
          }
          if (!mounted) return;

          final updatedData =
              reloaded ??
              fresh.toCachedStudentResult(
                rankings: _resultData.rankings,
                branch: _resultData.branch,
                programme: _resultData.programme,
                batch: _resultData.batch,
              );

          setState(() => _resultData = updatedData);
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(
                content: Text('Result updated from official NITH portal.'),
              ),
            );
        } else if (isManual) {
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
              const SnackBar(content: Text('Result is already up to date.')),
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
        if (!isManual) {
          unawaited(_startBucketPrefetch());
        }
      }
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
                    Text(
                      'Checking official portal for updates…',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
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
            if (_resultData.semesterResults.isNotEmpty)
              _buildTrendChart(context),
            const SizedBox(height: 16),
            ..._resultData.semesterResults.map(
              (sem) => _buildSemesterCard(context, sem),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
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

  Widget _buildRankings(BuildContext context) {
    // Full locked state — branch threshold not yet met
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
              'Rankings Locked 🔒',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              'Rankings unlock once enough students from your batch & branch have checked their results.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      );
    }

    // Branch is unlocked — show both badges (year badge self-locks if yearRank == 0)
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
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _RankBadge(
                label: 'Branch Rank',
                rank: _resultData.rankings.branchRank,
              ),
              _RankBadge(
                label: 'Year Rank',
                rank: _resultData.rankings.yearRank,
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

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('SGPA Trend', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 24),
            SizedBox(
              height: 200,
              child: LineChart(
                LineChartData(
                  gridData: const FlGridData(show: false),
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
                      color: Theme.of(context).colorScheme.primary,
                      barWidth: 3,
                      isStrokeCapRound: true,
                      dotData: const FlDotData(show: true),
                      belowBarData: BarAreaData(
                        show: true,
                        color: Theme.of(
                          context,
                        ).colorScheme.primary.withValues(alpha: 0.1),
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

  const _RankBadge({required this.label, required this.rank});

  @override
  Widget build(BuildContext context) {
    final isLocked = rank == 0;
    return Column(
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isLocked
                ? Theme.of(context).colorScheme.surfaceContainerHighest
                : Theme.of(context).colorScheme.primaryContainer,
            border: isLocked
                ? Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                    width: 1.5,
                  )
                : null,
          ),
          alignment: Alignment.center,
          child: isLocked
              ? Icon(
                  Icons.lock_rounded,
                  size: 22,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                )
              : Text(
                  '#$rank',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: rank >= 100 ? 14 : 18,
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
                ),
        ),
        const SizedBox(height: 8),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        if (isLocked)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              'Not yet unlocked',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontSize: 10,
                  ),
            ),
          ),
      ],
    );
  }
}
