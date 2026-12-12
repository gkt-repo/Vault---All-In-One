import 'dart:io';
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
  /// rendered page image at any display size.
  Future<List<PdfPageInfo>> pageInfos(File pdf, {String? password}) async {
    final doc = await _openPdf(pdf, password: password);
    try {
      return doc.pages;
    } finally {
      await doc.dispose();
    }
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

  /// Detects the individually-editable text runs on page [pageIndex] and
  /// locates each one's exact on-page box — as fine-grained as a single
  /// word where the PDF allows it, falling back to whatever wider chunk
  /// (phrase/line) the PDF actually stores as one atomic unit.
  ///
  /// The engine's `search()` returns the bounding box of the *whole*
  /// text-span/run a match falls inside, not just the matched substring —
  /// so naively searching each word independently would often get back the
  /// box of the entire line it sits in (wrong and, if trusted at face
  /// value, replacing one word would erase and re-stamp the whole line).
  /// Instead: every word on the page is searched individually, and
  /// consecutive words on the same line whose searches land on the *same*
  /// box are merged into one run — that shared box is the actual smallest
  /// unit this particular PDF can edit without disturbing its neighbors,
  /// whether that turns out to be one word or a whole run of them.
  Future<List<SearchResult>> detectPageLines(
    File pdf,
    int pageIndex, {
    String? password,
  }) async {
    final doc = await _openPdf(pdf, password: password);
    try {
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

      // Line-level box, used only as a fallback when a line's words can't
      // all be individually located (rare: extraction/search text mismatch).
      final hitsByLine = await _searchGrouped(doc, pageIndex, lines.toSet());
      final lineSeen = <String, int>{};

      // Word-level boxes, one hit list per distinct word, consumed in
      // page reading order (same repeated-text disambiguation as lines).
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
        var allFound = true;
        for (final w in words) {
          final hits = hitsByWord[w]!;
          final i = wordSeen[w] ?? 0;
          wordSeen[w] = i + 1;
          if (i >= hits.length) {
            allFound = false;
            continue;
          }
          wordBoxes.add(hits[i]);
        }

        if (!allFound || wordBoxes.isEmpty) {
          // Couldn't locate every word — fall back to the whole line, if
          // that itself was found.
          if (lineBox != null) results.add(lineBox);
          continue;
        }

        // Merge consecutive words whose search landed on the same box —
        // that box is the true editable unit, not the single word.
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
              rect: box.rect,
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
  ///
  /// All queries go into a single alternation regex, so the page is scanned
  /// once instead of once per query — the document handle is pinned to one
  /// engine lane, so N separate `search()` calls would run as N sequential
  /// full-page scans (seconds on a text-heavy page, linear in word count).
  /// Alternatives are ordered longest-first so a query that prefixes another
  /// ('cat' / 'catalog') doesn't shadow the longer match at that position;
  /// grouping works because [SearchResult.text] is the matched text, which
  /// for a literal pattern is the query itself.
  static Future<Map<String, List<SearchResult>>> _searchGrouped(
    PdfDoc doc,
    int pageIndex,
    Set<String> queries,
  ) async {
    if (queries.isEmpty) return {};
    final parts = queries.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final hits = await doc.search(
      query: parts
          .map(
            (q) =>
                '${RegExp(r"^\w", unicode: true).hasMatch(q) ? r"\b" : ""}(?:${_literalPattern(q)})${RegExp(r"\w$", unicode: true).hasMatch(q) ? r"\b" : ""}',
          )
          .join('|'),
      pages: PdfPages.single(pageIndex),
    );
    final grouped = <String, List<SearchResult>>{
      for (final q in queries) q: [],
    };
    for (final h in hits) {
      grouped[h.text]?.add(h);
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

  /// Covers each matched region with a sampled background and replacement
  /// text. The rest of the document is preserved. This visual edit retains
  /// the original text underneath and is not a redaction operation.
  Future<File> replaceTextMatches(
    File pdf,
    List<SearchResult> matches,
    String replacement, {
    String? password,
    String fontFamily = 'Roboto',
    double? fontSize,
    bool isBold = false,
    bool isItalic = false,
    double opacity = 1,
    Color? foreground,
    Color? background,
  }) async {
    if (matches.isEmpty) throw ArgumentError('Select text to replace.');
    const renderScale = 3.0; // stamped-patch px per PDF point
    // Sampling average bg/ink colors needs far less resolution than the
    // stamped text patches do: rendering the sampling pass at 1.5x instead
    // of 3x shrinks the page's raw RGBA buffer (which exists only to read a
    // few small boxes out of) to a quarter of the size — ~9 MB instead of
    // ~35 MB for an A4 page — and cuts the render time to match.
    const sampleScale = 1.5;
    final byPage = <int, List<SearchResult>>{};
    for (final m in matches) {
      byPage.putIfAbsent(m.page, () => []).add(m);
    }

    // Pass 1: render each affected page (before editing) and sample the
    // background/foreground color under each match's box.
    final colors = <SearchResult, (Color bg, Color fg)>{};
    final doc = await _openPdf(pdf, password: password);
    try {
      final platformInput = await _platformRenderInput(
        pdf,
        doc,
        password: password,
      );
      for (final entry in byPage.entries) {
        final info = doc.pages[entry.key];
        final rendered = await _renderPages(
          doc,
          pages: [entry.key],
          maxSize:
              ((info.effectiveWidth > info.effectiveHeight
                          ? info.effectiveWidth
                          : info.effectiveHeight) *
                      sampleScale)
                  .round(),
          platformInput: platformInput,
        ).first;
        final codec = await ui.instantiateImageCodec(rendered);
        final frame = await codec.getNextFrame();
        codec.dispose();
        // Some PDFs don't paint an explicit page-background fill, so the
        // renderer hands back transparent pixels there rather than opaque
        // white. Reading such a pixel's RGB channels directly is unreliable
        // (transparent pixels commonly carry RGB = 0,0,0), which was
        // misread as "the background is black" — filling the whole
        // replacement patch black, with black ink sampled as the
        // foreground too, i.e. invisible black-on-black text. Compositing
        // onto a known white backdrop first removes that ambiguity.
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

    // Pass 2: stamp each replacement in the original content orientation.
    return _editOutput(pdf, 'edited', (editor) async {
      for (final entry in byPage.entries) {
        for (final m in entry.value) {
          final (bg, fg) = colors[m]!;
          final png = await _renderTextPatch(
            text: replacement,
            widthPx: (m.rect.width * renderScale).clamp(8, 4000),
            heightPx: (m.rect.height * renderScale).clamp(8, 4000),
            // A transparent choice must still hide the old glyphs.
            bg: background == null || background.a == 0 ? bg : background,
            fg: foreground ?? fg,
            fontFamily: fontFamily,
            fontSize: fontSize == null ? null : fontSize * renderScale,
            isBold: isBold,
            isItalic: isItalic,
            opacity: opacity,
          );
          await editor.addImageStamp(
            entry.key,
            MemorySource(png),
            rect: m.rect,
          );
        }
      }
    }, password: password);
  }

  static double _luminance(Color c) =>
      0.299 * c.r * 255 + 0.587 * c.g * 255 + 0.114 * c.b * 255;

  /// Samples the background color (mode of the box's corner pixels) and the
  /// foreground/ink color (average of pixels that contrast against the
  /// background) within the pixel box `[left, top, left+w, top+h)` of an
  /// RGBA buffer of size `imgW x imgH`.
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

    final corners = [
      at(left, top),
      at(left + w - 1, top),
      at(left, top + h - 1),
      at(left + w - 1, top + h - 1),
    ];
    final counts = <int, int>{};
    for (final c in corners) {
      counts[c.toARGB32()] = (counts[c.toARGB32()] ?? 0) + 1;
    }
    final bg = Color(
      counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key,
    );
    final bgLum = _luminance(bg);

    var rSum = 0, gSum = 0, bSum = 0, n = 0;
    for (var y = top; y < top + h; y++) {
      for (var x = left; x < left + w; x++) {
        final c = at(x, y);
        if ((_luminance(c) - bgLum).abs() > 40) {
          rSum += (c.r * 255).round();
          gSum += (c.g * 255).round();
          bSum += (c.b * 255).round();
          n++;
        }
      }
    }
    final fg = n > 0
        ? Color.fromARGB(
            255,
            (rSum / n).round(),
            (gSum / n).round(),
            (bSum / n).round(),
          )
        : (bgLum > 128 ? const Color(0xFF000000) : const Color(0xFFFFFFFF));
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

  /// Detects background color, text color, estimated font size, and boldness
  /// (stroke weight) heuristic from [rect] on [png].
  static Future<({Color bg, Color fg, double fontSize, bool isBold})>
  detectFontProperties(Uint8List png, PdfRect rect, PdfPageInfo info) async {
    final (bg, fg) = await sampleColorsFromPng(png, rect, info);
    final box = mapRectToUpright(rect, info);
    final fontSize = (rect.height * 0.85).clamp(8.0, 72.0);

    var isBold = false;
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
        final bottom = ((box.top + box.height) * scaleY).ceil().clamp(1, imgH);

        final bgLum = _luminance(bg);
        var contrastPixels = 0;
        var totalPixels = 0;
        for (var y = top; y < bottom; y++) {
          for (var x = left; x < right; x++) {
            final i = (y * imgW + x) * 4;
            final c = Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]);
            if ((_luminance(c) - bgLum).abs() > 40) {
              contrastPixels++;
            }
            totalPixels++;
          }
        }
        if (totalPixels > 0) {
          final density = contrastPixels / totalPixels;
          isBold = density > 0.30;
        }
      }
    } catch (_) {}

    return (bg: bg, fg: fg, fontSize: fontSize, isBold: isBold);
  }

  /// Stamps a single image patch [patchPng] onto [pageIndex] at [rect] and
  /// returns the edited PDF file.
  Future<File> stampImagePatch(
    File pdf,
    int pageIndex,
    Uint8List patchPng,
    PdfRect rect, {
    String? password,
  }) async {
    return _editOutput(pdf, 'edited', (editor) async {
      await editor.addImageStamp(pageIndex, MemorySource(patchPng), rect: rect);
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
    String fontFamily = 'Roboto',
    double? fontSize,
    bool isBold = false,
    bool isItalic = false,
    double opacity = 1,
  }) async {
    final w = widthPx.toDouble();
    final h = heightPx.toDouble();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = bg);

    TextPainter layout(double size) => TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: fg.withValues(alpha: fg.a * opacity),
          fontSize: size,
          fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
          fontStyle: isItalic ? FontStyle.italic : FontStyle.normal,
          fontFamily: fontFamily,
          fontFamilyFallback: const ['sans-serif'],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: w);
    var low = 0.1;
    var high = fontSize ?? h * 0.8;
    var tp = layout(high);
    if (tp.height > h) {
      tp.dispose();
      for (var i = 0; i < 12; i++) {
        final middle = (low + high) / 2;
        final candidate = layout(middle);
        if (candidate.height <= h) {
          low = middle;
        } else {
          high = middle;
        }
        candidate.dispose();
      }
      tp = layout(low);
    }
    // PDF text is positioned by baseline (roughly 80–85 % from the top of
    // the glyph bounding box). Pinning to near the bottom of the patch
    // matches that convention better than centre-alignment, with a small
    // descender reserve so tall caps aren't clipped.
    final dy = (h - tp.height - h * 0.05).clamp(0.0, h);
    tp.paint(canvas, Offset(0, dy));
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
  Future<File> imagesToPdf(List<File> images) async {
    if (images.isEmpty) throw ArgumentError('Select at least one image.');
    final document = pw.Document();
    for (final file in images) {
      final image = pw.MemoryImage(await file.readAsBytes());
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

  /// Recompress images and drop unused objects to shrink [pdf].
  Future<File> compress(
    File pdf, {
    int imageQuality = 60,
    String? password,
  }) async {
    if (imageQuality < 1 || imageQuality > 100) {
      throw ArgumentError('Image quality must be between 1 and 100.');
    }
    final out = await _editOutput(
      pdf,
      'compressed',
      (editor) async {
        await editor.optimizeImages(quality: imageQuality);
      },
      password: password,
      options: PdfSaveOptions.fullRewrite(compress: true, garbageCollect: true),
    );
    // Rewriting a text-only/already optimized document can increase its size.
    if (await out.length() > await pdf.length()) await pdf.copy(out.path);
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

  /// Remove password protection from [pdf] given its [password].
  Future<File> decrypt(File pdf, String password) async {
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
  static List<int> parsePageRanges(String input, {required int pageCount}) {
    if (pageCount <= 0) return [];
    final result = <int>[];
    final seen = <int>{};
    // Normalize spaces around hyphens before splitting on spaces or commas.
    final normalized = input.replaceAll(RegExp(r'\s*[-–—]\s*'), '-');
    for (final token in normalized.split(RegExp(r'[,\s]+'))) {
      final m = _pageRangeToken.firstMatch(token);
      if (m == null) continue;
      final a = int.tryParse(m.group(1)!);
      final b = m.group(2) == null ? a : int.tryParse(m.group(2)!);
      if (a == null || b == null) continue;
      final lo = (a <= b ? a : b).clamp(1, pageCount + 1);
      final hi = (a <= b ? b : a).clamp(0, pageCount);
      for (var page = lo; page <= hi; page++) {
        if (seen.add(page - 1)) result.add(page - 1);
      }
    }
    return result;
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
      // using the package's password exception types.
      final message = error.message.toLowerCase();
      if (message.contains('wrong password') ||
          message.contains('invalid password') ||
          message.contains('password required')) {
        if (password == null) throw const PdfPasswordRequired();
        throw const PdfWrongPassword();
      }
      rethrow;
    }
  }

  /// Prefer the platform PDF rasterizer: the manipulation engine's renderer
  /// can mis-composite soft-mask images and substitute embedded fonts.
  Future<Uint8List?> _platformRenderInput(
    File file,
    PdfDoc doc, {
    String? password,
  }) async {
    if (!(await Printing.info()).canRaster) return null;
    final bytes = await file.readAsBytes();
    if (!doc.isEncrypted) return bytes;
    // The raster API has no password argument. Unlock in memory only.
    final unlocked = syncfusion_pdf.PdfDocument(
      inputBytes: bytes,
      password: password ?? '',
    );
    try {
      unlocked.security.ownerPassword = '';
      unlocked.security.userPassword = '';
      return Uint8List.fromList(await unlocked.save());
    } finally {
      unlocked.dispose();
    }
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
    final longest = pages
        .map((index) {
          final page = doc.pages[index];
          return page.effectiveWidth > page.effectiveHeight
              ? page.effectiveWidth
              : page.effectiveHeight;
        })
        .reduce((a, b) => a > b ? a : b);
    await for (final raster in Printing.raster(
      platformInput,
      pages: pages,
      dpi: 72 * maxSize / longest,
    )) {
      final image = await raster.toImage();
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        yield bytes!.buffer.asUint8List();
      } finally {
        image.dispose();
      }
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
