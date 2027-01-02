import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import 'college_models.dart';
import 'nith_result_scraper.dart';
import 'result_lookup.dart';
import 'result_api_service.dart';
import 'result_screen.dart';
import 'result_webview_screen.dart';
import 'syllabus_screen.dart';

class CollegeInfoScreen extends StatefulWidget {
  const CollegeInfoScreen({super.key});

  @override
  State<CollegeInfoScreen> createState() => _CollegeInfoScreenState();
}

class _CollegeInfoScreenState extends State<CollegeInfoScreen> {
  final _rollNumber = TextEditingController();
  final College _selectedCollege = nitHamirpur;

  List<_CollegeAction> get _actions => [
    _CollegeAction(
      title: 'Result',
      subtitle: 'Latest semester grades',
      icon: Icons.assessment_outlined,
      color: const Color(0xFF394BBF),
      onTap: _showResultDialog,
    ),
    _CollegeAction(
      title: 'Syllabus',
      subtitle: 'Course structure',
      icon: Icons.menu_book_outlined,
      color: const Color(0xFF0B7A66),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SyllabusScreen())),
    ),
    _CollegeAction(
      title: 'Notices',
      subtitle: 'Office orders',
      icon: Icons.campaign_outlined,
      color: const Color(0xFFBF5416),
      onTap: () => _open(Uri.parse('https://nith.ac.in/notices-office-orders')),
    ),
    _CollegeAction(
      title: 'More links',
      subtitle: 'Calendar, admissions',
      icon: Icons.open_in_new,
      color: const Color(0xFFB42D43),
      onTap: _showMore,
    ),
  ];

  @override
  void dispose() {
    _rollNumber.dispose();
    super.dispose();
  }

  Future<void> _open(Uri url) async {
    if (!await launchUrl(url, mode: LaunchMode.externalApplication) &&
        mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the official website.')),
      );
    }
  }

  Future<void> _checkResult() async {
    final result = resolveNithResult(_rollNumber.text);
    if (result.status == ResultLookupStatus.invalidRollNumber) {
      await _showResultErrorDialog(
        title: 'Invalid roll number',
        message: result.message,
      );
      return;
    }
    if (!mounted) return;

    final statusMessage = ValueNotifier<String>('Checking saved result…');
    var dialogOpen = true;
    var statusDisposed = false;

    void setStatus(String message) {
      if (dialogOpen && !statusDisposed) {
        statusMessage.value = message;
      }
    }

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ResultLookupDialog(statusMessage: statusMessage),
    ).whenComplete(() {
      dialogOpen = false;
      statusDisposed = true;
      statusMessage.dispose();
    });

    void dismissDialog() {
      if (dialogOpen && mounted) {
        dialogOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
    }

    try {
      final apiResponse = await ResultApiService.checkCache(result.rollNumber);
      if (!mounted) return;

      if (apiResponse.cached && apiResponse.data != null) {
        dismissDialog();
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ResultScreen(
              resultData: apiResponse.data!,
              year: result.year,
              officialUrl: result.officialUrl,
              checkUpdatesOnOpen: true,
            ),
          ),
        );
        return;
      }

      setStatus('Scanning official NITH portal…');
      final scrape = await NithResultScraper.fetchResult(
        result.rollNumber,
        result.year,
      );
      if (!mounted) return;

      if (scrape.status == NithScrapeStatus.found && scrape.result != null) {
        final parsed = scrape.result!;
        setStatus('Saving and loading result…');
        final saved = await ResultApiService.submitToCache(
          parsed.toCachePayload(),
        );
        CachedStudentResult? dbResult;
        if (saved) {
          final reloaded = await ResultApiService.checkCache(result.rollNumber);
          if (reloaded.cached && reloaded.data != null) {
            dbResult = reloaded.data!;
          }
        }
        if (!mounted) return;
        dismissDialog();

        final displayData = dbResult ?? parsed.toCachedStudentResult();
        if (dbResult == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Fetched live result (database cache temporarily unavailable).',
              ),
            ),
          );
        }

        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ResultScreen(
              resultData: displayData,
              year: result.year,
              officialUrl: result.officialUrl,
              checkUpdatesOnOpen: false,
              initialOfficialHtml: scrape.rawHtml,
              initialOfficialBaseUrl: scrape.baseUrl,
            ),
          ),
        );
        return;
      }

      dismissDialog();

      if (scrape.status == NithScrapeStatus.notFound) {
        final message =
            scrape.message ??
            'No result found on NITH portal for ${result.rollNumber}.';
        await _showResultErrorDialog(
          title: message == NithResultScraper.invalidRollNumberMessage
              ? 'Invalid roll number'
              : 'Result not found',
          message: message,
          onVisitPortal: () {
            if (!mounted) return;
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ResultWebViewScreen(
                  rollNumber: result.rollNumber,
                  year: result.year,
                  initialUrl: result.officialUrl,
                ),
              ),
            );
          },
        );
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not auto-scan result; opening official NITH portal.',
          ),
        ),
      );
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ResultWebViewScreen(
            rollNumber: result.rollNumber,
            year: result.year,
            initialUrl: result.officialUrl,
          ),
        ),
      );
    } finally {
      dismissDialog();
    }
  }

  Future<void> _showResultErrorDialog({
    required String title,
    required String message,
    VoidCallback? onVisitPortal,
  }) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
          side: BorderSide(
            color: Theme.of(dialogContext).colorScheme.outlineVariant,
          ),
        ),
        title: Text(title),
        content: Text(message),
        actions: [
          if (onVisitPortal != null)
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                onVisitPortal();
              },
              child: const Text('Visit Portal'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Okay'),
          ),
        ],
      ),
    );
  }

  Future<void> _showResultDialog() async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Check your result'),
        content: TextField(
          controller: _rollNumber,
          autofocus: true,
          autocorrect: false,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Roll number'),
          onSubmitted: (_) {
            Navigator.pop(context);
            _checkResult();
          },
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () { Navigator.pop(context); _checkResult(); }, child: const Text('View result')),
        ],
      ),
    );
  }

  void _showMore() {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                leading: Icon(Icons.explore_rounded),
                title: Text('Explore NIT Hamirpur'),
                subtitle: Text('Open an official college resource'),
              ),
              ...[
                ('Official website', Icons.language_rounded, 'https://nith.ac.in/home'),
                ('Admissions', Icons.how_to_reg_rounded, 'https://nith.ac.in/admissions'),
                ('Academic calendar', Icons.event_note_rounded, 'https://nith.ac.in/uploads/topics/academic-calander-even17180752079089.pdf'),
                ('Contact & departments', Icons.contact_phone_rounded, 'https://nith.ac.in/contact-us'),
              ].map((item) => ListTile(
                    leading: Icon(item.$2, color: Theme.of(context).colorScheme.primary),
                    title: Text(item.$1),
                    trailing: const Icon(Icons.open_in_new_rounded, size: 19),
                    onTap: () {
                      Navigator.pop(context);
                      _open(Uri.parse(item.$3));
                    },
                  )),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_selectedCollege.name),
      ),
      body: _buildCollegeOptions(context),
    );
  }

  Widget _buildCollegeOptions(BuildContext context) {
    final actions = _actions;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (var i = 0; i < actions.length; i += 2) ...[
          if (i > 0) const SizedBox(height: 10),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _ActionCard(action: actions[i])),
                const SizedBox(width: 10),
                Expanded(
                  child: i + 1 < actions.length
                      ? _ActionCard(action: actions[i + 1])
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ResultLookupDialog extends StatelessWidget {
  final ValueListenable<String> statusMessage;

  const _ResultLookupDialog({required this.statusMessage});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: statusMessage,
                builder: (_, message, _) => Text(message),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollegeAction {
  final String title, subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  _CollegeAction({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });
}

class _ActionCard extends StatelessWidget {
  final _CollegeAction action;
  const _ActionCard({required this.action});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        boxShadow: AppTheme.cardShadow(isDark),
      ),
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: action.onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: action.color,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(action.icon, color: Colors.white, size: 19),
                ),
                const SizedBox(height: 14),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      action.title,
                      style: theme.textTheme.titleSmall?.copyWith(fontSize: 15),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      action.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
