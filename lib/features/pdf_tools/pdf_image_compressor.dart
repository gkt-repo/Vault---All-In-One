import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
// Syncfusion exposes PDF object dictionaries/streams only under src/.
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/io/pdf_constants.dart';
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/pdf_document/pdf_document.dart'
    show PdfDocumentHelper;
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_array.dart';
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_boolean.dart';
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_dictionary.dart';
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_name.dart';
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_number.dart';
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_reference_holder.dart';
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_stream.dart';
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/implementation/primitives/pdf_string.dart';
// ignore: implementation_imports
import 'package:syncfusion_flutter_pdf/src/pdf/interfaces/pdf_interface.dart';

/// Result of running [recompressPdfImages].
typedef PdfCompressBytesResult = ({Uint8List bytes, int imagesOptimized});

const int _minImageDimension = 64;
const int _maxPixelCount = 25000000;
const int _minSavingsBytes = 16;

/// Returns the maximum allowed longest edge (in pixels) for the given JPEG
/// [quality], or `null` when dimensions should be preserved untouched.
int? maxImageDimensionForQuality(int quality) {
  if (quality >= 75) return null;
  if (quality >= 50) return 2400;
  if (quality >= 30) return 2000;
  return 1600;
}

/// Runs [recompressPdfImages] in a dedicated isolate without capturing any
/// caller closure context (such as `PdfService` or a test `WidgetTester`).
Future<PdfCompressBytesResult> recompressPdfImagesInIsolate(
  Uint8List inputBytes, {
  required int quality,
  String? password,
}) {
  return Isolate.run(
    () => recompressPdfImages(inputBytes, quality: quality, password: password),
  );
}

/// Pure-Dart image recompression pass over a PDF's object graph.
///
/// Unlike `pdf_manipulator`'s built-in `optimizeImages` (which skips
/// `/DCTDecode` JPEGs and non-Device color spaces such as `/ICCBased` and
/// `/Indexed`, and never downsamples), this walks all reachable Image XObjects
/// (preserving soft/image masks, text, fonts, and vectors), re-encodes them as
/// 4:2:0 JPEG at [quality], optionally caps extreme dimensions at lower
/// quality settings, and saves with a full rewrite at best Flate compression.
///
/// Safe to invoke inside `Isolate.run`.
PdfCompressBytesResult recompressPdfImages(
  Uint8List inputBytes, {
  required int quality,
  String? password,
}) {
  final doc = sf.PdfDocument(inputBytes: inputBytes, password: password);
  try {
    final helper = PdfDocumentHelper.getHelper(doc);
    final visited = Set<Object>.identity();
    final imageStreams = <PdfStream>[];
    final maskStreams = Set<PdfStream>.identity();
    final matteImages = Set<PdfStream>.identity();

    void visit(IPdfPrimitive? node) {
      final obj = _deref(node);
      if (obj == null || !visited.add(obj)) return;

      if (obj is PdfArray) {
        for (var i = 0; i < obj.count; i++) {
          visit(obj[i]);
        }
        return;
      }

      if (obj is PdfDictionary) {
        if (obj is PdfStream) {
          final subtype = _derefName(obj[PdfDictionaryProperties.subtype]);
          if (subtype == 'Image') {
            imageStreams.add(obj);
            final smask = _deref(obj[PdfDictionaryProperties.sMask]);
            if (smask is PdfStream) {
              maskStreams.add(smask);
              if (smask.containsKey('Matte')) {
                matteImages.add(obj);
              }
            }
            final mask = _deref(obj['Mask']);
            if (mask is PdfStream) {
              maskStreams.add(mask);
            }
          }
        }
        final items = obj.items;
        if (items == null) return;
        for (final value in items.values) {
          visit(value);
        }
      }
    }

    visit(helper.crossTable.pdfDocumentCatalog);
    visit(helper.catalog);

    final maxDim = maxImageDimensionForQuality(quality);
    var optimized = 0;
    for (final stream in imageStreams) {
      if (maskStreams.contains(stream) || matteImages.contains(stream)) {
        continue;
      }
      if (_recompressImageStream(stream, quality: quality, maxDim: maxDim)) {
        optimized++;
      }
    }

    doc.compressionLevel = sf.PdfCompressionLevel.best;
    doc.fileStructure.incrementalUpdate = false;
    final saved = doc.saveAsBytesSync();
    return (bytes: saved, imagesOptimized: optimized);
  } finally {
    doc.dispose();
  }
}

bool _recompressImageStream(
  PdfStream stream, {
  required int quality,
  required int? maxDim,
}) {
  try {
    final imageMask = _deref(stream['ImageMask']);
    if (imageMask is PdfBoolean && imageMask.value == true) return false;

    final width = _derefInt(stream[PdfDictionaryProperties.width]);
    final height = _derefInt(stream[PdfDictionaryProperties.height]);
    if (width == null || height == null) return false;
    if (width < _minImageDimension || height < _minImageDimension) return false;
    if (width * height > _maxPixelCount) return false;

    final bpc = _derefInt(stream[PdfDictionaryProperties.bitsPerComponent]) ?? 8;
    if (bpc != 8) return false;

    final filters = _parseFilters(stream[PdfDictionaryProperties.filter]);
    if (filters == null) return false;

    final isJpeg = filters.isNotEmpty && filters.last == 'DCTDecode';
    final prefixFilters = isJpeg ? filters.sublist(0, filters.length - 1) : filters;
    for (final f in prefixFilters) {
      if (f != 'FlateDecode' && f != 'ASCII85Decode') return false;
    }

    final cs = _parseColorSpace(stream[PdfDictionaryProperties.colorSpace]);
    if (cs == null) return false;
    if (isJpeg && cs.kind == _ColorSpaceKind.indexed) return false;

    final decode = _derefDecode(stream[PdfDictionaryProperties.decode]);
    if (decode != null) {
      if (isJpeg && cs.kind == _ColorSpaceKind.cmyk) {
        if (!_listEquals(decode, const [1, 0, 1, 0, 1, 0, 1, 0])) return false;
      } else if (!_isIdentityDecode(decode, cs.components)) {
        return false;
      }
    } else if (isJpeg && cs.kind == _ColorSpaceKind.cmyk) {
      // Standard PDF CMYK JPEG without inverted /Decode is ambiguous with
      // package:image's Adobe APP14 CMYK decoder; skip to avoid color flips.
      return false;
    }

    if (isJpeg && cs.components == 3) {
      final colorTransform = _derefInt(stream['ColorTransform']);
      if (colorTransform == 0) return false;
    }

    // Read stream length after decryption so we compare against actual bytes.
    final rawStream = stream.dataStream;
    if (rawStream == null || rawStream.isEmpty) return false;
    final originalLength = rawStream.length;

    final decodedBytes = stream.getDecompressedData(false);
    if (decodedBytes == null || decodedBytes.isEmpty) return false;
    final sourceBytes = decodedBytes is Uint8List
        ? decodedBytes
        : Uint8List.fromList(decodedBytes);

    img.Image? image;
    if (isJpeg) {
      image = _decodePdfJpeg(sourceBytes, width, height);
    } else {
      image = _decodeRawPixels(sourceBytes, width, height, cs);
    }
    if (image == null) return false;

    if (maxDim != null && (image.width > maxDim || image.height > maxDim)) {
      final target = image.width >= image.height
          ? (width: maxDim, height: null)
          : (width: null, height: maxDim);
      image = img.copyResize(
        image,
        width: target.width,
        height: target.height,
        interpolation: img.Interpolation.average,
      );
    }

    final jpeg = img.encodeJpg(
      image,
      quality: quality,
      chroma: img.JpegChroma.yuv420,
    );
    if (jpeg.length >= originalLength - _minSavingsBytes) return false;

    // Avoid stream.clearStream(): on encrypted PDFs Syncfusion stores decrypted
    // bytes in a fixed-length Uint8List, so .clear() throws UnsupportedError.
    stream.data = jpeg;
    stream.compress = false;
    stream.decrypted = true;
    stream[PdfDictionaryProperties.filter] = PdfName('DCTDecode');
    stream[PdfDictionaryProperties.width] = PdfNumber(image.width);
    stream[PdfDictionaryProperties.height] = PdfNumber(image.height);
    stream[PdfDictionaryProperties.bitsPerComponent] = PdfNumber(8);
    stream[PdfDictionaryProperties.colorSpace] = PdfName('DeviceRGB');
    stream[PdfDictionaryProperties.length] = PdfNumber(jpeg.length);
    stream.remove(PdfDictionaryProperties.decodeParms);
    stream.remove(PdfDictionaryProperties.decode);
    stream.remove('ColorTransform');
    stream.isChanged = true;
    return true;
  } catch (_) {
    return false;
  }
}

/// Decodes a PDF-embedded JPEG while undoing any EXIF orientation transform
/// applied by `package:image`, because PDF viewers ignore EXIF orientation
/// inside embedded image streams and rely purely on the content-stream CTM.
img.Image? _decodePdfJpeg(Uint8List bytes, int expectedW, int expectedH) {
  var orientation = 0;
  try {
    final exif = img.decodeJpgExif(bytes);
    if (exif != null && exif.imageIfd.hasOrientation) {
      orientation = exif.imageIfd.orientation ?? 0;
    }
  } catch (_) {
    // Malformed EXIF should not block JPEG decoding.
  }

  final decoded = img.decodeJpg(bytes);
  if (decoded == null) return null;

  final upright = orientation >= 2 && orientation <= 8
      ? _undoExifOrientation(decoded, orientation)
      : decoded;

  if (upright.width != expectedW || upright.height != expectedH) return null;
  return upright;
}

img.Image _undoExifOrientation(img.Image image, int orientation) {
  return switch (orientation) {
    2 => img.flipHorizontal(image),
    3 => img.copyRotate(image, angle: 180),
    4 => img.flipVertical(image),
    // Orientations 5 & 7 are transpositions (self-inverse).
    5 => img.flipHorizontal(img.copyRotate(image, angle: 90)),
    // Orientation 6 rotated 90° CW; undo with 270° CW.
    6 => img.copyRotate(image, angle: 270),
    7 => img.flipHorizontal(img.copyRotate(image, angle: 270)),
    // Orientation 8 rotated 270° CW; undo with 90° CW.
    8 => img.copyRotate(image, angle: 90),
    _ => image,
  };
}

img.Image? _decodeRawPixels(
  Uint8List data,
  int width,
  int height,
  _ColorSpaceInfo cs,
) {
  final pixelCount = width * height;
  if (cs.kind == _ColorSpaceKind.indexed) {
    final base = cs.base!;
    final palette = cs.palette!;
    final maxIdx = cs.hival!;
    if (data.length < pixelCount) return null;
    if (palette.length < (maxIdx + 1) * base.components) return null;
    final out = img.Image(width: width, height: height, numChannels: 3);
    var i = 0;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final idx = data[i++].clamp(0, maxIdx);
        final p = idx * base.components;
        final (r, g, b) = _sampleToRgb(palette, p, base.kind);
        out.setPixelRgb(x, y, r, g, b);
      }
    }
    return out;
  }

  if (data.length < pixelCount * cs.components) return null;
  final out = img.Image(width: width, height: height, numChannels: 3);
  var i = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final (r, g, b) = _sampleToRgb(data, i, cs.kind);
      i += cs.components;
      out.setPixelRgb(x, y, r, g, b);
    }
  }
  return out;
}

(int, int, int) _sampleToRgb(Uint8List bytes, int offset, _ColorSpaceKind kind) {
  return switch (kind) {
    _ColorSpaceKind.gray => (bytes[offset], bytes[offset], bytes[offset]),
    _ColorSpaceKind.rgb => (
      bytes[offset],
      bytes[offset + 1],
      bytes[offset + 2],
    ),
    _ColorSpaceKind.cmyk => _cmykToRgb(
      bytes[offset],
      bytes[offset + 1],
      bytes[offset + 2],
      bytes[offset + 3],
    ),
    _ColorSpaceKind.indexed => (0, 0, 0),
  };
}

(int, int, int) _cmykToRgb(int c, int m, int y, int k) {
  final invK = 255 - k;
  return (
    ((255 - c) * invK + 127) ~/ 255,
    ((255 - m) * invK + 127) ~/ 255,
    ((255 - y) * invK + 127) ~/ 255,
  );
}

enum _ColorSpaceKind { gray, rgb, cmyk, indexed }

class _ColorSpaceInfo {
  const _ColorSpaceInfo(this.kind, this.components, {this.base, this.hival, this.palette});
  final _ColorSpaceKind kind;
  final int components;
  final _ColorSpaceInfo? base;
  final int? hival;
  final Uint8List? palette;
}

_ColorSpaceInfo? _parseColorSpace(IPdfPrimitive? raw, {bool allowIndexed = true}) {
  final cs = _deref(raw);
  if (cs is PdfName) {
    return switch (cs.name) {
      'DeviceGray' || 'G' => const _ColorSpaceInfo(_ColorSpaceKind.gray, 1),
      'DeviceRGB' || 'RGB' => const _ColorSpaceInfo(_ColorSpaceKind.rgb, 3),
      'DeviceCMYK' || 'CMYK' => const _ColorSpaceInfo(_ColorSpaceKind.cmyk, 4),
      _ => null,
    };
  }
  if (cs is PdfArray && cs.count >= 2) {
    final name = _derefName(cs[0]);
    if (name == 'CalGray') {
      return const _ColorSpaceInfo(_ColorSpaceKind.gray, 1);
    }
    if (name == 'CalRGB') {
      return const _ColorSpaceInfo(_ColorSpaceKind.rgb, 3);
    }
    if (name == 'ICCBased') {
      final profile = _deref(cs[1]);
      if (profile is PdfStream) {
        final n = _derefInt(profile['N']);
        if (n == 1) return const _ColorSpaceInfo(_ColorSpaceKind.gray, 1);
        if (n == 3) return const _ColorSpaceInfo(_ColorSpaceKind.rgb, 3);
        if (n == 4) return const _ColorSpaceInfo(_ColorSpaceKind.cmyk, 4);
      }
      return null;
    }
    if (allowIndexed && name == 'Indexed' && cs.count >= 4) {
      final base = _parseColorSpace(cs[1], allowIndexed: false);
      final hival = _derefInt(cs[2]);
      if (base == null || hival == null || hival < 0 || hival > 255) {
        return null;
      }
      final lookupObj = _deref(cs[3]);
      Uint8List? palette;
      if (lookupObj is PdfStream) {
        final bytes = lookupObj.getDecompressedData(false);
        if (bytes != null) {
          palette = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
        }
      } else if (lookupObj is PdfString) {
        final bytes = lookupObj.data;
        if (bytes != null) {
          palette = Uint8List.fromList(bytes);
        } else if (lookupObj.value != null) {
          palette = Uint8List.fromList(lookupObj.value!.codeUnits);
        }
      }
      if (palette == null) return null;
      return _ColorSpaceInfo(
        _ColorSpaceKind.indexed,
        1,
        base: base,
        hival: hival,
        palette: palette,
      );
    }
  }
  return null;
}

List<String>? _parseFilters(IPdfPrimitive? raw) {
  final filter = _deref(raw);
  if (filter == null) return const [];
  if (filter is PdfName && filter.name != null) {
    return [_normalizeFilter(filter.name!)];
  }
  if (filter is PdfArray) {
    final result = <String>[];
    for (var i = 0; i < filter.count; i++) {
      final name = _derefName(filter[i]);
      if (name == null) return null;
      result.add(_normalizeFilter(name));
    }
    return result;
  }
  return null;
}

String _normalizeFilter(String name) {
  return switch (name) {
    'DCT' => 'DCTDecode',
    'Fl' => 'FlateDecode',
    'A85' => 'ASCII85Decode',
    'AHx' => 'ASCIIHexDecode',
    _ => name,
  };
}

List<double>? _derefDecode(IPdfPrimitive? raw) {
  final obj = _deref(raw);
  if (obj is! PdfArray) return null;
  final result = <double>[];
  for (var i = 0; i < obj.count; i++) {
    final item = _deref(obj[i]);
    if (item is! PdfNumber || item.value == null) return null;
    result.add(item.value!.toDouble());
  }
  return result;
}

bool _isIdentityDecode(List<double> decode, int components) {
  if (decode.length != components * 2) return false;
  for (var i = 0; i < components; i++) {
    if (decode[i * 2] != 0 || decode[i * 2 + 1] != 1) return false;
  }
  return true;
}

bool _listEquals(List<double> a, List<double> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

IPdfPrimitive? _deref(IPdfPrimitive? node) {
  var current = node;
  for (var depth = 0; depth < 8 && current is PdfReferenceHolder; depth++) {
    try {
      current = current.object;
    } catch (_) {
      return null;
    }
  }
  return current is PdfReferenceHolder ? null : current;
}

String? _derefName(IPdfPrimitive? node) {
  final obj = _deref(node);
  return obj is PdfName ? obj.name : null;
}

int? _derefInt(IPdfPrimitive? node) {
  final obj = _deref(node);
  return obj is PdfNumber ? obj.value?.toInt() : null;
}
