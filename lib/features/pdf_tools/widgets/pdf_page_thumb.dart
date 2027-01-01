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

  /// Drops all cached page bitmaps. Call when the source PDF changes so stale
  /// thumbnails aren't retained in memory.
  static void clearCache() => _PdfPageThumbState.clearCache();

  @override
  State<PdfPageThumb> createState() => _PdfPageThumbState();
}

class _PdfPageThumbState extends State<PdfPageThumb> {
  // Cache keyed by "path|page" so the same page renders once per screen. Bounded
  // (insertion-ordered eviction of the oldest entry) so switching between large
  // PDFs doesn't retain every rendered page for the app's lifetime.
  static final Map<String, Uint8List> _cache = {};
  static const _maxCacheEntries = 48;

  static int _cacheGeneration = 0;
  static void clearCache() {
    _cache.clear();
    _cacheGeneration++;
    PdfService.instance.clearRenderCache();
  }

  Uint8List? _bytes;
  bool _failed = false;
  int _requestId = 0;

  String get _key =>
      '${widget.pdf.path}|${widget.pageIndex}|${widget.password == null ? '0' : '1:${widget.password}'}';

  @override
  void initState() {
    super.initState();
    _load(fromLifecycle: true);
  }

  @override
  void didUpdateWidget(PdfPageThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Reorderable grids reuse elements by page-index key, so a tile can be
    // rebound to a different PDF/page/password. Re-render when that happens or
    // it keeps showing the previous PDF's page.
    if (oldWidget.pdf.path != widget.pdf.path ||
        oldWidget.pageIndex != widget.pageIndex ||
        oldWidget.password != widget.password) {
      _bytes = null;
      _failed = false;
      _load(fromLifecycle: true);
    }
  }

  Future<void> _load({bool fromLifecycle = false}) async {
    final key = _key;
    final request = ++_requestId;
    final generation = _cacheGeneration;
    final cached = _cache[key];
    if (cached != null) {
      if (fromLifecycle) {
        _bytes = cached;
      } else if (mounted) {
        setState(() {
          _bytes = cached;
          _failed = false;
        });
      }
      return;
    }
    if (!fromLifecycle && mounted && _failed) {
      setState(() => _failed = false);
    }
    try {
      final data = await PdfService.instance.renderPage(
        widget.pdf,
        widget.pageIndex,
        maxSize: 320,
        password: widget.password,
      );
      if (!mounted || request != _requestId) return;
      if (generation == _cacheGeneration) {
        _cache[key] = data;
        if (_cache.length > _maxCacheEntries) {
          _cache.remove(_cache.keys.first);
        }
      }
      if (mounted) setState(() => _bytes = data);
    } catch (_) {
      if (mounted && request == _requestId) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget child;
    if (_failed) {
      child = InkWell(
        onTap: _load,
        child: Tooltip(
          message: 'Tap to retry',
          child: Center(
            child: Icon(
              Icons.refresh_rounded,
              color: scheme.onSurfaceVariant,
              size: 28,
            ),
          ),
        ),
      );
    } else if (_bytes == null) {
      child = const SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else {
      child = RotatedBox(
        quarterTurns: widget.quarterTurns,
        child: Image.memory(
          _bytes!,
          fit: BoxFit.contain,
          gaplessPlayback: true,
        ),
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
