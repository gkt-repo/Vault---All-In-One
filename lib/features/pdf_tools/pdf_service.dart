import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:pdf_manipulator/io.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as syncfusion_pdf;

import '../../core/vault/picker_guard.dart';
import 'pdf_font_registry.dart';
import 'pdf_image_compressor.dart';

/// A detected word or line segment on a PDF page along with font metadata
/// extracted from Syncfusion when available.
class PdfTextRun {
  const PdfTextRun({
    required this.match,
    this.fontName = '',
    this.fontSize,
    this.isBold,
    this.isItalic,
    this.isLine = false,
  });

  final SearchResult match;
  final String fontName;
  final double? fontSize;
  final bool? isBold;
  final bool? isItalic;
  final bool isLine;
}

/// Vector text overlay descriptor stamped directly onto a PDF page.
class PdfVectorTextStamp {
  const PdfVectorTextStamp({
    required this.text,
    required this.xFrac,
    required this.yFrac,
    required this.fontSize,
    required this.color,
    required this.bgColor,
    required this.fontFamily,
    required this.isBold,
    required this.isItalic,
    this.opacity = 1.0,
  });

  final String text;
  final double xFrac;
  final double yFrac;
  final double fontSize;
  final Color color;
  final Color bgColor;
  final String fontFamily;
  final bool isBold;
  final bool isItalic;
  final double opacity;
}

/// Central wrapper over `pdf_manipulator` (page ops, render, extract, secure)
/// plus Syncfusion for password removal. Every UI screen in
/// `pdf_tools/` goes through this class so no library-specific calls leak into
/// widgets. All outputs land in a transient `pdf_tools` cache subdir; callers
/// hand the returned path to the OS share/save sheet.
class PdfService {
  PdfService._();
  static final PdfService instance = PdfService._();

  /// One shared engine for the whole app (see pdf_manipulator docs — a single
  /// [Pdf] is the recommended default). Created lazily on first use.
  Pdf? _pdf;
  Pdf get _engine => _pdf ??= Pdf();

  // ---------------------------------------------------------------- pickers

  /// Pick a single PDF. Wrapped in [PickerGuard] so an unlocked vault space is
  /// not force-locked while the OS picker is foregrounded.
  Future<File?> pickPdf() async {
    final res = await PickerGuard.run(
      () => FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      ),
    );
    final path = res == null || res.files.isEmpty ? null : res.files.first.path;
    return path == null ? null : File(path);
  }

  /// Pick one or more PDFs (order preserved as returned by the picker).
  Future<List<File>> pickPdfs() async {
    final res = await PickerGuard.run(
      () => FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        allowMultiple: true,
      ),
    );
    return res?.files
            .where((f) => f.path != null)
            .map((f) => File(f.path!))
            .toList() ??
        const [];
  }

  /// Pick one or more images (for Images→PDF).
  Future<List<File>> pickImages() async {
    final res = await PickerGuard.run(
      () => FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: true,
      ),
    );
    return res?.files
            .where((f) => f.path != null)
            .map((f) => File(f.path!))
            .toList() ??
        const [];
  }

  // ---------------------------------------------------------------- inspect

  /// Number of pages in [pdf]. Throws [PdfPasswordRequired] if encrypted.
  Future<int> pageCount(File pdf, {String? password}) async {
    final doc = await _openPdf(pdf, password: password);
    try {
      return doc.pageCount;
    } finally {
      await doc.dispose();
    }
  }

  /// Render page [index] (0-based) of [pdf] to PNG bytes, constrained to a
  /// [maxSize]px box — used for organizer/convert thumbnails.
  Future<Uint8List> renderPage(
    File pdf,
    int index, {
    int maxSize = 240,
    String? password,
  }) async {
    final doc = await _openPdf(pdf, password: password);
    try {
      return await _renderPages(
        doc,
        pages: [index],
        maxSize: maxSize,
        platformInput: await _platformRenderInput(pdf, doc, password: password),
      ).first;
    } finally {
      await doc.dispose();
    }
  }

  /// Extract all text from [pdf] as plain text.
  Future<String> extractText(File pdf, {String? password}) async {
    final doc = await _openPdf(pdf, password: password);
    try {
      return await doc.extract(pages: PdfPages.all());
    } finally {
      await doc.dispose();
    }
  }

  // ------------------------------------------------------------ find/replace

  /// Per-page dimensions (in points), for laying out tap targets over a
  /// rendered page image at any display size. Prefers Syncfusion's visible page
  /// size (`CropBox` when set, else `MediaBox`) so cropped PDFs match the
  /// rendered preview aspect ratio and coordinates.
  Future<List<PdfPageInfo>> pageInfos(File pdf, {String? password}) async {
    final doc = await _openPdf(pdf, password: password);
    List<PdfPageInfo> pages;
    try {
      pages = doc.pages;
    } finally {
      await doc.dispose();
    }
    try {
      final sfDoc = syncfusion_pdf.PdfDocument(
        inputBytes: await pdf.readAsBytes(),
        password: password,
      );
      try {
        if (sfDoc.pages.count == pages.length) {
          return [
            for (var i = 0; i < pages.length; i++)
              PdfPageInfo(
                index: pages[i].index,
                width: sfDoc.pages[i].size.width > 0
                    ? sfDoc.pages[i].size.width
                    : pages[i].width,
                height: sfDoc.pages[i].size.height > 0
                    ? sfDoc.pages[i].size.height
                    : pages[i].height,
                rotation: pages[i].rotation,
                label: pages[i].label,
              ),
          ];
        }
      } finally {
        sfDoc.dispose();
      }
    } catch (_) {
      // Keep pdf_manipulator's MediaBox dimensions if Syncfusion cannot parse.
    }
    return pages;
  }

  /// The engine's `search()` treats the query as a regex — escape it so a
  /// literal string (which may contain `.`, `(`, `$`, etc.) matches as-is.
  static String _literalPattern(String s) => RegExp.escape(s);

  /// Maps a [rect] in the PDF's raw (unrotated) page space to a box in the
  /// page's *displayed* (upright, `/Rotate`-applied) space — same units as
  /// [info]'s `width`/`height` (points), just measured from the upright
  /// top-left corner, y-down. `rect` (from `search()`/`eraseRegions`/
  /// `addImageStamp`) is always in raw content-stream space regardless of
  /// the page's rotation; the rendered preview image is upright, so a
  /// rotated page's boxes must be rotated to match or they land in the
  /// wrong spot on screen — this is shared by the editor UI (for overlay
  /// placement) and [replaceTextMatches] (for color sampling).
  static ({double left, double top, double width, double height})
  mapRectToUpright(PdfRect rect, PdfPageInfo info) {
    final w = info.width, h = info.height;
    // Raw box corners converted to a top-left-origin, y-down space the size
    // of the *unrotated* page (still W x H) — just flipping Y.
    final ux0 = rect.x;
    final ux1 = rect.right;
    final uy0 = h - rect.bottom; // top edge
    final uy1 = h - rect.y; // bottom edge

    late double left0, left1, top0, top1;
    switch (info.rotation % 360) {
      case 90:
        // 90° clockwise image rotation: (px, py) -> (H - py, px).
        left0 = h - uy0;
        left1 = h - uy1;
        top0 = ux0;
        top1 = ux1;
        break;
      case 180:
        // 180°: (px, py) -> (W - px, H - py) — both axes mirror.
        left0 = w - ux0;
        left1 = w - ux1;
        top0 = h - uy0;
        top1 = h - uy1;
        break;
      case 270:
        // 270° clockwise (= 90° CCW): (px, py) -> (py, W - px).
        left0 = uy0;
        left1 = uy1;
        top0 = w - ux0;
        top1 = w - ux1;
        break;
      default:
        left0 = ux0;
        left1 = ux1;
        top0 = uy0;
        top1 = uy1;
    }

    final left = left0 < left1 ? left0 : left1;
    final right = left0 > left1 ? left0 : left1;
    final top = top0 < top1 ? top0 : top1;
    final bottom = top0 > top1 ? top0 : top1;
    return (left: left, top: top, width: right - left, height: bottom - top);
  }

  /// Detects both word-level and line-segment-level editable runs on
  /// [pageIndex], preserving Syncfusion's font metadata (`fontName`,
  /// `fontSize`, bold/italic) for each run so edits can match the original
  /// styling cleanly.
  Future<({List<PdfTextRun> words, List<PdfTextRun> lines})> detectPageRuns(
    File pdf,
    int pageIndex, {
    String? password,
  }) async {
    try {
      final bytes = await pdf.readAsBytes();
      final sfDoc = syncfusion_pdf.PdfDocument(
        inputBytes: bytes,
        password: password,
      );
      try {
        if (pageIndex < 0 || pageIndex >= sfDoc.pages.count) {
          throw RangeError.index(pageIndex, sfDoc.pages);
        }
        final sfPage = sfDoc.pages[pageIndex];
        final pageH = sfPage.size.height;
        final extracted = syncfusion_pdf.PdfTextExtractor(
          sfDoc,
        ).extractTextLines(startPageIndex: pageIndex, endPageIndex: pageIndex);
        final wordRuns = <PdfTextRun>[];
        final lineRuns = <PdfTextRun>[];

        PdfRect toRaw(Rect b) => PdfRect(
          x: b.left,
          y: pageH - b.bottom,
          width: b.width,
          height: b.height,
        );

        PdfTextRun buildRun(
          String text,
          Rect bounds,
          String fontName,
          double fontSize,
          List<syncfusion_pdf.PdfFontStyle> styles, {
          required bool isLine,
        }) {
          final parsed = PdfFontRegistry.parseFontStyle(fontName, styles);
          return PdfTextRun(
            match: SearchResult(
              text: text,
              page: pageIndex,
              rect: toRaw(bounds),
            ),
            fontName: fontName,
            fontSize: fontSize > 0 ? fontSize : null,
            isBold: parsed.isBold,
            isItalic: parsed.isItalic,
            isLine: isLine,
          );
        }

        for (final line in extracted) {
          final rawWords = line.wordCollection;
          final merged =
              <
                ({
                  String text,
                  Rect bounds,
                  String fontName,
                  double fontSize,
                  List<syncfusion_pdf.PdfFontStyle> styles,
                })
              >[];
          var sawSpace = true;
          for (final w in rawWords) {
            if (w.text.trim().isEmpty) {
              sawSpace = true;
              continue;
            }
            if (w.bounds.width <= 0 || w.bounds.height <= 0) continue;
            // Glue complex-script fragments (e.g. Indic ligatures split by
            // Syncfusion with <=0.4pt gap and no whitespace token between them)
            // while keeping normal space-separated words distinct.
            final gap = merged.isEmpty
                ? 0.0
                : w.bounds.left - merged.last.bounds.right;
            final canMerge =
                !sawSpace &&
                merged.isNotEmpty &&
                (w.bounds.top - merged.last.bounds.top).abs() <
                    merged.last.bounds.height * 0.4 &&
                gap >= -2.0 &&
                gap <= 0.4;
            if (canMerge) {
              final prev = merged.removeLast();
              merged.add((
                text: '${prev.text}${w.text}',
                bounds: prev.bounds.expandToInclude(w.bounds),
                fontName: prev.fontName.isNotEmpty ? prev.fontName : w.fontName,
                fontSize: prev.fontSize > 0 ? prev.fontSize : w.fontSize,
                styles: prev.fontName.isNotEmpty ? prev.styles : w.fontStyle,
              ));
            } else {
              merged.add((
                text: w.text,
                bounds: w.bounds,
                fontName: w.fontName,
                fontSize: w.fontSize,
                styles: w.fontStyle,
              ));
            }
            sawSpace = false;
          }

          if (merged.isEmpty) {
            final t = line.text.trim();
            if (t.isNotEmpty &&
                line.bounds.width > 0 &&
                line.bounds.height > 0) {
              final run = buildRun(
                t,
                line.bounds,
                line.fontName,
                line.fontSize,
                line.fontStyle,
                isLine: true,
              );
              wordRuns.add(
                PdfTextRun(
                  match: run.match,
                  fontName: run.fontName,
                  fontSize: run.fontSize,
                  isBold: run.isBold,
                  isItalic: run.isItalic,
                ),
              );
              lineRuns.add(run);
            }
            continue;
          }

          for (final w in merged) {
            wordRuns.add(
              buildRun(
                w.text,
                w.bounds,
                w.fontName,
                w.fontSize,
                w.styles,
                isLine: false,
              ),
            );
          }

          // Split line into segments across large horizontal gaps so separate
          // table cells on the same baseline stay independently editable.
          final segments = <List<int>>[[0]];
          for (var i = 1; i < merged.length; i++) {
            final prev = merged[i - 1];
            final cur = merged[i];
            final refSize = cur.fontSize > 0
                ? cur.fontSize
                : (prev.fontSize > 0 ? prev.fontSize : prev.bounds.height);
            final gap = cur.bounds.left - prev.bounds.right;
            if (gap > math.max(refSize * 1.4, 8.0) ||
                (cur.bounds.center.dy - prev.bounds.center.dy).abs() >
                    math.max(prev.bounds.height, cur.bounds.height) * 0.6) {
              segments.add([i]);
            } else {
              segments.last.add(i);
            }
          }

          for (final seg in segments) {
            final first = merged[seg.first];
            var bounds = first.bounds;
            final buf = StringBuffer(first.text);
            // Pick dominant font metadata weighted by character count.
            final fontWeights = <String, int>{};
            final sizeWeights = <double, int>{};
            final styleSamples =
                <String, List<syncfusion_pdf.PdfFontStyle>>{};
            for (var k = 0; k < seg.length; k++) {
              final w = merged[seg[k]];
              if (k > 0) {
                buf.write(' ');
                buf.write(w.text);
                bounds = bounds.expandToInclude(w.bounds);
              }
              final weight = w.text.length;
              if (w.fontName.isNotEmpty) {
                fontWeights[w.fontName] =
                    (fontWeights[w.fontName] ?? 0) + weight;
                styleSamples.putIfAbsent(w.fontName, () => w.styles);
              }
              if (w.fontSize > 0) {
                final key = (w.fontSize * 10).round() / 10;
                sizeWeights[key] = (sizeWeights[key] ?? 0) + weight;
              }
            }
            final domFont = fontWeights.isEmpty
                ? ''
                : fontWeights.entries
                      .reduce((a, b) => a.value >= b.value ? a : b)
                      .key;
            final domSize = sizeWeights.isEmpty
                ? 0.0
                : sizeWeights.entries
                      .reduce((a, b) => a.value >= b.value ? a : b)
                      .key;
            final domStyles =
                styleSamples[domFont] ??
                const <syncfusion_pdf.PdfFontStyle>[];
            lineRuns.add(
              buildRun(
                buf.toString(),
                bounds,
                domFont,
                domSize,
                domStyles,
                isLine: true,
              ),
            );
          }
        }
        return (words: wordRuns, lines: lineRuns);
      } finally {
        sfDoc.dispose();
      }
    } catch (_) {
      final fallback = await _detectPageLinesViaSearch(
        pdf,
        pageIndex,
        password: password,
      );
      final wrapped = [for (final m in fallback) PdfTextRun(match: m)];
      return (words: wrapped, lines: wrapped);
    }
  }

  /// Detects the individually-editable text runs on page [pageIndex] and
  /// locates each one's exact bounding box in the PDF's **raw (unrotated,
  /// bottom-left origin)** coordinate space.
  Future<List<SearchResult>> detectPageLines(
    File pdf,
    int pageIndex, {
    String? password,
  }) async {
    final runs = await detectPageRuns(pdf, pageIndex, password: password);
    return [for (final r in runs.words) r.match];
  }

  /// Converts a rect returned by `pdf_manipulator`'s `doc.search()` (which is
  /// in effective/rotated bottom-left space) back to raw unrotated bottom-left
  /// space so it matches [mapRectToUpright] and `addImageStamp`.
  static PdfRect _effectiveToRawRect(PdfRect rect, PdfPageInfo info) {
    switch (info.rotation % 360) {
      case 90:
        return PdfRect(
          x: info.effectiveHeight - rect.bottom,
          y: rect.x,
          width: rect.height,
          height: rect.width,
        );
      case 180:
        return PdfRect(
          x: info.width - rect.right,
          y: info.height - rect.bottom,
          width: rect.width,
          height: rect.height,
        );
      case 270:
        return PdfRect(
          x: rect.y,
          y: info.height - rect.right,
          width: rect.height,
          height: rect.width,
        );
      default:
        return rect;
    }
  }

  Future<List<SearchResult>> _detectPageLinesViaSearch(
    File pdf,
    int pageIndex, {
    String? password,
  }) async {
    final doc = await _openPdf(pdf, password: password);
    try {
      final info = doc.pages[pageIndex];
      final text = await doc.extract(
        pages: PdfPages.single(pageIndex),
        format: PdfExtractionFormat.text,
      );
      final lines = text
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      final wordsByLine = [
        for (final line in lines)
          line.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList(),
      ];

      final hitsByLine = await _searchGrouped(doc, pageIndex, lines.toSet());
      final lineSeen = <String, int>{};

      final allWords = <String>{for (final ws in wordsByLine) ...ws};
      final hitsByWord = await _searchGrouped(doc, pageIndex, allWords);
      final wordSeen = <String, int>{};

      final results = <SearchResult>[];
      for (var li = 0; li < lines.length; li++) {
        final line = lines[li];
        final words = wordsByLine[li];

        final lineHits = hitsByLine[line]!;
        final lineI = lineSeen[line] ?? 0;
        lineSeen[line] = lineI + 1;
        final lineBox = lineI < lineHits.length ? lineHits[lineI] : null;

        final wordBoxes = <SearchResult>[];
        final pendingSeen = Map<String, int>.of(wordSeen);
        var allFound = true;
        for (final w in words) {
          final hits = hitsByWord[w]!;
          final i = pendingSeen[w] ?? 0;
          pendingSeen[w] = i + 1;
          if (i >= hits.length) {
            allFound = false;
            break;
          }
          wordBoxes.add(hits[i]);
        }

        if (!allFound || wordBoxes.isEmpty) {
          if (lineBox != null) {
            results.add(
              SearchResult(
                text: lineBox.text,
                page: lineBox.page,
                rect: _effectiveToRawRect(lineBox.rect, info),
              ),
            );
          }
          continue;
        }
        wordSeen
          ..clear()
          ..addAll(pendingSeen);

        var runStart = 0;
        for (var i = 1; i <= wordBoxes.length; i++) {
          final sameAsRunStart =
              i < wordBoxes.length &&
              _sameBox(wordBoxes[i].rect, wordBoxes[runStart].rect);
          if (sameAsRunStart) continue;
          final runWords = words.sublist(runStart, i);
          final box = wordBoxes[runStart];
          results.add(
            SearchResult(
              text: runWords.join(' '),
              page: box.page,
              rect: _effectiveToRawRect(box.rect, info),
            ),
          );
          runStart = i;
        }
      }
      return results;
    } finally {
      await doc.dispose();
    }
  }

  /// Locates every occurrence of each of [queries] on [pageIndex] and returns
  /// the hits grouped per query, preserving the engine's (reading) order.
  /// Batched in chunks to avoid hitting the regex engine's compiled-size limit.
  static Future<Map<String, List<SearchResult>>> _searchGrouped(
    PdfDoc doc,
    int pageIndex,
    Set<String> queries,
  ) async {
    if (queries.isEmpty) return {};
    final parts = queries.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final grouped = <String, List<SearchResult>>{
      for (final q in queries) q: [],
    };
    const chunkSize = 150;
    for (var start = 0; start < parts.length; start += chunkSize) {
      final end = (start + chunkSize).clamp(0, parts.length);
      final chunk = parts.sublist(start, end);
      final hits = await doc.search(
        query: chunk
            .map(
              (q) =>
                  '${RegExp(r"^\w", unicode: true).hasMatch(q) ? r"\b" : ""}(?:${_literalPattern(q)})${RegExp(r"\w$", unicode: true).hasMatch(q) ? r"\b" : ""}',
            )
            .join('|'),
        pages: PdfPages.single(pageIndex),
      );
      for (final h in hits) {
        grouped[h.text]?.add(h);
      }
    }
    return grouped;
  }

  static bool _sameBox(PdfRect a, PdfRect b) {
    const eps = 0.5;
    return (a.x - b.x).abs() < eps &&
        (a.y - b.y).abs() < eps &&
        (a.width - b.width).abs() < eps &&
        (a.height - b.height).abs() < eps;
  }

  /// Covers each matched region with a sampled opaque background and
  /// replacement text rendered as **crisp vector PDF text** via Syncfusion
  /// using the bundled SIL OFL fonts (`Carlito`, `LiberationSans`,
  /// `LiberationSerif`, `LiberationMono`).
  ///
  /// Falls back to a high-DPI raster patch only when [replacement] contains
  /// characters outside the bundled fonts (e.g. Devanagari, Arabic, CJK, or
  /// emoji) or if Syncfusion cannot rewrite the document.
  ///
  /// The original text underneath is covered visually rather than redacted.
  Future<File> replaceTextMatches(
    File pdf,
    List<SearchResult> matches,
    String replacement, {
    String? password,
    String fontFamily = PdfFontRegistry.defaultFamily,
    double? fontSize,
    bool isBold = false,
    bool isItalic = false,
    double opacity = 1,
    Color? foreground,
    Color? background,
    TextAlign alignment = TextAlign.left,
  }) async {
    if (matches.isEmpty) throw ArgumentError('Select text to replace.');
    final byPage = <int, List<SearchResult>>{};
    for (final m in matches) {
      byPage.putIfAbsent(m.page, () => []).add(m);
    }

    final needColorSampling =
        foreground == null || background == null || background.a == 0;
    final colors = <SearchResult, (Color bg, Color fg)>{};
    final mediaBoxes = <int, PdfRect>{};

    // Pass 1: sample background/core ink colors (only if caller didn't supply
    // opaque colors) at >= 3x scale so thin strokes aren't washed out by AA.
    if (needColorSampling) {
      final doc = await _openPdf(pdf, password: password);
      try {
        final platformInput = await _platformRenderInput(
          pdf,
          doc,
          password: password,
        );
        for (final entry in byPage.entries) {
          final info = doc.pages[entry.key];
          final longest = info.effectiveWidth > info.effectiveHeight
              ? info.effectiveWidth
              : info.effectiveHeight;
          final maxSize = (longest * 3.0).round().clamp(1, 3000);
          final rendered = await _renderPages(
            doc,
            pages: [entry.key],
            maxSize: maxSize,
            platformInput: platformInput,
          ).first;
          final codec = await ui.instantiateImageCodec(rendered);
          final frame = await codec.getNextFrame();
          codec.dispose();
          final image = await _compositeOnWhite(frame.image);
          frame.image.dispose();
          final byteData = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          final rgba = byteData!.buffer.asUint8List();
          final scaleX = image.width / info.effectiveWidth;
          final scaleY = image.height / info.effectiveHeight;
          for (final m in entry.value) {
            final box = mapRectToUpright(m.rect, info);
            final left = (box.left * scaleX).floor();
            final right = ((box.left + box.width) * scaleX).ceil();
            final top = (box.top * scaleY).floor();
            final bottom = ((box.top + box.height) * scaleY).ceil();
            colors[m] = _sampleColors(
              rgba,
              image.width,
              image.height,
              left,
              top,
              (right - left).clamp(1, image.width),
              (bottom - top).clamp(1, image.height),
            );
          }
          image.dispose();
        }
      } finally {
        await doc.dispose();
      }
    }

    // Read page MediaBoxes (needed for offset-MediaBox PDFs).
    final mbEditor = await _withPasswordErrors(
      () => _engine.edit(FileSource(pdf), password: password),
      password: password,
    );
    try {
      for (final page in byPage.keys) {
        mediaBoxes[page] = await mbEditor.getPageMediaBox(page);
      }
    } finally {
      await mbEditor.dispose();
    }

    // Pass 2: draw vector background cover + vector replacement text when all
    // glyphs are covered by a bundled TrueType font.
    final vectorFamily = replacement.isEmpty
        ? PdfFontRegistry.defaultFamily
        : await PdfFontRegistry.resolveVectorFamily(
            fontFamily,
            isBold: isBold,
            isItalic: isItalic,
            text: replacement,
          );

    if (vectorFamily != null) {
      try {
        final inputBytes = await pdf.readAsBytes();
        final sfDoc = syncfusion_pdf.PdfDocument(
          inputBytes: inputBytes,
          password: password,
        );
        try {
          final fontBytes = replacement.isEmpty
              ? null
              : await PdfFontRegistry.loadFontBytes(
                  vectorFamily,
                  isBold: isBold,
                  isItalic: isItalic,
                );
          final metrics = replacement.isEmpty
              ? null
              : await PdfFontRegistry.fontMetrics(
                  vectorFamily,
                  isBold: isBold,
                  isItalic: isItalic,
                );

          for (final entry in byPage.entries) {
            final pageIndex = entry.key;
            final sfPage = sfDoc.pages[pageIndex];
            final mediaBox = mediaBoxes[pageIndex]!;
            final g = sfPage.graphics;

            for (final m in entry.value) {
              final sampled = colors[m];
              final bg = background == null || background.a == 0
                  ? (sampled?.$1 ?? const Color(0xFFFFFFFF))
                  : background;
              final fg =
                  foreground ?? (sampled?.$2 ?? const Color(0xFF000000));

              // Syncfusion loaded-page graphics use top-left origin with
              // Y-down anchored at mediaBoxUpperRightY, and X unshifted.
              // Note: `pdf_manipulator`'s `getPageMediaBox` stores `[llx, lly,
              // urx, ury]` in `(x, y, width, height)`, so use `sfPage.size`
              // for the actual page height (`ury - lly`).
              final left = m.rect.x + mediaBox.x;
              final top = sfPage.size.height - m.rect.bottom;
              final w = math.max(m.rect.width, 0.5);
              final h = math.max(m.rect.height, 0.5);

              // Pad cover slightly so anti-aliased fringes of old glyphs are
              // cleanly concealed without intruding on neighboring lines.
              const padX = 0.4;
              const padY = 0.4;
              final state = g.save();
              g.drawRectangle(
                brush: syncfusion_pdf.PdfSolidBrush(_toPdfColor(bg)),
                bounds: Rect.fromLTWH(
                  left - padX,
                  top - padY,
                  w + padX * 2,
                  h + padY * 2,
                ),
              );

              if (replacement.isNotEmpty) {
                if (opacity < 1.0) {
                  g.setTransparency(opacity.clamp(0.0, 1.0));
                }
                _drawVectorFittedText(
                  g,
                  text: replacement,
                  rect: Rect.fromLTWH(left, top, w, h),
                  fontBytes: fontBytes!,
                  metrics: metrics!,
                  targetSize: fontSize ?? (h * 0.85),
                  fg: fg,
                  alignment: alignment,
                );
              }
              g.restore(state);
            }
          }

          final out = await _outFile('edited');
          final saved = await sfDoc.save();
          await out.writeAsBytes(saved, flush: true);
          return out;
        } finally {
          sfDoc.dispose();
        }
      } catch (_) {
        // Fall through to dynamic high-DPI raster patch if Syncfusion cannot
        // rewrite this specific PDF structure.
      }
    }

    // Raster fallback (for scripts outside bundled fonts, e.g. Devanagari,
    // Arabic, CJK, emoji, or PDFs Syncfusion cannot save).
    // Prefer stamping the high-DPI PNG via Syncfusion first so CropBox and
    // rotated-CropBox pages align identically to the vector path.
    final fallbackPatches =
        <int, List<({SearchResult match, Uint8List png})>>{};
    for (final entry in byPage.entries) {
      final patches = <({SearchResult match, Uint8List png})>[];
      for (final m in entry.value) {
        final sampled = colors[m];
        final bg = background == null || background.a == 0
            ? (sampled?.$1 ?? const Color(0xFFFFFFFF))
            : background;
        final fg = foreground ?? (sampled?.$2 ?? const Color(0xFF000000));
        // Dynamic high-DPI scale so even 5–7pt table text renders crisply.
        final renderScale = (160.0 / math.max(m.rect.height, 1.0)).clamp(
          4.0,
          10.0,
        );
        final png = await _renderTextPatch(
          text: replacement,
          widthPx: (m.rect.width * renderScale).clamp(8, 4000),
          heightPx: (m.rect.height * renderScale).clamp(8, 4000),
          bg: bg,
          fg: fg,
          fontFamily: PdfFontRegistry.normalizeFamily(fontFamily),
          fontSize: fontSize == null ? null : fontSize * renderScale,
          isBold: isBold,
          isItalic: isItalic,
          opacity: opacity,
          alignment: alignment,
        );
        patches.add((match: m, png: png));
      }
      fallbackPatches[entry.key] = patches;
    }

    try {
      final sfDoc = syncfusion_pdf.PdfDocument(
        inputBytes: await pdf.readAsBytes(),
        password: password,
      );
      try {
        for (final entry in fallbackPatches.entries) {
          final pageIndex = entry.key;
          final sfPage = sfDoc.pages[pageIndex];
          final mediaBox = mediaBoxes[pageIndex]!;
          final mbW = mediaBox.width - mediaBox.x;
          final mbH = mediaBox.height - mediaBox.y;
          final hasCropBox =
              (sfPage.size.width - mbW).abs() > 0.5 ||
              (sfPage.size.height - mbH).abs() > 0.5;
          final offsetX = hasCropBox ? 0.0 : mediaBox.x;
          final g = sfPage.graphics;
          for (final p in entry.value) {
            final m = p.match;
            final left = m.rect.x + offsetX;
            final top = sfPage.size.height - m.rect.bottom;
            final w = math.max(m.rect.width, 0.5);
            final h = math.max(m.rect.height, 0.5);
            g.drawImage(
              syncfusion_pdf.PdfBitmap(p.png),
              Rect.fromLTWH(left, top, w, h),
            );
          }
        }
        final out = await _outFile('edited');
        await out.writeAsBytes(await sfDoc.save(), flush: true);
        return out;
      } finally {
        sfDoc.dispose();
      }
    } catch (_) {
      // Final fallback if Syncfusion cannot rewrite this specific PDF.
    }

    return _editOutput(pdf, 'edited', (editor) async {
      for (final entry in fallbackPatches.entries) {
        final mediaBox = mediaBoxes[entry.key]!;
        for (final p in entry.value) {
          final m = p.match;
          final stampedRect = PdfRect(
            x: m.rect.x + mediaBox.x,
            y: m.rect.y + mediaBox.y,
            width: m.rect.width,
            height: m.rect.height,
          );
          await editor.addImageStamp(
            entry.key,
            MemorySource(p.png),
            rect: stampedRect,
          );
        }
      }
    }, password: password);
  }

  static syncfusion_pdf.PdfColor _toPdfColor(Color c) =>
      syncfusion_pdf.PdfColor(
        (c.r * 255).round().clamp(0, 255),
        (c.g * 255).round().clamp(0, 255),
        (c.b * 255).round().clamp(0, 255),
      );

  static syncfusion_pdf.PdfTextAlignment _toPdfAlign(TextAlign align) {
    switch (align) {
      case TextAlign.center:
        return syncfusion_pdf.PdfTextAlignment.center;
      case TextAlign.right:
      case TextAlign.end:
        return syncfusion_pdf.PdfTextAlignment.right;
      default:
        return syncfusion_pdf.PdfTextAlignment.left;
    }
  }

  /// Draws [text] cleanly inside [rect] as vector glyphs using [fontBytes],
  /// matching the target font size when it fits, shrinking on a single line
  /// when moderately wider, and wrapping when multiline or very long.
  static void _drawVectorFittedText(
    syncfusion_pdf.PdfGraphics graphics, {
    required String text,
    required Rect rect,
    required Uint8List fontBytes,
    required ({double ascent, double descent, double lineHeight}) metrics,
    required double targetSize,
    required Color fg,
    required TextAlign alignment,
  }) {
    final safeTarget = targetSize.clamp(1.0, 200.0);
    final brush = syncfusion_pdf.PdfSolidBrush(_toPdfColor(fg));
    final pdfAlign = _toPdfAlign(alignment);

    syncfusion_pdf.PdfTrueTypeFont makeFont(double size) =>
        syncfusion_pdf.PdfTrueTypeFont(fontBytes, size);

    final singleFmt = syncfusion_pdf.PdfStringFormat(
      alignment: pdfAlign,
      lineAlignment: syncfusion_pdf.PdfVerticalAlignment.top,
      wordWrap: syncfusion_pdf.PdfWordWrapType.none,
    )..lineLimit = false;

    final wrapFmt = syncfusion_pdf.PdfStringFormat(
      alignment: pdfAlign,
      lineAlignment: syncfusion_pdf.PdfVerticalAlignment.top,
      wordWrap: syncfusion_pdf.PdfWordWrapType.word,
    )..lineLimit = false;

    bool fitsSingleLine(double size) {
      final f = makeFont(size);
      final measured = f.measureString(text, format: singleFmt);
      // Cap glyph height (`ascent + descent`) rather than `lineHeight` because
      // Carlito/Calibri include extra lineGap leading above the visible glyphs.
      final visibleH = size * (metrics.ascent + metrics.descent);
      return measured.width <= rect.width + 0.25 &&
          visibleH <= rect.height * 1.15;
    }

    bool fitsWrapped(double size) {
      final f = makeFont(size);
      final measured = f.measureString(
        text,
        layoutArea: Size(math.max(rect.width, 1.0), 10000),
        format: wrapFmt,
      );
      return measured.height <= rect.height * 1.15;
    }

    syncfusion_pdf.PdfTrueTypeFont chosenFont;
    syncfusion_pdf.PdfStringFormat chosenFmt;
    var wrapped = false;

    if (!text.contains('\n')) {
      if (fitsSingleLine(safeTarget)) {
        chosenFont = makeFont(safeTarget);
        chosenFmt = singleFmt;
      } else {
        final fit = _binaryFitSize(safeTarget, fitsSingleLine);
        if (fit >= rect.height * 0.35 && fitsSingleLine(fit)) {
          chosenFont = makeFont(fit);
          chosenFmt = singleFmt;
        } else {
          wrapped = true;
          chosenFmt = wrapFmt;
          chosenFont = makeFont(_binaryFitSize(safeTarget, fitsWrapped));
        }
      }
    } else {
      wrapped = true;
      chosenFmt = wrapFmt;
      chosenFont = makeFont(_binaryFitSize(safeTarget, fitsWrapped));
    }

    // Align single-line text vertically so the rendered baseline matches the
    // original PDF word box bottom (with a small descender reserve).
    double drawTop;
    double drawHeight;
    if (!wrapped) {
      final ascPt = chosenFont.size * metrics.ascent;
      final descPt = chosenFont.size * metrics.descent;
      final visibleH = ascPt + descPt;
      drawTop = rect.top + (rect.height - visibleH) * 0.55;
      drawHeight = math.max(chosenFont.height * 1.4, rect.height + descPt * 2);
    } else {
      drawTop = rect.top;
      drawHeight = math.max(rect.height, chosenFont.height * 1.4);
    }

    graphics.drawString(
      text,
      chosenFont,
      brush: brush,
      bounds: Rect.fromLTWH(rect.left, drawTop, rect.width, drawHeight),
      format: chosenFmt,
    );
  }

  static double _binaryFitSize(double maxSize, bool Function(double) fits) {
    if (fits(maxSize)) return maxSize;
    var lo = 0.5;
    var hi = maxSize;
    for (var i = 0; i < 14; i++) {
      final mid = (lo + hi) / 2;
      if (fits(mid)) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Stamps [elements] (free-positioned "Add Text" overlays in upright
  /// fractional coordinates) onto [pageIndex] as crisp vector PDF text when
  /// possible, returning the edited file and any elements that required a
  /// raster fallback (e.g. Devanagari, Arabic, CJK, emoji).
  Future<({File file, List<PdfVectorTextStamp> fallbackElements})>
  stampVectorTextElements(
    File pdf,
    int pageIndex,
    PdfPageInfo info,
    List<PdfVectorTextStamp> elements, {
    String? password,
  }) async {
    if (elements.isEmpty) {
      return (file: pdf, fallbackElements: const <PdfVectorTextStamp>[]);
    }
    final resolvedFamilies = <String?>[];
    final vectorIndices = <int>[];
    final fallback = <PdfVectorTextStamp>[];
    for (var i = 0; i < elements.length; i++) {
      final e = elements[i];
      // Route faded text-with-background through the isolated saveLayer
      // raster path so opaque text on opaque bg fades as a single group,
      // matching Flutter's Opacity preview widget pixel-for-pixel.
      final needsGroupOpacity = e.opacity < 1.0 && e.bgColor.a > 0;
      final fam = needsGroupOpacity
          ? null
          : await PdfFontRegistry.resolveVectorFamily(
              e.fontFamily,
              isBold: e.isBold,
              isItalic: e.isItalic,
              text: e.text,
            );
      resolvedFamilies.add(fam);
      if (fam != null) {
        vectorIndices.add(i);
      } else {
        fallback.add(e);
      }
    }
    if (vectorIndices.isEmpty) {
      return (file: pdf, fallbackElements: fallback);
    }

    PdfRect mediaBox;
    final mbEditor = await _withPasswordErrors(
      () => _engine.edit(FileSource(pdf), password: password),
      password: password,
    );
    try {
      mediaBox = await mbEditor.getPageMediaBox(pageIndex);
    } finally {
      await mbEditor.dispose();
    }

    try {
      final sfDoc = syncfusion_pdf.PdfDocument(
        inputBytes: await pdf.readAsBytes(),
        password: password,
      );
      try {
        final sfPage = sfDoc.pages[pageIndex];
        final g = sfPage.graphics;
        final rawW = sfPage.size.width > 0 ? sfPage.size.width : info.width;
        final rawH = sfPage.size.height > 0 ? sfPage.size.height : info.height;
        final rot = info.rotation % 360;
        final ew = (rot == 90 || rot == 270) ? rawH : rawW;
        final eh = (rot == 90 || rot == 270) ? rawW : rawH;
        // Syncfusion already anchors (0, 0) at the CropBox origin when a
        // CropBox differs from MediaBox; only shift by mediaBox.x otherwise.
        final mbW = mediaBox.width - mediaBox.x;
        final mbH = mediaBox.height - mediaBox.y;
        final hasCropBox = (rawW - mbW).abs() > 0.5 || (rawH - mbH).abs() > 0.5;
        final offsetX = hasCropBox ? 0.0 : mediaBox.x;

        final state = g.save();
        if (offsetX != 0) {
          g.translateTransform(offsetX, 0);
        }
        switch (rot) {
          case 90:
            g.translateTransform(0, rawH);
            g.rotateTransform(-90);
          case 180:
            g.translateTransform(rawW, rawH);
            g.rotateTransform(180);
          case 270:
            g.translateTransform(rawW, 0);
            g.rotateTransform(90);
        }

        for (final i in vectorIndices) {
          final e = elements[i];
          final fam = resolvedFamilies[i]!;
          final fontBytes = await PdfFontRegistry.loadFontBytes(
            fam,
            isBold: e.isBold,
            isItalic: e.isItalic,
          );
          final font = syncfusion_pdf.PdfTrueTypeFont(fontBytes, e.fontSize);
          final startX = e.xFrac * ew;
          final startY = e.yFrac * eh;
          final maxW = (ew - startX).clamp(1.0, ew);
          final fmt = syncfusion_pdf.PdfStringFormat(
            alignment: syncfusion_pdf.PdfTextAlignment.left,
            lineAlignment: syncfusion_pdf.PdfVerticalAlignment.top,
            wordWrap: syncfusion_pdf.PdfWordWrapType.word,
          )..lineLimit = false;

          final elState = g.save();
          if (e.opacity < 1.0) {
            g.setTransparency(e.opacity.clamp(0.0, 1.0));
          }
          if (e.bgColor.a > 0) {
            final measured = font.measureString(
              e.text,
              layoutArea: Size(maxW, 10000),
              format: fmt,
            );
            g.drawRectangle(
              brush: syncfusion_pdf.PdfSolidBrush(_toPdfColor(e.bgColor)),
              bounds: Rect.fromLTWH(
                startX,
                startY,
                measured.width,
                measured.height,
              ),
            );
          }
          g.drawString(
            e.text,
            font,
            brush: syncfusion_pdf.PdfSolidBrush(_toPdfColor(e.color)),
            bounds: Rect.fromLTWH(startX, startY, maxW, eh - startY),
            format: fmt,
          );
          g.restore(elState);
        }

        g.restore(state);
        final out = await _outFile('edited');
        await out.writeAsBytes(await sfDoc.save(), flush: true);
        return (file: out, fallbackElements: fallback);
      } finally {
        sfDoc.dispose();
      }
    } catch (_) {
      return (file: pdf, fallbackElements: elements);
    }
  }

  static double _luminance(Color c) =>
      0.299 * c.r * 255 + 0.587 * c.g * 255 + 0.114 * c.b * 255;

  static double _colorDistance(Color a, Color b) {
    final dr = (a.r - b.r) * 255;
    final dg = (a.g - b.g) * 255;
    final db = (a.b - b.b) * 255;
    return math.sqrt(dr * dr + dg * dg + db * db);
  }

  static int _medianChannel(List<int> values) {
    values.sort();
    return values[values.length ~/ 2];
  }

  /// Samples the background color (mode of the box's outer perimeter pixels)
  /// and the foreground/ink color (**per-channel median of the top 20%
  /// most-contrasting core pixels**). Using only core pixels avoids averaging
  /// anti-aliased edge pixels blended with the background (which previously
  /// turned pure black `#000000` on light blue into washed-out `#424E54`).
  static (Color bg, Color fg) _sampleColors(
    Uint8List rgba,
    int imgW,
    int imgH,
    int left,
    int top,
    int w,
    int h,
  ) {
    Color at(int x, int y) {
      final cx = x.clamp(0, imgW - 1);
      final cy = y.clamp(0, imgH - 1);
      final i = (cy * imgW + cx) * 4;
      return Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]);
    }

    // Prefer a 1px ring just outside the glyph box so ink touching the box
    // edge is less likely to corrupt the background mode.
    final bx0 = left - 1;
    final by0 = top - 1;
    final bx1 = left + w;
    final by1 = top + h;
    final borderSamples = <Color>[
      at(bx0, by0),
      at(bx1, by0),
      at(bx0, by1),
      at(bx1, by1),
      if (w > 2) at(left + w ~/ 2, by0),
      if (w > 2) at(left + w ~/ 2, by1),
      if (w > 6) at(left + w ~/ 4, by0),
      if (w > 6) at(left + (w * 3) ~/ 4, by0),
      if (w > 6) at(left + w ~/ 4, by1),
      if (w > 6) at(left + (w * 3) ~/ 4, by1),
      if (h > 2) at(bx0, top + h ~/ 2),
      if (h > 2) at(bx1, top + h ~/ 2),
    ];
    final counts = <int, int>{};
    for (final c in borderSamples) {
      counts[c.toARGB32()] = (counts[c.toARGB32()] ?? 0) + 1;
    }
    final bg = Color(
      counts.entries
          .reduce(
            (a, b) => a.value > b.value
                ? a
                : b.value > a.value
                ? b
                : _luminance(Color(a.key)) >= _luminance(Color(b.key))
                ? a
                : b,
          )
          .key,
    );
    final bgLum = _luminance(bg);

    final contrasting = <({Color c, double dist})>[];
    for (var y = top; y < top + h; y++) {
      for (var x = left; x < left + w; x++) {
        final c = at(x, y);
        final lumDiff = (_luminance(c) - bgLum).abs();
        final rgbDist = _colorDistance(c, bg);
        if (lumDiff > 25 || rgbDist > 35) {
          contrasting.add((c: c, dist: math.max(lumDiff, rgbDist)));
        }
      }
    }

    Color fg;
    if (contrasting.isEmpty) {
      fg = bgLum > 128 ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
    } else {
      contrasting.sort((a, b) => b.dist.compareTo(a.dist));
      // Keep only the strongest 20% core stroke pixels so anti-aliased fringes
      // do not dilute the ink color.
      final keep = math.max(1, (contrasting.length * 0.20).ceil());
      final rs = <int>[];
      final gs = <int>[];
      final bs = <int>[];
      for (var i = 0; i < keep; i++) {
        final c = contrasting[i].c;
        rs.add((c.r * 255).round());
        gs.add((c.g * 255).round());
        bs.add((c.b * 255).round());
      }
      fg = Color.fromARGB(
        255,
        _medianChannel(rs),
        _medianChannel(gs),
        _medianChannel(bs),
      );
    }
    return (bg, fg);
  }

  /// Composites [image] over an opaque white backdrop of the same size, so
  /// any transparent pixels (a page with no explicit background fill) read
  /// as white rather than whatever their RGB channels happen to hold.
  static Future<ui.Image> _compositeOnWhite(ui.Image image) async {
    final w = image.width.toDouble();
    final h = image.height.toDouble();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.drawImage(image, Offset.zero, Paint());
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(image.width, image.height);
    } finally {
      picture.dispose();
    }
  }

  /// Samples the background and foreground colors from [png] (an already-
  /// rendered page image in PNG bytes) within the upright-mapped region of
  /// [rect] for [info]. Used for the instant-preview overlay so the new
  /// text appears with the correct colors before the PDF is re-saved.
  /// Returns white/black defaults on any decoding or bounds error.
  static Future<(Color, Color)> sampleColorsFromPng(
    Uint8List png,
    PdfRect rect,
    PdfPageInfo info,
  ) async {
    final codec = await ui.instantiateImageCodec(png);
    final frame = await codec.getNextFrame();
    codec.dispose();
    final imgW = frame.image.width;
    final imgH = frame.image.height;
    final composited = await _compositeOnWhite(frame.image);
    frame.image.dispose();
    final byteData = await composited.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    composited.dispose();
    if (byteData == null) {
      return (const Color(0xFFFFFFFF), const Color(0xFF000000));
    }
    final rgba = byteData.buffer.asUint8List();
    final box = mapRectToUpright(rect, info);
    final scaleX = imgW / info.effectiveWidth;
    final scaleY = imgH / info.effectiveHeight;
    final left = (box.left * scaleX).floor();
    final right = ((box.left + box.width) * scaleX).ceil();
    final top = (box.top * scaleY).floor();
    final bottom = ((box.top + box.height) * scaleY).ceil();
    return _sampleColors(
      rgba,
      imgW,
      imgH,
      left,
      top,
      (right - left).clamp(1, imgW),
      (bottom - top).clamp(1, imgH),
    );
  }

  /// Samples the exact color at [displayPoint] within a page container of
  /// [displaySize], mapped to the pixel grid of [png].
  static Future<Color> sampleColorAtPoint(
    Uint8List png,
    Offset displayPoint,
    Size displaySize,
  ) async {
    if (displaySize.width <= 0 || displaySize.height <= 0) {
      return const Color(0xFFFFFFFF);
    }
    final codec = await ui.instantiateImageCodec(png);
    final frame = await codec.getNextFrame();
    codec.dispose();
    final imgW = frame.image.width;
    final imgH = frame.image.height;
    final composited = await _compositeOnWhite(frame.image);
    frame.image.dispose();
    final byteData = await composited.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    composited.dispose();
    if (byteData == null) return const Color(0xFFFFFFFF);

    final rgba = byteData.buffer.asUint8List();
    final clampedX = displayPoint.dx.clamp(0.0, displaySize.width - 0.1);
    final clampedY = displayPoint.dy.clamp(0.0, displaySize.height - 0.1);
    final x = ((clampedX / displaySize.width) * imgW).floor().clamp(
      0,
      imgW - 1,
    );
    final y = ((clampedY / displaySize.height) * imgH).floor().clamp(
      0,
      imgH - 1,
    );
    final i = (y * imgW + x) * 4;
    return Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]);
  }

  /// Detects background color, text color, font family, font size, bold, and
  /// italic for [rect] on [png], preferring real PDF font metadata from [run]
  /// when available and falling back to pixel heuristics only when missing.
  static Future<
    ({
      Color bg,
      Color fg,
      String fontFamily,
      double fontSize,
      bool isBold,
      bool isItalic,
    })
  >
  detectFontProperties(
    Uint8List png,
    PdfRect rect,
    PdfPageInfo info, {
    PdfTextRun? run,
  }) async {
    final (bg, fg) = await sampleColorsFromPng(png, rect, info);
    final box = mapRectToUpright(rect, info);
    final fontFamily = run != null && run.fontName.isNotEmpty
        ? PdfFontRegistry.mapPdfFontToFamily(run.fontName)
        : PdfFontRegistry.defaultFamily;
    // Do not clamp small table fonts (e.g. 5–7pt) up to 8pt.
    final fontSize = (run?.fontSize ?? (rect.height * 0.85)).clamp(2.0, 120.0);
    final isItalic = run?.isItalic ?? false;

    var isBold = run?.isBold ?? false;
    if (run?.isBold == null) {
      try {
        final codec = await ui.instantiateImageCodec(png);
        final frame = await codec.getNextFrame();
        codec.dispose();
        final imgW = frame.image.width;
        final imgH = frame.image.height;
        final composited = await _compositeOnWhite(frame.image);
        frame.image.dispose();
        final byteData = await composited.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        composited.dispose();

        if (byteData != null) {
          final rgba = byteData.buffer.asUint8List();
          final scaleX = imgW / info.effectiveWidth;
          final scaleY = imgH / info.effectiveHeight;
          final left = (box.left * scaleX).floor().clamp(0, imgW - 1);
          final right = ((box.left + box.width) * scaleX).ceil().clamp(1, imgW);
          final top = (box.top * scaleY).floor().clamp(0, imgH - 1);
          final bottom = ((box.top + box.height) * scaleY).ceil().clamp(
            1,
            imgH,
          );

          final bgLum = _luminance(bg);
          var contrastPixels = 0;
          var totalPixels = 0;
          for (var y = top; y < bottom; y++) {
            for (var x = left; x < right; x++) {
              final i = (y * imgW + x) * 4;
              final c = Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]);
              // Count core stroke pixels only so anti-aliased fringes on
              // unembedded regular fonts do not trigger false bold detection.
              if ((_luminance(c) - bgLum).abs() > 110) {
                contrastPixels++;
              }
              totalPixels++;
            }
          }
          if (totalPixels > 0) {
            isBold = (contrastPixels / totalPixels) > 0.28;
          }
        }
      } catch (_) {}
    }

    return (
      bg: bg,
      fg: fg,
      fontFamily: fontFamily,
      fontSize: fontSize,
      isBold: isBold,
      isItalic: isItalic,
    );
  }

  /// Stamps a single image patch [patchPng] onto [pageIndex] at [rect] and
  /// returns the edited PDF file. [rect] is measured relative to the page's
  /// MediaBox origin `(0, 0)`.
  Future<File> stampImagePatch(
    File pdf,
    int pageIndex,
    Uint8List patchPng,
    PdfRect rect, {
    String? password,
  }) async {
    return _editOutput(pdf, 'edited', (editor) async {
      final mediaBox = await editor.getPageMediaBox(pageIndex);
      final stampedRect = PdfRect(
        x: rect.x + mediaBox.x,
        y: rect.y + mediaBox.y,
        width: rect.width,
        height: rect.height,
      );
      await editor.addImageStamp(
        pageIndex,
        MemorySource(patchPng),
        rect: stampedRect,
      );
    }, password: password);
  }

  /// Rasterizes [text] into a PNG of exactly `widthPx x heightPx`, filled
  /// with [bg] and the text drawn in [fg], shrinking the font size to fit.
  Future<Uint8List> _renderTextPatch({
    required String text,
    required num widthPx,
    required num heightPx,
    required Color bg,
    required Color fg,
    String fontFamily = PdfFontRegistry.defaultFamily,
    double? fontSize,
    bool isBold = false,
    bool isItalic = false,
    double opacity = 1,
    TextAlign alignment = TextAlign.left,
  }) async {
    final w = widthPx.toDouble();
    final h = heightPx.toDouble();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = bg);

    TextPainter layout(double size, {int? maxLines}) => TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: fg.withValues(alpha: fg.a * opacity),
          fontSize: size,
          fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
          fontStyle: isItalic ? FontStyle.italic : FontStyle.normal,
          fontFamily: fontFamily,
          fontFamilyFallback: const ['Carlito', 'LiberationSans', 'sans-serif'],
        ),
      ),
      textAlign: alignment,
      maxLines: maxLines,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: w);

    final targetSize = fontSize ?? h * 0.8;
    TextPainter tp;
    if (!text.contains('\n')) {
      final single = layout(targetSize, maxLines: 1);
      if (!single.didExceedMaxLines && single.height <= h) {
        tp = single;
      } else {
        single.dispose();
        var lo = 0.1;
        var hi = targetSize;
        for (var i = 0; i < 12; i++) {
          final mid = (lo + hi) / 2;
          final c = layout(mid, maxLines: 1);
          if (!c.didExceedMaxLines && c.height <= h) {
            lo = mid;
          } else {
            hi = mid;
          }
          c.dispose();
        }
        final singleFit = layout(lo, maxLines: 1);
        if (lo >= h * 0.35 && !singleFit.didExceedMaxLines) {
          tp = singleFit;
        } else {
          singleFit.dispose();
          tp = _fitWrapped(layout, targetSize, h);
        }
      }
    } else {
      tp = _fitWrapped(layout, targetSize, h);
    }
    final dx = switch (alignment) {
      TextAlign.center => ((w - tp.width) / 2).clamp(0.0, w),
      TextAlign.right || TextAlign.end => (w - tp.width).clamp(0.0, w),
      _ => 0.0,
    };
    final dy = (h - tp.height - h * 0.05).clamp(0.0, h);
    tp.paint(canvas, Offset(dx, dy));
    tp.dispose();

    final picture = recorder.endRecording();
    final image = await picture.toImage(w.ceil(), h.ceil());
    picture.dispose();
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      return bytes!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  static TextPainter _fitWrapped(
    TextPainter Function(double size, {int? maxLines}) layout,
    double targetSize,
    double maxHeight,
  ) {
    var tp = layout(targetSize);
    if (tp.height <= maxHeight) return tp;
    tp.dispose();
    var low = 0.1;
    var high = targetSize;
    for (var i = 0; i < 12; i++) {
      final middle = (low + high) / 2;
      final candidate = layout(middle);
      if (candidate.height <= maxHeight) {
        low = middle;
      } else {
        high = middle;
      }
      candidate.dispose();
    }
    return layout(low);
  }

  // ------------------------------------------------------------ page ops

  /// Merge [inputs] (in the given order) into one PDF.
  Future<File> merge(List<File> inputs) async {
    if (inputs.length < 2) throw ArgumentError('Select at least two PDFs.');
    return _editOutput(inputs.first, 'merged', (editor) async {
      for (final input in inputs.skip(1)) {
        // Check passwords/corruption before mergeFrom, which does not accept a password.
        await pageCount(input);
        await editor.mergeFrom(FileSource(input));
      }
    });
  }

  /// Produce a new PDF containing only [pages] (0-based indices), in the given
  /// order, with the given per-page clockwise [rotations] (degrees, multiples
  /// of 90) applied. Used by the page organizer for reorder + rotate + delete
  /// in a single save.
  Future<File> organize(
    File pdf, {
    required List<int> pages,
    Map<int, int> rotations = const {},
    String? password,
  }) async {
    return _editOutput(pdf, 'organized', (editor) async {
      _validatePages(pages, await editor.pageCount);
      for (final degrees in rotations.values) {
        if (degrees % 90 != 0) {
          throw ArgumentError('Rotation must be a multiple of 90.');
        }
      }
      // Rotate in source order: the engine reads existing rotation by source
      // index, even after selectPages changes the visible page order.
      for (final page in pages) {
        final degrees = (rotations[page] ?? 0) % 360;
        if (degrees != 0) await editor.rotatePage(page, degrees: degrees);
      }
      await editor.selectPages(pages);
    }, password: password);
  }

  /// Extract the given [pages] (0-based) into a single new PDF, preserving
  /// their order. Used by "Split by ranges".
  Future<File> extractPages(
    File pdf,
    List<int> pages, {
    String? password,
  }) async {
    return _editOutput(pdf, 'pages', (editor) async {
      _validatePages(pages, await editor.pageCount);
      await editor.selectPages(pages);
    }, password: password);
  }

  /// Split [pdf] into chunks of [every] pages, returning one file per chunk.
  Future<List<File>> splitEvery(File pdf, int every) async {
    if (every < 1) throw ArgumentError('Pages per file must be at least 1.');
    final count = await pageCount(pdf);
    final outputs = <File>[];
    try {
      for (var start = 0; start < count; start += every) {
        final end = (start + every).clamp(0, count);
        outputs.add(
          await extractPages(pdf, [for (var i = start; i < end; i++) i]),
        );
      }
      return outputs;
    } catch (_) {
      for (final output in outputs) {
        if (await output.exists()) await output.delete();
      }
      rethrow;
    }
  }

  // ---------------------------------------------------------------- convert

  /// Build a single PDF from [images] (one page per image, order preserved).
  ///
  /// Uses `pw.MemoryImage` directly for formats supported by `package:pdf`
  /// (fast zero-re-encode passthrough for JPEGs) and falls back to the platform
  /// image codec (`ui.instantiateImageCodec`) for formats like HEIC/HEIF/AVIF
  /// or JPEGs with unusual EXIF markers.
  Future<File> imagesToPdf(List<File> images) async {
    if (images.isEmpty) throw ArgumentError('Select at least one image.');
    final document = pw.Document();
    for (final file in images) {
      final bytes = await file.readAsBytes();
      final image = await _decodeForPdf(bytes, p.basename(file.path));
      final width = image.width ?? 0;
      final height = image.height ?? 0;
      document.addPage(
        pw.Page(
          pageFormat: width > height
              ? PdfPageFormat.a4.landscape
              : PdfPageFormat.a4,
          margin: pw.EdgeInsets.zero,
          build: (_) =>
              pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
        ),
      );
    }
    return _writeOutput('images', (sink) async {
      await sink.write(await document.save());
    });
  }

  Future<pw.MemoryImage> _decodeForPdf(Uint8List bytes, String fileName) async {
    try {
      return pw.MemoryImage(bytes);
    } catch (_) {
      // Fall back to Flutter's platform decoder (handles HEIC/HEIF/AVIF and
      // unusual JPEG metadata that package:image / package:pdf reject).
      try {
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        codec.dispose();
        final composited = await _compositeOnWhite(frame.image);
        frame.image.dispose();
        try {
          final png = await composited.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (png == null) {
            throw ArgumentError('Could not read image "$fileName".');
          }
          return pw.MemoryImage(png.buffer.asUint8List());
        } finally {
          composited.dispose();
        }
      } catch (e) {
        if (e is ArgumentError) rethrow;
        throw ArgumentError(
          'Could not read image "$fileName". Supported formats include JPG, PNG, and WebP.',
        );
      }
    }
  }

  /// Render every page of [pdf] to a PNG file, returning the file list.
  Future<List<File>> pdfToImages(
    File pdf, {
    int maxSize = 1600,
    String? password,
  }) async {
    final doc = await _openPdf(pdf, password: password);
    final files = <File>[];
    try {
      var i = 0;
      await for (final png in _renderPages(
        doc,
        pages: [for (var page = 0; page < doc.pageCount; page++) page],
        maxSize: maxSize,
        platformInput: await _platformRenderInput(pdf, doc, password: password),
      )) {
        final f = await _outFile('page_${i + 1}', ext: 'png');
        files.add(f);
        await f.writeAsBytes(png, flush: true);
        i++;
      }
    } catch (_) {
      for (final file in files) {
        if (await file.exists()) await file.delete();
      }
      rethrow;
    } finally {
      await doc.dispose();
    }
    return files;
  }

  // ------------------------------------------------------------ compress/secure

  /// Recompress images (including JPEGs) and drop unused objects to shrink [pdf].
  Future<File> compress(
    File pdf, {
    int imageQuality = 60,
    String? password,
  }) async {
    if (imageQuality < 1 || imageQuality > 100) {
      throw ArgumentError('Image quality must be between 1 and 100.');
    }
    final inputBytes = await pdf.readAsBytes();
    final originalSize = inputBytes.length;
    Uint8List bestBytes = inputBytes;

    // Run pure-Dart image recompression (handles /DCTDecode JPEGs, /ICCBased,
    // /Indexed, and downsampling at low quality) off the UI isolate first so
    // image-heavy PDFs avoid an extra pdf_manipulator open/dispose round-trip.
    PdfCompressBytesResult? dartResult;
    try {
      final result = await recompressPdfImagesInIsolate(
        inputBytes,
        quality: imageQuality,
        password: password,
      );
      dartResult = result;
      if (result.bytes.length < bestBytes.length) {
        bestBytes = result.bytes;
      }
    } catch (_) {
      // Fall back to pdf_manipulator for encrypted/corrupt/unsupported PDFs
      // so callers still get standard PdfPasswordRequired/PdfCorrupted errors.
    }

    if (dartResult == null || dartResult.imagesOptimized == 0) {
      final engineOut = await _editOutput(
        pdf,
        'compressed',
        (editor) async {
          await editor.optimizeImages(quality: imageQuality, minSize: 64);
        },
        password: password,
        options: PdfSaveOptions.fullRewrite(
          compress: true,
          garbageCollect: true,
        ),
      );
      final engineSize = await engineOut.length();
      if (engineSize < bestBytes.length) {
        return engineOut;
      }
      if (bestBytes.length < originalSize) {
        await engineOut.writeAsBytes(bestBytes, flush: true);
      } else {
        await pdf.copy(engineOut.path);
      }
      return engineOut;
    }

    final out = await _outFile('compressed');
    await out.writeAsBytes(bestBytes, flush: true);
    return out;
  }

  /// Password-protect [pdf] with AES-256. [password] becomes both the user and
  /// owner password (user must enter it to open).
  Future<File> encrypt(File pdf, String password) async {
    if (password.isEmpty) throw ArgumentError('Enter a password.');
    return _editOutput(
      pdf,
      'protected',
      (_) async {},
      options: PdfSaveOptions.fullRewrite(
        encryption: PdfEncryptionConfig(
          ownerPassword: password,
          userPassword: password,
          algorithm: PdfEncryptionAlgorithm.aes256,
        ),
      ),
    );
  }

  /// Remove password protection (and permission restrictions) from [pdf] given
  /// its [password]. Pass an empty string for owner-password-only PDFs.
  Future<File> decrypt(File pdf, String password) async {
    final doc = await _openPdf(
      pdf,
      password: password.isEmpty ? null : password,
    );
    final isEncrypted = doc.isEncrypted;
    await doc.dispose();
    if (!isEncrypted) {
      throw ArgumentError('This PDF is not password-protected.');
    }
    final out = await _outFile('unlocked');
    final bytes = await pdf.readAsBytes();
    try {
      final sfDoc = syncfusion_pdf.PdfDocument(
        inputBytes: bytes,
        password: password,
      );
      try {
        sfDoc.security.ownerPassword = '';
        sfDoc.security.userPassword = '';
        sfDoc.security.permissions.clear();
        final decryptedBytes = await sfDoc.save();
        await out.writeAsBytes(decryptedBytes, flush: true);
        return out;
      } finally {
        sfDoc.dispose();
      }
    } catch (e) {
      if (await out.exists()) await out.delete();
      if (e is PdfError) rethrow;
      final msg = e.toString().toLowerCase();
      if (msg.contains('password') ||
          msg.contains('encrypted') ||
          msg.contains('security')) {
        throw const PdfWrongPassword();
      }
      if (msg.contains('invalid') ||
          msg.contains('corrupt') ||
          msg.contains('format')) {
        throw const PdfCorrupted('This file is not a valid PDF.');
      }
      rethrow;
    }
  }

  // ---------------------------------------------------------------- helpers

  static final RegExp _pageRangeToken = RegExp(r'^(\d+)(?:\s*-\s*(\d+))?$');

  /// Parse a human page-range string like `"1-3, 5, 8-10"` into a de-duplicated,
  /// ordered list of 0-based page indices, clamped to `[1, pageCount]`.
  /// Returns an empty list if nothing valid is found.
  static List<int> parsePageRanges(String input, {required int pageCount}) =>
      parsePageRangesDetailed(input, pageCount: pageCount).pages;

  /// Like [parsePageRanges], but also reports malformed and out-of-range tokens
  /// so the UI can warn the user instead of silently dropping part of their input.
  static ({
    List<int> pages,
    List<String> invalidTokens,
    List<String> outOfRangeTokens,
  })
  parsePageRangesDetailed(String input, {required int pageCount}) {
    if (pageCount <= 0) {
      return (pages: [], invalidTokens: [], outOfRangeTokens: []);
    }
    final result = <int>[];
    final seen = <int>{};
    final invalid = <String>[];
    final outOfRange = <String>[];
    // Normalize spaces around hyphens before splitting on spaces or commas.
    final normalized = input.replaceAll(RegExp(r'\s*[-–—]\s*'), '-');
    for (final rawToken in normalized.split(RegExp(r'[,\s]+'))) {
      final token = rawToken.trim();
      if (token.isEmpty) continue;
      final m = _pageRangeToken.firstMatch(token);
      if (m == null) {
        invalid.add(token);
        continue;
      }
      final a = int.tryParse(m.group(1)!);
      final b = m.group(2) == null ? a : int.tryParse(m.group(2)!);
      if (a == null || b == null) {
        outOfRange.add(token);
        continue;
      }
      final rawLo = a <= b ? a : b;
      final rawHi = a <= b ? b : a;
      if (rawLo < 1 || rawHi > pageCount) {
        outOfRange.add(token);
      }
      final lo = rawLo.clamp(1, pageCount + 1);
      final hi = rawHi.clamp(0, pageCount);
      for (var page = lo; page <= hi; page++) {
        if (seen.add(page - 1)) result.add(page - 1);
      }
    }
    return (
      pages: result,
      invalidTokens: invalid,
      outOfRangeTokens: outOfRange,
    );
  }

  static void _validatePages(List<int> pages, int count) {
    if (pages.isEmpty) throw ArgumentError('Keep at least one page.');
    if (pages.any((page) => page < 0 || page >= count)) {
      throw ArgumentError('Page number is outside this document.');
    }
    if (pages.toSet().length != pages.length) {
      throw ArgumentError('Select each page only once.');
    }
  }

  /// Apply the inverse page rotation to drawing commands in upright space.
  static void transformUprightToRaw(
    Canvas canvas,
    double rawW,
    double rawH,
    int rotation,
  ) {
    switch (rotation % 360) {
      case 90:
        canvas.translate(0, rawH);
        canvas.rotate(-3.141592653589793 / 2);
      case 180:
        canvas.translate(rawW, rawH);
        canvas.rotate(3.141592653589793);
      case 270:
        canvas.translate(rawW, 0);
        canvas.rotate(3.141592653589793 / 2);
    }
  }

  Future<PdfDoc> _openPdf(File file, {String? password}) => _withPasswordErrors(
    () => _engine.open(FileSource(file), password: password),
    password: password,
  );

  Future<T> _withPasswordErrors<T>(
    Future<T> Function() action, {
    String? password,
  }) async {
    try {
      return await action();
    } on PdfEngineError catch (error) {
      // Some engine entry points report these as generic errors instead of
      // using the package's password/corruption exception types.
      final message = error.message.toLowerCase();
      if (message.contains('wrong password') ||
          message.contains('invalid password') ||
          message.contains('password required')) {
        if (password == null) throw const PdfPasswordRequired();
        throw const PdfWrongPassword();
      }
      if (message.contains('cross-reference') ||
          message.contains('corrupt') ||
          message.contains('invalid pdf') ||
          message.contains('not a pdf') ||
          message.contains('header')) {
        throw const PdfCorrupted('This file is not a valid PDF.');
      }
      rethrow;
    }
  }

  // Single-entry cache of bytes prepared for platform rasterization so a grid
  // of thumbnails doesn't re-read/re-unlock the entire PDF for every page.
  String? _renderCacheKey;
  Uint8List? _renderCacheBytes;
  static const int _maxRenderCacheBytes = 64 * 1024 * 1024;

  /// Clears cached raster-input bytes (called when the active PDF changes).
  void clearRenderCache() {
    _renderCacheKey = null;
    _renderCacheBytes = null;
  }

  /// Prefer the platform PDF rasterizer: the manipulation engine's renderer
  /// can mis-composite soft-mask images and substitute embedded fonts.
  Future<Uint8List?> _platformRenderInput(
    File file,
    PdfDoc doc, {
    String? password,
  }) async {
    if (!(await Printing.info()).canRaster) return null;
    final stat = await file.stat();
    final key =
        '${file.path}|${stat.size}|${stat.modified.microsecondsSinceEpoch}|'
        '${doc.isEncrypted ? 1 : 0}|${password == null ? '0' : '1:$password'}';
    if (_renderCacheKey == key && _renderCacheBytes != null) {
      return _renderCacheBytes;
    }
    final bytes = await file.readAsBytes();
    Uint8List result;
    if (!doc.isEncrypted) {
      result = bytes;
    } else {
      // The raster API has no password argument. Unlock in memory only.
      try {
        final unlocked = syncfusion_pdf.PdfDocument(
          inputBytes: bytes,
          password: password ?? '',
        );
        try {
          unlocked.security.ownerPassword = '';
          unlocked.security.userPassword = '';
          unlocked.security.permissions.clear();
          result = Uint8List.fromList(await unlocked.save());
        } finally {
          unlocked.dispose();
        }
      } catch (_) {
        // Fall back to the manipulation engine's renderer if Syncfusion cannot
        // open or strip encryption from this PDF.
        return null;
      }
    }
    if (result.lengthInBytes <= _maxRenderCacheBytes) {
      _renderCacheKey = key;
      _renderCacheBytes = result;
    }
    return result;
  }

  Stream<Uint8List> _renderPages(
    PdfDoc doc, {
    required List<int> pages,
    required int maxSize,
    Uint8List? platformInput,
  }) async* {
    if (maxSize < 1) {
      throw ArgumentError('Image size must be at least one pixel.');
    }
    if (pages.isEmpty) return;
    _validatePages(pages, doc.pageCount);
    if (platformInput == null) {
      await for (final page in doc.render(
        pages: PdfPages.list(pages),
        size: PdfRenderSize.thumbnail(maxSize),
      )) {
        yield page.data;
      }
      return;
    }
    // Group pages that share the same longest side (rounded to 1pt) so mixed-
    // size PDFs don't shrink normal pages to match a single poster page, while
    // same-size PDFs still rasterize in one batch.
    double longestOf(int index) {
      final page = doc.pages[index];
      return page.effectiveWidth > page.effectiveHeight
          ? page.effectiveWidth
          : page.effectiveHeight;
    }

    final validPages = pages.where((i) => longestOf(i) > 0).toList();
    if (validPages.length != pages.length) {
      throw const PdfCorrupted('PDF contains a page with invalid dimensions.');
    }
    final groups = <int, List<int>>{};
    for (final index in validPages) {
      groups.putIfAbsent(longestOf(index).round(), () => []).add(index);
    }
    final rendered = <int, Uint8List>{};
    for (final group in groups.values) {
      final longest = group.map(longestOf).reduce((a, b) => a > b ? a : b);
      var pos = 0;
      await for (final raster in Printing.raster(
        platformInput,
        pages: group,
        dpi: 72 * maxSize / longest,
      )) {
        final image = await raster.toImage();
        try {
          // Android PdfRenderer renders onto a transparent bitmap; composite on
          // white so transparent pages don't turn dark in gallery viewers.
          final composited = await _compositeOnWhite(image);
          try {
            final bytes = await composited.toByteData(
              format: ui.ImageByteFormat.png,
            );
            rendered[group[pos]] = bytes!.buffer.asUint8List();
          } finally {
            composited.dispose();
          }
        } finally {
          image.dispose();
        }
        pos++;
      }
    }
    for (final index in pages) {
      final data = rendered[index];
      if (data == null) {
        throw const PdfEngineError('Could not render one or more PDF pages.');
      }
      yield data;
    }
  }

  Future<File> _writeOutput(
    String stem,
    Future<void> Function(FileSink) write,
  ) async {
    final out = await _outFile(stem);
    var completed = false;
    try {
      final sink = await FileSink.create(out);
      try {
        await write(sink);
      } finally {
        await sink.close();
      }
      completed = true;
      return out;
    } finally {
      if (!completed && await out.exists()) await out.delete();
    }
  }

  Future<File> _editOutput(
    File source,
    String stem,
    Future<void> Function(PdfEditor) edit, {
    String? password,
    PdfSaveOptions? options,
  }) async {
    final editor = await _withPasswordErrors(
      () => _engine.edit(FileSource(source), password: password),
      password: password,
    );
    try {
      return await _writeOutput(stem, (sink) async {
        await edit(editor);
        await editor.save(
          sink,
          options: options ?? const PdfSaveOptions.fullRewrite(),
        );
      });
    } finally {
      await editor.dispose();
    }
  }

  Future<Directory> _dir() async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory(p.join(tmp.path, 'pdf_tools'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> _outFile(String stem, {String ext = 'pdf'}) async {
    final dir = await _dir();
    final id = '${DateTime.now().microsecondsSinceEpoch}_${_outputSequence++}';
    return File(p.join(dir.path, '${stem}_$id.$ext'));
  }

  static int _outputSequence = 0;
}
