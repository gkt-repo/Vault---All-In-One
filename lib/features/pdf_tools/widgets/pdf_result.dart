import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../../core/vault/picker_guard.dart';

/// Shows a bottom sheet summarising one or more produced files with a
/// Save / Share action (hands the files to the OS share sheet, the same
/// mechanism the vault uses to let files leave the cache dir).
Future<void> showPdfResult(
  BuildContext context, {
  required List<File> files,
  String title = 'Done',
}) async {
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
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
                Text(title,
                    style: Theme.of(ctx).textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 12),
            ...files.map((f) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.insert_drive_file_outlined),
                  title: Text(p.basename(f.path),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_sizeOf(f)),
                )),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () async {
                // Guarded so the share sheet's pause doesn't lock the session
                // and wipe these files while the share target reads them.
                await PickerGuard.run(() => Share.shareXFiles(
                      [for (final f in files) XFile(f.path)],
                    ));
              },
              icon: const Icon(Icons.ios_share),
              label: Text(files.length > 1
                  ? 'Save / Share ${files.length} files'
                  : 'Save / Share'),
            ),
          ],
        ),
      ),
    ),
  );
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
