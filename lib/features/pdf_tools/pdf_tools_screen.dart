import 'package:flutter/material.dart';

import 'tools/compress_secure_screen.dart';
import 'tools/convert_screen.dart';
import 'tools/merge_split_screen.dart';
import 'tools/organize_pages_screen.dart';
import 'tools/text_editor_screen.dart';

/// Hub for the PDF Tools feature: a scrollable list of individual tools. Each
/// tool is a self-contained screen operating on files the user picks; nothing
/// here touches the vault/session.
class PdfToolsScreen extends StatelessWidget {
  const PdfToolsScreen({super.key});

  static const _accent = Color(0xFFB71C1C);

  @override
  Widget build(BuildContext context) {
    final tools = <_Tool>[
      _Tool(
        icon: Icons.dashboard_customize_rounded,
        title: 'Organize Pages',
        subtitle: 'Reorder, rotate & delete pages',
        builder: () => const OrganizePagesScreen(),
      ),
      _Tool(
        icon: Icons.merge_rounded,
        title: 'Merge & Split',
        subtitle: 'Combine PDFs or split one apart',
        builder: () => const MergeSplitScreen(),
      ),
      _Tool(
        icon: Icons.swap_horiz_rounded,
        title: 'Convert',
        subtitle: 'Images → PDF and PDF → images',
        builder: () => const ConvertScreen(),
      ),
      _Tool(
        icon: Icons.lock_rounded,
        title: 'Compress & Secure',
        subtitle: 'Shrink, password-protect or unlock',
        builder: () => const CompressSecureScreen(),
      ),
      _Tool(
        icon: Icons.edit_note_rounded,
        title: 'Text Editor',
        subtitle: 'Find & replace text, layout preserved',
        builder: () => const TextEditorScreen(),
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('PDF Tools')),
      body: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: tools.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, i) {
          final t = tools[i];
          return Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: _accent.withValues(alpha: 0.12),
                foregroundColor: _accent,
                child: Icon(t.icon),
              ),
              title: Text(t.title),
              subtitle: Text(t.subtitle),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => t.builder()),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Tool {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget Function() builder;
  const _Tool({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.builder,
  });
}
