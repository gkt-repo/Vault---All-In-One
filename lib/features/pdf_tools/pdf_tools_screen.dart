import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import 'tools/compress_secure_screen.dart';
import 'tools/convert_screen.dart';
import 'tools/merge_split_screen.dart';
import 'tools/organize_pages_screen.dart';
import 'tools/text_editor_screen.dart';

/// Hub for the PDF Tools feature: a grouped list of individual tools.
class PdfToolsScreen extends StatelessWidget {
  const PdfToolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    const accent = Color(0xFFB42D43);

    final tools = <_Tool>[
      _Tool(
        icon: Icons.dashboard_customize_outlined,
        title: 'Organize Pages',
        subtitle: 'Reorder, rotate and delete pages',
        builder: () => const OrganizePagesScreen(),
      ),
      _Tool(
        icon: Icons.merge_outlined,
        title: 'Merge & Split',
        subtitle: 'Combine PDFs or split one apart',
        builder: () => const MergeSplitScreen(),
      ),
      _Tool(
        icon: Icons.swap_horiz_outlined,
        title: 'Convert',
        subtitle: 'Images to PDF and PDF to images',
        builder: () => const ConvertScreen(),
      ),
      _Tool(
        icon: Icons.lock_outlined,
        title: 'Compress & Secure and Unlock',
        subtitle: 'Shrink, password-protect or unlock',
        builder: () => const CompressSecureScreen(),
      ),
      _Tool(
        icon: Icons.edit_note_outlined,
        title: 'Text Editor',
        subtitle: 'Find and replace text, layout preserved',
        builder: () => const TextEditorScreen(),
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('PDF Tools')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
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
              child: Column(
                children: [
                  for (var i = 0; i < tools.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        indent: 62,
                        color: scheme.outlineVariant,
                      ),
                    ListTile(
                      leading: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Icon(
                          tools[i].icon,
                          size: 18,
                          color: Colors.white,
                        ),
                      ),
                      title: Text(tools[i].title),
                      subtitle: Text(tools[i].subtitle),
                      trailing: Icon(
                        Icons.chevron_right,
                        size: 19,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => tools[i].builder()),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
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
