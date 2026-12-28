import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'college_models.dart';
import 'nith_batch_prefetcher.dart';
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
  College? _selectedCollege;

  List<_CollegeAction> get _actions => [
    _CollegeAction(
      title: 'Result',
      subtitle: 'Check your latest result',
      icon: Icons.assessment_rounded,
      color: const Color(0xFF4F6DF5),
      onTap: _showResultDialog,
    ),
    _CollegeAction(
      title: 'Syllabus',
      subtitle: 'Course structure & curriculum',
      icon: Icons.menu_book_rounded,
      color: const Color(0xFF0A9B83),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SyllabusScreen())),
    ),
    _CollegeAction(
      title: 'Notices',
      subtitle: 'Latest office orders',
      icon: Icons.campaign_rounded,
      color: const Color(0xFFE47735),
      onTap: () => _open(Uri.parse('https://nith.ac.in/notices-office-orders')),
    ),
    _CollegeAction(
      title: 'More',
      subtitle: 'Admissions, calendar & more',
      icon: Icons.grid_view_rounded,
      color: const Color(0xFF8A55D1),
      onTap: _showMore,
    ),
  ];

  @override
  void dispose() {
    NithBatchPrefetcher.cancelActive();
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.message)));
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
            ),
          ),
        );
        return;
      }

      dismissDialog();

      if (scrape.status == NithScrapeStatus.notFound) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              scrape.message ??
                  'No result found on NITH portal for ${result.rollNumber}.',
            ),
            action: SnackBarAction(
              label: 'Visit Portal',
              onPressed: () {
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
            ),
          ),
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
                ('Academic calendar', Icons.event_note_rounded, 'https://nith.ac.in/academic-calendar'),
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
        title: Text(_selectedCollege == null ? 'College Info' : _selectedCollege!.name),
        leading: _selectedCollege == null
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: 'All colleges',
                onPressed: () => setState(() => _selectedCollege = null),
              ),
      ),
      body: _selectedCollege == null ? _buildCollegeList(context) : _buildCollegeOptions(context),
    );
  }

  Widget _buildCollegeList(BuildContext context) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Choose your college', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('Select a college to view its student resources.', style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 14),
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: .12),
                child: Icon(Icons.school_rounded, color: Theme.of(context).colorScheme.primary),
              ),
              title: Text(nitHamirpur.name),
              subtitle: const Text('Official student resources'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() => _selectedCollege = nitHamirpur),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: Colors.grey.withValues(alpha: .12),
                child: const Icon(Icons.add_business_rounded, color: Colors.grey),
              ),
              title: const Text('More colleges coming soon'),
              subtitle: const Text('We are adding more college resources.'),
            ),
          ),
        ],
      );

  Widget _buildCollegeOptions(BuildContext context) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('What do you need?', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('Quick access to the most useful college links.', style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 14),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _actions.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2, crossAxisSpacing: 12, mainAxisSpacing: 12, childAspectRatio: 1.35,
            ),
            itemBuilder: (_, index) => _ActionCard(action: _actions[index]),
          ),
        ],
      );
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
  _CollegeAction({required this.title, required this.subtitle, required this.icon, required this.color, required this.onTap});
}

class _ActionCard extends StatelessWidget {
  final _CollegeAction action;
  const _ActionCard({required this.action});

  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: action.onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              CircleAvatar(radius: 19, backgroundColor: action.color.withValues(alpha: .12), child: Icon(action.icon, color: action.color, size: 21)),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(action.title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(action.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
              ]),
            ]),
          ),
        ),
      );
}
