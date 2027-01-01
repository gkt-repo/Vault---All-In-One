import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:syncfusion_flutter_pdf/pdf.dart' as syncfusion_pdf;

/// Registry of bundled SIL OFL TrueType fonts used for crisp vector PDF text
/// editing and identical on-screen Flutter previews.
///
/// - `Carlito` is metrically compatible with Microsoft Calibri (and includes ₹).
/// - `LiberationSans` is metrically compatible with Arial / Helvetica.
/// - `LiberationSerif` is metrically compatible with Times New Roman.
/// - `LiberationMono` is metrically compatible with Courier New.
class PdfFontRegistry {
  PdfFontRegistry._();

  static const String carlito = 'Carlito';
  static const String liberationSans = 'LiberationSans';
  static const String liberationSerif = 'LiberationSerif';
  static const String liberationMono = 'LiberationMono';

  static const String defaultFamily = liberationSans;

  static const List<({String family, String label})> choices = [
    (family: carlito, label: 'Calibri match (Carlito)'),
    (family: liberationSans, label: 'Sans-Serif (Arial / Liberation)'),
    (family: liberationSerif, label: 'Serif (Times / Liberation)'),
    (family: liberationMono, label: 'Monospace (Courier / Liberation)'),
  ];

  static const Map<String, ({String regular, String bold, String italic, String boldItalic})>
  _assets = {
    carlito: (
      regular: 'assets/fonts/Carlito-Regular.ttf',
      bold: 'assets/fonts/Carlito-Bold.ttf',
      italic: 'assets/fonts/Carlito-Italic.ttf',
      boldItalic: 'assets/fonts/Carlito-BoldItalic.ttf',
    ),
    liberationSans: (
      regular: 'assets/fonts/LiberationSans-Regular.ttf',
      bold: 'assets/fonts/LiberationSans-Bold.ttf',
      italic: 'assets/fonts/LiberationSans-Italic.ttf',
      boldItalic: 'assets/fonts/LiberationSans-BoldItalic.ttf',
    ),
    liberationSerif: (
      regular: 'assets/fonts/LiberationSerif-Regular.ttf',
      bold: 'assets/fonts/LiberationSerif-Bold.ttf',
      italic: 'assets/fonts/LiberationSerif-Italic.ttf',
      boldItalic: 'assets/fonts/LiberationSerif-BoldItalic.ttf',
    ),
    liberationMono: (
      regular: 'assets/fonts/LiberationMono-Regular.ttf',
      bold: 'assets/fonts/LiberationMono-Bold.ttf',
      italic: 'assets/fonts/LiberationMono-Italic.ttf',
      boldItalic: 'assets/fonts/LiberationMono-BoldItalic.ttf',
    ),
  };

  static final Map<String, Uint8List> _bytesCache = {};
  static final Map<String, Set<int>> _cmapCache = {};
  static final Map<String, ({double ascent, double descent, double lineHeight})>
  _metricsCache = {};

  static final RegExp _subsetPrefix = RegExp(r'^[A-Z]{6}\+');
  static final RegExp _genericPdfFont = RegExp(
    r'^(?:f|fn|ft|c|tt|t|g|font|r)[-_]?\d+(?:[_-]\d+)?$',
    caseSensitive: false,
  );
  static final RegExp _boldHint = RegExp(
    r'(?:bold|black|heavy|extrabold|ultrabold|xbold|semibold|demibold|demi|(?:^|[-_,+\s])bd(?:$|[-_,+\s]|mt|ps))',
    caseSensitive: false,
  );
  static final RegExp _italicHint = RegExp(
    r'(?:italic|oblique|slanted|(?:^|[-_,+\s])(?:it|ob|bi)(?:$|[-_,+\s]|mt|ps))',
    caseSensitive: false,
  );
  static final RegExp _boldItalicSuffix = RegExp(
    r'[-_,+\s]bi(?:$|[-_,+\s]|mt|ps)',
    caseSensitive: false,
  );

  /// Normalizes legacy or unknown font family identifiers to one of [choices].
  static String normalizeFamily(String? family) {
    if (family == null || family.isEmpty) return defaultFamily;
    if (_assets.containsKey(family)) return family;
    final lower = family.toLowerCase();
    if (lower == 'roboto' || lower == 'sans-serif' || lower == 'sans') {
      return liberationSans;
    }
    if (lower == 'serif') return liberationSerif;
    if (lower == 'monospace' || lower == 'mono') return liberationMono;
    return mapPdfFontToFamily(family);
  }

  /// Strips PDF subset prefixes (e.g. `ABCDEE+Calibri-Bold` -> `Calibri-Bold`).
  static String stripSubsetPrefix(String rawFontName) =>
      rawFontName.trim().replaceFirst(_subsetPrefix, '');

  /// Returns `true` when [rawFontName] carries no meaningful typeface name
  /// (empty or auto-generated PDF resource names like `F1`, `TT0`, `C0_0`).
  static bool isGenericFontName(String rawFontName) {
    final cleaned = stripSubsetPrefix(rawFontName);
    return cleaned.isEmpty || _genericPdfFont.hasMatch(cleaned);
  }

  /// Maps a PDF `BaseFont` name to the closest bundled SIL OFL font family.
  static String mapPdfFontToFamily(String rawFontName) {
    final cleaned = stripSubsetPrefix(rawFontName).toLowerCase();
    if (cleaned.isEmpty) return defaultFamily;

    // Metric-compatible Calibri / Microsoft humanist sans group.
    if (cleaned.contains('calibri') ||
        cleaned.contains('carlito') ||
        cleaned.contains('candara') ||
        cleaned.contains('corbel') ||
        cleaned.contains('aptos') ||
        cleaned.contains('segoe')) {
      return carlito;
    }

    // Monospace group (check before generic 'sans' because of DejaVuSansMono).
    if (cleaned.contains('mono') ||
        cleaned.contains('courier') ||
        cleaned.contains('consolas') ||
        cleaned.contains('monaco') ||
        cleaned.contains('menlo') ||
        cleaned.contains('inconsolata') ||
        cleaned.contains('cousine') ||
        cleaned.contains('lucidaconsole') ||
        cleaned.contains('lucida console')) {
      return liberationMono;
    }

    // Serif group (guard against 'sans-serif' or 'sansserif').
    final hasSans = cleaned.contains('sans');
    if (!hasSans &&
        (cleaned.contains('times') ||
            cleaned.contains('serif') ||
            cleaned.contains('georgia') ||
            cleaned.contains('garamond') ||
            cleaned.contains('palatino') ||
            cleaned.contains('cambria') ||
            cleaned.contains('caladea') ||
            cleaned.contains('minion') ||
            cleaned.contains('baskerville') ||
            cleaned.contains('century') ||
            cleaned.contains('bookman') ||
            cleaned.contains('book') ||
            cleaned.contains('tinos') ||
            cleaned.contains('charter'))) {
      return liberationSerif;
    }

    return liberationSans;
  }

  /// Extracts bold/italic flags from both Syncfusion's [styles] list and the
  /// raw PDF `BaseFont` name (Syncfusion only matches a few exact suffixes).
  ///
  /// Returns `null` for [isBold] / [isItalic] only when the font name is
  /// generic/empty and [styles] gives no positive flag, signaling callers to
  /// fall back to pixel heuristics.
  static ({bool? isBold, bool? isItalic}) parseFontStyle(
    String rawFontName,
    List<syncfusion_pdf.PdfFontStyle> styles,
  ) {
    final cleaned = stripSubsetPrefix(rawFontName);
    final styleBold = styles.contains(syncfusion_pdf.PdfFontStyle.bold);
    final styleItalic = styles.contains(syncfusion_pdf.PdfFontStyle.italic);
    final nameBold = _boldHint.hasMatch(cleaned) || _boldItalicSuffix.hasMatch(cleaned);
    final nameItalic = _italicHint.hasMatch(cleaned);
    final generic = isGenericFontName(cleaned);

    return (
      isBold: (styleBold || nameBold)
          ? true
          : generic
          ? null
          : false,
      isItalic: (styleItalic || nameItalic)
          ? true
          : generic
          ? null
          : false,
    );
  }

  /// Returns the asset path for the requested font variant.
  static String assetPathFor(
    String family, {
    required bool isBold,
    required bool isItalic,
  }) {
    final resolved = normalizeFamily(family);
    final set = _assets[resolved]!;
    if (isBold && isItalic) return set.boldItalic;
    if (isBold) return set.bold;
    if (isItalic) return set.italic;
    return set.regular;
  }

  /// Loads and caches the raw TTF bytes for the requested variant.
  static Future<Uint8List> loadFontBytes(
    String family, {
    required bool isBold,
    required bool isItalic,
  }) async {
    final path = assetPathFor(family, isBold: isBold, isItalic: isItalic);
    final cached = _bytesCache[path];
    if (cached != null) return cached;
    final data = await rootBundle.load(path);
    final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    _bytesCache[path] = bytes;
    return bytes;
  }

  /// Returns `true` when the font variant's `cmap` covers every non-whitespace,
  /// non-control rune in [text].
  static Future<bool> coversText(
    String family, {
    required bool isBold,
    required bool isItalic,
    required String text,
  }) async {
    if (text.isEmpty) return true;
    final path = assetPathFor(family, isBold: isBold, isItalic: isItalic);
    var cps = _cmapCache[path];
    if (cps == null) {
      final bytes = await loadFontBytes(
        family,
        isBold: isBold,
        isItalic: isItalic,
      );
      cps = _parseCmapCodepoints(bytes);
      _cmapCache[path] = cps;
    }
    for (final rune in text.runes) {
      // Whitespace/newlines are layout control chars rather than drawn glyphs.
      if (rune == 0x0A || rune == 0x0D || rune == 0x09 || rune == 0x20) {
        continue;
      }
      if (rune < 0x20) continue;
      if (!cps.contains(rune)) return false;
    }
    return true;
  }

  /// Chooses a bundled family capable of rendering all characters in [text] as
  /// crisp vector glyphs. Prefers the normalized [preferredFamily], falls back
  /// to [carlito] (which includes symbols such as `₹`), or returns `null` when
  /// [text] requires scripts not covered by the bundled fonts (e.g. Devanagari,
  /// Arabic, CJK, emoji) so callers can use high-DPI raster fallback.
  static Future<String?> resolveVectorFamily(
    String preferredFamily, {
    required bool isBold,
    required bool isItalic,
    required String text,
  }) async {
    final normalized = normalizeFamily(preferredFamily);
    if (await coversText(
      normalized,
      isBold: isBold,
      isItalic: isItalic,
      text: text,
    )) {
      return normalized;
    }
    if (normalized != carlito &&
        await coversText(
          carlito,
          isBold: isBold,
          isItalic: isItalic,
          text: text,
        )) {
      return carlito;
    }
    return null;
  }

  /// Formats a font size cleanly without noisy `.0` suffixes (e.g. `12.0` ->
  /// `"12"`, `6.5` -> `"6.5"`).
  static String formatSize(double size) {
    final rounded = (size * 10).round() / 10;
    if ((rounded - rounded.roundToDouble()).abs() < 0.01) {
      return rounded.round().toString();
    }
    return rounded.toStringAsFixed(1);
  }

  /// Returns normalized vertical font metrics (`ascent`, positive `descent`,
  /// and `lineHeight` as fractions of `fontSize`) read directly from the TTF
  /// `head`/`hhea` tables — matching Syncfusion's `UnicodeTrueTypeFont`.
  static Future<({double ascent, double descent, double lineHeight})>
  fontMetrics(
    String family, {
    required bool isBold,
    required bool isItalic,
  }) async {
    final path = assetPathFor(family, isBold: isBold, isItalic: isItalic);
    final cached = _metricsCache[path];
    if (cached != null) return cached;
    final bytes = await loadFontBytes(
      family,
      isBold: isBold,
      isItalic: isItalic,
    );
    final metrics = _parseMetrics(bytes);
    _metricsCache[path] = metrics;
    return metrics;
  }

  /// Minimal TrueType `head`/`hhea` parser matching Syncfusion's
  /// `macAscent` / `macDescent` / `macLineGap` metrics.
  static ({double ascent, double descent, double lineHeight}) _parseMetrics(
    Uint8List bytes,
  ) {
    final view = ByteData.sublistView(bytes);
    if (bytes.length < 12) {
      return (ascent: 0.75, descent: 0.21, lineHeight: 1.15);
    }
    final numTables = view.getUint16(4);
    int? headOff;
    int? hheaOff;
    for (var i = 0; i < numTables; i++) {
      final entry = 12 + i * 16;
      if (entry + 16 > bytes.length) break;
      final tag = view.getUint32(entry);
      if (tag == 0x68656164) headOff = view.getUint32(entry + 8); // 'head'
      if (tag == 0x68686561) hheaOff = view.getUint32(entry + 8); // 'hhea'
    }
    if (headOff == null ||
        hheaOff == null ||
        headOff + 20 > bytes.length ||
        hheaOff + 10 > bytes.length) {
      return (ascent: 0.75, descent: 0.21, lineHeight: 1.15);
    }
    final upm = view.getUint16(headOff + 18);
    if (upm == 0) {
      return (ascent: 0.75, descent: 0.21, lineHeight: 1.15);
    }
    final asc = view.getInt16(hheaOff + 4) / upm;
    final desc = view.getInt16(hheaOff + 6).abs() / upm;
    final gap = view.getInt16(hheaOff + 8) / upm;
    return (ascent: asc, descent: desc, lineHeight: asc + desc + gap);
  }

  /// Minimal TrueType `cmap` table parser supporting format 4 (BMP) and
  /// format 12 (full Unicode).
  static Set<int> _parseCmapCodepoints(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    if (bytes.length < 12) return const {};
    final numTables = view.getUint16(4);
    int? cmapOffset;
    for (var i = 0; i < numTables; i++) {
      final entry = 12 + i * 16;
      if (entry + 16 > bytes.length) break;
      final tag = view.getUint32(entry);
      if (tag == 0x636D6170) {
        // 'cmap'
        cmapOffset = view.getUint32(entry + 8);
        break;
      }
    }
    if (cmapOffset == null || cmapOffset + 4 > bytes.length) return const {};

    final numEncodings = view.getUint16(cmapOffset + 2);
    var bestScore = -1;
    int? bestSubtable;
    int? bestFormat;
    for (var i = 0; i < numEncodings; i++) {
      final rec = cmapOffset + 4 + i * 8;
      if (rec + 8 > bytes.length) break;
      final pid = view.getUint16(rec);
      final eid = view.getUint16(rec + 2);
      final subOff = cmapOffset + view.getUint32(rec + 4);
      if (subOff + 2 > bytes.length) continue;
      final format = view.getUint16(subOff);
      if ((pid == 3 && eid == 10 || pid == 0 && eid == 4) && format == 12) {
        bestScore = 2;
        bestSubtable = subOff;
        bestFormat = 12;
      } else if ((pid == 3 && eid == 1 || pid == 0 && eid == 3) &&
          format == 4 &&
          bestScore < 1) {
        bestScore = 1;
        bestSubtable = subOff;
        bestFormat = 4;
      }
    }
    if (bestSubtable == null) return const {};

    final codepoints = <int>{};
    if (bestFormat == 12 && bestSubtable + 16 <= bytes.length) {
      final nGroups = view.getUint32(bestSubtable + 12);
      for (var i = 0; i < nGroups; i++) {
        final g = bestSubtable + 16 + i * 12;
        if (g + 12 > bytes.length) break;
        final start = view.getUint32(g);
        final end = view.getUint32(g + 4);
        final count = end - start;
        if (count < 0 || count > 65536) continue;
        for (var cp = start; cp <= end; cp++) {
          codepoints.add(cp);
        }
      }
    } else if (bestFormat == 4 && bestSubtable + 14 <= bytes.length) {
      final segCount = view.getUint16(bestSubtable + 6) ~/ 2;
      final endCodesStart = bestSubtable + 14;
      final startCodesStart = endCodesStart + segCount * 2 + 2;
      final idDeltasStart = startCodesStart + segCount * 2;
      final idRangeOffsetsStart = idDeltasStart + segCount * 2;
      if (idRangeOffsetsStart + segCount * 2 > bytes.length) return const {};
      for (var i = 0; i < segCount; i++) {
        final end = view.getUint16(endCodesStart + i * 2);
        final start = view.getUint16(startCodesStart + i * 2);
        if (start == 0xFFFF) break;
        final delta = view.getInt16(idDeltasStart + i * 2);
        final rangeOffsetPos = idRangeOffsetsStart + i * 2;
        final rangeOffset = view.getUint16(rangeOffsetPos);
        for (var cp = start; cp <= end; cp++) {
          if (rangeOffset == 0) {
            if (((cp + delta) & 0xFFFF) != 0) codepoints.add(cp);
          } else {
            final glyphPos = rangeOffsetPos + rangeOffset + (cp - start) * 2;
            if (glyphPos + 2 <= bytes.length && view.getUint16(glyphPos) != 0) {
              codepoints.add(cp);
            }
          }
        }
      }
    }
    return codepoints;
  }
}
