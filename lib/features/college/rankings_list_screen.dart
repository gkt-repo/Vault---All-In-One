import 'package:flutter/material.dart';

import 'college_models.dart';
import 'result_api_service.dart';

class RankingsListScreen extends StatefulWidget {
  final RankingListScope scope;
  final String batch;
  final String branch;
  final String programme;
  final String highlightRollNo;
  final String highlightName;
  final int highlightRank;
  final double highlightCgpa;

  const RankingsListScreen({
    super.key,
    required this.scope,
    required this.batch,
    required this.branch,
    required this.programme,
    required this.highlightRollNo,
    required this.highlightName,
    required this.highlightRank,
    required this.highlightCgpa,
  });

  @override
  State<RankingsListScreen> createState() => _RankingsListScreenState();
}

class _RankingsListScreenState extends State<RankingsListScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _loading = true;
  RankingsLookupStatus _status = RankingsLookupStatus.ok;
  RankingsListData? _data;
  String _query = '';

  bool get _isBranchScope => widget.scope == RankingListScope.branch;

  @override
  void initState() {
    super.initState();
    _loadRankings();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadRankings() async {
    setState(() {
      _loading = true;
    });

    final trimmedProgramme = widget.programme.trim();
    final result = await ResultApiService.fetchRankings(
      scope: widget.scope,
      batch: widget.batch,
      branch: _isBranchScope ? widget.branch : null,
      programme: _isBranchScope || trimmedProgramme.isNotEmpty
          ? trimmedProgramme
          : null,
    );
    if (!mounted) return;

    setState(() {
      _loading = false;
      _status = result.status;
      _data = result.status == RankingsLookupStatus.ok ? result.data : null;
    });
  }

  String _batchLabel(String rawBatch) {
    final trimmed = rawBatch.trim();
    if (trimmed.length == 2 && int.tryParse(trimmed) != null) {
      return '20$trimmed';
    }
    return trimmed;
  }

  List<RankingEntry> _filteredEntries(List<RankingEntry> entries) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return entries;
    return entries.where((entry) {
      if (entry.rollNo.toLowerCase().contains(q)) return true;
      if (entry.name.toLowerCase().contains(q)) return true;
      if (!_isBranchScope && entry.branch.toLowerCase().contains(q)) {
        return true;
      }
      if (!_isBranchScope && entry.programme.toLowerCase().contains(q)) {
        return true;
      }
      return false;
    }).toList();
  }

  RankingEntry? _findCurrentStudent(List<RankingEntry> entries) {
    final target = widget.highlightRollNo.trim().toUpperCase();
    for (final entry in entries) {
      if (entry.rollNo.trim().toUpperCase() == target) {
        return entry;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isBranchScope ? 'Branch Rankings' : 'Year Rankings'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh rankings',
            onPressed: _loading ? null : _loadRankings,
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('Loading rankings…'),
          ],
        ),
      );
    }

    if (_status != RankingsLookupStatus.ok || _data == null) {
      return _buildErrorState(context);
    }

    final data = _data!;
    final entries = data.entries;
    if (entries.isEmpty) {
      return _buildMessageState(
        context,
        icon: Icons.leaderboard_outlined,
        title: 'No ranked students found',
        message: 'No cached results are available for this cohort yet.',
        actionLabel: 'Refresh',
        onAction: _loadRankings,
      );
    }

    final current = _findCurrentStudent(entries);
    final filtered = _filteredEntries(entries);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildCohortHeader(context, data, current),
              const SizedBox(height: 12),
              TextField(
                controller: _searchController,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: _isBranchScope
                      ? 'Search by roll no or name'
                      : 'Search by roll no, name, or branch',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close),
                          tooltip: 'Clear search',
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  isDense: true,
                  filled: true,
                  fillColor: scheme.surfaceContainerHighest.withValues(
                    alpha: 0.6,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
              if (_query.trim().isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  '${filtered.length} of ${entries.length} matching',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? _buildMessageState(
                  context,
                  icon: Icons.search_off_rounded,
                  title: 'No matching students',
                  message: 'Try another roll number or name.',
                  actionLabel: 'Clear search',
                  onAction: () {
                    _searchController.clear();
                    setState(() => _query = '');
                  },
                )
              : RefreshIndicator(
                  onRefresh: _loadRankings,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    physics: const AlwaysScrollableScrollPhysics(),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final entry = filtered[index];
                      final isCurrent =
                          entry.rollNo.trim().toUpperCase() ==
                          widget.highlightRollNo.trim().toUpperCase();
                      return _RankingRowCard(
                        entry: entry,
                        isCurrent: isCurrent,
                        showBranch: !_isBranchScope,
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildCohortHeader(
    BuildContext context,
    RankingsListData data,
    RankingEntry? current,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final batchText = 'Batch ${_batchLabel(data.batch)}';
    final yearProgramme = data.programme?.trim() ?? '';
    final scopeSubtitle = _isBranchScope
        ? '${widget.branch} • ${widget.programme} • $batchText'
        : yearProgramme.isNotEmpty
            ? '$yearProgramme • $batchText'
            : '$batchText • All branches';
    final countText = data.total > data.entries.length
        ? 'Showing ${data.entries.length} of ${data.total}'
        : '${data.total} student${data.total == 1 ? '' : 's'}';
    final displayRank = current?.rank ?? widget.highlightRank;
    final displayCgpa = current?.cgpa ?? widget.highlightCgpa;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  scopeSubtitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  countText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (displayRank > 0) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Color.alphaBlend(
                  scheme.primaryContainer,
                  scheme.surface,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Text(
                    '#$displayRank',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: scheme.onPrimaryContainer,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${widget.highlightRollNo} • ${widget.highlightName}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: scheme.onPrimaryContainer,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    displayCgpa.toStringAsFixed(2),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: scheme.onPrimaryContainer,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorState(BuildContext context) {
    return switch (_status) {
      RankingsLookupStatus.unsupported => _buildMessageState(
        context,
        icon: Icons.cloud_off_rounded,
        title: 'Rankings list unavailable',
        message:
            'The server does not support full ranking lists yet. Please update and redeploy the backend.',
        actionLabel: 'Retry',
        onAction: _loadRankings,
      ),
      RankingsLookupStatus.rateLimited => _buildMessageState(
        context,
        icon: Icons.hourglass_bottom_rounded,
        title: 'Too many requests',
        message: 'Please wait a moment and try again.',
        actionLabel: 'Retry',
        onAction: _loadRankings,
      ),
      _ => _buildMessageState(
        context,
        icon: Icons.wifi_off_rounded,
        title: 'Could not load rankings',
        message: 'Check your connection and try again.',
        actionLabel: 'Retry',
        onAction: _loadRankings,
      ),
    };
  }

  Widget _buildMessageState(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String message,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: scheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: onAction,
              child: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}

class _RankingRowCard extends StatelessWidget {
  final RankingEntry entry;
  final bool isCurrent;
  final bool showBranch;

  const _RankingRowCard({
    required this.entry,
    required this.isCurrent,
    required this.showBranch,
  });

  ({Color bg, Color fg}) _badgeColors(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    if (isCurrent) {
      return (bg: scheme.primary, fg: scheme.onPrimary);
    }
    if (entry.rank == 1) {
      return isDark
          ? (bg: const Color(0xFF5C4300), fg: const Color(0xFFFFE082))
          : (bg: const Color(0xFFFFF0C2), fg: const Color(0xFF7A5200));
    }
    if (entry.rank == 2) {
      return isDark
          ? (bg: const Color(0xFF3E4550), fg: const Color(0xFFDCE2EC))
          : (bg: const Color(0xFFE7ECF2), fg: const Color(0xFF3E4754));
    }
    if (entry.rank == 3) {
      return isDark
          ? (bg: const Color(0xFF533320), fg: const Color(0xFFFFC9A8))
          : (bg: const Color(0xFFFBE4D5), fg: const Color(0xFF7A3E1A));
    }
    return (bg: scheme.surfaceContainerHighest, fg: scheme.onSurface);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final badge = _badgeColors(context);
    final branchInfo = [
      if (entry.branch.trim().isNotEmpty) entry.branch.trim(),
      if (entry.programme.trim().isNotEmpty) entry.programme.trim(),
    ].join(' • ');

    return Material(
      color: isCurrent ? scheme.primaryContainer : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isCurrent ? scheme.primary : scheme.outlineVariant,
          width: isCurrent ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Container(
              constraints: const BoxConstraints(minWidth: 48),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              decoration: BoxDecoration(
                color: badge.bg,
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: Text(
                '#${entry.rank}',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: badge.fg,
                  fontWeight: FontWeight.bold,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.name,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isCurrent) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'You',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    entry.rollNo,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (showBranch && branchInfo.isNotEmpty) ...[
                    const SizedBox(height: 1),
                    Text(
                      branchInfo,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontSize: 11,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  entry.cgpa.toStringAsFixed(2),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  'CGPA',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontSize: 10,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
