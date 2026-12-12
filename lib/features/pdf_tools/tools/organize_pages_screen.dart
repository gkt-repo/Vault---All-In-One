import 'dart:io';

import 'package:flutter/material.dart';
import 'package:reorderable_grid_view/reorderable_grid_view.dart';

import '../pdf_service.dart';
import '../widgets/pdf_busy.dart';
import '../widgets/pdf_page_thumb.dart';
import '../widgets/pdf_result.dart';

/// Reorder, rotate and delete pages of a picked PDF, then export a new file.
class OrganizePagesScreen extends StatefulWidget {
  const OrganizePagesScreen({super.key});

  @override
  State<OrganizePagesScreen> createState() => _OrganizePagesScreenState();
}

class _OrganizePagesScreenState extends State<OrganizePagesScreen> {
  File? _pdf;
  int _documentVersion = 0;
  List<_Page> _pages = [];

  Future<void> _pick() async {
    final file = await runPdfTask(
      context,
      PdfService.instance.pickPdf,
      message: 'Selecting PDF…',
    );
    if (file == null || !mounted) return;
    final count = await runPdfTask(
      context,
      () => PdfService.instance.pageCount(file),
      message: 'Opening…',
    );
    if (count == null || !mounted) return;
    // Drop cached thumbnails of the previously-open PDF so tiles don't show its
    // pages and its bitmaps aren't retained in memory.
    PdfPageThumb.clearCache();
    setState(() {
      _documentVersion++;
      _pdf = file;
      _pages = [for (var i = 0; i < count; i++) _Page(i)];
    });
  }

  void _reorder(int oldIndex, int newIndex) {
    setState(() {
      final item = _pages.removeAt(oldIndex);
      _pages.insert(newIndex, item);
    });
  }

  Future<void> _export() async {
    final pdf = _pdf;
    if (pdf == null || _pages.isEmpty) return;
    final rotations = <int, int>{
      for (final p in _pages)
        if (p.quarterTurns % 4 != 0) p.original: (p.quarterTurns % 4) * 90,
    };
    final out = await runPdfTask(
      context,
      () => PdfService.instance.organize(
        pdf,
        pages: [for (final p in _pages) p.original],
        rotations: rotations,
      ),
      message: 'Exporting…',
    );
    if (out != null && mounted) {
      await showPdfResult(context, files: [out], title: 'PDF exported');
    }
  }

  @override
  Widget build(BuildContext context) {
    final pdf = _pdf;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Organize Pages'),
        actions: [
          if (pdf != null && _pages.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.save_alt_rounded),
              tooltip: 'Export',
              onPressed: _export,
            ),
        ],
      ),
      body: pdf == null
          ? _PickPrompt(
              icon: Icons.dashboard_customize_rounded,
              label: 'Pick a PDF to organize',
              onPick: _pick,
            )
          : _pages.isEmpty
          ? _PickPrompt(
              icon: Icons.dashboard_customize_rounded,
              label: 'No pages left. Pick another PDF.',
              onPick: _pick,
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Drag to reorder • ${_pages.length} page(s)',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _pick,
                        icon: const Icon(Icons.folder_open, size: 18),
                        label: const Text('Change'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ReorderableGridView.builder(
                    padding: const EdgeInsets.all(12),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.72,
                        ),
                    itemCount: _pages.length,
                    onReorder: _reorder,
                    itemBuilder: (context, i) => _tile(i),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _tile(int i) {
    final page = _pages[i];
    return Column(
      key: ValueKey('$_documentVersion:${page.original}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Expanded(
          child: PdfPageThumb(
            pdf: _pdf!,
            pageIndex: page.original,
            quarterTurns: page.quarterTurns,
            size: 200,
          ),
        ),
        const SizedBox(height: 2),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('${i + 1}', style: Theme.of(context).textTheme.labelSmall),
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              icon: const Icon(Icons.rotate_right, size: 20),
              tooltip: 'Rotate',
              onPressed: () => setState(
                () => page.quarterTurns = (page.quarterTurns + 1) % 4,
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              icon: const Icon(Icons.delete_outline, size: 20),
              tooltip: 'Delete',
              onPressed: () => setState(() => _pages.removeAt(i)),
            ),
          ],
        ),
      ],
    );
  }
}

class _Page {
  final int original; // 0-based index in the source PDF
  int quarterTurns = 0;
  _Page(this.original);
}

class _PickPrompt extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPick;
  const _PickPrompt({
    required this.icon,
    required this.label,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 64, color: scheme.primary.withValues(alpha: 0.6)),
          const SizedBox(height: 16),
          Text(label, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onPick,
            icon: const Icon(Icons.upload_file),
            label: const Text('Pick PDF'),
          ),
        ],
      ),
    );
  }
}
