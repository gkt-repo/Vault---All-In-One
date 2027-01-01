import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/pdf_manipulator.dart';

import '../pdf_service.dart';
import '../widgets/pdf_busy.dart';
import '../widgets/pdf_result.dart';

/// Two tabs: Merge several PDFs into one, or Split one PDF apart.
class MergeSplitScreen extends StatelessWidget {
  const MergeSplitScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Merge & Split'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Merge'),
              Tab(text: 'Split'),
            ],
          ),
        ),
        body: const TabBarView(children: [_MergeTab(), _SplitTab()]),
      ),
    );
  }
}

// ------------------------------------------------------------------ merge

class _MergeTab extends StatefulWidget {
  const _MergeTab();
  @override
  State<_MergeTab> createState() => _MergeTabState();
}

class _MergeTabState extends State<_MergeTab> {
  final List<File> _files = [];

  Future<void> _add() async {
    final picked = await runPdfTask(
      context,
      PdfService.instance.pickPdfs,
      message: 'Selecting PDFs…',
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() {
      _files.addAll(picked);
    });
  }

  Future<void> _merge() async {
    if (_files.length < 2) return;
    final inputs = List.of(_files);
    final out = await runPdfTask(
      context,
      () async {
        // Validate every file up front so errors identify which PDF failed.
        for (final f in inputs) {
          try {
            await PdfService.instance.pageCount(f);
          } on PdfPasswordRequired {
            throw PdfEngineError(
              '"${p.basename(f.path)}" is password-protected. Unlock it first.',
            );
          } on PdfCorrupted {
            throw PdfEngineError(
              '"${p.basename(f.path)}" is not a valid PDF.',
            );
          }
        }
        return PdfService.instance.merge(inputs);
      },
      message: 'Merging…',
    );
    if (out != null && mounted) {
      await showPdfResult(context, files: [out], title: 'PDFs merged');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: _files.isEmpty
              ? Center(
                  child: Text(
                    'Add two or more PDFs to merge',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                )
              : ReorderableListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: _files.length,
                  onReorderItem: (o, n) => setState(() {
                    _files.insert(n, _files.removeAt(o));
                  }),
                  itemBuilder: (context, i) => ListTile(
                    key: ObjectKey(_files[i]),
                    leading: CircleAvatar(child: Text('${i + 1}')),
                    title: Text(
                      p.basename(_files[i].path),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(() {
                            _files.removeAt(i);
                          }),
                        ),
                        const Icon(Icons.drag_handle),
                      ],
                    ),
                  ),
                ),
        ),
        _BottomBar(
          children: [
            OutlinedButton.icon(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: const Text('Add PDFs'),
            ),
            FilledButton.icon(
              onPressed: _files.length >= 2 ? _merge : null,
              icon: const Icon(Icons.merge_rounded),
              label: const Text('Merge'),
            ),
          ],
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ split

class _SplitTab extends StatefulWidget {
  const _SplitTab();
  @override
  State<_SplitTab> createState() => _SplitTabState();
}

enum _SplitMode { ranges, every }

class _SplitTabState extends State<_SplitTab> {
  File? _pdf;
  int _pageCount = 0;
  _SplitMode _mode = _SplitMode.ranges;
  final _rangesCtrl = TextEditingController();
  final _everyCtrl = TextEditingController(text: '1');

  @override
  void dispose() {
    _rangesCtrl.dispose();
    _everyCtrl.dispose();
    super.dispose();
  }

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
    if (count == 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('This PDF has no pages.')));
      return;
    }
    setState(() {
      if (_pdf?.path != file.path) _rangesCtrl.clear();
      _pdf = file;
      _pageCount = count;
    });
  }

  Future<void> _run() async {
    final pdf = _pdf;
    if (pdf == null) return;
    final messenger = ScaffoldMessenger.of(context);

    if (_mode == _SplitMode.ranges) {
      final parsed = PdfService.parsePageRangesDetailed(
        _rangesCtrl.text,
        pageCount: _pageCount,
      );
      if (parsed.invalidTokens.isNotEmpty ||
          parsed.outOfRangeTokens.isNotEmpty) {
        final problems = <String>[
          if (parsed.invalidTokens.isNotEmpty)
            'invalid: ${parsed.invalidTokens.join(', ')}',
          if (parsed.outOfRangeTokens.isNotEmpty)
            'out of range (1–$_pageCount): ${parsed.outOfRangeTokens.join(', ')}',
        ];
        messenger.showSnackBar(
          SnackBar(content: Text('Check page numbers (${problems.join('; ')})')),
        );
        return;
      }
      final pages = parsed.pages;
      if (pages.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Enter valid page numbers, e.g. 1-3, 5'),
          ),
        );
        return;
      }
      final out = await runPdfTask(
        context,
        () => PdfService.instance.extractPages(pdf, pages),
        message: 'Extracting…',
      );
      if (out != null && mounted) {
        await showPdfResult(
          context,
          files: [out],
          title: '${pages.length} page(s) extracted',
        );
      }
    } else {
      final every = int.tryParse(_everyCtrl.text.trim()) ?? 0;
      if (every < 1) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Enter a page count of 1 or more')),
        );
        return;
      }
      final outs = await runPdfTask(
        context,
        () => PdfService.instance.splitEvery(pdf, every),
        message: 'Splitting…',
      );
      if (outs != null && outs.isNotEmpty && mounted) {
        await showPdfResult(
          context,
          files: outs,
          title: '${outs.length} file(s) created',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pdf = _pdf;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.picture_as_pdf_rounded),
                  title: Text(
                    pdf == null ? 'No PDF selected' : p.basename(pdf.path),
                  ),
                  subtitle: pdf == null ? null : Text('$_pageCount page(s)'),
                  trailing: TextButton(
                    onPressed: _pick,
                    child: Text(pdf == null ? 'Pick' : 'Change'),
                  ),
                ),
              ),
              if (pdf != null) ...[
                const SizedBox(height: 16),
                SegmentedButton<_SplitMode>(
                  segments: const [
                    ButtonSegment(
                      value: _SplitMode.ranges,
                      label: Text('By ranges'),
                      icon: Icon(Icons.filter_1),
                    ),
                    ButtonSegment(
                      value: _SplitMode.every,
                      label: Text('Every N'),
                      icon: Icon(Icons.content_cut),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) => setState(() => _mode = s.first),
                ),
                const SizedBox(height: 16),
                if (_mode == _SplitMode.ranges)
                  TextField(
                    controller: _rangesCtrl,
                    keyboardType: TextInputType.text,
                    decoration: const InputDecoration(
                      labelText: 'Pages to keep',
                      helperText: 'e.g. 1-3, 5, 8-10',
                      border: OutlineInputBorder(),
                    ),
                  )
                else
                  TextField(
                    controller: _everyCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Pages per file',
                      helperText: 'Splits into chunks of this many pages',
                      border: OutlineInputBorder(),
                    ),
                  ),
              ],
            ],
          ),
        ),
        if (pdf != null)
          _BottomBar(
            children: [
              FilledButton.icon(
                onPressed: _run,
                icon: const Icon(Icons.call_split_rounded),
                label: const Text('Split'),
              ),
            ],
          ),
      ],
    );
  }
}

class _BottomBar extends StatelessWidget {
  final List<Widget> children;
  const _BottomBar({required this.children});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (final c in children)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: c,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
