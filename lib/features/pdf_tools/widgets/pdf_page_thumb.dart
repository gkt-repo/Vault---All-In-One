import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../pdf_service.dart';

/// Renders a single PDF page to a bitmap thumbnail via [PdfService], with an
/// in-memory cache so a reorderable grid doesn't re-render on every rebuild.
class PdfPageThumb extends StatefulWidget {
  final File pdf;
  final int pageIndex; // 0-based
  final int quarterTurns; // preview rotation, not baked into the file
  final double size;
  final String? password;

  const PdfPageThumb({
    super.key,
    required this.pdf,
    required this.pageIndex,
    this.quarterTurns = 0,
    this.size = 120,
    this.password,
  });

  @override
  State<PdfPageThumb> createState() => _PdfPageThumbState();
}

class _PdfPageThumbState extends State<PdfPageThumb> {
  // Cache keyed by "path|page" so the same page renders once per screen.
  static final Map<String, Uint8List> _cache = {};

  Uint8List? _bytes;
  bool _failed = false;

  String get _key => '${widget.pdf.path}|${widget.pageIndex}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached = _cache[_key];
    if (cached != null) {
      setState(() => _bytes = cached);
      return;
    }
    try {
      final data = await PdfService.instance.renderPage(
        widget.pdf,
        widget.pageIndex,
        maxSize: 320,
        password: widget.password,
      );
      _cache[_key] = data;
      if (mounted) setState(() => _bytes = data);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget child;
    if (_failed) {
      child = Icon(Icons.broken_image_outlined,
          color: scheme.onSurfaceVariant, size: 32);
    } else if (_bytes == null) {
      child = const SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else {
      child = RotatedBox(
        quarterTurns: widget.quarterTurns,
        child: Image.memory(_bytes!, fit: BoxFit.contain, gaplessPlayback: true),
      );
    }
    return Container(
      width: widget.size,
      height: widget.size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
