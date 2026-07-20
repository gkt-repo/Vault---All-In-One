import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_manipulator/pdf_manipulator.dart'
    show PdfPageInfo, PdfRect, SearchResult;

import '../pdf_service.dart';
import '../widgets/pdf_busy.dart';
import '../widgets/pdf_result.dart';

/// Live, in-place PDF text editor: pages are rendered as images, and each
/// detected editable run — a single word wherever the PDF allows it,
/// otherwise the smallest phrase/line the PDF stores as one atomic unit —
/// is an overlaid tap target. Tapping one opens an inline editor scoped to
/// just that run; saving it covers (and, font permitting, truly erases)
/// only that run's box and stamps the replacement there — the rest of the
/// page (layout, images, other text) is untouched.
class TextEditorScreen extends StatefulWidget {
  const TextEditorScreen({super.key});

  @override
  State<TextEditorScreen> createState() => _TextEditorScreenState();
}

class _TextEditorScreenState extends State<TextEditorScreen> {
  File? _file;
  String? _sourceName;
  List<PdfPageInfo>? _pages;
  int _pageIndex = 0;

  // Cached per page index; cleared for a page after it's edited so it can be
  // lazily reloaded (other pages are untouched by a single-line edit).
  final Map<int, Uint8List> _images = {};
  final Map<int, List<SearchResult>> _lines = {};
  final Set<int> _loading = {};
  final Set<int> _failed = {};
  // Bumped whenever [_file] changes (new pick, or the edited copy after a
  // save) so a load still in flight for the previous file can't land its
  // image/boxes in the current file's per-index caches.
  int _fileGen = 0;

  Future<void> _pick() async {
    final file = await PdfService.instance.pickPdf();
    if (file == null || !mounted) return;
    final pages = await runPdfTask(
      context,
      () => PdfService.instance.pageInfos(file),
      message: 'Opening…',
    );
    if (pages == null || !mounted) return;
    setState(() {
      _file = file;
      _fileGen++;
      _sourceName = p.basename(file.path);
      _pages = pages;
      _pageIndex = 0;
      _images.clear();
      _lines.clear();
      _loading.clear();
      _failed.clear();
    });
    _loadPage(0);
  }

  Future<void> _loadPage(int index) async {
    final file = _file;
    final gen = _fileGen;
    if (file == null || _loading.contains(index)) return;
    // Load only the missing half: navigating back to a cached page is free,
    // and after an edit (which evicts just the image, keeping the patched
    // box list) only the cheap re-render runs — not the expensive text-run
    // detection.
    final needImage = !_images.containsKey(index);
    final needLines = !_lines.containsKey(index);
    if (!needImage && !needLines) return;
    _loading.add(index);
    try {
      final results = await Future.wait(<Future<Object?>>[
        if (needImage)
          PdfService.instance.renderPage(file, index, maxSize: 1600)
        else
          Future.value(),
        if (needLines)
          PdfService.instance.detectPageLines(file, index)
        else
          Future.value(),
      ]);
      if (!mounted || gen != _fileGen) return;
      setState(() {
        if (needImage) _images[index] = results[0] as Uint8List;
        if (needLines) _lines[index] = results[1] as List<SearchResult>;
        _failed.remove(index);
      });
    } catch (_) {
      // Flag the page so _buildPage swaps the spinner for a retry button —
      // nothing else ever rebuilds or reloads a permanently failed page.
      if (mounted && gen == _fileGen) {
        setState(() => _failed.add(index));
      }
    } finally {
      // A gen bump cleared _loading for the new file's own bookkeeping;
      // don't let this stale load erase the new file's in-flight marker.
      if (gen == _fileGen) _loading.remove(index);
    }
  }

  Future<void> _editLine(SearchResult match) async {
    final controller = TextEditingController(text: match.text);
    final newText = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Edit line', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              maxLines: 3,
              minLines: 1,
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (newText == null || newText == match.text || !mounted) return;

    final file = _file!;
    final out = await runPdfTask(
      context,
      () => PdfService.instance.replaceTextMatches(file, [match], newText),
      message: 'Saving…',
    );
    if (out == null || !mounted) return;
    setState(() {
      _file = out;
      _fileGen++;
      _loading.clear();
      _failed.clear();
      // Only the edited page's pixels changed; its box list is still valid
      // (the edited line keeps the same box, just new text) except we must
      // re-render the image to see the change and refresh that one line's
      // cached text. Keyed by match.page, not _pageIndex — the user may
      // have navigated away while the save was running.
      _images.remove(match.page);
      final lines = _lines[match.page];
      if (lines != null) {
        final i = lines.indexOf(match);
        if (i != -1) {
          lines[i] =
              SearchResult(text: newText, page: match.page, rect: match.rect);
        }
      }
    });
    _loadPage(match.page);
  }

  Future<void> _export() async {
    final file = _file;
    if (file == null) return;
    await showPdfResult(context, files: [file], title: 'PDF ready');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pages = _pages;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Text Editor'),
        actions: [
          if (_file != null)
            IconButton(
              icon: const Icon(Icons.ios_share),
              tooltip: 'Save / Share',
              onPressed: _export,
            ),
          if (_file != null)
            IconButton(
              icon: const Icon(Icons.folder_open),
              tooltip: 'Open another PDF',
              onPressed: _pick,
            ),
        ],
      ),
      body: pages == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.edit_note_rounded,
                      size: 64,
                      color: scheme.primary.withValues(alpha: 0.6)),
                  const SizedBox(height: 16),
                  Text('Pick a PDF to edit its text',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _pick,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('Pick PDF'),
                  ),
                ],
              ),
            )
          : Column(
              children: [
                Container(
                  width: double.infinity,
                  color: scheme.surfaceContainerHighest,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline,
                          size: 16, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '$_sourceName — tap a highlighted word (or run of '
                          'text, where the PDF can\'t split it further) to '
                          'edit it. Everything else stays as-is.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(child: _buildPage()),
                if (pages.length > 1)
                  SafeArea(
                    top: false,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.chevron_left),
                          onPressed: _pageIndex > 0
                              ? () {
                                  setState(() => _pageIndex--);
                                  _loadPage(_pageIndex);
                                }
                              : null,
                        ),
                        Text('Page ${_pageIndex + 1} of ${pages.length}'),
                        IconButton(
                          icon: const Icon(Icons.chevron_right),
                          onPressed: _pageIndex < pages.length - 1
                              ? () {
                                  setState(() => _pageIndex++);
                                  _loadPage(_pageIndex);
                                }
                              : null,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _buildPage() {
    final pages = _pages;
    if (pages == null) return const SizedBox.shrink();
    final info = pages[_pageIndex];
    final image = _images[_pageIndex];
    final lines = _lines[_pageIndex];

    if (image == null || lines == null) {
      if (_failed.contains(_pageIndex)) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text("Couldn't load this page."),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () {
                  setState(() => _failed.remove(_pageIndex));
                  _loadPage(_pageIndex);
                },
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        );
      }
      if (!_loading.contains(_pageIndex)) {
        WidgetsBinding.instance
            .addPostFrameCallback((_) => _loadPage(_pageIndex));
      }
      return const Center(child: CircularProgressIndicator());
    }

    return InteractiveViewer(
      minScale: 1,
      maxScale: 4,
      child: Center(
        child: AspectRatio(
          aspectRatio: info.effectiveWidth / info.effectiveHeight,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final h = constraints.maxHeight;
              return Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(image, fit: BoxFit.fill),
                  for (final line in lines)
                    Builder(builder: (context) {
                      final box = _uprightBox(line.rect, info);
                      return Positioned(
                        left: box.left * w,
                        top: box.top * h,
                        width: box.width * w,
                        height: box.height * h,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _editLine(line),
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: Theme.of(context)
                                    .colorScheme
                                    .primary
                                    .withValues(alpha: 0.35),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Fractional `(left, top, width, height)` box — in `[0, 1]` — for [rect]
  /// within the page's displayed (upright) image; see
  /// [PdfService.mapRectToUpright] for why this rotation handling exists.
  ({double left, double top, double width, double height}) _uprightBox(
    PdfRect rect,
    PdfPageInfo info,
  ) {
    final box = PdfService.mapRectToUpright(rect, info);
    return (
      left: box.left / info.effectiveWidth,
      top: box.top / info.effectiveHeight,
      width: box.width / info.effectiveWidth,
      height: box.height / info.effectiveHeight,
    );
  }
}
