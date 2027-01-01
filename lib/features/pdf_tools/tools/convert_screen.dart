import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../pdf_service.dart';
import '../widgets/pdf_busy.dart';
import '../widgets/pdf_result.dart';

/// Two tabs: build a PDF from images, or render a PDF's pages to images.
class ConvertScreen extends StatelessWidget {
  const ConvertScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Convert'),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Images → PDF'),
              Tab(text: 'PDF → Images'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [_ImagesToPdfTab(), _PdfToImagesTab()],
        ),
      ),
    );
  }
}

class _ImagesToPdfTab extends StatefulWidget {
  const _ImagesToPdfTab();
  @override
  State<_ImagesToPdfTab> createState() => _ImagesToPdfTabState();
}

class _ImagesToPdfTabState extends State<_ImagesToPdfTab> {
  final List<File> _images = [];

  Future<void> _add() async {
    final picked = await runPdfTask(
      context,
      PdfService.instance.pickImages,
      message: 'Selecting images…',
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    setState(() {
      _images.addAll(picked);
    });
  }

  Future<void> _build() async {
    if (_images.isEmpty) return;
    final images = List.of(_images);
    final out = await runPdfTask(
      context,
      () => PdfService.instance.imagesToPdf(images),
      message: 'Building PDF…',
    );
    if (out != null && mounted) {
      await showPdfResult(context, files: [out], title: 'PDF created');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: _images.isEmpty
              ? Center(
                  child: Text(
                    'Add images to combine into a PDF',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                )
              : ReorderableListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: _images.length,
                  onReorderItem: (o, n) => setState(() {
                    _images.insert(n, _images.removeAt(o));
                  }),
                  itemBuilder: (context, i) => ListTile(
                    key: ObjectKey(_images[i]),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.file(
                        _images[i],
                        width: 44,
                        height: 44,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.broken_image_outlined),
                      ),
                    ),
                    title: Text(
                      p.basename(_images[i].path),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(() {
                            _images.removeAt(i);
                          }),
                        ),
                        const Icon(Icons.drag_handle),
                      ],
                    ),
                  ),
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _add,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    label: const Text('Add images'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _images.isNotEmpty ? _build : null,
                    icon: const Icon(Icons.picture_as_pdf_rounded),
                    label: const Text('Create PDF'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PdfToImagesTab extends StatefulWidget {
  const _PdfToImagesTab();
  @override
  State<_PdfToImagesTab> createState() => _PdfToImagesTabState();
}

class _PdfToImagesTabState extends State<_PdfToImagesTab> {
  File? _pdf;
  int _pageCount = 0;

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
      _pdf = file;
      _pageCount = count;
    });
  }

  Future<void> _export() async {
    final pdf = _pdf;
    if (pdf == null) return;
    final outs = await runPdfTask(
      context,
      () => PdfService.instance.pdfToImages(pdf),
      message: 'Rendering pages…',
    );
    if (outs != null && outs.isNotEmpty && mounted) {
      await showPdfResult(
        context,
        files: outs,
        title: '${outs.length} image(s) exported',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final pdf = _pdf;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
          const SizedBox(height: 12),
          Text(
            'Each page is exported as a PNG image.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const Spacer(),
          FilledButton.icon(
            onPressed: pdf != null ? _export : null,
            icon: const Icon(Icons.image_outlined),
            label: const Text('Export pages as images'),
          ),
        ],
      ),
    );
  }
}
