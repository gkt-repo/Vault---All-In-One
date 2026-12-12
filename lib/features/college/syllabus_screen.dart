import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

class SyllabusScreen extends StatefulWidget {
  const SyllabusScreen({super.key});

  @override
  State<SyllabusScreen> createState() => _SyllabusScreenState();
}

class _SyllabusScreenState extends State<SyllabusScreen> {
  String? _program;
  String? _curriculum;

  static const _programs = ['B.Tech', 'B.Arch'];
  static const _curriculums = [
    'Second year onwards · NEP 2020 (2024)',
    'First year · NEP 2020 (2023 onwards)',
  ];

  final _branches = const {
    'Computer Science & Engineering':
        'https://nith.ac.in/uploads/topics/new-nep-cse-syllabus17222307132912.pdf',
    'Civil Engineering':
        'https://nith.ac.in/uploads/topics/revised-ced-ug-syllabus17220020869806.pdf',
    'Electronics & Communication Engineering':
        'https://nith.ac.in/uploads/topics/ece-syllabus-nep-202017230144494617.pdf',
    'Electrical Engineering':
        'https://nith.ac.in/uploads/topics/nep2020-eed-syllabus17216274133178.pdf',
    'Chemical Engineering':
        'https://nith.ac.in/uploads/topics/nep-2020-chemical-syllabus17217349427501.pdf',
    'Mechanical Engineering':
        'https://nith.ac.in/uploads/topics/nep-2020-med-ug-syllabus17229441994354.pdf',
    'Material Science & Engineering':
        'https://nith.ac.in/uploads/topics/btech-syllabus-material-sci17256273573953.pdf',
    'Mathematics & Scientific Computing':
        'https://nith.ac.in/uploads/topics/nep-math-syllabus17217257784370.pdf',
  };

  Future<void> _openBranch(String branch) async {
    final url = _curriculum!.startsWith('First year')
        ? 'https://nith.ac.in/uploads/topics/btech-first-year-curriculum-nep-202016910359689198.pdf'
        : _branches[branch];
    if (url == null) return;
    final opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the syllabus PDF.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final showBranches = _program == 'B.Tech' && _curriculum != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Syllabus')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Find your syllabus', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 6),
          Text('Choose your programme and curriculum to open the official PDF.', style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 20),
          _PickerCard(
            number: '1', title: 'Programme', value: _program,
            options: _programs,
            onSelected: (value) => setState(() { _program = value; _curriculum = null; }),
          ),
          if (_program == 'B.Tech') ...[
            const SizedBox(height: 12),
            _PickerCard(
              number: '2', title: 'Curriculum', value: _curriculum,
              options: _curriculums,
              onSelected: (value) => setState(() => _curriculum = value),
            ),
          ],
          if (_program == 'B.Arch') ...[
            const SizedBox(height: 24),
            Text(
              'B.Arch Syllabus',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'Open the official NIT Hamirpur course structure and syllabus portal.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            _SyllabusTile(
              title: 'Course structure & B.Arch syllabus',
              subtitle: 'nith.ac.in',
              onTap: () async {
                final opened = await launchUrl(
                  Uri.parse(
                    'https://nith.ac.in/index.php/bachelor-course-structure-syllabus',
                  ),
                  mode: LaunchMode.externalApplication,
                );
                if (!opened && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Could not open the syllabus portal.'),
                    ),
                  );
                }
              },
            ),
          ],
          if (showBranches) ...[
            const SizedBox(height: 24),
            Text(
              _curriculum!.startsWith('First year')
                  ? 'Common first-year syllabus'
                  : 'Select branch',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              _curriculum!.startsWith('First year')
                  ? 'The first-year syllabus is common to all branches.'
                  : 'Your selected PDF will open automatically.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            if (_curriculum!.startsWith('First year'))
              _SyllabusTile(
                title: 'B.Tech common first-year syllabus',
                subtitle: _curriculum!,
                onTap: () => _openBranch('Common first year'),
              )
            else
              ..._branches.keys.map(
                (branch) => _SyllabusTile(
                  title: branch,
                  subtitle: _curriculum!,
                  onTap: () => _openBranch(branch),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _SyllabusTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SyllabusTile({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: const Icon(Icons.picture_as_pdf_rounded, color: Colors.redAccent),
          title: Text(title),
          subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
          onTap: onTap,
        ),
      );
}

class _PickerCard extends StatelessWidget {
  final String number, title;
  final String? value;
  final List<String> options;
  final ValueChanged<String> onSelected;
  const _PickerCard({required this.number, required this.title, required this.value, required this.options, required this.onSelected});

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      child: Row(children: [
        CircleAvatar(radius: 15, child: Text(number)),
        const SizedBox(width: 12),
        Expanded(child: Text(value ?? 'Select $title', style: Theme.of(context).textTheme.titleMedium)),
        PopupMenuButton<String>(
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
          onSelected: onSelected,
          itemBuilder: (_) => options.map((option) => PopupMenuItem(value: option, child: Text(option))).toList(),
        ),
      ]),
    ),
  );
}
