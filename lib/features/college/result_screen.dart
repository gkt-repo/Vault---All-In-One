import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'college_models.dart';
import 'result_webview_screen.dart';
import 'result_api_service.dart';

class ResultScreen extends StatefulWidget {
  final CachedStudentResult resultData;
  final String year;
  final String officialUrl;

  const ResultScreen({
    super.key,
    required this.resultData,
    required this.year,
    required this.officialUrl,
  });

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  bool _isRefreshing = false;

  Future<void> _forceRefresh() async {
    setState(() => _isRefreshing = true);
    await ResultApiService.refreshResult(widget.resultData.rollNo);
    if (!mounted) return;
    setState(() => _isRefreshing = false);
    
    // After clearing the cache, open the WebView to re-fetch the latest data.
    // The next time the user searches, it will be cached again.
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ResultWebViewScreen(
          rollNumber: widget.resultData.rollNo,
          year: widget.year,
          initialUrl: widget.officialUrl,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Result Analytics'),
        actions: [
          if (_isRefreshing)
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
              tooltip: 'Force refresh from server',
              onPressed: _forceRefresh,
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildStudentInfo(context),
            const SizedBox(height: 16),
            _buildHighlights(context),
            const SizedBox(height: 16),
            _buildRankings(context),
            const SizedBox(height: 16),
            if (widget.resultData.semesterResults.isNotEmpty)
              _buildTrendChart(context),
            const SizedBox(height: 16),
            ...widget.resultData.semesterResults.map((sem) => _buildSemesterCard(context, sem)),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ResultWebViewScreen(
                      rollNumber: widget.resultData.rollNo,
                      year: widget.year,
                      initialUrl: widget.officialUrl,
                    ),
                  ),
                );
              },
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
              widget.resultData.name,
              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Roll No: ${widget.resultData.rollNo}',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '${widget.resultData.programme} in ${widget.resultData.branch}',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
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
            value: widget.resultData.cgpa.toStringAsFixed(2),
            color: Colors.blue,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _StatCard(
            title: 'Latest SGPA',
            value: widget.resultData.sgpa.toStringAsFixed(2),
            color: Colors.teal,
          ),
        ),
      ],
    );
  }

  Widget _buildRankings(BuildContext context) {
    // Full locked state — branch threshold not yet met
    if (widget.resultData.rankings.branchRank == 0) {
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
              _RankBadge(label: 'Branch Rank', rank: widget.resultData.rankings.branchRank),
              _RankBadge(label: 'Year Rank', rank: widget.resultData.rankings.yearRank),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTrendChart(BuildContext context) {
    final semesters = widget.resultData.semesterResults;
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
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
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
                      spots: semesters.map((s) => FlSpot(s.semester.toDouble(), s.sgpa)).toList(),
                      isCurved: true,
                      color: Theme.of(context).colorScheme.primary,
                      barWidth: 3,
                      isStrokeCapRound: true,
                      dotData: const FlDotData(show: true),
                      belowBarData: BarAreaData(
                        show: true,
                        color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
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
        subtitle: Text('SGPA: ${sem.sgpa.toStringAsFixed(2)} | CGPA: ${sem.cgpa.toStringAsFixed(2)}'),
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
                rows: sem.subjects.map((sub) => DataRow(
                  cells: [
                    DataCell(Text(sub.subjectCode)),
                    DataCell(Text(sub.subjectName)),
                    DataCell(Text(sub.credits.toString())),
                    DataCell(Text(sub.grade, style: const TextStyle(fontWeight: FontWeight.bold))),
                  ],
                )).toList(),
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

  const _StatCard({required this.title, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: color.withOpacity(0.1),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(title, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(value, style: TextStyle(color: color, fontSize: 24, fontWeight: FontWeight.bold)),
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
