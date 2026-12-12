import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../core/vault/picker_guard.dart';

/// Presents produced files in a scrollable sheet and hands them to the OS.
Future<void> showPdfResult(
  BuildContext context, {
  required List<File> files,
  String title = 'Done',
}) async {
  if (!context.mounted || files.isEmpty) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => _PdfResultSheet(files: List.of(files), title: title),
  );
}

class _PdfResultSheet extends StatefulWidget {
  const _PdfResultSheet({required this.files, required this.title});
  final List<File> files;
  final String title;

  @override
  State<_PdfResultSheet> createState() => _PdfResultSheetState();
}

class _PdfResultSheetState extends State<_PdfResultSheet> {
  bool _sharing = false;

  Future<void> _share(BuildContext buttonContext) async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final box = buttonContext.findRenderObject() as RenderBox;
      final origin = box.localToGlobal(Offset.zero) & box.size;
      await PickerGuard.run(
        () => Share.shareXFiles([
          for (final f in widget.files) XFile(f.path),
        ], sharePositionOrigin: origin),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not share these files. Please try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .8,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.check_circle, color: Color(0xFF2E7D32)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: widget.files.length,
                  itemBuilder: (_, index) {
                    final file = widget.files[index];
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.insert_drive_file_outlined),
                      title: Text(
                        p.basename(file.path),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(_sizeOf(file)),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              Builder(
                builder: (buttonContext) => FilledButton.icon(
                  onPressed: _sharing ? null : () => _share(buttonContext),
                  icon: const Icon(Icons.ios_share),
                  label: Text(
                    widget.files.length > 1
                        ? 'Save / Share ${widget.files.length} files'
                        : 'Save / Share',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _sizeOf(File f) {
  try {
    final bytes = f.lengthSync();
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  } catch (_) {
    return '';
  }
}
