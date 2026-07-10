import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../pdf_service.dart';
import '../widgets/pdf_busy.dart';
import '../widgets/pdf_result.dart';

/// Extract a PDF's text into an editable field, then re-export as a freshly
/// generated PDF or a plain-text file. Original layout/images are NOT preserved
/// — this rebuilds the document from the edited text.
class TextEditorScreen extends StatefulWidget {
  const TextEditorScreen({super.key});

  @override
  State<TextEditorScreen> createState() => _TextEditorScreenState();
}

class _TextEditorScreenState extends State<TextEditorScreen> {
  final _ctrl = TextEditingController();
  String? _sourceName;
  bool _loaded = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final file = await PdfService.instance.pickPdf();
    if (file == null || !mounted) return;
    final text = await runPdfTask(
      context,
      () => PdfService.instance.extractText(file),
      message: 'Extracting text…',
    );
    if (text == null || !mounted) return;
    setState(() {
      _ctrl.text = text;
      _sourceName = p.basename(file.path);
      _loaded = true;
    });
  }

  Future<void> _exportPdf() async {
    final out = await runPdfTask(
      context,
      () => PdfService.instance.textToPdf(_ctrl.text, title: _sourceName),
      message: 'Building PDF…',
    );
    if (out != null && mounted) {
      await showPdfResult(context, files: [out], title: 'PDF exported');
    }
  }

  Future<void> _exportTxt() async {
    final out = await runPdfTask(
      context,
      () => PdfService.instance.textToTxt(_ctrl.text),
      message: 'Saving…',
    );
    if (out != null && mounted) {
      await showPdfResult(context, files: [out], title: 'Text file saved');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Text Editor'),
        actions: [
          if (_loaded)
            IconButton(
              icon: const Icon(Icons.folder_open),
              tooltip: 'Open another PDF',
              onPressed: _pick,
            ),
        ],
      ),
      body: !_loaded
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.edit_note_rounded,
                      size: 64,
                      color: scheme.primary.withValues(alpha: 0.6)),
                  const SizedBox(height: 16),
                  Text('Pick a PDF to extract its text',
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
                          'Editing extracted text. Exporting rebuilds the PDF — '
                          'original layout and images are not preserved.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      controller: _ctrl,
                      maxLines: null,
                      expands: true,
                      textAlignVertical: TextAlignVertical.top,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        alignLabelWithHint: true,
                        hintText: 'Extracted text…',
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _exportTxt,
                            icon: const Icon(Icons.text_snippet_outlined),
                            label: const Text('Export .txt'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _exportPdf,
                            icon: const Icon(Icons.picture_as_pdf_rounded),
                            label: const Text('Export PDF'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
